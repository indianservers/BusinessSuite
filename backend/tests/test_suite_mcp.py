import base64
import hashlib
import secrets
from types import SimpleNamespace
from urllib.parse import parse_qs, urlsplit

from pydantic import SecretStr
import pytest

from app.core.config import settings
from app.suite_mcp import oauth, tools
from app.suite_mcp.models import Event

HOST = {"host": "mcp.example.org"}
CLIENT = "test-client"
REDIRECT = "https://client.example.org/return"


@pytest.fixture
def configured(monkeypatch):
    monkeypatch.setattr(settings, "MCP_ISSUER", "https://mcp.example.org")
    monkeypatch.setattr(settings, "MCP_WEB_ORIGIN", "https://web.example.org")
    monkeypatch.setattr(settings, "MCP_SIGNING_KEY", SecretStr(secrets.token_urlsafe(48)))
    monkeypatch.setattr(settings, "MCP_CLIENTS", {CLIENT: {
        "name": "Test", "redirect_uri": REDIRECT, "companies": ["legacy:1"], "scopes": list(tools.SCOPES)}})


def connect(client, headers, scopes, *, basic=None, post_secret=None):
    verifier = secrets.token_urlsafe(48)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
    params = dict(client_id=CLIENT, redirect_uri=REDIRECT, resource=oauth.resource(),
                  state="abc", code_challenge=challenge, code_challenge_method="S256", response_type="code")
    response = client.get("/oauth/authorize", headers=HOST, params=params, follow_redirects=False)
    assert response.status_code == 302, response.text
    ticket = parse_qs(urlsplit(response.headers["location"]).fragment)["request"][0]
    def decide(**kw):
        return client.post(oauth.MANAGE + "/consent", headers=headers, json=dict(ticket=ticket, **kw))
    preview = decide()
    assert preview.status_code == 200, preview.text
    assert set(scopes) <= preview.json()["permissions"].keys(), preview.text
    assert decide(scopes=[]).json()["redirect"].startswith(REDIRECT + "?")
    review = preview.json()["review"]
    assert decide(scopes=["admin"], review=review).status_code == 403
    result = decide(scopes=scopes, review=review)
    assert result.status_code == 200, result.text
    assert decide(scopes=scopes, review=review).status_code == 409
    code = parse_qs(urlsplit(result.json()["redirect"]).query)["code"][0]
    data = dict(client_id=CLIENT, redirect_uri=REDIRECT, code=code, resource=oauth.resource(),
                code_verifier=verifier, grant_type="authorization_code")
    def exchange(payload):
        if basic:
            payload = dict(payload)
            payload.pop("client_id")
            return client.post("/oauth/token", headers={**HOST, "Authorization": basic}, data=payload)
        if post_secret:
            payload = {**payload, "client_secret": post_secret}
        return client.post("/oauth/token", headers=HOST, data=payload)
    assert exchange({**data, "code_verifier": "x"*64}).status_code == 400
    assert exchange({**data, "resource": "https://other.example.org/mcp"}).status_code == 400
    response = exchange(data)
    assert response.status_code == 200, response.text
    assert exchange(data).status_code == 400
    return response.json()


def rpc(client, token, method, **params):
    return client.post("/mcp", headers={**HOST, "Authorization": "Bearer " + token},
                       json={"id": 1, "jsonrpc": "2.0", "method": method, "params": params})


