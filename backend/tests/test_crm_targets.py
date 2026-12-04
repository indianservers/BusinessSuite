from app.apps.crm.models import CRMSalesTarget
from uuid import uuid4


def test_crm_phase_2_targets_and_performance(client, db, superuser_headers):
    payload = {"periodType": "monthly", "periodStart": "2026-06-01", "periodEnd": "2026-06-30",
               "targetOwnerType": "user", "targetOwnerId": 1, "targetAmount": "500000.00", "currency": "INR"}
    headers = {**superuser_headers, "X-Offline-Operation": str(uuid4())}
    created = client.post("/api/v1/crm/targets", headers=headers, json=payload)
    assert created.status_code == 201
    replay = client.post("/api/v1/crm/targets", headers=headers, json=payload)
    assert replay.status_code == 201
    assert replay.json()["id"] == created.json()["id"]
    assert client.post("/api/v1/crm/targets", headers=headers, json={**payload, "targetAmount": 400000}).status_code == 409
    assert db.query(CRMSalesTarget).filter(CRMSalesTarget.id == created.json()["id"]).count() == 1

    updated = client.put(f"/api/v1/crm/targets/{created.json()['id']}", headers=superuser_headers, json={"targetAmount": 750000})
    assert updated.status_code == 200
    assert float(updated.json()["targetAmount"]) == 750000

    performance = client.get("/api/v1/crm/targets/performance?startDate=2026-06-01&endDate=2026-06-30", headers=superuser_headers)
    assert performance.status_code == 200
    assert performance.json()["items"][0]["targetAmount"] == 750000
    assert "achievementPercent" in performance.json()["items"][0]
