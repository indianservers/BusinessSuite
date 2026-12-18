"""External deposit evidence and quarterly vendor deduction workpapers."""

from datetime import date
from decimal import Decimal
import hashlib
import json
import re
from fastapi import HTTPException
from pydantic import BaseModel, Field
from .models import (
    FAMTDSTransaction as Deduction,
    FAMTDSRecord as Record,
    FAMCompanyFinancialSettings as Settings,
    FAMParty,
    FAMTDSSection,
)


class Challan(BaseModel):
    reference: str = Field(pattern=r"^[A-Z0-9/-]{3,80}$")
    paid_on: date
    amount: Decimal = Field(gt=0, max_digits=14, decimal_places=2)
    transaction_ids: list[int] = Field(min_length=1, max_length=1000)


class Acknowledgement(BaseModel):
    number: str = Field(pattern=r"^[A-Z0-9/-]{3,80}$")
    digest: str = Field(pattern=r"^[a-f0-9]{64}$")


def reconcile(db, company, user, data):
    rows = (
        db.query(Deduction)
        .filter(Deduction.company_id == company, Deduction.id.in_(data.transaction_ids))
        .order_by(Deduction.id)
        .with_for_update()
        .populate_existing()
        .all()
    )
    if len(rows) != len(data.transaction_ids) or any(
        r.status != "deducted" or r.tds_amount <= 0 or not r.voucher_id for r in rows
    ):
        raise HTTPException(409, "Select distinct outstanding voucher deductions")
    if (
        data.paid_on > date.today()
        or any(r.deduction_date > data.paid_on for r in rows)
        or sum(r.tds_amount for r in rows) != data.amount
    ):
        raise HTTPException(422, "Check deposit date and exact deduction total")
    db.add(
        Record(
            company_id=company,
            kind="challan",
            reference=data.reference,
            details=data.model_dump(mode="json"),
            created_by=user,
        )
    )
    for row in rows:
        row.status = "deposited"


def workpaper(db, company, year, q):
    if not 2000 <= year <= 2098 or not 1 <= q <= 4:
        raise HTTPException(422, "Invalid financial year or quarter")
    start = date(year + int(q == 4), q * 3 % 12 + 1, 1)
    end = date(start.year + int(start.month == 10), (start.month + 2) % 12 + 1, 1)
    settings = db.query(Settings).filter_by(company_id=company).first()
    tan = settings.tan if settings else None
    errors = []
    if not re.fullmatch("[A-Z]{4}[0-9]{5}[A-Z]", tan or ""):
        errors.append("Check company TAN")
    deposits = {
        i: r
        for r in db.query(Record).filter_by(company_id=company, kind="challan")
        for i in r.details["transaction_ids"]
    }
    entries = []
    for d, v, s in (
        db.query(Deduction, FAMParty, FAMTDSSection)
        .outerjoin(
            FAMParty,
            (FAMParty.id == Deduction.vendor_id) & (FAMParty.company_id == company),
        )
        .outerjoin(
            FAMTDSSection,
            (FAMTDSSection.id == Deduction.section_id)
            & (FAMTDSSection.company_id == company),
        )
        .filter(
            Deduction.company_id == company,
            Deduction.deduction_date >= start,
            Deduction.deduction_date < end,
        )
        .order_by(Deduction.id)
    ):
        deposit = deposits.get(d.id)
        if not deposit or d.status != "deposited":
            errors.append(f"{d.id}: unmatched deposit")
        if not v or not re.fullmatch("[A-Z]{5}[0-9]{4}[A-Z]", v.pan or ""):
            errors.append(f"{d.id}: check vendor PAN")
        if not s or not d.voucher_id or not 0 < d.tds_amount <= d.taxable_amount:
            errors.append(f"{d.id}: check section, voucher and amounts")
        entries.append(
            dict(
                id=d.id,
                voucher=d.voucher_id,
                vendor=v.legal_name if v else None,
                pan=v.pan if v else None,
                section=s.section_code if s else None,
                date=str(d.deduction_date),
                taxable=str(d.taxable_amount),
                rate=str(d.tds_rate),
                tds=str(d.tds_amount),
                challan=deposit.reference if deposit else None,
                paid_on=deposit.details["paid_on"] if deposit else None,
            )
        )
    if not entries:
        errors.append("No deductions in quarter")
    period = f"{year}-Q{q}"
    snapshot = dict(
        period=period,
        tan=tan,
        deductor=settings.legal_name if settings else None,
        entries=entries,
    )
    digest = hashlib.sha256(json.dumps(snapshot, sort_keys=True).encode()).hexdigest()
    ack = (
        db.query(Record)
        .filter_by(company_id=company, kind="ack", reference=period)
        .first()
    )
    return dict(
        **snapshot,
        errors=errors,
        digest=digest,
        acknowledgement={k: ack.details[k] for k in ("number", "digest")}
        if ack
        else None,
        changed=bool(ack and ack.details["digest"] != digest),
    )
