from tests.srm_test_utils import seed_invoice_parties
from app.apps.srm.models import SRMInvoice, SRMInvoiceHistory

from tests.srm_test_utils import create_sales_order


def test_srm_invoice_draft_approve_send_and_duplicate_guard(client, db, superuser_headers, monkeypatch):
    from app.core.config import settings
    monkeypatch.setattr(settings, "COMMUNICATION_EMAIL_PROVIDER", "stub")
    seed_invoice_parties(db)
    order = create_sales_order(client, superuser_headers)

    draft = client.post(f"/api/v1/srm/invoices/draft-from-sales-order/{order['id']}", headers=superuser_headers)
    assert draft.status_code == 201, draft.text
    invoice = draft.json()
    path = f"/api/v1/srm/invoices/{invoice['id']}"
    draft_payload = client.get(path, headers=superuser_headers).json()
    assert draft_payload["can_request_payment"] is False
    assert draft_payload["can_record_payment"] is False

    duplicate = client.post(f"/api/v1/srm/invoices/draft-from-sales-order/{order['id']}", headers=superuser_headers)
    assert duplicate.status_code == 409

    line = client.post(f"/api/v1/srm/invoices/{invoice['id']}/lines", headers=superuser_headers, json={
        "description": "Additional onboarding fee",
        "quantity": 1,
        "unit_price": 10000,
        "tax_amount": 1800,
    })
    assert line.status_code == 201, line.text

    approved = client.post(f"/api/v1/srm/invoices/{invoice['id']}/approve", headers=superuser_headers)
    assert approved.status_code == 200, approved.text
    issued_payload = client.get(path, headers=superuser_headers).json()
    assert issued_payload["can_request_payment"] is True
    assert issued_payload["can_record_payment"] is True
    order_detail = client.get(f"/api/v1/srm/sales-orders/{order['id']}", headers=superuser_headers)
    assert order_detail.status_code == 200
    linked_invoice = next(row for row in order_detail.json()["invoices"] if row["id"] == invoice["id"])
    for field in ("currency", "due_date", "total_amount", "paid_amount", "balance_amount"):
        assert linked_invoice[field] == issued_payload[field]
    collections = client.get("/api/v1/srm/business/collection-invoices", headers=superuser_headers)
    assert collections.status_code == 200, collections.text
    row = next(row for row in collections.json()["items"] if row["id"] == invoice["id"])
    assert row["branch_id"] == issued_payload["branch_id"]
    sent = client.post(f"/api/v1/srm/invoices/{invoice['id']}/send", headers=superuser_headers)
    assert sent.status_code == 200, sent.text
    assert sent.json()["status"] == "sent"

    pdf = client.get(f"/api/v1/srm/invoices/{invoice['id']}/pdf", headers=superuser_headers)
    assert pdf.status_code == 200
    assert pdf.headers["content-type"] == "application/pdf"
    assert db.query(SRMInvoice).filter(SRMInvoice.id == invoice["id"]).first().status == "sent"
    assert db.query(SRMInvoiceHistory).filter(SRMInvoiceHistory.invoice_id == invoice["id"]).count() >= 3


def test_srm_manual_invoice_and_reports(client, db, superuser_headers):
    seed_invoice_parties(db, (202,))
    response = client.post("/api/v1/srm/invoices/manual", headers=superuser_headers, json={
        "customer_id": 202,
        "currency": "INR",
        "lines": [{"description": "Manual advisory fee", "quantity": 2, "unit_price": 15000, "tax_amount": 5400}],
    })
    assert response.status_code == 201, response.text
    invoice = response.json()
    assert invoice["source_type"] == "manual"
    assert invoice["total_amount"] == 35400.0

    drafts = client.get("/api/v1/srm/invoice-drafts", headers=superuser_headers)
    assert drafts.status_code == 200, drafts.text
    visible_draft = next(item for item in drafts.json() if item["invoice_id"] == invoice["id"])
    assert visible_draft["invoice_number"] == invoice["invoice_number"]
    assert visible_draft["invoice_status"] == "draft"


    listing = client.get("/api/v1/srm/invoices", headers=superuser_headers)
    assert listing.status_code == 200
    assert any(item["id"] == invoice["id"] for item in listing.json())

    reports = client.get("/api/v1/srm/reports", headers=superuser_headers)
    assert reports.status_code == 200, reports.text
    body = reports.json()
    assert "invoice_register" in body
    assert "cash_margin_report" in body
