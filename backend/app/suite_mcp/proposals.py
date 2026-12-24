"""Single-action MCP proposals. Only the Suite approval worker can execute them."""
import json
from dataclasses import dataclass
from datetime import date
from decimal import Decimal
from time import time
from typing import Annotated, Literal

from anyio import from_thread
from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field, model_validator
from sqlalchemy.exc import IntegrityError

from app.core.config import settings
from app.module_registry import is_app_enabled
from .models import Connection

Id = Annotated[int, Field(gt=0, le=2147483647)]
Title = Annotated[str, Field(min_length=1, max_length=180)]
Priority = Literal["Low", "Medium", "High"]


class Input(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, str_strip_whitespace=True, allow_inf_nan=False)


class Proposal(Input):
    request_key: str = Field(pattern=r"^[a-zA-Z0-9_-]{8,64}$",
                             description="Unique per proposal. Reuse the same key only for retries.")


class Lead(Proposal):
    first_name: str = Field(min_length=1, max_length=100)
    last_name: str | None = Field(default=None, min_length=1, max_length=100)
    company_name: Title | None = None
    email: str | None = Field(default=None, max_length=150)
    phone: str | None = Field(default=None, max_length=40)


class Task(Proposal):
    title: Title
    priority: Priority = "Medium"
    due_date: date | None = None
    owner_user_id: Id | None = None


class Assignment(Proposal):
    task_id: Id
    owner_user_id: Id


class ProjectTask(Proposal):
    project_id: Id
    task_key: str = Field(pattern=r"^[A-Za-z0-9_-]{1,30}$")
    title: Title
    assignee_user_id: Id | None = None
    due_date: date | None = None
    priority: Priority = "Medium"


class Leave(Proposal):
    leave_type_id: Id
    from_date: date
    to_date: date
    reason: str | None = Field(default=None, min_length=1, max_length=500)

    @model_validator(mode="after")
    def ordered(self):
        if not 0 <= (self.to_date - self.from_date).days < 366:
            raise ValueError("Invalid leave range")
        return self


class Ticket(Proposal):
    subject: Title
    description: str = Field(min_length=1, max_length=1500)
    category_id: Id | None = None
    priority: Priority = "Medium"


class Line(Input):
    description: Title
    quantity: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    unit_price: Decimal = Field(ge=0, max_digits=12, decimal_places=2)


class Invoice(Proposal):
    customer_id: Id
    currency: str = Field(pattern="^[A-Z]{3}$")
    issue_date: date
    due_date: date
    lines: list[Line] = Field(min_length=1, max_length=20)


@dataclass(frozen=True)
class Action:
    scope: str
    tool: str
    model: type[Proposal]
    label: str
    target: str | None = None


ACTIONS = {
    "crm_propose_lead": Action("crm.leads.propose", "crm.create_lead", Lead, "Create a CRM lead"),
    "crm_propose_task": Action("crm.tasks.propose", "crm.create_task", Task, "Create a CRM task"),
    "crm_propose_assignment": Action("crm.assignment.propose", "crm.update_task", Assignment,
                                     "Change a CRM task owner", "task_id"),
    "pms_propose_task": Action("pms.tasks.propose", "pms.create_task", ProjectTask,
                              "Create a project task with optional assignment", "project_id"),
    "hrms_propose_leave": Action("hrms.leave.propose", "hrms.request_leave", Leave,
                                "Submit my leave request for normal review"),
    "hrms_propose_ticket": Action("hrms.helpdesk.propose", "hrms.create_ticket", Ticket,
                                 "Submit a helpdesk ticket as me"),
    "srm_propose_invoice": Action("srm.invoices.propose", "srm.draft_invoice", Invoice,
                                  "Save a draft invoice without issuing or sending it"),
}
SCOPES = {a.scope: "Propose for review — " + a.label for a in ACTIONS.values()}


def schema(name):
    action = ACTIONS[name]
    return {"name": name, "description": f"Propose only: {action.label}. Return the review link. "
            "The user must approve in Business Suite. Never claim the business action was executed.",
            "inputSchema": action.model.model_json_schema(),
            "annotations": {"readOnlyHint": False, "destructiveHint": False,
                            "openWorldHint": False, "idempotentHint": True},
            "_meta": {"securitySchemes": [{"type": "oauth2", "scopes": [action.scope]}]}}


def discover(db, user, scopes):
    if db.info.get("business_pack_scope"):
        return
    if not is_app_enabled("project_management"):
        return
    from app.ai_operator.suite import check_tool_access
    for name, action in ACTIONS.items():
        if action.scope not in scopes:
            continue
        try:
            check_tool_access(db, user, None, action.tool)
        except HTTPException as exc:
            if exc.status_code not in (403, 404, 422):
                raise
        else:
            yield name


def prepare(action, args):
    from app.ai_operator.suite import Plan, Step
    data = action.model.model_validate_json(json.dumps(args, allow_nan=False))
    payload = data.model_dump(mode="json", exclude_none=True, exclude={"request_key"})
    target = payload.pop(action.target) if action.target else None
    if isinstance(data, Lead):
        payload["full_name"] = " ".join(filter(None, [data.first_name, data.last_name]))
    if isinstance(data, Task) and data.due_date:
        payload["due_date"] += "T00:00:00"
    return data.request_key, Plan(summary=action.label, steps=[
        Step(tool=action.tool, record_id=target, payload=payload)])


def receipt(run):
    return {"proposal_id": run.id, "status": run.status,
            "review_url": f"{settings.MCP_WEB_ORIGIN}/settings/ai-connections?proposal={run.id}",
            "message": "Proposal only. Review in Business Suite before execution."}


