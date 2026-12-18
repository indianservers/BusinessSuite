"""Atomic, idempotent collection actions against the existing SRM receipt ledger."""
from app.access.catalog import permission_objects
from datetime import date, datetime, timezone
from decimal import Decimal, ROUND_HALF_UP
from uuid import UUID
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field, ConfigDict
from sqlalchemy.orm import Session
from app.core.deps import get_current_user, get_db
from app.models.user import User
from app.apps.srm.models import SRMInvoice, SRMReceipt, SRMReceiptAllocation, SRMInvoiceHistory, SRMRevenueEvent
from app.apps.srm.commercial_models import InvoiceContext, ReceiptContext
from app.apps.srm.services.commercial import require, invoice_for, invoice_query, tenant, seller, money

router = APIRouter()


def can_record(db, user):
    names = {item.name for item in permission_objects(user)}
    native = user.is_superuser or bool(names.intersection({'srm_collection_create', 'srm_admin'}))
    scope = db.info.get('business_pack_scope')
    if not native:
        return False
    if scope is None:
        from app.access.service import check_background_access
        try:
            check_background_access(db, user, 'srm', 'approve', administrative_read=False, stamp=False)
        except HTTPException as exc:
            if exc.status_code != 403:
                raise
            return False
        return True
    from app.business_packs.common_core import _native_authority
    from app.business_packs.native_checkout_authority import capture
    _native_authority(db, user, scope.company_id)
    if not scope.writable or scope.pack_key + '.payments.record' not in scope.capabilities:
        return False
    try:
        capture(db, user, scope, order=False, billing=False, payments=True, write=True)
        from app.business_packs.catalog_management import _module_grant
        if not user.is_superuser and 'approve' not in _module_grant(db, user, scope, 'srm').get('actions', ()):
            return False
    except HTTPException as exc:
        _native_authority(db, user, scope.company_id)
        if exc.status_code != 403:
            raise
        return False
    return True


def summary(db, invoice, contexts=None):
    from app.apps.srm.services.collections import collection_on_hold
    ctx = db.get(InvoiceContext, invoice.id) if contexts is None else contexts.get(invoice.id)
    return {"id": invoice.id, "invoice_number": invoice.invoice_number, "customer_id": invoice.customer_id,
        "seller_id": ctx.seller_id if ctx else (invoice.organization_id or 1), "currency": invoice.currency,
        "total_amount": invoice.total_amount, "paid_amount": invoice.paid_amount, "balance_amount": invoice.balance_amount,
        "document_status": "cancelled" if invoice.status == "cancelled" else "draft" if invoice.status in {"draft", "pending_approval"} else "issued",
        "payment_status": "not_payable" if invoice.status == "cancelled" else "paid" if invoice.balance_amount == 0 else "partially_paid" if invoice.paid_amount else "unpaid",
        "delivery_status": "sent" if invoice.sent_at else "not_sent", "project_id": ctx.project_id if ctx else None,
        "collection_hold": collection_on_hold(invoice), "collection_hold_reason": invoice.collection_hold_reason,
        "collection_resume_at": invoice.collection_resume_at}


class CollectionControlInput(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)
    hold: bool
    reason: str = Field(min_length=3, max_length=500)
    resume_at: datetime | None = None


@router.put("/collections/{invoice_id}/control")
def collection_control(invoice_id: int, data: CollectionControlInput, db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    from app.apps.srm.api.router import _audit
    require(user, "srm_collection_create", "srm_admin")
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, user)
    invoice = invoice_for(db, invoice_id, user, lock=True)
    if data.resume_at and (not data.hold or data.resume_at.tzinfo is None or data.resume_at <= datetime.now(timezone.utc)):
        raise HTTPException(422, "A scheduled resume requires a hold and a future timestamp with timezone")
    before = {"hold": invoice.collection_hold, "reason": invoice.collection_hold_reason}
    invoice.collection_hold = data.hold
    invoice.collection_hold_reason = data.reason
    invoice.collection_resume_at = data.resume_at if data.hold else None
    # Pending intents are deferred by the shared delivery policy so resuming a
    # dispute can safely continue them. Delivered history remains immutable.
    db.add(SRMInvoiceHistory(invoice_id=invoice.id, from_status=invoice.status, to_status=invoice.status,
        actor_user_id=user.id, notes=f"Collections {'paused' if data.hold else 'resumed'}: {data.reason}"))
    _audit(db, user, 'invoice', invoice.id, 'collection_control_updated', before=before,
        after={"hold": data.hold, "reason": data.reason, "resume_at": data.resume_at.isoformat() if data.resume_at else None})
    db.commit()
    return summary(db, invoice)


