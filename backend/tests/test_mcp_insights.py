from app.apps.fam.models import FAMFinancialYear, FAMLedger, FAMVoucher, FAMVoucherType
from app.suite_mcp import tools
from tests.test_suite_mcp import CLIENT, HOST, configured, connect, rpc
from app.suite_mcp import oauth
from datetime import date
import pytest
from tests.test_service_checkout import scenario, catalog, directory_identity
from tests.test_business_pack_http_integration import grant


def test_insights(configured, client, superuser_headers, db):
    names = [n for n in tools.READS if n.startswith(("fam.", "analytics."))]
    access = connect(client, superuser_headers, sorted({tools.READS[n].scope for n in names}))["access_token"]
    listed = rpc(client, access, "tools/list").json()["result"]["tools"]
    assert {t["name"] for t in listed} == {n.replace(".", "_") for n in names}
    before = db.query(FAMLedger).count()
    response = rpc(client, access, "tools/call", name="fam_ledgers", arguments={})
    assert "structuredContent" in response.json()["result"], response.text
    assert db.query(FAMLedger).count() == before
    assert client.get("/api/v1/fam/dashboard", headers=superuser_headers).status_code == 200
    voucher = FAMVoucher(company_id=1, financial_year_id=db.query(FAMFinancialYear).first().id, voucher_type_id=db.query(FAMVoucherType).first().id,
                         voucher_date=date.today(), voucher_number="private", narration="confidential")
    db.add(voucher)
    db.commit()
    for name in names:
        args = {"voucher_id": voucher.id} if name == "fam.voucher" else {}
        r = rpc(client, access, "tools/call", name=name.replace(".", "_"), arguments=args)
        assert "structuredContent" in r.json().get("result", {}), (name, r.text)
        assert "confidential" not in r.text and "private" not in r.text
        if name in ("fam.voucher", "fam.vouchers", "fam.ledgers", "fam.dashboard", "analytics.funnel"):
            assert r.json()["result"]["structuredContent"]["items"], (name, r.text)


@pytest.mark.parametrize("key,role", [
    ("retail", "store_manager"), ("pharma", "pharmacy_manager"),
    ("accounting_firm", "engagement_manager"), ("restaurant", "restaurant_manager"),
])
def test_pack_reads(configured, client, db, scenario, key, role):
    user, branch, catalog_data, _ = scenario
    context, assignment = grant(db, user, branch, key, role)
    headers = {**catalog_data[0], "X-Suite-Pack-Context": str(context.id)}
    names = [name for name, pack in tools.PACKS.items() if pack == key]
    scopes = [tools.READS[name].scope for name in names]
    tokens = connect(client, headers, scopes)
    rotated = client.post("/oauth/token", headers=HOST, data={
        "grant_type": "refresh_token", "refresh_token": tokens["refresh_token"],
        "resource": oauth.resource(), "client_id": CLIENT,
    })
    assert rotated.status_code == 200, rotated.text
    access = rotated.json()["access_token"]
    listing = rpc(client, access, "tools/list")
    assert {r["name"] for r in listing.json()["result"]["tools"]} == {n.replace(".", "_") for n in names}
    for name in names:
        response = rpc(client, access, "tools/call", name=name.replace(".", "_"), arguments={})
        assert "structuredContent" in response.json().get("result", {}), (name, response.text)
    assert "error" in rpc(client, access, "tools/call", name="fam_dashboard").json()
    overview = client.get(oauth.MANAGE, headers=headers)
    assert overview.status_code == 200 and overview.json()["pack"], overview.text
    assignment.revision += 1
    db.commit()
    assert rpc(client, access, "tools/list").status_code in (401, 403)
    ident = overview.json()["connections"][0]["id"]
    assert client.post(f"{oauth.MANAGE}/{ident}/revoke", headers=headers).status_code == 200


def test_insight_limits_and_redaction():
    raw = {"items": [{"id": 3, "batch_number": "A", "reason": "private", "state": "open"}], "next": 3}
    assert tools.project("industry.pharma_recalls", raw, None, 0, 5) == {
        "items": [{"id": 3, "batch_number": "A", "state": "open"}], "after": 3}
    amounts = {"pipeline": [{"currency": "INR", "amount": "23", "owner": "private"}],
               "invoiced": [], "collected": [{"currency": "USD", "amount": "9"}]}
    assert tools.project("analytics.forecast", {"by_currency": amounts}, None, 0, 1) == {
        "items": [{"series": "pipeline", "currency": "INR", "amount": "23"}], "has_more": True}
    for args in ({"after": True}, {"page": 1}, {"pack_context": 5}, {"limit": 51}):
        with pytest.raises(ValueError):
            tools.arguments("industry.retail_stock", args, 1)
    with pytest.raises(ValueError):
        tools.arguments("industry.retail_daily", {"day": "2026-02-30"}, 1)