def invoice_preview(db, user, payload):
    from app.apps.srm.services.commercial import customer, currency_code, normalize_lines
    currency = payload["currency"]
    currency_code(currency)
    lines = normalize_lines(payload["lines"], currency)
    total = sum(line["line_total"] for line in lines)
    account = customer(db, payload["customer_id"], user)
    return {"customer": account.name, "total": f"{currency} {total}"}


def check_leave(db, user, payload):
    from app.crud.crud_leave import validate_leave_request
    from app.schemas.leave import LeaveRequestCreate
    if not user.employee:
        raise HTTPException(403)
    try:
        validate_leave_request(db, user.employee.id, LeaveRequestCreate.model_validate(payload).model_dump())
    except ValueError:
        raise HTTPException(422, "Check leave dates and available balance") from None


def submit(app, db, grant, user, authorization, name, args):
    if db.info.get("business_pack_scope"):
        raise HTTPException(403)
    from app.ai_agents.models import AiActionApproval
    from app.ai_operator.suite import SuiteRun, authorize, preflight, check_tool_access, digest
    action = ACTIONS[name]
    if not is_app_enabled("project_management") or action.scope not in grant.scopes:
        raise HTTPException(403)
    key, plan = prepare(action, args)
    step = plan.steps[0]
    tool = check_tool_access(db, user, None, step.tool)
    if tool.method not in {"POST", "PATCH"}:
        raise HTTPException(403)
    workspace = None
    if action.model is ProjectTask:
        from app.apps.project_management.access import get_project_for_action
        workspace = get_project_for_action(db, step.record_id, user, "manage_tasks").workspace_id
    scope = authorize(db, user, workspace, tool.module)
    request_key = "mcp:" + digest([grant.id, key])
    preview = plan.model_dump(mode="json", exclude_none=True)
    fingerprint = digest(preview)
    def existing():
        row = db.query(SuiteRun).filter_by(user_id=user.id, request_key=request_key).first()
        if row and (row.request_hash != fingerprint or row.plan_hash != fingerprint
                    or (row.result or {}).get("mcp_origin", {}).get("connection") != grant.id):
            raise HTTPException(409)
        return row
    previous = existing()
    if previous:
        return receipt(previous)
    # This fixed set never creates independently executable child approvals.
    snapshots = from_thread.run(preflight, app, authorization, db, user, workspace, plan)
    origin = {"connection": grant.id, "client": grant.client, "company": grant.company_id,
              "branch": grant.branch_id, "action": name, "expires": min(int(time()) + 900, grant.expires)}
    if action.model is Invoice:
        origin["invoice"] = invoice_preview(db, user, step.payload)
    if action.model is Leave:
        check_leave(db, user, step.payload)
    run = SuiteRun(user_id=user.id, session_id=grant.session_id, workspace_id=workspace,
                   scope_key=scope, request_key=request_key, request_hash=fingerprint,
                   command=action.label, status="awaiting_approval", plan=preview,
                   plan_hash=fingerprint, receipts=[], snapshots=snapshots,
                   result={"mcp_origin": origin, "request": {"provider": "local", "module": tool.module}})
    db.add(run)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        previous = existing()
        if previous:
            return receipt(previous)
        raise
    approval = AiActionApproval(user_id=user.id, module="CROSS", action_type="EXECUTE_SUITE_OPERATOR_PLAN",
        proposed_action_json={"input": {"suite_run_id": run.id, "plan_hash": fingerprint,
                              "mcp_binding": digest([origin, workspace, snapshots])}, "preview": preview},
        status="pending", execution_status="pending", idempotency_key=f"suite:{run.id}:{fingerprint}")
    db.add(approval)
    db.flush()
    run.approval_id = approval.id
    return receipt(run)


def validate_origin(db, user, run, *, worker=False):
    from app.ai_agents.models import AiActionApproval
    from app.ai_operator.service import digest
    from .oauth import client_config, permitted, identity
    origin = (run.result or {}).get("mcp_origin") or {}
    action = ACTIONS.get(origin.get("action"))
    approval = db.get(AiActionApproval, run.approval_id)
    sealed = (approval.proposed_action_json or {}).get("input", {}) if approval else {}
    if (not action or run.user_id != user.id or origin["expires"] <= time()
            or sealed.get("mcp_binding") != digest([origin, run.workspace_id, run.snapshots])
            or len(run.plan["steps"]) != 1 or run.plan["steps"][0]["tool"] != action.tool):
        raise HTTPException(409, "Proposal changed or expired. Prepare a new request.")
    grant = db.get(Connection, origin["connection"], populate_existing=True)
    if (not grant or grant.revoked or grant.expires <= time() or grant.user_id != user.id
            or grant.session_id != run.session_id or action.scope not in grant.scopes
            or grant.client != origin["client"] or grant.company_id != origin["company"]
            or grant.company_id != user.organization_id or grant.branch_id != origin["branch"]):
        raise HTTPException(403, "Connection unavailable")
    spec = client_config(grant.client)
    permitted(spec, grant.company_id, db.info.get("tenant_uuid"))
    if action.scope not in spec["scopes"] or grant.redirect_uri != spec["redirect_uri"]:
        raise HTTPException(403, "Connection permission changed")
    if not worker and identity(db, user) != (grant.company_id, grant.branch_id, grant.session_id):
        raise HTTPException(403, "Review in the original branch and session")
    if action.model is Invoice and origin.get("invoice") != invoice_preview(db, user, run.plan["steps"][0]["payload"]):
        raise HTTPException(409, "Invoice details changed. Prepare a new draft.")
    if action.model is Leave:
        check_leave(db, user, run.plan["steps"][0]["payload"])
    return grant.branch_id
