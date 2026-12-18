"""Cost slices retain receipt identity across movements. Caller holds tenant lock."""

from datetime import date
from decimal import Decimal, ROUND_HALF_UP
from dataclasses import dataclass
from fastapi import HTTPException
from .models import (
    FAMCostSlice as Slice,
    FAMStockMovement as Header,
    FAMStockMovementLine as Line,
    FAMInventoryValuationLayer as Layer,
)


@dataclass
class Part:
    quantity: Decimal
    amount: Decimal
    received: date
    origin: int | None
    code: str | None
    layer: Layer | None = None
    source: int | None = None


def money(value):
    return value.quantize(Decimal(".01"), rounding=ROUND_HALF_UP)


def plan(db, company, item, method, movement, layers, warehouse, raw, rate):
    kind = movement.movement_type
    outgoing = Decimal(raw.get("quantity_out") or 0)
    needed = outgoing or Decimal(raw["quantity_in"])
    code = (raw.get("tracking_code") or "").strip().upper() or None
    if (
        method not in {"fifo", "batch", "serial"}
        or needed <= 0
        or needed != needed.quantize(Decimal(".001"))
    ):
        raise HTTPException(422, "Invalid valuation method or quantity")
    if method in {"batch", "serial"} and (
        not code or len(code) > 100 or (method == "serial" and needed != 1)
    ):
        raise HTTPException(422, "Supply a batch or one serial per unit")
    if method == "fifo" and code:
        raise HTTPException(422, "Tracking requires a tracked item")
    history = db.query(Slice).filter_by(company_id=company, item_id=item)
    source = raw.get("original_line_id")
    if kind in {"sales_return", "purchase_return"}:
        original = (
            db.query(Line)
            .join(Header, Header.id == Line.movement_id)
            .filter(
                Header.company_id == company,
                Header.status == "posted",
                Header.movement_date <= movement.movement_date,
                Header.movement_type.in_(
                    ["delivery_note", "stock_out", "cogs_issue"]
                    if kind == "sales_return"
                    else ["purchase_receipt", "stock_in"]
                ),
                Line.id == source,
                Line.company_id == company,
                Line.stock_item_id == item,
            )
            .first()
        )
        if (
            not original
            or bool(outgoing) != (kind == "purchase_return")
            or not (original.quantity_in if outgoing else original.quantity_out)
        ):
            raise HTTPException(
                422, "Reference a posted original line of the correct type"
            )
    elif source:
        raise HTTPException(422, "Original line is only valid on returns")
    if not outgoing:
        if kind in {"stock_transfer", "sales_return"}:
            source = source or raw.get("_transfer")
            parts = []
            for row in (
                history.filter_by(line_id=source, tracking_code=code)
                .order_by(Slice.id)
                .with_for_update()
            ):
                available = row.quantity - row.returned
                if not available:
                    continue
                take = min(needed, available)
                amount = money((row.amount - row.refunded_cost) * take / available)
                if kind == "sales_return":
                    row.returned += take
                    row.refunded_cost += amount
                parts.append(
                    Part(
                        take,
                        amount,
                        row.received,
                        row.origin_line_id,
                        code,
                        source=source,
                    )
                )
                needed -= take
                if not needed:
                    return parts
            raise HTTPException(409, "Original cost allocation missing or exhausted")
        if method == "serial" and history.filter_by(tracking_code=code).first():
            raise HTTPException(409, "Serial already received. Use a linked return")
        return [Part(needed, money(needed * rate), movement.movement_date, None, code)]
    metadata = {
        row.layer_id: row
        for row in history.filter(Slice.layer_id.in_([l.id for l in layers])).order_by(
            Slice.id.desc()
        )
    }
    candidates = []
    for layer in layers:
        if layer.warehouse_id != warehouse:
            continue
        if not layer.movement_line_id or not layer.movement_id:
            raise HTTPException(409, "Receipt provenance is missing")
        meta = metadata.get(layer.id)
        if not meta and method != "fifo":
            raise HTTPException(409, "Missing tracking history")
        origin = meta.origin_line_id if meta else layer.movement_line_id
        received = (
            meta.received if meta else db.get(Header, layer.movement_id).movement_date
        )
        if (
            (meta.tracking_code if meta else None) != code
            or (source and origin != source)
            or received > movement.movement_date
        ):
            continue
        candidates.append((received, origin, layer.id, layer))
    parts = []
    for received, origin, _, layer in sorted(candidates):
        take = min(needed, layer.remaining_quantity)
        amount = (
            layer.remaining_value
            if take == layer.remaining_quantity
            else min(layer.remaining_value, money(take * layer.unit_cost))
        )
        parts.append(Part(take, amount, received, origin, code, layer, source))
        needed -= take
        if not needed:
            return parts
    raise HTTPException(409, "Insufficient matching receipt layers in warehouse")


def persist(db, company, item, movement, line, parts, method):
    for part in parts:
        layer = part.layer
        if layer is None:
            layer = Layer(
                company_id=company,
                stock_item_id=item,
                warehouse_id=line.warehouse_id,
                movement_id=movement.id,
                movement_line_id=line.id,
                valuation_method=method,
                quantity=part.quantity,
                unit_cost=part.amount / part.quantity,
                layer_value=part.amount,
                remaining_quantity=part.quantity,
                remaining_value=part.amount,
            )
            db.add(layer)
            db.flush()
        else:
            layer.remaining_quantity -= part.quantity
            layer.remaining_value -= part.amount
        db.add(
            Slice(
                company_id=company,
                item_id=item,
                line_id=line.id,
                layer_id=layer.id,
                origin_line_id=part.origin or line.id,
                received=part.received,
                tracking_code=part.code,
                quantity=part.quantity,
                amount=part.amount,
                source_line_id=part.source,
            )
        )
    db.flush()
