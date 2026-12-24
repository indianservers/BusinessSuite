import asyncio
from datetime import date

from tests.test_suite_mcp import connect, configured, rpc
from app.suite_mcp import oauth, proposals
from app.ai_operator.suite import process_suite_batch
from app.ai_operator.suite_models import SuiteRun
from app.apps.crm.models import CRMTask
from app.models.user import User

RUNS = "/api/v1/ai-operator/suite/runs"
REVIEWS = oauth.MANAGE + "/proposals"


def call(client, token, key, tool="crm_propose_task", **fields):
    result = rpc(client, token, "tools/call", name=tool, arguments=dict(request_key=key, **fields))
    assert result.status_code == 200, result.text
    return result.json()["result"]


def review(client, headers, ident):
    response = client.post(REVIEWS, params={"proposal": ident}, headers=headers)
    assert response.status_code == 200, response.text
    return response.json()["items"][0]


def approve(client, headers, item):
    response = client.post(f"{RUNS}/{item['id']}/approve", headers=headers, json={"plan_hash": item["plan_hash"]})
    assert response.status_code == 200, response.text


def test_review_queue(configured, client, db, superuser_headers):
    token = connect(client, superuser_headers, ["crm.tasks.propose"])["access_token"]
    listing = rpc(client, token, "tools/list").json()["result"]["tools"]
    assert len(listing) == 1 and not listing[0]["annotations"]["readOnlyHint"]
    assert "error" in rpc(client, token, "tools/call", name="approve").json()
    assert call(client, token, "badinput", title="Hidden", status="Completed")["isError"]
    def draft(title):
        return call(client, token, "same-key", title=title)
    first = draft("Call customer")
    assert "structuredContent" in first, first
    assert "Call customer" not in str(first)
    ident = first["structuredContent"]["proposal_id"]
    assert draft("Call customer") == first
    assert draft("Changed")["isError"]
    assert db.query(CRMTask).count() == 0
    item = review(client, superuser_headers, ident)
    assert item["step"]["payload"]["title"] == "Call customer"
    bad = client.post(f"{RUNS}/{ident}/approve", headers=superuser_headers, json={"plan_hash": "0"*64})
    assert bad.status_code == 409
    approve(client, superuser_headers, item)
    assert db.query(CRMTask).count() == 0
    asyncio.run(process_suite_batch(db, client.app))
    db.expire_all()
    run = db.get(SuiteRun, ident)
    assert run.status == "succeeded", (run.status, run.error_code, run.result)
    assert db.query(CRMTask).one().title == "Call customer"
    assert draft("Call customer")["structuredContent"]["status"] == "succeeded"
    assert not asyncio.run(process_suite_batch(db, client.app))


def test_decline_and_disconnect(configured, client, db, superuser_headers):
    token = connect(client, superuser_headers, ["crm.tasks.propose"])["access_token"]
    def submit(key):
        ident = call(client, token, key, title="Never execute")["structuredContent"]["proposal_id"]
        return review(client, superuser_headers, ident)
    refused = submit("declined")
    assert client.post(f"{RUNS}/{refused['id']}/cancel", headers=superuser_headers).status_code == 200
    assert review(client, superuser_headers, refused["id"])["status"] == "cancelled"
    queued = submit("approved")
    approve(client, superuser_headers, queued)
    pending = submit("still-pending")
    grant = client.get(oauth.MANAGE, headers=superuser_headers).json()["connections"][0]
    assert client.post(f"{oauth.MANAGE}/{grant['id']}/revoke", headers=superuser_headers).status_code == 200
    assert client.post(f"{RUNS}/{pending['id']}/approve", headers=superuser_headers,
                       json={"plan_hash": pending["plan_hash"]}).status_code == 403
    asyncio.run(process_suite_batch(db, client.app))
    db.expire_all()
    assert not db.query(CRMTask).count()