@router.get("/business/collection-invoices")
def collection_invoices(db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    from app.branches.presentation import prefetch_branch_names, record_branch_id

    require(user, "srm_collection_view", "srm_collection_create", "srm_admin")
    rows = invoice_query(db, user).order_by(SRMInvoice.id.desc()).limit(200).all()
    selected = db.info.get('business_pack_scope')
    measurement_ids = {}
    if selected is not None:
        from app.business_packs.financial_projections import assert_common_invoice
        from app.business_packs.construction_billing import assert_invoice_source
        from app.apps.srm.models import SRMInvoiceLine
        for row in rows:
            assert_common_invoice(db, row)
            if selected.pack_key == 'construction' and assert_invoice_source(db, row):
                measurement_ids[row.id] = db.query(SRMInvoiceLine.source_id).filter_by(invoice_id=row.id).scalar()
    contexts = {row.invoice_id: row for row in db.query(InvoiceContext).filter(InvoiceContext.invoice_id.in_([r.id for r in rows])).all()} if rows else {}
    prefetch_branch_names(db, rows)
    return {"items": [
        summary(db, row, contexts)
        | {"branch_id": record_branch_id(row)}
        | ({"construction_measurement_id": measurement_ids[row.id]} if row.id in measurement_ids else {})
        for row in rows
    ], "can_record": can_record(db, user)}


class PaymentInput(BaseModel):
    request_id: UUID
    amount: Decimal = Field(gt=0, max_digits=15, decimal_places=3)
    reference: str = Field("", max_length=120)
    payment_method: str = Field("bank_transfer", max_length=60)
    receipt_date: date | None = None


@router.post("/business/invoices/{invoice_id}/payments", status_code=201)
def record_payment(invoice_id: int, data: PaymentInput, db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    return record_payment_operation(invoice_id, data, db, user)


def record_payment_operation(invoice_id: int, data: PaymentInput, db: Session, user: User, *, commit=True):
    from app.apps.srm.api.router import _next_number, _audit
    require(user, "srm_collection_create", "srm_admin")
    if data.payment_method.strip().lower()=="wallet":
        from .services.commercial import lock_tenant
        lock_tenant(db,user)
        data.payment_method="wallet"
        data.reference=data.reference.strip()
    invoice = invoice_for(db, invoice_id, user, lock=True)
    previous = db.query(ReceiptContext).filter_by(invoice_id=invoice_id, request_id=str(data.request_id)).first()
    if previous:
        receipt = db.get(SRMReceipt, previous.receipt_id)
        if receipt.amount != data.amount or (receipt.reference_number or "") != data.reference or receipt.payment_method != data.payment_method or (data.receipt_date and receipt.receipt_date != data.receipt_date):
            raise HTTPException(409, "Payment request key was already used with different details")
        return {"receipt_id": previous.receipt_id, "invoice": summary(db, invoice), "reversed": bool(previous.reversed_at)}
    from .services.commercial import exact_amount, check_wallet_reference
    if data.payment_method=="wallet":
        check_wallet_reference(db,tenant(user),data.reference)
    amount = exact_amount(data.amount,invoice.currency)
    if amount <= 0 or amount > Decimal(invoice.balance_amount or 0) or invoice.status in {"draft", "pending_approval", "cancelled"}:
        raise HTTPException(422, "Apply a positive amount within the issued invoice's outstanding balance")
    ctx = db.get(InvoiceContext, invoice.id)
    seller_id = ctx.seller_id if ctx else (invoice.organization_id or 1)
    seller(db, seller_id, user)
    receipt = SRMReceipt(organization_id=tenant(user), receipt_number=_next_number(db, SRMReceipt, "RCT", "receipt_number", tenant(user), actor=user), customer_id=invoice.customer_id,
        status="allocated", receipt_date=data.receipt_date or date.today(), payment_method=data.payment_method,
        reference_number=data.reference, currency=invoice.currency, amount=amount, unallocated_amount=0, created_by=user.id)
    db.add(receipt); db.flush()
    db.add(SRMReceiptAllocation(receipt_id=receipt.id, invoice_id=invoice.id, amount=amount, allocated_by=user.id))
    db.add(ReceiptContext(receipt_id=receipt.id, seller_id=seller_id, invoice_id=invoice.id, request_id=str(data.request_id)))
    invoice.paid_amount = Decimal(invoice.paid_amount or 0) + amount
    invoice.balance_amount = Decimal(invoice.total_amount) - invoice.paid_amount
    invoice.status = "paid" if invoice.balance_amount == 0 else "partially_paid"
    db.add(SRMRevenueEvent(organization_id=invoice.organization_id, engagement_id=invoice.engagement_id, invoice_id=invoice.id, event_type="cash_collected", amount=amount, currency=invoice.currency, recognized_on=date.today()))
    db.add(SRMInvoiceHistory(invoice_id=invoice.id, to_status=invoice.status, actor_user_id=user.id, notes=f"Receipt {receipt.id} applied; correlation {data.request_id}"))
    _audit(db, user, "receipt", receipt.id, "payment_applied", after={"invoice_id": invoice.id, "correlation_id": str(data.request_id), "amount": str(amount)})
    if commit:
        db.commit()
    return {"receipt_id": receipt.id, "invoice": summary(db, invoice), "reversed": False}


class ReversePaymentInput(BaseModel):
    reason: str = Field(min_length=3, max_length=500)


@router.post("/business/payments/{receipt_id}/reverse")
def reverse_payment(receipt_id: int, data: ReversePaymentInput, db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    from app.apps.fam.models import FAMSRMMapping
    from app.apps.srm.api.router import _audit
    require(user, "srm_invoice_approve", "srm_admin")
    ctx = db.get(ReceiptContext, receipt_id)
    if not ctx or not ctx.invoice_id:
        raise HTTPException(409, "Legacy or multi-invoice receipts require finance reconciliation")
    invoice = invoice_for(db, ctx.invoice_id, user, lock=True)
    db.refresh(ctx)
    receipt = db.get(SRMReceipt, receipt_id)
    if ctx.reversed_at:
        return {"receipt_id": receipt_id, "invoice": summary(db, invoice), "reversed": True}
    allocations = db.query(SRMReceiptAllocation).filter_by(receipt_id=receipt_id).all()
    mapped = db.query(FAMSRMMapping).filter(FAMSRMMapping.company_id == tenant(user), ((FAMSRMMapping.srm_record_type == "receipt") & (FAMSRMMapping.srm_record_id == receipt_id)) | ((FAMSRMMapping.srm_record_type == "allocation") & FAMSRMMapping.srm_record_id.in_([a.id for a in allocations]))).all()
    if any(m.srm_record_type == "allocation" for m in mapped) or (any(m.fam_record_type == "voucher" for m in mapped) and not any(m.fam_record_type == "reversal_voucher" for m in mapped)):
        raise HTTPException(409, "Reverse/reconcile the posted FAM payment and bill allocation through Accounting first")
    ctx.reversed_at, ctx.reversal_reason = datetime.now(timezone.utc), data.reason
    receipt.status, receipt.unallocated_amount = "cancelled", Decimal("0")
    invoice.paid_amount -= Decimal(receipt.amount)
    invoice.balance_amount = Decimal(invoice.total_amount) - invoice.paid_amount
    invoice.status = "partially_paid" if invoice.paid_amount > 0 else "sent" if invoice.sent_at else "approved"
    db.add(SRMRevenueEvent(organization_id=invoice.organization_id, engagement_id=invoice.engagement_id, invoice_id=invoice.id, event_type="cash_reversed", amount=-Decimal(receipt.amount), currency=invoice.currency, recognized_on=date.today()))
    db.add(SRMInvoiceHistory(invoice_id=invoice.id, to_status=invoice.status, actor_user_id=user.id, notes=f"Receipt {receipt_id} reversed: {data.reason}"))
    _audit(db, user, "receipt", receipt_id, "payment_reversed", after={"invoice_id": invoice.id, "reason": data.reason, "correlation_id": ctx.request_id})
    db.commit()
    return {"receipt_id": receipt_id, "invoice": summary(db, invoice), "reversed": True}
