import pytest
from tests.fam_inventory_test_utils import (
    inventory_headers,
    create_inventory_master_set,
)
from app.apps.fam.models import FAMStockMovementLine


@pytest.mark.parametrize("method", ["fifo", "serial", "batch"])
def test_layer_transfers_returns(client, db, method):
    headers = inventory_headers(client, db)
    root = "/api/v1/fam/inventory"
    group, unit, a = create_inventory_master_set(client, headers, "A")
    _, _, b = create_inventory_master_set(client, headers, "B")
    item = client.post(
        root + "/items",
        headers=headers,
        json=dict(
            item_name="Product",
            sku="TEST",
            valuation_method=method,
            stock_group_id=group["id"],
            unit_id=unit["id"],
            default_warehouse_id=a["id"],
        ),
    )
    assert item.status_code == 201, item.text

    def line(wh, qty, code="A", rate=99, source=None):
        return dict(
            stock_item_id=item.json()["id"],
            warehouse_id=wh["id"],
            quantity_in=max(0, qty),
            quantity_out=max(0, -qty),
            rate=rate,
            tracking_code=code if method != "fifo" else None,
            original_line_id=source,
        )

    def post(kind, *lines, error=False):
        data = dict(movement_type=kind, movement_date="2026-06-07", lines=lines)
        if kind in {"purchase_receipt", "delivery_note"}:
            result = client.post(
                root
                + (
                    "/purchase-receipts"
                    if kind == "purchase_receipt"
                    else "/delivery-notes"
                ),
                headers=headers,
                json=data,
            )
            assert result.status_code == 201, result.text
            assert result.json()["voucher_id"]
            return (
                db.query(FAMStockMovementLine)
                .filter_by(movement_id=result.json()["id"])
                .all()
            )
        if kind in {"sales_return", "purchase_return"}:
            result = client.post(root + "/linked-return", headers=headers, json=data)
            if error:
                assert result.status_code == 409, result.text
                return
            assert result.status_code == 201, result.text
            assert result.json()["voucher_id"]
            return (
                db.query(FAMStockMovementLine)
                .filter_by(movement_id=result.json()["id"])
                .all()
            )
        draft = client.post(root + "/stock-movements", headers=headers, json=data)
        assert draft.status_code == 201, draft.text
        mid = draft.json()["id"]
        result = client.post(
            root + f"/stock-movements/{mid}/post", headers=headers, json=data
        )
        assert result.status_code == 200, result.text
        return (
            db.query(FAMStockMovementLine)
            .filter_by(movement_id=mid)
            .order_by(FAMStockMovementLine.id)
            .all()
        )

    receipt = post("purchase_receipt", line(a, 1, rate=12))[0]
    post("stock_in", line(a, 1, "B", 25))
    qty = 2 if method == "fifo" else 1
    transfer = post("stock_transfer", line(a, -qty), line(b, qty))
    assert transfer[0].value == transfer[1].value == (37 if qty == 2 else 12)
    sale = post("delivery_note", line(b, -1))[0]
    assert sale.value == 12
    assert post("sales_return", line(b, 1, source=sale.id))[0].value == 12
    assert post("purchase_return", line(b, -1, source=receipt.id))[0].value == 12
    post("sales_return", line(b, 1, source=sale.id), error=True)