def test_read_only_and_stale_proposals(configured, client, db, superuser_headers, monkeypatch):
    readonly = connect(client, superuser_headers, ["crm.tasks.read"])["access_token"]
    assert "error" in rpc(client, readonly, "tools/call", name="crm_propose_task",
                          arguments={"request_key": "readonly", "title": "Blocked"}).json()
    assert not db.query(SuiteRun).count()
    token = connect(client, superuser_headers, ["crm.tasks.propose"])["access_token"]
    result = call(client, token, "time-test", title="Test")
    ident = result["structuredContent"]["proposal_id"]
    item = review(client, superuser_headers, ident)
    monkeypatch.setattr(proposals, "time", lambda: item["expires"] + 1)
    assert review(client, superuser_headers, ident)["status"] == "expired"
    assert client.post(f"{RUNS}/{ident}/approve", headers=superuser_headers,
                       json={"plan_hash": item["plan_hash"]}).status_code == 409
    assert not db.query(CRMTask).count()


def test_all_seven_previews(configured, client, db, superuser_headers):
    from app.models.employee import Employee
    from app.models.leave import LeaveBalance, LeaveRequest, LeaveType
    from app.apps.crm.models import CRMCompany
    from app.apps.srm.models import SRMInvoice
    from app.models.company import Branch
    from app.apps.project_management.models import PMSProject
    from test_identity_utils import own_workflow_records
    user = db.query(User).filter_by(email="testadmin@test.com").one()
    branch = db.query(Branch).filter_by(company_id=1).first()
    employee = Employee(employee_id="MCP-P", user_id=user.id, first_name="Demo", last_name="User",
                        date_of_joining=date(2025, 1, 1), branch_id=branch.id)
    base = dict(organization_id=1, branch_id=branch.id, owner_user_id=user.id)
    project = PMSProject(**base, name="Demo", project_key="DEMO")
    task = CRMTask(**base, title="Existing")
    customer = CRMCompany(**base, name="Test account")
    leave = LeaveType(name="Annual", code="AL", days_allowed=20)
    db.add_all([employee, project, task, customer, leave])
    own_workflow_records(db, employee, project, task, customer, leave)
    db.commit()
    token = connect(client, superuser_headers, list(proposals.SCOPES))["access_token"]
    examples = {
        "crm_propose_task": dict(title="Check in", due_date="2027-01-02"),
        "crm_propose_assignment": dict(task_id=task.id, owner_user_id=user.id),
        "crm_propose_lead": dict(first_name="Demo", last_name="Customer", email="demo@example.com"),
        "pms_propose_task": dict(project_id=project.id, task_key="DEMO-5", title="Plan", assignee_user_id=user.id),
        "hrms_propose_ticket": dict(subject="Question", description="Request information"),
        "hrms_propose_leave": dict(leave_type_id=leave.id, from_date="2027-02-01", to_date="2027-02-02"),
        "srm_propose_invoice": dict(customer_id=customer.id, currency="INR", issue_date="2027-01-01",
                                    due_date="2027-02-01", lines=[dict(description="Service", quantity=2, unit_price="120.50")]),
    }
    assert set(examples) == set(proposals.ACTIONS)
    assert call(client, token, "no-allocation", "hrms_propose_leave", **examples["hrms_propose_leave"])["isError"]
    balance = LeaveBalance(employee_id=employee.id, leave_type_id=leave.id, year=2027, allocated=20)
    db.add(balance)
    own_workflow_records(db, balance)
    db.commit()
    for name, args in examples.items():
        result = call(client, token, name, name, **args)
        assert "structuredContent" in result, (name, result)
        assert result["structuredContent"]["status"] == "awaiting_approval"
    assert db.query(SuiteRun).filter_by(status="awaiting_approval").count() == 7
    assert not asyncio.run(process_suite_batch(db, client.app))
    assert db.query(CRMTask).count() == 1
    assert not db.query(SRMInvoice).count()
    assert balance.pending == 0 and not db.query(LeaveRequest).count()
    items = client.post(REVIEWS, headers=superuser_headers).json()["items"]
    assert len(items) == 7
    for item in items:
        if item["step"]["tool"] == "srm.draft_invoice":
            assert item["invoice"] == {"customer": "Test account", "total": "INR 241.00"}
        approve(client, superuser_headers, item)
    asyncio.run(process_suite_batch(db, client.app))
    db.expire_all()
    errors = [(r.command, r.status, r.error_code) for r in db.query(SuiteRun).all() if r.status != "succeeded"]
    assert not errors, errors
    assert db.query(SRMInvoice).one().status.lower() == "draft"
    assert db.query(LeaveRequest).one().status.lower() == "pending"