def test_flow(configured, client, superuser_headers, db):
    assert client.post("/mcp", headers=HOST).status_code == 401
    assert client.get("/.well-known/oauth-protected-resource/mcp", headers=HOST).json()["resource"] == oauth.resource()
    tokens = connect(client, superuser_headers, ["crm.tasks.read"])
    access = tokens["access_token"]
    assert rpc(client, tokens["refresh_token"], "tools/list").status_code == 401
    assert rpc(client, access, "initialize", protocolVersion="2025-06-18").json()["result"]["protocolVersion"] == "2025-06-18"
    response = rpc(client, access, "tools/list")
    assert response.status_code == 200, response.text
    assert {x["name"] for x in response.json()["result"]["tools"]} == {"crm_tasks", "crm_task"}
    assert "error" in rpc(client, access, "tools/call", name="pms_projects").json()
    assert rpc(client, access, "tools/call", name="crm_tasks", arguments={"limit": 51}).json()["result"]["isError"]
    read = rpc(client, access, "tools/call", name="crm_tasks")
    assert read.json()["result"]["structuredContent"] == {"items": []}, read.text
    assert db.query(Event).filter_by(action="crm.tasks", outcome="allowed").count()
    data = dict(grant_type="refresh_token", refresh_token=tokens["refresh_token"],
                resource=oauth.resource(), client_id=CLIENT)
    rotated = client.post("/oauth/token", headers=HOST, data=data)
    assert rotated.status_code == 200
    assert client.post("/oauth/token", headers=HOST, data=data).status_code == 400
    assert rpc(client, access, "tools/list").status_code == 401
    ident = client.get(oauth.MANAGE, headers=superuser_headers).json()["connections"][0]["id"]
    assert client.post(f"{oauth.MANAGE}/{ident}/revoke", headers=superuser_headers).status_code == 200
    assert rpc(client, rotated.json()["access_token"], "tools/list").status_code == 401


def test_configuration_and_discovery(configured, client, monkeypatch):
    assert client.get("/.well-known/oauth-authorization-server", headers=HOST).json()["code_challenge_methods_supported"] == ["S256"]
    assert client.post("/mcp", headers={**HOST, "origin": "https://other.example.org"}).status_code == 403
    assert client.get("/oauth/authorize", headers=HOST, params={"client_id": CLIENT, "redirect_uri": "https://other.example.org/"}).status_code == 400
    monkeypatch.setattr(settings, "MCP_SIGNING_KEY", SecretStr(""))
    assert client.post("/mcp", headers=HOST).status_code == 404


def test_personal_grants(configured, client, db):
    from ai_test_utils import auth_headers
    permissions = ["ai_assistant", "crm_view"]
    headers, user = auth_headers(client, db, "reader@example.com", permissions)
    other, _ = auth_headers(client, db, "colleague@example.com", permissions)
    token = connect(client, headers, ["crm.tasks.read"])["access_token"]
    ident = client.get(oauth.MANAGE, headers=headers).json()["connections"][0]["id"]
    assert not client.get(oauth.MANAGE, headers=other).json()["connections"]
    assert client.post(f"{oauth.MANAGE}/{ident}/revoke", headers=other).status_code == 404
    assert "structuredContent" in rpc(client, token, "tools/call", name="crm_tasks").json()["result"]
    user.role.permissions = []
    db.commit()
    response = rpc(client, token, "tools/call", name="crm_tasks")
    assert response.status_code == 401 or response.json()["result"]["isError"]


def test_contracts():
    from app.ai_operator.suite_tools import TOOLS
    assert len(tools.READS) == 49
    assert len(tools.SCOPES) == 40
    for name, spec in tools.READS.items():
        if name in tools.MCP_READS:
            assert tools.MCP_READS[name][1] == "GET"
            assert name not in TOOLS
        else:
            assert TOOLS[name].method == "GET"
            assert bool(spec.required and name not in tools.REPORTS) == ("{record_id}" in TOOLS[name].path)
        with pytest.raises(ValueError):
            tools.arguments(name, {"company_id": 2}, 1)
    user = SimpleNamespace(id=1, employee=SimpleNamespace(id=4))
    rows = [{"id": 1, "owner_user_id": 1, "title": "one", "email": "secret"},
            {"id": 2, "owner_user_id": 2, "title": "two"}]
    assert tools.project("crm.tasks", rows, user, 0, 25)["items"] == [{"id": 1, "title": "one"}]
    assert tools.project("hrms.my_tickets", [{"employee_id": 5, "status": "open"}], user, 0, 25)["items"] == []
    assert tools.arguments("hrms.my_tickets", {}, 1)[0]["my_tickets"] is True


