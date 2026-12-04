from tests.fam_test_utils import create_balanced_voucher, fam_admin_headers


def test_clone_creates_a_separate_draft_without_ledger_entries(client, db):
    headers = fam_admin_headers(client, db)
    voucher = create_balanced_voucher(client, headers)
    source_path = f"/api/v1/fam/vouchers/{voucher['id']}"
    assert client.post(f"{source_path}/post", headers=headers).status_code == 200

    result = client.post(f"{source_path}/clone", headers=headers)
    assert result.status_code == 201, result.text
    clone = result.json()
    assert clone["id"] != voucher["id"]
    assert clone["voucher_number"] != voucher["voucher_number"]
    assert clone["status"] == "draft"
    assert [line["ledger_id"] for line in clone["lines"]] == [
        line["ledger_id"] for line in voucher["lines"]
    ]
    assert client.get(source_path, headers=headers).json()["status"] == "posted"
    assert client.get("/api/v1/fam/ledger-entries", headers=headers).json()["total"] == 2


def test_ledger_entries_list_and_drilldown(client, db):
    headers = fam_admin_headers(client, db)
    voucher = create_balanced_voucher(client, headers)
    detail = client.get(f"/api/v1/fam/vouchers/{voucher['id']}", headers=headers)
    assert detail.status_code == 200
    assert detail.json()["voucher_type_name"]
    assert detail.json()["narration_text"] == "Balanced test voucher"
    assert all(line["ledger_name"] for line in detail.json()["lines"])
    assert client.post(f"/api/v1/fam/vouchers/{voucher['id']}/post", headers=headers).status_code == 200
    response = client.get("/api/v1/fam/ledger-entries", headers=headers)
    assert response.status_code == 200
    assert response.json()["total"] == 2
    ledger_id = response.json()["items"][0]["ledger_id"]
    drill = client.get(f"/api/v1/fam/ledgers/{ledger_id}/entries", headers=headers)
    assert drill.status_code == 200
    assert drill.json()["items"]