def test_phase_one_grants_do_not_expand():
    old = {"crm.pipeline.read", "crm.tasks.read", "pms.progress.read", "hrms.leave.self",
           "hrms.helpdesk.self", "srm.stock.read"}
    assert {name for name, spec in tools.READS.items() if spec.scope in old} == {
        "crm.leads", "crm.deals", "crm.tasks", "crm.task", "pms.projects", "pms.tasks",
        "pms.milestones", "pms.milestone", "hrms.leave_balance", "hrms.leave_types",
        "hrms.my_leave", "hrms.ticket_categories", "hrms.my_tickets", "srm.inventory"}


@pytest.mark.parametrize("end", ["2026-01-32", "2026-02-01", "2025-12-31", "20260102", 1])
def test_invalid_date_windows(end):
    for name in tools.WINDOW | tools.REPORTS.keys():
        args = dict(start="2026-01-01", end=end)
        if name.startswith("pms."):
            args["project_id"] = 1
        if name == "crm.report":
            args["entity"] = "deals"
        with pytest.raises(ValueError):
            tools.arguments(name, args, 1)


def test_projections_and_reports():
    user = SimpleNamespace(id=1, employee=SimpleNamespace(id=4))
    def read(name, raw):
        return tools.project(name, raw, user, 0, 25)
    assert read("hrms.ticket", {"employee_id": 9, "status": "open"})["items"] == []
    assert read("hrms.policies", [{"title": "hidden"}, {"title": "draft", "is_published": False},
            {"title": "visible", "is_published": True, "content": "text"}])["items"] == [{"title": "visible"}]
    assert read("srm.warehouse_stock", [{"sku": "ABC", "quantity": 5, "stock_value": 100,
            "average_cost": 20}])["items"] == [{"sku": "ABC", "quantity": 5}]
    report = read("srm.report", {"groups": [{"status": "open", "count": 2, "amount": 500}],
            "date_basis": "due_date", "entity": "invoices", "items": [{"customer": "private"}]})
    assert report["items"] == [{"status": "open", "count": 2}] and not report["complete"]
    assert "private" not in str(report)
    query = dict(start="2026-01-01", end="2026-01-30", entity="deals")
    assert tools.arguments("crm.report", query, 8)[0]["owner_id"] == 8
    with pytest.raises(ValueError):
        tools.arguments("crm.report", {**query, "owner_id": 4}, 8)


def test_native_reads(configured, client, superuser_headers, db):
    from datetime import date
    from app.apps.crm.models import CRMTask, CRMLead, CRMDeal, CRMPipeline, CRMPipelineStage, CRMContact, CRMCompany
    from app.models.helpdesk import HelpdeskTicket
    from app.models.attendance import Attendance, Shift, ShiftRoster
    from app.models.document import CompanyPolicy
    from app.models.expense import ExpenseClaim
    from app.apps.project_management.models import PMSProject, PMSMilestone
    from app.models.employee import Employee
    from app.models.user import User, UserSession
    from app.models.company import Branch
    from test_identity_utils import own_workflow_records

    user = db.query(User).filter_by(email="testadmin@test.com").one()
    branch = db.query(Branch).filter_by(company_id=1).first()
    base = dict(organization_id=1, branch_id=branch.id, owner_user_id=user.id)
    employee = Employee(employee_id="MCP-01", user_id=user.id, first_name="Sample", last_name="User",
                        date_of_joining=date.today(), branch_id=branch.id)
    project = PMSProject(**base, name="Pilot", project_key="MCP")
    from datetime import datetime, time
    task = CRMTask(**base, title="Follow up", description="Private notes", due_date=datetime(2026, 1, 8))
    lead = CRMLead(**base, first_name="Sample", full_name="Sample Lead", email="private@example.org")
    contact = CRMContact(**base, first_name="Sample", full_name="Sample Contact", email="private@example.org")
    account = CRMCompany(**base, name="Sample Company")
    pipeline = CRMPipeline(organization_id=1, name="Inbound")
    stage = CRMPipelineStage(organization_id=1, name="Qualified", pipeline=pipeline)
    shift = Shift(name="Morning", start_time=time(9), end_time=time(17))
    policy = CompanyPolicy(organization_id=1, title="Travel", content="Private notes", is_published=True)
    draft = CompanyPolicy(organization_id=1, title="Private notes", is_published=False)
    db.add_all([employee, project, task, lead, contact, account, pipeline, stage, shift, policy, draft])
    db.flush()
    deal = CRMDeal(**base, name="Sample Deal", pipeline_id=pipeline.id, stage_id=stage.id, amount=99881)
    ticket = HelpdeskTicket(organization_id=1, employee_id=employee.id, ticket_number="TEST1",
                            subject="Private notes", description="Private notes")
    attendance = Attendance(employee_id=employee.id, attendance_date=date(2026, 1, 8), check_in_location="Private notes")
    expense = ExpenseClaim(employee_id=employee.id, claim_number="EXP1", claim_type="Travel",
                           expense_date=date(2026, 1, 8), amount=99881)
    milestone = PMSMilestone(project_id=project.id, name="Release")
    roster = ShiftRoster(organization_id=1, employee_id=employee.id, shift_id=shift.id,
                         roster_date=date(2026, 1, 9), status="published")
    db.add_all([milestone, deal, ticket, attendance, expense, roster])
    own_workflow_records(db, project, task, milestone, employee, lead, contact, account,
                         pipeline, stage, deal, ticket, attendance, expense, shift, roster, policy, draft)
    db.commit()
    reads = {k: v for k, v in tools.READS.items() if k.startswith(("crm.", "pms.", "hrms.", "srm."))}
    access = connect(client, superuser_headers, sorted({r.scope for r in reads.values()}))["access_token"]
    listing = rpc(client, access, "tools/list").json()["result"]["tools"]
    assert len(listing) == 32
    ids = {"project_id": project.id, "milestone_id": milestone.id, "task_id": task.id,
           "deal_id": deal.id, "lead_id": lead.id, "ticket_id": ticket.id}
    failures = {}
    for name, spec in reads.items():
        args = {spec.required: ids[spec.required]} if spec.required else {}
        if name in tools.WINDOW or name in tools.REPORTS:
            args.update(start="2026-01-01", end="2026-01-31")
        if name == "crm.report":
            args["entity"] = "tasks"
        response = rpc(client, access, "tools/call", name=name.replace(".", "_"), arguments=args)
        result = response.json().get("result", {})
        if "structuredContent" not in result:
            failures[name] = response.text
        elif name in {"crm.task", "crm.tasks", "pms.projects", "pms.milestones", "pms.milestone",
                      "crm.companies", "crm.contacts", "crm.lead", "crm.deal", "hrms.attendance",
                      "hrms.expenses", "hrms.ticket", "pms.time_summary", "pms.timer", "crm.report",
                      "hrms.policies", "hrms.roster"}:
            if not result["structuredContent"]["items"]:
                failures[name] = "missing authorized fixture"
        assert "Private notes" not in response.text
        assert "private@example.org" not in response.text and "99881" not in response.text
    assert not failures, failures
    from app.shared.models import ServicePolicy
    db.add(ServicePolicy(scope_key="company:1:ai_security", kind="ai_security", updated_by=user.id,
                         organization_id=1, values_json={"disabled_tools": ["mcp:hrms.attendance"]}))
    db.commit()
    listing = rpc(client, access, "tools/list").json()["result"]["tools"]
    assert "hrms_attendance" not in {tool["name"] for tool in listing}
    blocked = rpc(client, access, "tools/call", name="hrms_attendance",
                  arguments={"start": "2026-01-01", "end": "2026-01-31"})
    assert blocked.json()["result"]["isError"]
    settings.MCP_CLIENTS[CLIENT]["companies"] = ["legacy:2"]
    assert rpc(client, access, "tools/list").status_code == 401
    settings.MCP_CLIENTS[CLIENT]["companies"] = ["legacy:1"]
    db.query(UserSession).filter_by(user_id=user.id).update({"status": "revoked"})
    db.commit()
    assert rpc(client, access, "tools/list").status_code == 401
