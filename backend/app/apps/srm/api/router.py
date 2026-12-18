from __future__ import annotations
from app.services.metrics.queries import count_rows_before_page

from datetime import date, datetime, timedelta, timezone
from decimal import Decimal, ROUND_HALF_UP
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Body, Depends, Header, HTTPException, Query
from fastapi.responses import Response
from sqlalchemy import String, and_, case, cast, func, or_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, selectinload

from app.apps.fam.models import FAMPostingJob, FAMSRMMapping
from app.apps.business_os.models import BOSLifecycleEvent
from app.apps.business_os.services.module_service import company_id_for as bos_company_id_for, is_module_enabled
from app.apps.srm.schemas import SRMRecurringScheduleInput
from app.apps.srm.access import engagement_query, get_engagement_for_user, get_sales_order_for_user, organization_id_for, sales_order_query
from app.apps.srm.models import (
    SRMAuditLog,
    SRMBillOfMaterial,
    SRMBOMComponent,
    SRMBillingMilestone,
    SRMBillingPlan,
    SRMCollectionReminder,
    SRMContract,
    SRMCustomerAging,
    SRMEngagement,
    SRMEngagementLink,
    SRMGoodsReceipt,
    SRMGoodsReceiptLine,
    SRMInventoryBatch,
    SRMInventoryBalance,
    SRMInventoryMovement,
    SRMInvoice,
    SRMInvoiceDraft,
    SRMInvoiceHistory,
    SRMInvoiceLine,
    SRMProfitabilitySnapshot,
    SRMPOSCashMovement,
    SRMPOSCashierClosing,
    SRMPOSHeldBill,
    SRMPOSReturn,
    SRMPOSReturnLine,
    SRMPOSSession,
    SRMPriceList,
    SRMPriceListLine,
    SRMProductionOrder,
    SRMProduct,
    SRMProductCategory,
    SRMPurchaseOrder,
    SRMPurchaseOrderLine,
    SRMReceipt,
    SRMReceiptAllocation,
    SRMRevenueEvent,
    SRMSalesOrder,
    SRMSalesOrderLine,
    SRMSerialNumber,
    SRMSetting,
    SRMWarehouse,
)
from app.apps.srm.schemas import (
    SRMBillingPlanCreate,
    SRMBillingPlanUpdate,
    SRMBillingMilestoneInput,
    SRMBillingMilestoneAmend,
    SRMLifecycleReason,
    SRMBillOfMaterialCreate,
    SRMContractCreate,
    SRMContractUpdate,
    SRMEngagementCreate,
    SRMEngagementLinkCreate,
    SRMEngagementUpdate,
    SRMGoodsReceiptCreate,
    SRMInventoryBatchCreate,
    SRMInvoiceLineInput,
    SRMManualInvoiceCreate,
    SRMPOSCashMovementCreate,
    SRMPOSCashierClosingCreate,
    SRMPOSHeldBillCreate,
    SRMPOSReturnCreate,
    SRMPOSSessionCreate,
    SRMOpeningStockCreate,
    SRMPriceListCreate,
    SRMPriceLookupRequest,
    SRMProductCategoryCreate,
    SRMProductCreate,
    SRMProductUpdate,
    SRMProductionOrderCreate,
    SRMProductionPostRequest,
    SRMPurchaseOrderCreate,
    SRMInvoicePatch,
    SRMReceiptAllocationRequest,
    SRMReceiptCreate,
    SRMReminderRequest,
    SRMSalesOrderCreate,
    SRMSalesOrderLineInput,
    SRMSalesOrderLineUpdate,
    SRMSalesOrderUpdate,
    SRMSerialNumberCreate,
    SRMSettingUpsert,
    SRMStockAdjustmentCreate,
    SRMStockMovementCreate,
    SRMStockTransferCreate,
    SRMTimeLogInvoiceRequest,
    SRMWarehouseCreate,
    SRMWriteOffRequest,
)
from app.core.deps import RequirePermission, get_current_user, get_db
from app.models.approval_os import ApprovalHistory, ApprovalRequest
from app.models.notification import Notification
from app.models.user import User
from app.apps.srm.services.commercial import invoice_query as authorized_invoice_query, invoice_for, scoped, lock_tenant, normalize_lines, issue_snapshot, invoice_document, context as invoice_context, tenant


router = APIRouter(prefix="/srm", tags=["Sales & Inventory Management"])

SALES_ORDER_STATUSES = {"draft", "pending_approval", "approved", "confirmed", "cancelled", "closed"}
CONTRACT_STATUSES = {"draft", "under_review", "active", "expired", "terminated", "renewed"}
ENGAGEMENT_STATUSES = {"created", "project_pending", "project_created", "delivery_in_progress", "billing_in_progress", "completed", "closed", "cancelled"}
BILLING_PLAN_STATUSES = {"draft", "active", "paused", "completed", "cancelled"}
INVOICE_STATUSES = {"draft", "pending_approval", "approved", "sent", "partially_paid", "paid", "overdue", "cancelled"}
RECEIPT_STATUSES = {"draft", "confirmed", "allocated", "partially_allocated", "cancelled"}
COLLECTION_STATUSES = {"not_due", "due", "overdue", "escalated", "collected", "written_off"}

SALES_ORDER_TRANSITIONS = {
    "draft": {"pending_approval", "approved", "cancelled"},
    "pending_approval": {"approved", "cancelled"},
    "approved": {"confirmed", "cancelled"},
    "confirmed": {"closed", "cancelled"},
}
CONTRACT_TRANSITIONS = {
    "draft": {"under_review", "active", "terminated"},
    "under_review": {"active", "terminated"},
    "active": {"expired", "terminated", "renewed"},
    "expired": {"renewed"},
    "renewed": {"active", "terminated"},
}
BILLING_PLAN_TRANSITIONS = {
    "draft": {"active", "cancelled"},
    "active": {"paused", "completed", "cancelled"},
    "paused": {"active", "cancelled"},
}
INVOICE_TRANSITIONS = {
    "draft": {"pending_approval", "approved", "cancelled"},
    "pending_approval": {"approved", "cancelled"},
    "approved": {"sent", "cancelled"},
    "sent": {"partially_paid", "paid", "overdue", "cancelled"},
    "partially_paid": {"paid", "overdue", "cancelled"},
    "overdue": {"partially_paid", "paid", "cancelled"},
}
RECEIPT_TRANSITIONS = {
    "draft": {"confirmed", "cancelled"},
    "confirmed": {"allocated", "partially_allocated", "cancelled"},
    "partially_allocated": {"allocated", "cancelled"},
}


def _decimal(value) -> Decimal:
    if value is None:
        return Decimal("0")
    return Decimal(str(value))


def _org(user: User) -> int | None:
    return organization_id_for(user)


def _next_number(db: Session, model, prefix: str, column_name: str, org_id: int | None, *, actor: User) -> str:
    if model is SRMInvoice:
        from app.apps.srm.services.commercial import next_invoice_number
        return next_invoice_number(db, prefix)
    from app.apps.srm.services.commercial_numbering import reserve_number
    return reserve_number(db, model, prefix, column_name, org_id, actor=actor)


def _audit(db: Session, user: User, entity_type: str, entity_id: int | None, action: str, before=None, after=None) -> None:
    db.add(SRMAuditLog(
        organization_id=_org(user),
        entity_type=entity_type,
        entity_id=entity_id,
        action=action,
        actor_user_id=user.id,
        before_json=before,
        after_json=after,
    ))


def _notify(db: Session, user_id: int | None, title: str, message: str, entity_type: str, entity_id: int | None, action_url: str, company_id: int | None = None, *, source_record=None) -> None:
    if not user_id:
        return
    notice=Notification(
        company_id=company_id,
        user_id=user_id,
        title=title,
        message=message,
        module="srm",
        event_type="srm.lifecycle",
        related_entity_type=entity_type,
        related_entity_id=entity_id,
        action_url=action_url,
        priority="normal",
    )
    db.add(notice)
    if source_record is not None:
        from app.business_packs.delivery_sources import certify_native_notification
        certify_native_notification(db,source_record,notice)


def _serialize(item):
    if item is None:
        return None
    data = {}
    for column in item.__table__.columns:
        value = getattr(item, column.name)
        if isinstance(value, Decimal):
            value = float(value)
        if isinstance(value, (datetime, date)):
            value = value.isoformat()
        data[column.name] = value
    return data


def _sum_decimal(db: Session, column, *filters) -> Decimal:
    query = db.query(func.coalesce(func.sum(column), 0))
    for condition in filters:
        query = query.filter(condition)
    return _decimal(query.scalar())


def _count_query(query) -> int:
    return int(query.count() or 0)


def _total_from_lines(lines) -> tuple[Decimal, Decimal, Decimal, Decimal]:
    subtotal = Decimal("0")
    discount = Decimal("0")
    tax = Decimal("0")
    total = Decimal("0")
    for line in lines:
        line_total = line.line_total if line.line_total is not None else (_decimal(line.quantity) * _decimal(line.unit_price) - _decimal(line.discount_amount) + _decimal(line.tax_amount))
        subtotal += _decimal(line.quantity) * _decimal(line.unit_price)
        discount += _decimal(line.discount_amount)
        tax += _decimal(line.tax_amount)
        total += _decimal(line_total)
    return subtotal, discount, tax, total


def _assert_status(status: str | None, allowed: set[str], label: str) -> None:
    if status and status not in allowed:
        raise HTTPException(status_code=400, detail=f"Invalid {label} status: {status}")


def _transition(current: str | None, target: str, transitions: dict[str, set[str]], label: str) -> None:
    if current == target:
        return
    allowed_targets = transitions.get(current or "", set())
    if target not in allowed_targets:
        raise HTTPException(status_code=400, detail=f"Invalid {label} status transition: {current} -> {target}")


def _recalculate_sales_order(db: Session, order: SRMSalesOrder) -> None:
    db.flush()
    subtotal, discount, tax, total = _total_from_lines(order.lines)
    order.subtotal = subtotal
    order.discount_amount = discount
    order.tax_amount = tax
    order.total_amount = total


from app.apps.srm.services.commercial import currency_unit, exact_amount


def _recalculate_invoice(db: Session, invoice: SRMInvoice) -> None:
    db.flush()
    subtotal = Decimal("0")
    tax = Decimal("0")
    discount = Decimal("0")
    total = Decimal("0")
    for line in invoice.lines:
        line_total = line.line_total if line.line_total is not None else (_decimal(line.quantity) * _decimal(line.unit_price) + _decimal(line.tax_amount))
        subtotal += (_decimal(line.quantity) * _decimal(line.unit_price)).quantize(currency_unit(invoice.currency), rounding=ROUND_HALF_UP)
        tax += _decimal(line.tax_amount)
        discount += _decimal(line.discount_amount)
        total += _decimal(line_total)
    invoice.discount_amount = discount
    invoice.subtotal = subtotal
    invoice.tax_amount = tax
    invoice.total_amount = total
    invoice.balance_amount = total - _decimal(invoice.paid_amount)


def _get_invoice(db: Session, invoice_id: int, user: User) -> SRMInvoice:
    return invoice_for(db, invoice_id, user)

def _srm_accounting_status(db: Session | None, organization_id: int | None, source_record_type: str, source_record_id: int, *, source=None) -> dict:
    if db is not None and db.info.get('business_pack_scope') is not None:
        from app.business_packs.financial_projections import accounting_status
        if source is None or source.id!=source_record_id or int(organization_id or 1)!=db.info['business_pack_scope'].company_id:
            raise HTTPException(403,'Financial source authorization changed')
        return accounting_status(db,source,source_record_type)
    if db is None:
        return {"status": "unknown", "mappings": []}
    company_id = int(organization_id or 1)
    jobs = db.query(FAMPostingJob).filter(FAMPostingJob.company_id == company_id, FAMPostingJob.source_module == "srm", FAMPostingJob.source_record_type == source_record_type, FAMPostingJob.source_record_id == source_record_id).all()
    mappings = db.query(FAMSRMMapping).filter(FAMSRMMapping.company_id == company_id, FAMSRMMapping.srm_record_type == source_record_type, FAMSRMMapping.srm_record_id == source_record_id).all()
    latest = sorted(jobs, key=lambda item: item.id, reverse=True)[0] if jobs else None
    return {
        "status": latest.status if latest else "not_posted",
        "voucher_id": latest.voucher_id if latest else None,
        "job_id": latest.id if latest else None,
        "mappings": [{"fam_record_type": item.fam_record_type, "fam_record_id": item.fam_record_id, "mapping_status": item.mapping_status} for item in mappings],
    }


def _invoice_statuses(invoice: SRMInvoice, delivery: str | None) -> dict:
    return {
        "document_status": "cancelled" if invoice.status == "cancelled" else ("issued" if invoice.approved_at else "draft"),
        "payment_status": "not_payable" if invoice.status == "cancelled" else "paid" if _decimal(invoice.balance_amount) <= 0 and _decimal(invoice.total_amount) > 0 else ("partially_paid" if _decimal(invoice.paid_amount) > 0 else "unpaid"),
        "delivery_status": delivery,
    }


def _invoice_payload(invoice: SRMInvoice, db: Session | None = None, related: dict | None = None) -> dict:
    from app.branches.presentation import record_branch_id

    payload = _serialize(invoice)
    payload["branch_id"] = record_branch_id(invoice)
    if invoice.invoice_draft_id:
        from sqlalchemy.orm import object_session
        session = db or object_session(invoice)
        draft = session.get(SRMInvoiceDraft, invoice.invoice_draft_id) if session else None
        payload["source_type"] = getattr(draft, "source_type", None)
        payload["source_id"] = None
    lines = [_serialize(line) for line in invoice.lines]
    if lines:
        payload["source_type"] = payload.get("source_type") or lines[0].get("source_type")
        payload["source_id"] = lines[0].get("source_id")
    from app.apps.srm.commercial_models import InvoiceContext, InvoiceDelivery
    ctx = related['contexts'].get(invoice.id) if related is not None else db.get(InvoiceContext, invoice.id) if db else None
    selected=bool(db is not None and db.info.get('business_pack_scope') is not None)
    if selected:
        from app.business_packs.financial_projections import delivery_status
        selected_delivery=delivery_status(db,invoice)
        latest=None
    else:
        latest = related['deliveries'].get(invoice.id) if related is not None else db.query(InvoiceDelivery).filter_by(invoice_id=invoice.id).order_by(InvoiceDelivery.id.desc()).first() if db else None
    payload.update(origin=ctx.origin if ctx else "srm", project_id=ctx.project_id if ctx else None,
        seller_id=ctx.seller_id if ctx else None)
    payload.update(_invoice_statuses(
        invoice, selected_delivery if selected else latest.status if latest else ("legacy_sent" if invoice.sent_at else "not_sent"),
    ))
    accounting = related['accounting'][invoice.id] if related is not None else _srm_accounting_status(db, invoice.organization_id, "invoice", invoice.id,source=invoice)
    return payload | {"lines": lines, "accounting_status": accounting}


def _assert_invoice_source_available(db: Session, source_type: str, source_id: int | None) -> None:
    if source_id is None:
        return
    if db.info.get('business_pack_scope') is not None:
        from app.business_packs.industry_billing_guard import selected_order_source_reserved
        if selected_order_source_reserved(db,source_type,source_id):
            raise HTTPException(409,'This commercial source is already reserved for invoice billing')
        return
    existing = db.query(SRMInvoiceLine).filter(SRMInvoiceLine.source_type == source_type, SRMInvoiceLine.source_id == source_id).first()
    if existing:
        raise HTTPException(status_code=409, detail="Invoice already drafted for this source")
    # Whole-order/engagement drafts and milestone installments draw on the same
    # commercial obligation. A second source route must not bypass reservations.
    if source_type in {"sales_order", "engagement", "billing_milestone"}:
        order_id = source_id if source_type == "sales_order" else None
        engagement_id = source_id if source_type == "engagement" else None
        if source_type == "billing_milestone":
            milestone = db.get(SRMBillingMilestone, source_id)
            plan = db.get(SRMBillingPlan, milestone.billing_plan_id) if milestone else None
            engagement_id = plan.engagement_id if plan else None
        engagement = db.get(SRMEngagement, engagement_id) if engagement_id else None
        order_id = order_id or (engagement.sales_order_id if engagement else None)
        if order_id:
            order_line_ids = db.query(SRMSalesOrderLine.id).filter(SRMSalesOrderLine.sales_order_id == order_id)
            engagement_ids = db.query(SRMEngagement.id).filter(SRMEngagement.sales_order_id == order_id)
            guard = ((SRMInvoiceLine.source_type == "sales_order") & (SRMInvoiceLine.source_id == order_id)) | ((SRMInvoiceLine.source_type == "sales_order_line") & SRMInvoiceLine.source_id.in_(order_line_ids)) | ((SRMInvoiceLine.source_type == "engagement") & SRMInvoiceLine.source_id.in_(engagement_ids))
            if source_type != "billing_milestone":
                plans = db.query(SRMBillingPlan.id).filter(SRMBillingPlan.engagement_id.in_(engagement_ids))
                milestones = db.query(SRMBillingMilestone.id).filter(SRMBillingMilestone.billing_plan_id.in_(plans))
                guard = guard | ((SRMInvoiceLine.source_type == "billing_milestone") & SRMInvoiceLine.source_id.in_(milestones))
            if db.query(SRMInvoiceLine.id).filter(guard).first():
                raise HTTPException(409, "This commercial source is reserved through an order, engagement or milestone invoice")


def _find_handoff_records(db: Session, deal_id: int, user: User) -> dict:
    order = db.query(SRMSalesOrder).filter(scoped(SRMSalesOrder.organization_id, user)).filter(SRMSalesOrder.crm_deal_id == deal_id, SRMSalesOrder.deleted_at == None).first()
    engagement = db.query(SRMEngagement).filter(scoped(SRMEngagement.organization_id, user)).filter(SRMEngagement.crm_deal_id == deal_id, SRMEngagement.deleted_at == None).first()
    contract = db.query(SRMContract).filter(scoped(SRMContract.organization_id, user)).filter(SRMContract.sales_order_id == order.id, SRMContract.deleted_at == None).first() if order else None
    billing_plan = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, user)).filter(SRMBillingPlan.engagement_id == engagement.id).first() if engagement else None
    project = None
    if engagement and engagement.pms_project_id:
        try:
            from app.apps.project_management.models import PMSProject

            project = db.query(PMSProject).filter(scoped(PMSProject.organization_id, user)).filter(PMSProject.id == engagement.pms_project_id, PMSProject.deleted_at == None).first()
            from app.apps.project_management.access import can_access_project
            if project and not can_access_project(db, project, user):
                project = None
        except Exception:
            project = None
    return {
        "sales_order": order,
        "engagement": engagement,
        "contract": contract,
        "billing_plan": billing_plan,
        "pms_project": project,
    }


def _handoff_payload(records: dict, idempotent: bool = False) -> dict:
    return {
        "idempotent": idempotent,
        "sales_order": _serialize(records.get("sales_order")),
        "engagement": _serialize(records.get("engagement")),
        "contract": _serialize(records.get("contract")),
        "billing_plan": _serialize(records.get("billing_plan")),
        "pms_project": _serialize(records.get("pms_project")),
    }


def _ensure_billing_plan_from_sales_order(db: Session, user: User, order: SRMSalesOrder, engagement: SRMEngagement, contract: SRMContract | None = None) -> SRMBillingPlan:
    existing = db.query(SRMBillingPlan).filter(SRMBillingPlan.engagement_id == engagement.id).first()
    if existing:
        return existing
    plan = SRMBillingPlan(
        organization_id=order.organization_id,
        engagement_id=engagement.id,
        name=f"Billing plan for {order.order_number}",
        billing_type="milestone" if order.lines else "fixed_fee",
        status="draft",
        currency=order.currency,
        total_amount=order.total_amount,
        created_by=user.id,
    )
    db.add(plan)
    db.flush()
    if order.lines:
        for index, line in enumerate(order.lines, start=1):
            db.add(SRMBillingMilestone(
                billing_plan_id=plan.id,
                name=line.description or f"Milestone {index}",
                amount=line.line_total or 0,
                metadata_json={
                    "sales_order_line_id": line.id,
                    "source_quote_line_id": line.source_quote_line_id,
                    "pms_template_key": line.pms_template_key,
                },
            ))
    else:
        db.add(SRMBillingMilestone(billing_plan_id=plan.id, name=order.title, amount=order.total_amount))
    _audit(db, user, "billing_plan", plan.id, "created_from_sales_order", after={"sales_order_id": order.id, "contract_id": contract.id if contract else None})
    return plan


def create_sales_order_from_crm_deal_service(deal_id: int, db: Session, current_user: User) -> dict:
    company_id = bos_company_id_for(current_user)
    if not is_module_enabled(db, "crm", company_id):
        db.add(BOSLifecycleEvent(company_id=company_id, module_key="crm", entity_type="deal", entity_id=str(deal_id), event_name="crm_deal_won_handoff_skipped", status="skipped", message="CRM is not enabled", source_module="crm", target_module="srm", actor_user_id=current_user.id))
        db.commit()
        return {"status": "skipped", "idempotent": True, "message": "CRM is not enabled", "sales_order": None, "engagement": None, "contract": None, "billing_plan": None, "pms_project": None}
    if not is_module_enabled(db, "srm", company_id):
        db.add(BOSLifecycleEvent(company_id=company_id, module_key="crm", entity_type="deal", entity_id=str(deal_id), event_name="crm_deal_won_handoff_skipped", status="skipped", message="SRM not enabled", source_module="crm", target_module="srm", actor_user_id=current_user.id))
        db.commit()
        return {"status": "skipped", "idempotent": True, "message": "SRM not enabled", "sales_order": None, "engagement": None, "contract": None, "billing_plan": None, "pms_project": None}
    lock_tenant(db, current_user)
    from app.apps.crm.models import CRMDeal
    permitted_deal = db.query(CRMDeal).filter(CRMDeal.id == deal_id, scoped(CRMDeal.organization_id, current_user), CRMDeal.deleted_at.is_(None)).first()
    if not permitted_deal:
        raise HTTPException(404, "CRM deal not found")
    existing_records = _find_handoff_records(db, deal_id, current_user)
    if existing_records["sales_order"]:
        _audit(db, current_user, "sales_order", existing_records["sales_order"].id, "crm_won_handoff_idempotent", after={"crm_deal_id": deal_id})
        db.commit()
        return _handoff_payload(_find_handoff_records(db, deal_id, current_user), idempotent=True)
    try:
        from app.apps.crm.models import CRMDeal, CRMQuotation, CRMQuotationItem
    except Exception as exc:
        raise HTTPException(status_code=400, detail="CRM module is not available") from exc
    deal = db.query(CRMDeal).filter(CRMDeal.id == deal_id).first()
    if not deal:
        raise HTTPException(status_code=404, detail="CRM deal not found")
    quote = db.query(CRMQuotation).filter(CRMQuotation.deal_id == deal.id).order_by(CRMQuotation.id.desc()).first()
    source_total = _decimal(quote.total_amount if quote else deal.amount)
    order = SRMSalesOrder(
        organization_id=getattr(deal, "organization_id", None),
        order_number=_next_number(db, SRMSalesOrder, "SO", "order_number", getattr(deal, "organization_id", None), actor=current_user),
        title=deal.name,
        crm_deal_id=deal.id,
        crm_quote_id=quote.id if quote else None,
        crm_company_id=deal.company_id,
        crm_contact_id=deal.contact_id,
        customer_id=deal.company_id,
        assigned_user_id=deal.owner_user_id or current_user.id,
        created_by=current_user.id,
        currency=quote.currency if quote else deal.currency,
        subtotal=_decimal(quote.subtotal if quote else deal.amount),
        discount_amount=_decimal(quote.discount_amount if quote else deal.discount_amount),
        tax_amount=_decimal(quote.tax_amount if quote else 0),
        total_amount=source_total,
        terms=quote.terms if quote else None,
        metadata_json={"source": "crm_won_handoff", "crm_status": getattr(deal, "status", None)},
    )
    db.add(order)
    db.flush()
    if quote:
        for line in db.query(CRMQuotationItem).filter(CRMQuotationItem.quotation_id == quote.id).all():
            db.add(SRMSalesOrderLine(
                sales_order_id=order.id,
                source_quote_line_id=line.id,
                product_id=line.product_id,
                description=line.name,
                quantity=line.quantity,
                unit_price=line.unit_price,
                discount_amount=line.discount_amount or 0,
                tax_amount=(max(Decimal("0"), _decimal(line.quantity) * _decimal(line.unit_price) - _decimal(line.discount_amount)) * _decimal(line.tax_rate) / Decimal("100")).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP),
                line_total=line.total_amount or 0,
                pms_template_key=getattr(line, "sku", None) or None,
            ))
    if not quote:
        db.add(SRMSalesOrderLine(sales_order_id=order.id, description=deal.name, quantity=1, unit_price=source_total, line_total=source_total))
    engagement = SRMEngagement(
        organization_id=order.organization_id,
        engagement_number=_next_number(db, SRMEngagement, "ENG", "engagement_number", order.organization_id, actor=current_user),
        sales_order_id=order.id,
        customer_id=order.customer_id,
        crm_deal_id=deal.id,
        crm_quote_id=quote.id if quote else None,
        assigned_user_id=order.assigned_user_id,
        project_manager_user_id=order.assigned_user_id,
        name=order.title,
        status="created",
        budget_amount=order.total_amount,
        currency=order.currency,
        created_by=current_user.id,
    )
    db.add(engagement)
    db.flush()
    contract = SRMContract(
        organization_id=order.organization_id,
        contract_number=_next_number(db, SRMContract, "CTR", "contract_number", order.organization_id, actor=current_user),
        sales_order_id=order.id,
        customer_id=order.customer_id,
        title=f"Contract for {order.title}",
        status="draft",
        contract_value=order.total_amount,
        currency=order.currency,
        terms=order.terms,
        created_by=current_user.id,
    )
    db.add(contract)
    db.flush()
    engagement.contract_id = contract.id
    for module, entity_type, entity_id in [
        ("crm", "deal", deal.id),
        ("crm", "quote", quote.id if quote else None),
        ("crm", "company", deal.company_id),
        ("crm", "contact", deal.contact_id),
        ("srm", "sales_order", order.id),
        ("srm", "contract", contract.id),
    ]:
        if entity_id:
            db.add(SRMEngagementLink(engagement_id=engagement.id, linked_module=module, linked_entity_type=entity_type, linked_entity_id=entity_id, label=f"{module}:{entity_type}"))
    billing_plan = _ensure_billing_plan_from_sales_order(db, current_user, order, engagement, contract)
    db.add(SRMRevenueEvent(organization_id=order.organization_id, engagement_id=engagement.id, event_type="crm_won_handoff", amount=order.total_amount, currency=order.currency, recognized_on=date.today(), metadata_json={"crm_deal_id": deal.id}))
    _audit(db, current_user, "sales_order", order.id, "crm_won_handoff", after={"crm_deal_id": deal.id, "engagement_id": engagement.id, "contract_id": contract.id, "billing_plan_id": billing_plan.id})
    _audit(db, current_user, "engagement", engagement.id, "created_from_crm_won", after={"crm_deal_id": deal.id, "sales_order_id": order.id})
    _notify(db, order.assigned_user_id, "SRM sales order created", f"{order.order_number} was created from CRM deal {deal.name}.", "sales_order", order.id, f"/srm/sales-orders/{order.id}")
    _notify(db, engagement.project_manager_user_id, "SRM engagement ready", f"{engagement.engagement_number} is ready for project creation.", "engagement", engagement.id, f"/srm/engagements/{engagement.id}")
    db.commit()
    return _handoff_payload(_find_handoff_records(db, deal_id, current_user), idempotent=False)


def _calculate_profitability_snapshot(db: Session, engagement: SRMEngagement | None, user: User | None = None) -> SRMProfitabilitySnapshot:
    org_id = engagement.organization_id if engagement else (organization_id_for(user) if user else None)
    engagement_id = engagement.id if engagement else None
    customer_id = engagement.customer_id if engagement else None
    order_amount = Decimal("0")
    contract_amount = Decimal("0")
    billing_amount = Decimal("0")
    invoiced_amount = Decimal("0")
    collected_amount = Decimal("0")
    overdue_amount = Decimal("0")
    cost_amount = Decimal("0")

    if engagement:
        if engagement.sales_order_id:
            order = db.query(SRMSalesOrder).filter(SRMSalesOrder.id == engagement.sales_order_id).first()
            order_amount = _decimal(order.total_amount if order else 0)
        if engagement.contract_id:
            contract = db.query(SRMContract).filter(SRMContract.id == engagement.contract_id).first()
            contract_amount = _decimal(contract.contract_value if contract else 0)
        billing_amount = _decimal(db.query(func.coalesce(func.sum(SRMBillingPlan.total_amount), 0)).filter(SRMBillingPlan.engagement_id == engagement.id).scalar())
        invoiced_amount = _decimal(db.query(func.coalesce(func.sum(SRMInvoice.total_amount), 0)).filter(SRMInvoice.engagement_id == engagement.id, SRMInvoice.deleted_at == None).scalar())
        collected_amount = _decimal(db.query(func.coalesce(func.sum(SRMInvoice.paid_amount), 0)).filter(SRMInvoice.engagement_id == engagement.id, SRMInvoice.deleted_at == None).scalar())
        overdue_amount = _decimal(db.query(func.coalesce(func.sum(SRMInvoice.balance_amount), 0)).filter(SRMInvoice.engagement_id == engagement.id, SRMInvoice.deleted_at == None, SRMInvoice.balance_amount > 0, SRMInvoice.due_date < date.today()).scalar())
        try:
            from app.apps.project_management.models import PMSTimeLog

            if engagement.pms_project_id:
                minutes = db.query(func.coalesce(func.sum(PMSTimeLog.duration_minutes), 0)).filter(PMSTimeLog.project_id == engagement.pms_project_id).scalar() or 0
                cost_amount = Decimal(str(minutes)) / Decimal("60") * Decimal("500")
        except Exception:
            cost_amount = Decimal("0")

    outstanding = invoiced_amount - collected_amount
    gross_margin = invoiced_amount - cost_amount
    gross_margin_percent = (gross_margin / invoiced_amount * Decimal("100")) if invoiced_amount else Decimal("0")
    cash_margin = collected_amount - cost_amount
    return SRMProfitabilitySnapshot(
        organization_id=org_id,
        engagement_id=engagement_id,
        customer_id=customer_id,
        quoted_amount=order_amount,
        order_amount=order_amount,
        contract_amount=contract_amount,
        billing_amount=billing_amount,
        invoiced_amount=invoiced_amount,
        collected_amount=collected_amount,
        outstanding_amount=outstanding,
        overdue_amount=overdue_amount,
        cost_amount=cost_amount,
        gross_margin_amount=gross_margin,
        gross_margin_percent=gross_margin_percent,
        cash_margin_amount=cash_margin,
        status="healthy" if gross_margin >= 0 else "at_risk",
        snapshot_at=datetime.now(timezone.utc),
    )


def _create_profitability_snapshot(db: Session, engagement: SRMEngagement, user: User) -> SRMProfitabilitySnapshot:
    snapshot = _calculate_profitability_snapshot(db, engagement, user)
    from app.branches.derived import profitability_read_derivatives
    with profitability_read_derivatives(db, engagement.id):
        db.add(snapshot)
        db.flush()
    _audit(db, user, "profitability", engagement.id, "snapshot_created",
           after={"engagement_id": engagement.id, "gross_margin": float(snapshot.gross_margin_amount)})
    return snapshot


def _profitability_payload(snapshot: SRMProfitabilitySnapshot) -> dict:
    data = _serialize(snapshot)
    invoiced = _decimal(snapshot.invoiced_amount)
    collected = _decimal(snapshot.collected_amount)
    outstanding = _decimal(snapshot.outstanding_amount)
    cost = _decimal(snapshot.cost_amount)
    cash_margin = collected - cost
    data.update({
        "quoted_value": data.get("quoted_amount"),
        "sales_order_value": data.get("order_amount"),
        "contract_value": data.get("contract_amount"),
        "billing_plan_value": data.get("billing_amount"),
        "delivery_budget": data.get("order_amount"),
        "approved_timesheet_cost": data.get("cost_amount"),
        "employee_cost": data.get("cost_amount"),
        "gross_margin": data.get("gross_margin_amount"),
        "cash_margin": float(cash_margin),
        "cash_margin_percent": float((cash_margin / collected * Decimal("100")) if collected else Decimal("0")),
        "collection_status": "collected" if invoiced and outstanding <= 0 else ("overdue" if _decimal(snapshot.overdue_amount) > 0 else ("outstanding" if outstanding > 0 else "not_billed")),
    })
    return data


@router.get("/module-info")
def module_info(current_user: User = Depends(RequirePermission("srm_view", "srm_admin"))):
    return {
        "key": "srm",
        "label": "Sales & Inventory Management",
        "api_prefix": "/api/v1/srm",
        "routes": [
            "/srm/dashboard",
            "/srm/sales-orders",
            "/srm/contracts",
            "/srm/engagements",
            "/srm/billing-plans",
            "/srm/invoice-drafts",
            "/srm/invoices",
            "/srm/collections",
            "/srm/revenue-recognition",
            "/srm/profitability",
            "/srm/customer-360",
            "/srm/reports",
            "/srm/settings",
        ],
    }


@router.get("/sales-orders")
def list_sales_orders(summary_only: bool = False, search: str = Query("", max_length=220), db: Session = Depends(get_db),
                      current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    orders = sales_order_query(db, current_user)
    term = search.strip()
    if term:
        orders = orders.filter(or_(
            SRMSalesOrder.order_number.icontains(term, autoescape=True),
            SRMSalesOrder.title.icontains(term, autoescape=True),
            SRMSalesOrder.status.icontains(term, autoescape=True),
        ))
    orders = orders.order_by(SRMSalesOrder.id.desc()).limit(200)
    if summary_only:
        fields = (
            SRMSalesOrder.id, SRMSalesOrder.order_number, SRMSalesOrder.status,
            SRMSalesOrder.title, SRMSalesOrder.currency, SRMSalesOrder.subtotal,
            SRMSalesOrder.discount_amount, SRMSalesOrder.tax_amount,
            SRMSalesOrder.total_amount, SRMSalesOrder.expected_start_date,
            SRMSalesOrder.expected_end_date, SRMSalesOrder.updated_at,
        )
        return [dict(row._mapping) for row in orders.with_entities(*fields).all()]
    return [_serialize(item) | {"lines": [_serialize(line) for line in item.lines]} for item in orders.all()]


def _get_pos_session(db: Session, session_id: int, user: User) -> SRMPOSSession:
    item = db.query(SRMPOSSession).filter(
        SRMPOSSession.id == session_id,
        SRMPOSSession.organization_id == _org(user),
        SRMPOSSession.deleted_at == None,
    ).first()
    if not item:
        raise HTTPException(status_code=404, detail="POS session not found")
    return item


def _pos_session_summary(db: Session, session: SRMPOSSession) -> dict:
    from app.apps.srm.cash_movement_intents import require_schema
    require_schema(db)
    orders = db.query(SRMSalesOrder).filter(
        SRMSalesOrder.organization_id == session.organization_id,
        SRMSalesOrder.deleted_at == None,
    ).all()
    pos_orders = []
    for order in orders:
        metadata = order.metadata_json or {}
        if metadata.get("source") == "pos" and int(metadata.get("pos_session_id") or 0) == session.id:
            pos_orders.append(order)
    from app.apps.srm.service_checkout_register import group_register_cash
    from app.apps.srm.register_currency import evidence
    currency_state = evidence(db, session, pos_orders)
    collected = currency_state['grouped']
    cash_sales = collected['cash_received'] + sum(
        (_decimal(order.total_amount) for order in pos_orders
         if order.id not in collected['group_order_ids']
         and (order.metadata_json or {}).get("payment_mode") in {"Cash", "Split"}), Decimal('0'))
    cash_in = _sum_decimal(db, SRMPOSCashMovement.amount, SRMPOSCashMovement.session_id == session.id, SRMPOSCashMovement.movement_type == "cash_in")
    cash_out = _sum_decimal(db, SRMPOSCashMovement.amount, SRMPOSCashMovement.session_id == session.id, SRMPOSCashMovement.movement_type == "cash_out")
    expected_cash = _decimal(session.opening_cash) + cash_sales + cash_in - cash_out
    return {
        "session": _serialize(session),
        "cash_intent_version": 119,
        "sales_count": len(pos_orders),
        "cash_sales": None if currency_state["totals_ambiguous"] else float(cash_sales),
        "cash_in": float(cash_in),
        "cash_out": float(cash_out),
        "expected_cash": None if currency_state["totals_ambiguous"] else float(expected_cash),
        "cash_currency": currency_state["currency"],
        "wallet_by_currency": {code:float(amount) for code,amount in collected.get("wallet_by_currency",{}).items()},
        "cash_by_currency": {code: float(amount) for code, amount in currency_state["cash_by_currency"].items()},
        "unattributed_cash_count": collected['unattributed_cash_count'],
        "reconciliation_required": currency_state["ambiguous"],
        "movements": [_serialize(item) for item in session.cash_movements],
        "closing": _serialize(session.closings[-1]) if session.closings else None,
    }


def _held_bill_payload(item: SRMPOSHeldBill) -> dict:
    data = _serialize(item)
    data["holdNo"] = item.hold_number
    data["cart"] = item.cart_json or []
    return data


def _product_payload(product: SRMProduct) -> dict:
    data = _serialize(product)
    data["category"] = _serialize(product.category)
    data["default_warehouse"] = _serialize(product.default_warehouse)
    return data


def _product_or_404(db: Session, org_id: int | None, product_id: int, *, lock: bool = False) -> SRMProduct:
    query = db.query(SRMProduct).filter(SRMProduct.organization_id == org_id, SRMProduct.id == product_id, SRMProduct.deleted_at.is_(None))
    if lock:
        query = query.populate_existing().with_for_update(of=SRMProduct)
    product = query.first()
    if not product:
        raise HTTPException(status_code=404, detail="SRM product not found")
    return product


def _warehouse_or_404(db: Session, org_id: int | None, warehouse_id: int) -> SRMWarehouse:
    warehouse = db.query(SRMWarehouse).filter(SRMWarehouse.organization_id == org_id, SRMWarehouse.id == warehouse_id).first()
    if not warehouse:
        raise HTTPException(status_code=404, detail="SRM warehouse not found")
    return warehouse


def _refresh_product_quantity(db: Session, product: SRMProduct, *, actor: User, source_movement: SRMInventoryMovement) -> None:
    from app.apps.srm.stock_resource import refresh_legacy_quantity
    refresh_legacy_quantity(db, product, actor, source_movement)


def _balance_for_update(db: Session, org_id: int | None, product: SRMProduct, warehouse_id: int, rate: Decimal = Decimal("0")) -> SRMInventoryBalance:
    balance = db.query(SRMInventoryBalance).filter(
        SRMInventoryBalance.organization_id == org_id,
        SRMInventoryBalance.product_id == product.id,
        SRMInventoryBalance.warehouse_id == warehouse_id,
    ).first()
    if not balance:
        balance = SRMInventoryBalance(organization_id=org_id, product_id=product.id, warehouse_id=warehouse_id, quantity=0, average_cost=rate or product.average_cost)
        db.add(balance)
        db.flush()
    return balance


def _require_quantity_only_inventory(db: Session, org_id: int | None, product: SRMProduct | None) -> None:
    if product is None:
        return
    from app.business_packs.pharma.eligibility import managed_product
    if managed_product(db, org_id, product.id):
        raise HTTPException(409, "This inventory requires a lot-aware Pharma stock operation")


def _post_stock_movement(
    db: Session,
    org_id: int | None,
    product: SRMProduct,
    warehouse_id: int,
    movement_type: str,
    quantity_in: Decimal,
    quantity_out: Decimal,
    rate: Decimal,
    movement_date: date,
    reference_number: str | None,
    notes: str | None,
    user: User,
) -> SRMInventoryMovement:
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, user)
    _require_quantity_only_inventory(db, org_id, product)
    if _decimal(quantity_in) < 0 or _decimal(quantity_out) < 0:
        raise HTTPException(status_code=400, detail="Stock quantities cannot be negative")
    if _decimal(quantity_in) <= 0 and _decimal(quantity_out) <= 0:
        raise HTTPException(status_code=400, detail="Stock movement quantity is required")
    balance = _balance_for_update(db, org_id, product, warehouse_id, rate)
    if _decimal(quantity_out) > 0 and _decimal(balance.quantity) < _decimal(quantity_out):
        raise HTTPException(status_code=409, detail=f"Insufficient stock for {product.item_name}")
    previous_quantity = _decimal(balance.quantity)
    previous_value = previous_quantity * _decimal(balance.average_cost)
    if _decimal(quantity_out) > 0:
        rate = _decimal(balance.average_cost)
    balance.quantity = previous_quantity + _decimal(quantity_in) - _decimal(quantity_out)
    if _decimal(quantity_in) > 0:
        balance.average_cost = ((previous_value + _decimal(quantity_in) * _decimal(rate)) / _decimal(balance.quantity)).quantize(Decimal("0.0001")) if balance.quantity else rate
    movement = SRMInventoryMovement(
        organization_id=org_id,
        movement_number=_next_number(db, SRMInventoryMovement, "INV", "movement_number", org_id, actor=user),
        movement_type=movement_type,
        movement_date=movement_date,
        product_id=product.id,
        warehouse_id=warehouse_id,
        quantity_in=quantity_in,
        quantity_out=quantity_out,
        rate=rate,
        value=(_decimal(quantity_in) or _decimal(quantity_out)) * _decimal(rate),
        reference_number=reference_number,
        notes=notes,
        created_by=user.id,
    )
    db.add(movement)
    db.flush()
    _refresh_product_quantity(db, product, actor=user, source_movement=movement)
    return movement


def _tracks_physical_inventory(product: SRMProduct | None) -> bool:
    # Historical imports can retain track_inventory=True on service masters.
    # The canonical catalog kind still controls whether physical stock exists.
    return bool(product and product.track_inventory
                and (product.product_type or '').strip().lower() not in {'service', 'services', 'membership', 'subscription', 'bundle'})


def _issue_inventory_for_sales_order(db: Session, order: SRMSalesOrder, user: User) -> list[SRMInventoryMovement]:
    if db.info.get('business_pack_scope') is not None:
        from app.apps.srm.stock_resource import issue_for_order
        return issue_for_order(order, db, user)
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, user)
    metadata = order.metadata_json or {}
    if metadata.get("inventory_issued_at"):
        return []
    is_pos = metadata.get("source") == "pos"
    if not is_pos and order.status != "confirmed":
        return []
    branch = getattr(db.info.get("branch_context"), "branch_id", None) if is_pos else None
    branch_warehouses = _active_pos_warehouses(db, order.organization_id, branch, lock=True)
    movements: list[SRMInventoryMovement] = []
    for line in order.lines:
        if not line.product_id:
            continue
        product = db.query(SRMProduct).filter(
            SRMProduct.organization_id == order.organization_id,
            SRMProduct.id == line.product_id,
            SRMProduct.deleted_at.is_(None),
        ).first()
        _require_quantity_only_inventory(db, order.organization_id, product)
        if not _tracks_physical_inventory(product):
            continue
        warehouse_id = product.default_warehouse_id
        line_metadata = line.metadata_json or {}
        if line_metadata.get("warehouse_id"):
            warehouse_id = int(line_metadata["warehouse_id"])
        if branch is not None:
            warehouse_id = _pos_warehouse_id(warehouse_id, branch_warehouses)
        if not warehouse_id:
            raise HTTPException(status_code=400, detail=f"An eligible warehouse is required for {product.item_name}")
        balance = db.query(SRMInventoryBalance).filter(
            SRMInventoryBalance.organization_id == order.organization_id,
            SRMInventoryBalance.product_id == product.id,
            SRMInventoryBalance.warehouse_id == warehouse_id,
        ).with_for_update().first()
        requested = _decimal(line.quantity)
        available = _decimal(balance.quantity if balance else 0)
        if requested > available:
            raise HTTPException(status_code=409, detail=f"Insufficient stock for {product.item_name}: available {available}, requested {requested}")
        if not balance:
            raise HTTPException(status_code=409, detail=f"No stock balance found for {product.item_name}")
        balance.quantity = available - requested
        rate = _decimal(balance.average_cost) if is_pos else line.unit_price or product.sales_rate or 0
        movement = SRMInventoryMovement(
            organization_id=order.organization_id,
            movement_number=_next_number(db, SRMInventoryMovement, "INV", "movement_number", order.organization_id, actor=user),
            movement_type="pos_sale" if is_pos else "sales_order_issue",
            movement_date=date.today(),
            product_id=product.id,
            warehouse_id=warehouse_id,
            quantity_out=requested,
            rate=rate,
            value=requested * _decimal(rate),
            reference_number=order.order_number,
            notes=f"{'POS sale' if is_pos else 'Sales order issue'} {order.order_number}",
            created_by=user.id,
        )
        db.add(movement)
        db.flush()
        _refresh_product_quantity(db, product, actor=user, source_movement=movement)
        movements.append(movement)
    if movements:
        order.metadata_json = {**metadata, "inventory_issued_at": datetime.now(timezone.utc).isoformat(), "inventory_issue_movement_ids": [movement.id for movement in movements]}
    return movements


def _validate_pos_stock_available(db: Session, data: SRMSalesOrderCreate, org_id: int | None, *, actor: User) -> None:
    if db.info.get('business_pack_scope') is not None:
        from app.apps.srm.stock_resource import preflight
        return preflight(data, db, actor)
    if (data.metadata_json or {}).get("source") != "pos":
        return
    branch = getattr(db.info.get("branch_context"), "branch_id", None)
    branch_warehouses = _active_pos_warehouses(db, org_id, branch)
    for line in data.lines:
        if not line.product_id:
            continue
        product = db.query(SRMProduct).filter(
            SRMProduct.organization_id == org_id,
            SRMProduct.id == line.product_id,
            SRMProduct.deleted_at.is_(None),
        ).with_for_update().first()
        _require_quantity_only_inventory(db, org_id, product)
        if not _tracks_physical_inventory(product):
            continue
        warehouse_id = product.default_warehouse_id
        line_metadata = line.metadata_json or {}
        if line_metadata.get("warehouse_id"):
            warehouse_id = int(line_metadata["warehouse_id"])
        if branch is not None:
            warehouse_id = _pos_warehouse_id(warehouse_id, branch_warehouses)
        if not warehouse_id:
            raise HTTPException(status_code=400, detail=f"An eligible warehouse is required for {product.item_name}")
        balance = db.query(SRMInventoryBalance).filter(
            SRMInventoryBalance.organization_id == org_id,
            SRMInventoryBalance.product_id == product.id,
            SRMInventoryBalance.warehouse_id == warehouse_id,
        ).first()
        requested = _decimal(line.quantity)
        available = _decimal(balance.quantity if balance else 0)
        if requested > available:
            raise HTTPException(status_code=409, detail=f"Insufficient stock for {product.item_name}: available {available}, requested {requested}")


def _return_payload(item: SRMPOSReturn) -> dict:
    return _serialize(item) | {"lines": [_serialize(line) for line in item.lines]}


def _returned_quantity_for_order_line(db: Session, order_line_id: int) -> Decimal:
    return _sum_decimal(
        db,
        SRMPOSReturnLine.quantity,
        SRMPOSReturnLine.sales_order_line_id == order_line_id,
    )


def _resolve_return_order(db: Session, data: SRMPOSReturnCreate, org_id: int | None) -> SRMSalesOrder:
    query = db.query(SRMSalesOrder).filter(SRMSalesOrder.organization_id == org_id, SRMSalesOrder.deleted_at.is_(None))
    if data.sales_order_id:
        order = query.filter(SRMSalesOrder.id == data.sales_order_id).with_for_update().first()
    elif data.order_number:
        order = query.filter(SRMSalesOrder.order_number == data.order_number).with_for_update().first()
    else:
        order = None
    if not order:
        raise HTTPException(status_code=404, detail="Original POS sale not found")
    if (order.metadata_json or {}).get("source") != "pos":
        raise HTTPException(status_code=400, detail="Only POS sales can be returned through POS returns")
    return order


def _restock_return_line(db: Session, return_doc: SRMPOSReturn, line: SRMPOSReturnLine, order: SRMSalesOrder, user: User) -> SRMInventoryMovement | None:
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, user)
    if not line.restock or not line.product_id:
        return None
    product = db.query(SRMProduct).filter(
        SRMProduct.organization_id == order.organization_id,
        SRMProduct.id == line.product_id,
        SRMProduct.deleted_at.is_(None),
    ).first()
    _require_quantity_only_inventory(db, order.organization_id, product)
    if not _tracks_physical_inventory(product):
        return None
    warehouse_id = line.warehouse_id or product.default_warehouse_id
    if not warehouse_id:
        raise HTTPException(status_code=400, detail=f"Return warehouse is required for {product.item_name}")
    _warehouse_or_404(db, order.organization_id, warehouse_id)
    balance = db.query(SRMInventoryBalance).filter(
        SRMInventoryBalance.organization_id == order.organization_id,
        SRMInventoryBalance.product_id == product.id,
        SRMInventoryBalance.warehouse_id == warehouse_id,
    ).first()
    if not balance:
        balance = SRMInventoryBalance(organization_id=order.organization_id, product_id=product.id, warehouse_id=warehouse_id, quantity=0, average_cost=product.average_cost)
        db.add(balance)
        db.flush()
    quantity = _decimal(line.quantity)
    balance.quantity = _decimal(balance.quantity) + quantity
    movement = SRMInventoryMovement(
        organization_id=order.organization_id,
        movement_number=_next_number(db, SRMInventoryMovement, "INV", "movement_number", order.organization_id, actor=user),
        movement_type="pos_return",
        movement_date=date.today(),
        product_id=product.id,
        warehouse_id=warehouse_id,
        quantity_in=quantity,
        rate=line.unit_price or product.sales_rate or 0,
        value=quantity * _decimal(line.unit_price or product.sales_rate or 0),
        reference_number=return_doc.return_number,
        notes=f"POS return {return_doc.return_number} for {order.order_number}",
        created_by=user.id,
    )
    db.add(movement)
    db.flush()
    _refresh_product_quantity(db, product, actor=user, source_movement=movement)
    return movement


def _purchase_order_payload(item: SRMPurchaseOrder) -> dict:
    return _serialize(item) | {"lines": [_serialize(line) for line in item.lines]}


def _goods_receipt_payload(item: SRMGoodsReceipt) -> dict:
    order = item.purchase_order
    order_number = order.po_number if order and order.organization_id == item.organization_id and order.deleted_at is None else None
    return _serialize(item) | {
        "purchase_order_number": order_number,
        "lines": [_serialize(line) for line in item.lines],
    }


def _price_list_line_payload(line: SRMPriceListLine) -> dict:
    data = _serialize(line)
    data["product"] = _product_payload(line.product) if line.product else None
    return data


def _price_list_payload(item: SRMPriceList) -> dict:
    data = _serialize(item)
    data["lines"] = [_price_list_line_payload(line) for line in item.lines]
    return data


def _batch_payload(item: SRMInventoryBatch, serial_count: int | None = None) -> dict:
    data = _serialize(item)
    data["product"] = _product_payload(item.product) if item.product else None
    data["warehouse"] = _serialize(item.warehouse)
    data["serial_count"] = serial_count if serial_count is not None else len(item.serials or [])
    return data


def _serial_payload(item: SRMSerialNumber) -> dict:
    data = _serialize(item)
    data["product"] = _product_payload(item.product) if item.product else None
    data["warehouse"] = _serialize(item.warehouse)
    data["batch"] = _serialize(item.batch)
    return data


def _bom_component_payload(item: SRMBOMComponent) -> dict:
    data = _serialize(item)
    data["component_product"] = _product_payload(item.component_product) if item.component_product else None
    data["warehouse"] = _serialize(item.warehouse)
    return data


def _bom_payload(item: SRMBillOfMaterial) -> dict:
    data = _serialize(item)
    data["finished_product"] = _product_payload(item.finished_product) if item.finished_product else None
    data["components"] = [_bom_component_payload(row) for row in item.components]
    return data


def _production_order_payload(item: SRMProductionOrder) -> dict:
    data = _serialize(item)
    data["bom"] = _bom_payload(item.bom) if item.bom else None
    data["finished_product"] = _product_payload(item.finished_product) if item.finished_product else None
    data["warehouse"] = _serialize(item.warehouse)
    return data


def _matching_price_line(db: Session, org_id: int | None, product_id: int, channel: str | None, customer_type: str | None, price_date: date, quantity: Decimal) -> SRMPriceListLine | None:
    query = (
        db.query(SRMPriceListLine)
        .join(SRMPriceList, SRMPriceList.id == SRMPriceListLine.price_list_id)
        .filter(
            SRMPriceList.organization_id == org_id,
            SRMPriceList.deleted_at.is_(None),
            SRMPriceList.active.is_(True),
            SRMPriceListLine.active.is_(True),
            SRMPriceListLine.product_id == product_id,
            SRMPriceListLine.min_quantity <= quantity,
            (SRMPriceList.effective_from.is_(None)) | (SRMPriceList.effective_from <= price_date),
            (SRMPriceList.effective_to.is_(None)) | (SRMPriceList.effective_to >= price_date),
        )
    )
    if channel:
        query = query.filter((SRMPriceList.channel == channel) | (SRMPriceList.channel == "all"))
    if customer_type:
        query = query.filter((SRMPriceList.customer_type == customer_type) | (SRMPriceList.customer_type == "all"))
    return query.order_by(SRMPriceList.priority.asc(), SRMPriceListLine.min_quantity.desc(), SRMPriceList.id.desc()).first()


def _received_quantity_for_po_line(db: Session, po_line_id: int) -> Decimal:
    return _sum_decimal(
        db,
        SRMGoodsReceiptLine.accepted_quantity,
        SRMGoodsReceiptLine.purchase_order_line_id == po_line_id,
    )


def _update_purchase_order_receipt_status(db: Session, po: SRMPurchaseOrder) -> None:
    any_received = False
    fully_received = bool(po.lines)
    for line in po.lines:
        received = _received_quantity_for_po_line(db, line.id)
        line.received_quantity = received
        if received > 0:
            any_received = True
        if received < _decimal(line.quantity):
            fully_received = False
    po.status = "received" if fully_received else ("partially_received" if any_received else po.status)


def _stock_in_from_grn_line(db: Session, receipt: SRMGoodsReceipt, line: SRMGoodsReceiptLine, user: User) -> SRMInventoryMovement | None:
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, user)
    if not line.product_id or _decimal(line.accepted_quantity) <= 0:
        return None
    product = db.query(SRMProduct).filter(
        SRMProduct.organization_id == receipt.organization_id,
        SRMProduct.id == line.product_id,
        SRMProduct.deleted_at.is_(None),
    ).first()
    _require_quantity_only_inventory(db, receipt.organization_id, product)
    if not _tracks_physical_inventory(product):
        return None
    warehouse_id = line.warehouse_id or product.default_warehouse_id
    if not warehouse_id:
        raise HTTPException(status_code=400, detail=f"Receipt warehouse is required for {product.item_name}")
    balance = db.query(SRMInventoryBalance).filter(
        SRMInventoryBalance.organization_id == receipt.organization_id,
        SRMInventoryBalance.product_id == product.id,
        SRMInventoryBalance.warehouse_id == warehouse_id,
    ).first()
    if not balance:
        balance = SRMInventoryBalance(organization_id=receipt.organization_id, product_id=product.id, warehouse_id=warehouse_id, quantity=0, average_cost=line.unit_price or product.average_cost)
        db.add(balance)
        db.flush()
    quantity = _decimal(line.accepted_quantity)
    balance.quantity = _decimal(balance.quantity) + quantity
    balance.average_cost = line.unit_price or balance.average_cost
    movement = SRMInventoryMovement(
        organization_id=receipt.organization_id,
        movement_number=_next_number(db, SRMInventoryMovement, "INV", "movement_number", receipt.organization_id, actor=user),
        movement_type="grn_receipt",
        movement_date=receipt.receipt_date,
        product_id=product.id,
        warehouse_id=warehouse_id,
        quantity_in=quantity,
        rate=line.unit_price or product.purchase_rate or 0,
        value=quantity * _decimal(line.unit_price or product.purchase_rate or 0),
        reference_number=receipt.grn_number,
        notes=f"GRN {receipt.grn_number}",
        created_by=user.id,
    )
    db.add(movement)
    db.flush()
    _refresh_product_quantity(db, product, actor=user, source_movement=movement)
    if line.unit_price:
        product.average_cost = line.unit_price
    return movement


def _post_production_inventory(db: Session, order: SRMProductionOrder, completed_quantity: Decimal, warehouse_id: int | None, user: User) -> list[SRMInventoryMovement]:
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, user)
    bom = order.bom
    if not bom or not bom.components:
        raise HTTPException(status_code=400, detail="BOM components are required before posting production")
    if _decimal(completed_quantity) <= 0:
        raise HTTPException(status_code=400, detail="Completed quantity must be greater than zero")
    finished = order.finished_product
    finished_warehouse_id = warehouse_id or order.warehouse_id or (finished.default_warehouse_id if finished else None)
    if not finished or not finished_warehouse_id:
        raise HTTPException(status_code=400, detail="Finished product warehouse is required")
    _require_quantity_only_inventory(db, order.organization_id, finished)
    # Validate every canonical product before consuming any component. Managed
    # Pharma lots require their finite batch receipt/allocation workflows.
    for component in bom.components:
        if component.component_product is not None:
            _require_quantity_only_inventory(db, order.organization_id, component.component_product)
    _warehouse_or_404(db, order.organization_id, finished_warehouse_id)
    if _decimal(bom.output_quantity) <= 0:
        raise HTTPException(status_code=409, detail="BOM output quantity must be corrected before posting")
    output_ratio = _decimal(completed_quantity) / _decimal(bom.output_quantity)
    movements: list[SRMInventoryMovement] = []
    component_cost = Decimal("0")
    for component in bom.components:
        product = component.component_product
        if not product:
            raise HTTPException(status_code=400, detail="BOM component product is missing")
        component_warehouse_id = component.warehouse_id or product.default_warehouse_id
        if not component_warehouse_id:
            raise HTTPException(status_code=400, detail=f"Warehouse is required for component {product.item_name}")
        if _decimal(component.quantity) <= 0 or _decimal(component.unit_cost) < 0:
            raise HTTPException(status_code=409, detail="BOM component quantity or cost must be corrected before posting")
        required_quantity = _decimal(component.quantity) * output_ratio
        balance = db.query(SRMInventoryBalance).filter(
            SRMInventoryBalance.organization_id == order.organization_id,
            SRMInventoryBalance.product_id == product.id,
            SRMInventoryBalance.warehouse_id == component_warehouse_id,
        ).first()
        available = _decimal(balance.quantity if balance else 0)
        if available < required_quantity:
            raise HTTPException(status_code=409, detail=f"Insufficient component stock for {product.item_name}")
        rate = _decimal(component.unit_cost or product.average_cost or product.purchase_rate or 0)
        if rate < 0:
            raise HTTPException(status_code=409, detail="Component valuation must be corrected before posting")
        balance.quantity = available - required_quantity
        movement = SRMInventoryMovement(
            organization_id=order.organization_id,
            movement_number=_next_number(db, SRMInventoryMovement, "INV", "movement_number", order.organization_id, actor=user),
            movement_type="production_consumption",
            movement_date=date.today(),
            product_id=product.id,
            warehouse_id=component_warehouse_id,
            quantity_out=required_quantity,
            rate=rate,
            value=required_quantity * rate,
            reference_number=order.production_number,
            notes=f"Production consumption for {order.production_number}",
            created_by=user.id,
        )
        db.add(movement)
        db.flush()
        movements.append(movement)
        component_cost += required_quantity * rate
        _refresh_product_quantity(db, product, actor=user, source_movement=movement)
    finished_balance = db.query(SRMInventoryBalance).filter(
        SRMInventoryBalance.organization_id == order.organization_id,
        SRMInventoryBalance.product_id == finished.id,
        SRMInventoryBalance.warehouse_id == finished_warehouse_id,
    ).first()
    unit_cost = component_cost / _decimal(completed_quantity)
    if not finished_balance:
        finished_balance = SRMInventoryBalance(organization_id=order.organization_id, product_id=finished.id, warehouse_id=finished_warehouse_id, quantity=0, average_cost=unit_cost)
        db.add(finished_balance)
        db.flush()
    finished_balance.quantity = _decimal(finished_balance.quantity) + _decimal(completed_quantity)
    finished_balance.average_cost = unit_cost
    finished_movement = SRMInventoryMovement(
        organization_id=order.organization_id,
        movement_number=_next_number(db, SRMInventoryMovement, "INV", "movement_number", order.organization_id, actor=user),
        movement_type="production_output",
        movement_date=date.today(),
        product_id=finished.id,
        warehouse_id=finished_warehouse_id,
        quantity_in=completed_quantity,
        rate=unit_cost,
        value=component_cost,
        reference_number=order.production_number,
        notes=f"Production output for {order.production_number}",
        created_by=user.id,
    )
    db.add(finished_movement)
    db.flush()
    movements.append(finished_movement)
    _refresh_product_quantity(db, finished, actor=user, source_movement=finished_movement)
    finished.average_cost = unit_cost
    order.completed_quantity = _decimal(order.completed_quantity) + _decimal(completed_quantity)
    order.total_component_cost = _decimal(order.total_component_cost) + component_cost
    order.status = "completed" if _decimal(order.completed_quantity) >= _decimal(order.planned_quantity) else "partially_completed"
    order.completed_at = datetime.now(timezone.utc)
    db.flush()
    return movements


@router.get("/inventory/categories")
def list_srm_product_categories(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    rows = db.query(SRMProductCategory).filter(SRMProductCategory.organization_id == org_id).order_by(SRMProductCategory.category_name).all()
    return {"items": [_serialize(row) for row in rows], "total": len(rows)}


@router.post("/inventory/categories", status_code=201)
def create_srm_product_category(data: SRMProductCategoryCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    if db.query(SRMProductCategory).filter(SRMProductCategory.organization_id == org_id, SRMProductCategory.category_code == data.category_code).first():
        raise HTTPException(status_code=409, detail="SRM category code already exists")
    row = SRMProductCategory(organization_id=org_id, created_by=current_user.id, **data.model_dump())
    db.add(row)
    db.flush()
    _audit(db, current_user, "product_category", row.id, "CREATE", None, _serialize(row))
    db.commit()
    db.refresh(row)
    return _serialize(row)


@router.get("/inventory/warehouses")
def list_srm_warehouses(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    rows = db.query(SRMWarehouse).filter(SRMWarehouse.organization_id == org_id, SRMWarehouse.active.is_(True)).order_by(SRMWarehouse.warehouse_name).all()
    return {"items": [_serialize(row) for row in rows], "total": len(rows)}


@router.post("/inventory/warehouses", status_code=201)
def create_srm_warehouse(data: SRMWarehouseCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    if db.query(SRMWarehouse).filter(SRMWarehouse.organization_id == org_id, SRMWarehouse.warehouse_code == data.warehouse_code).first():
        raise HTTPException(status_code=409, detail="SRM warehouse code already exists")
    row = SRMWarehouse(organization_id=org_id, created_by=current_user.id, **data.model_dump())
    db.add(row)
    db.flush()
    _audit(db, current_user, "warehouse", row.id, "CREATE", None, _serialize(row))
    db.commit()
    db.refresh(row)
    return _serialize(row)


def _active_pos_warehouses(db: Session, org_id: int | None, branch: int | None, *, lock: bool = False) -> set[int]:
    from app.branches.models import BranchOwnership

    if branch is None:
        return set()
    query = (
        db.query(SRMWarehouse.id)
        .join(
            BranchOwnership,
            and_(
                BranchOwnership.resource_table == SRMWarehouse.__tablename__,
                BranchOwnership.resource_key == cast(SRMWarehouse.id, String),
                BranchOwnership.company_id == org_id,
                BranchOwnership.branch_id == branch,
            ),
        )
        .filter(SRMWarehouse.organization_id == org_id, SRMWarehouse.active.is_(True))
    )
    if lock:
        query = query.order_by(SRMWarehouse.id).with_for_update(of=[SRMWarehouse, BranchOwnership])
    return {ident for (ident,) in query.all()}


def _pos_warehouse_id(configured_id: int | None, branch_warehouses: set[int]) -> int | None:
    if configured_id is not None:
        return configured_id if configured_id in branch_warehouses else None
    return next(iter(branch_warehouses)) if len(branch_warehouses) == 1 else None


def _native_pos_quantities(db: Session, org_id: int | None, branch: int | None, products: list[SRMProduct]) -> dict[int, Decimal]:
    """Use the same branch warehouse selection as native POS checkout."""
    warehouses = _active_pos_warehouses(db, org_id, branch)
    selected = {
        product.id: _pos_warehouse_id(product.default_warehouse_id, warehouses)
        for product in products if _tracks_physical_inventory(product)
    }
    if not selected or not warehouses:
        return {}
    balances = db.query(SRMInventoryBalance.product_id, SRMInventoryBalance.warehouse_id, SRMInventoryBalance.quantity).filter(
        SRMInventoryBalance.organization_id == org_id,
        SRMInventoryBalance.product_id.in_(selected),
        SRMInventoryBalance.warehouse_id.in_(warehouses),
    )
    return {product_id: quantity for product_id, warehouse_id, quantity in balances if selected[product_id] == warehouse_id}


@router.get("/inventory/items")
def list_srm_products(
    search: str | None = None,
    page: int | None = None,
    per_page: int = 200,
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin")),
    pos_stock: bool = False,
    summary_only: bool = False,
    for_sales_order: bool = False,
):
    org_id = _org(current_user)
    query = db.query(SRMProduct).filter(SRMProduct.organization_id == org_id, SRMProduct.deleted_at.is_(None))
    from app.shared.catalog import restrict_workspaces
    query = restrict_workspaces(query, SRMProduct, db, current_user)
    from app.shared.catalog_branches import availability_clause, selected_branch
    branch = selected_branch(current_user)
    if for_sales_order:
        from app.branches.service import context as branch_context

        destination = branch_context(db, current_user, org_id, branch)
        if destination.branch_id not in destination.writable:
            raise HTTPException(403, "A writable sales order branch is required")
        branch = destination.branch_id
    query = query.filter(availability_clause(SRMProduct, branch))
    if search:
        normalized = search.lower()
        query = query.filter(
            func.lower(SRMProduct.sku).contains(normalized, autoescape=True)
            | func.lower(SRMProduct.item_name).contains(normalized, autoescape=True)
            | func.lower(SRMProduct.category_name).contains(normalized, autoescape=True)
            | func.lower(SRMProduct.barcode).contains(normalized, autoescape=True)
        )
    if (pos_stock and page is None) or (page is not None and page < 1) or per_page < 1 or per_page > 500:
        raise HTTPException(422, "Invalid catalogue page")
    if summary_only:
        if pos_stock:
            raise HTTPException(422, "POS stock requires the full catalogue")
        total = query.count() if page is not None else None
        rows = query.with_entities(
            SRMProduct.id, SRMProduct.item_name, SRMProduct.sku,
            SRMProduct.barcode, SRMProduct.category_name,
            SRMProduct.hsn_code, SRMProduct.sales_rate, SRMProduct.gst_rate,
            SRMProduct.current_quantity, SRMProduct.reorder_level, SRMProduct.unit_code,
            SRMProduct.updated_at,
        ).order_by(SRMProduct.item_name, SRMProduct.id)
        if page is not None:
            rows = rows.offset((page - 1) * per_page).limit(per_page)
        items = [dict(row._mapping) for row in rows.all()]
        if for_sales_order:
            for item in items:
                item['order_branch_id'] = branch
        return {"items": items, "total": len(items) if total is None else total,
                "page": page, "per_page": per_page,
                **({"order_branch_id": branch} if for_sales_order else {})}
    total = query.count()
    query = query.order_by(SRMProduct.item_name, SRMProduct.id)
    if page is not None:
        query = query.offset((page - 1) * per_page).limit(per_page)
    # Scoped relationship reads in two batches instead of one per category/warehouse.
    from sqlalchemy.orm import selectinload
    rows = query.options(selectinload(SRMProduct.category), selectinload(SRMProduct.default_warehouse)).all()
    items = [_product_payload(row) for row in rows]
    if pos_stock:
        quantities = _native_pos_quantities(db, org_id, branch, rows)
        for row, item in zip(rows, items):
            if _tracks_physical_inventory(row):
                item["stock"] = {"available_quantity": str(quantities.get(row.id, 0))}
    return {"items": items, "total": total, "page": page, "per_page": per_page}


@router.post("/inventory/items", status_code=201)
def create_srm_product(data: SRMProductCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    if db.query(SRMProduct).filter(SRMProduct.organization_id == org_id, SRMProduct.sku == data.sku, SRMProduct.deleted_at.is_(None)).first():
        raise HTTPException(status_code=409, detail="SRM product SKU already exists")
    if data.barcode and db.query(SRMProduct).filter(SRMProduct.organization_id == org_id, SRMProduct.barcode == data.barcode, SRMProduct.deleted_at.is_(None)).first():
        raise HTTPException(status_code=409, detail="SRM product barcode already exists")
    row = SRMProduct(organization_id=org_id, created_by=current_user.id, **data.model_dump())
    from app.shared.catalog_branches import selected_branch
    branch = selected_branch(current_user)
    attributes = {key: value for key, value in (row.metadata_json or {}).items() if key != "catalog_branches"}
    if branch:
        attributes["catalog_branches"] = {"default": False, "overrides": {str(branch): True}}
    row.metadata_json = attributes
    if not row.mrp:
        row.mrp = row.sales_rate
    db.add(row)
    from app.core.canonical_audit import arm_product_birth
    release_audit_birth = arm_product_birth(db, current_user, row)
    try:
        db.flush()
        _audit(db, current_user, "product", row.id, "CREATE", None, _product_payload(row))
        db.commit()
        db.refresh(row)
    finally:
        release_audit_birth()
    return _product_payload(row)


def srm_inventory_currency(product: SRMProduct) -> str | None:
    # The product currency defaults to INR in the existing catalog convention.
    # Malformed legacy values cannot be combined into a monetary total.
    metadata = product.metadata_json
    raw = metadata.get("currency", "INR") if isinstance(metadata, dict) else "INR" if metadata is None else None
    if not isinstance(raw, str):
        return None
    code = raw.strip().upper()
    return code if len(code) == 3 and code.isascii() and code.isalpha() else None


def _warehouse_stock_value(balance: SRMInventoryBalance) -> Decimal:
    return (_decimal(balance.quantity) * _decimal(balance.average_cost)).quantize(
        Decimal("0.01"), rounding=ROUND_HALF_UP
    )


@router.get("/inventory/reports/warehouse-stock")
def srm_inventory_warehouse_report(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    # Balance cost belongs to this warehouse, not the product-wide cached cost.
    query = (db.query(SRMInventoryBalance, SRMProduct, SRMWarehouse)
        .join(SRMProduct, SRMProduct.id == SRMInventoryBalance.product_id)
        .join(SRMWarehouse, SRMWarehouse.id == SRMInventoryBalance.warehouse_id)
        .filter(SRMInventoryBalance.organization_id == org_id,
                SRMProduct.organization_id == org_id, SRMWarehouse.organization_id == org_id,
                SRMProduct.deleted_at.is_(None), SRMProduct.product_type.notin_(["service", "membership", "subscription", "bundle"])))
    from app.shared.catalog import restrict_workspaces
    from app.shared.catalog_branches import availability_clause, selected_branch
    query = restrict_workspaces(query, SRMProduct, db, current_user)
    query = query.filter(availability_clause(SRMProduct, selected_branch(current_user)))
    rows = []
    for balance, product, warehouse in query.order_by(SRMWarehouse.warehouse_name, SRMProduct.item_name, SRMInventoryBalance.id).all():
        quantity = _decimal(balance.quantity)
        cost = _decimal(balance.average_cost)
        rows.append({"id": balance.id, "stock_item_id": product.id, "warehouse_id": warehouse.id,
                     "warehouse_name": warehouse.warehouse_name, "sku": product.sku, "item_name": product.item_name,
                     "quantity": float(quantity), "average_cost": float(cost),
                     "stock_value": float(_warehouse_stock_value(balance)),
                     "currency": srm_inventory_currency(product)})
    return {"items": rows, "total": len(rows), "valuation_basis": "warehouse_balance_average_cost"}


@router.get("/inventory/reports/valuation")
def srm_inventory_valuation(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    warehouse_rows = srm_inventory_warehouse_report(db, current_user)["items"]
    grouped: dict[int, dict] = {}
    for row in warehouse_rows:
        item = grouped.setdefault(row["stock_item_id"], {"id": row["stock_item_id"], "sku": row["sku"], "item_name": row["item_name"], "currency": row["currency"], "current_quantity": Decimal("0"), "stock_value": Decimal("0")})
        item["current_quantity"] += _decimal(row["quantity"])
        item["stock_value"] += _decimal(row["stock_value"])
    totals: dict[str, Decimal] = {}
    unknown = 0
    for row in grouped.values():
        if row["currency"]:
            totals[row["currency"]] = totals.get(row["currency"], Decimal("0")) + row["stock_value"]
        else:
            unknown += 1
    rows = [{**row, "current_quantity": float(row["current_quantity"]), "stock_value": float(row["stock_value"])} for row in grouped.values()]
    single = next(iter(totals)) if len(totals) == 1 and not unknown else None
    return {"items": rows, "total": len(rows), "valuation_basis": "warehouse_balance_average_cost",
            "totals_by_currency": [{"currency": currency, "total_inventory_value": float(value)} for currency, value in sorted(totals.items())],
            "unpriced_currency_items": unknown, "currency": single,
            "total_inventory_value": float(totals[single]) if single else None}


def srm_inventory_summary_rows(db: Session, current_user: User) -> list[dict]:
    org_id = _org(current_user)
    values = {row["id"]: row for row in srm_inventory_valuation(db, current_user)["items"]}
    query = db.query(SRMProduct).filter(SRMProduct.organization_id == org_id, SRMProduct.deleted_at.is_(None), SRMProduct.product_type.notin_(["service", "membership", "subscription", "bundle"]))
    from app.shared.catalog import restrict_workspaces
    from app.shared.catalog_branches import availability_clause, selected_branch
    query = restrict_workspaces(query, SRMProduct, db, current_user)
    query = query.filter(availability_clause(SRMProduct, selected_branch(current_user)))
    rows = []
    for product in query.order_by(SRMProduct.sku, SRMProduct.id).all():
        # Retain existing warehouse stock when tracking is later disabled.
        if not product.track_inventory and product.id not in values:
            continue
        valuation = values.get(product.id, {})
        quantity = _decimal(valuation.get("current_quantity"))
        level, minimum = _decimal(product.reorder_level), _decimal(product.min_stock)
        threshold = level if level > 0 else minimum if minimum > 0 else Decimal("0")
        rows.append({"id": product.id, "sku": product.sku, "item_name": product.item_name,
                     "current_quantity": float(quantity), "stock_value": valuation.get("stock_value", 0.0),
                     "currency": srm_inventory_currency(product),
                     "reorder_level": float(level), "min_stock": float(minimum), "reorder_threshold": float(threshold),
                     "is_low_stock": threshold > 0 and quantity <= threshold,
                     "reserved_quantity": None, "available_quantity": None})
    return rows


from app.shared.inventory_reporting import InventoryReportFilters, inventory_report_response


@router.get("/inventory/reports")
def srm_inventory_reports(export_format: str | None = Query(None, pattern="^(xlsx|pdf)$"), filters: InventoryReportFilters = Depends(), db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    return inventory_report_response(db, current_user, "srm", filters, export_format)


@router.get("/inventory/reports/stock-summary")
def srm_inventory_stock_summary(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    rows = srm_inventory_summary_rows(db, current_user)
    return {"items": rows, "total": len(rows), "quantity_basis": "scoped_sales_warehouse_on_hand"}


@router.get("/inventory/reports/reorder")
def srm_inventory_reorder(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    rows = [row for row in srm_inventory_summary_rows(db, current_user) if row["is_low_stock"]]
    return {"items": rows, "total": len(rows), "quantity_basis": "scoped_sales_warehouse_on_hand"}


def srm_inventory_activity_rows(db: Session, current_user: User) -> list[dict]:
    org_id = _org(current_user)
    issue_types = ["stock_out", "delivery_note", "sales_order_issue", "pos_sale"]
    issued = func.sum(case((and_(SRMInventoryMovement.movement_type.in_(issue_types), SRMInventoryMovement.quantity_out > 0), SRMInventoryMovement.quantity_out), else_=0))
    query = (db.query(SRMProduct, func.max(SRMInventoryMovement.movement_date), issued)
        .outerjoin(SRMInventoryMovement, and_(SRMInventoryMovement.product_id == SRMProduct.id, SRMInventoryMovement.organization_id == org_id))
        .filter(SRMProduct.organization_id == org_id, SRMProduct.deleted_at.is_(None), SRMProduct.product_type.notin_(["service", "membership", "subscription", "bundle"])))
    from app.shared.catalog import restrict_workspaces
    from app.shared.catalog_branches import availability_clause, selected_branch
    query = restrict_workspaces(query, SRMProduct, db, current_user)
    query = query.filter(availability_clause(SRMProduct, selected_branch(current_user)))
    today = date.today()
    rows = []
    for product, last_date, quantity_out in query.group_by(SRMProduct.id).order_by(SRMProduct.sku, SRMProduct.id).all():
        quantity = _decimal(quantity_out)
        rows.append({"id": product.id, "sku": product.sku, "item_name": product.item_name,
                     "last_movement_date": last_date.isoformat() if last_date else None,
                     "age_days": (today - last_date).days if last_date else None,
                     "quantity_out": float(quantity),
                     "movement_class": "fast" if quantity >= 10 else "slow" if quantity > 0 else "non_moving"})
    return rows


@router.get("/inventory/reports/stock-aging")
def srm_inventory_stock_aging(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    rows = srm_inventory_activity_rows(db, current_user)
    return {"items": rows, "total": len(rows), "as_of": date.today().isoformat(), "age_basis": "days_since_last_recorded_movement"}


@router.get("/inventory/reports/dead-stock")
def srm_inventory_dead_stock(days: int = Query(90, ge=1, le=36500), db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    rows = [row for row in srm_inventory_activity_rows(db, current_user) if row["age_days"] is None or row["age_days"] >= days]
    return {"items": rows, "total": len(rows), "threshold_days": days, "as_of": date.today().isoformat(), "age_basis": "days_since_last_recorded_movement"}


@router.get("/inventory/reports/fast-slow-moving")
def srm_inventory_fast_slow_moving(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    rows = sorted(srm_inventory_activity_rows(db, current_user), key=lambda row: (-row["quantity_out"], row["sku"], row["id"]))
    return {"items": rows, "total": len(rows), "as_of": date.today().isoformat(), "fast_threshold": 10, "classification_basis": "all_recorded_delivery_and_stock_issues"}


@router.get("/inventory/items/{product_id}")
def get_srm_product(product_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    product = _product_or_404(db, org_id, product_id)
    from app.shared.catalog import metadata, workspace_access
    detail = metadata(db, "service" if product.product_type == "service" else "product", product.id)
    workspace_access(db, current_user, detail.workspace_id if detail else None)
    movements = db.query(SRMInventoryMovement).filter(SRMInventoryMovement.organization_id == org_id, SRMInventoryMovement.product_id == product.id).order_by(SRMInventoryMovement.id.desc()).limit(25).all()
    balances = db.query(SRMInventoryBalance).filter(SRMInventoryBalance.organization_id == org_id, SRMInventoryBalance.product_id == product.id).all()
    warehouse_ids = {row.warehouse_id for row in (*movements, *balances)}
    warehouses = {}
    if warehouse_ids:
        warehouses = dict(db.query(SRMWarehouse.id, SRMWarehouse.warehouse_name).filter(
            SRMWarehouse.organization_id == org_id, SRMWarehouse.id.in_(warehouse_ids),
        ).all())
    stock_value = sum(
        (_warehouse_stock_value(row) for row in balances if row.warehouse_id in warehouses),
        Decimal("0"),
    )
    return {
        **_product_payload(product),
        "stock_value": float(stock_value),
        "currency": srm_inventory_currency(product),
        "ledger": [{**_serialize(row), "warehouse_name": warehouses.get(row.warehouse_id)} for row in movements],
        "balances": [{**_serialize(row), "warehouse_name": warehouses.get(row.warehouse_id)} for row in balances],
    }


@router.put("/inventory/items/{product_id}")
def update_srm_product(product_id: int, data: SRMProductUpdate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
                       offline_operation: UUID | None = Header(None, alias="X-Offline-Operation")):
    if isinstance(offline_operation, UUID):
        from app.shared.offline_operations import perform_offline_operation
        return perform_offline_operation(
            db, current_user, offline_operation, ("update_inventory_product", _org(current_user), product_id),
            data.model_dump(mode="json", exclude_unset=True),
            lambda: _update_inventory_product(db, current_user, product_id, data),
            lambda _: _inventory_product_for_edit(db, current_user, product_id),
        )
    result = _update_inventory_product(db, current_user, product_id, data)
    db.commit()
    return result


def _inventory_product_for_edit(db, actor, product_id, *, lock=False):
    from app.shared.catalog import metadata, workspace_access
    from app.shared.catalog_branches import is_available, selected_branch

    product = _product_or_404(db, _org(actor), product_id, lock=lock)
    if not is_available(product, selected_branch(actor)):
        raise HTTPException(403, "This offering cannot be edited from a branch where it is unavailable")
    kind = "service" if product.product_type == "service" else "product"
    detail = metadata(db, kind, product.id)
    workspace_access(db, actor, detail.workspace_id if detail else None, True)
    return product, kind, detail


def _update_inventory_product(db, current_user, product_id, data):
    patch = data.model_dump(exclude_unset=True)
    check_version = "expected_updated_at" in patch
    expected_updated_at = patch.pop("expected_updated_at", None)
    classification = {'product_type', 'track_inventory', 'batch_tracking', 'expiry_tracking', 'serial_tracking'}
    if classification.intersection(patch):
        from app.apps.srm.services.commercial import lock_tenant
        lock_tenant(db, current_user)
    org_id = _org(current_user)
    product, kind, detail = _inventory_product_for_edit(db, current_user, product_id, lock=check_version)
    before = _product_payload(product)
    if check_version and product.updated_at != expected_updated_at:
        raise HTTPException(409, "Product changed since it was saved. Refresh before editing.")
    if any(key in patch and patch[key] != getattr(product, key) for key in classification):
        _require_quantity_only_inventory(db, org_id, product)
    if data.product_type is not None and (data.product_type == "service") != (kind == "service") and detail:
        raise HTTPException(422, "An item's catalog type cannot be changed")
    for key, value in patch.items():
        if key == "metadata_json":
            value = {name: entry for name, entry in (value or {}).items() if name != "catalog_branches"}
        setattr(product, key, {**(product.metadata_json or {}), **(value or {})} if key == "metadata_json" else value)
    if detail:
        detail.version += 1
    if not product.mrp:
        product.mrp = product.sales_rate
    _audit(db, current_user, "product", product.id, "UPDATE", before, _product_payload(product))
    try:
        db.flush()
    except IntegrityError as error:
        if "barcode" in patch and (
            getattr(getattr(error.orig, "diag", None), "constraint_name", None) == "uq_srm_product_org_barcode"
            or "srm_products.organization_id, srm_products.barcode" in str(error.orig)
        ):
            raise HTTPException(409, "SRM product barcode already exists") from error
        raise
    db.refresh(product)
    return _product_payload(product)


@router.post("/inventory/opening-stock", status_code=201)
def create_srm_opening_stock(data: SRMOpeningStockCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _create_opening_stock(data, db, current_user)


@router.post("/inventory/opening-stock/offline-create", status_code=201)
def create_srm_opening_stock_with_receipt(
    data: SRMOpeningStockCreate,
    offline_operation: UUID = Header(alias="X-Offline-Operation"),
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
):
    from app.access.service import check_background_access
    from app.shared.offline_operations import perform_offline_operation

    check_background_access(db, current_user, "srm", "create")

    def check_replay(receipt):
        movement = db.get(SRMInventoryMovement, receipt["movement"]["id"])
        if movement is None or movement.organization_id != _org(current_user):
            raise HTTPException(status_code=404, detail="Opening stock movement not found")

    return perform_offline_operation(
        db, current_user, offline_operation, ("create_opening_stock", _org(current_user)),
        data.model_dump(mode="json"),
        lambda: _create_opening_stock(data, db, current_user, commit=False),
        check_replay,
    )


def _create_opening_stock(data: SRMOpeningStockCreate, db: Session, current_user: User, *, commit=True):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    org_id = _org(current_user)
    product = _product_or_404(db, org_id, data.product_id)
    _require_quantity_only_inventory(db, org_id, product)
    warehouse = _warehouse_or_404(db, org_id, data.warehouse_id)
    movement = SRMInventoryMovement(
        organization_id=org_id,
        movement_number=_next_number(db, SRMInventoryMovement, "INV", "movement_number", org_id, actor=current_user),
        movement_type="opening_stock",
        movement_date=data.movement_date or date.today(),
        product_id=product.id,
        warehouse_id=warehouse.id,
        quantity_in=data.quantity,
        rate=data.rate,
        value=_decimal(data.quantity) * _decimal(data.rate),
        reference_number=data.reference_number,
        notes=data.notes,
        created_by=current_user.id,
    )
    balance = db.query(SRMInventoryBalance).filter(SRMInventoryBalance.organization_id == org_id, SRMInventoryBalance.product_id == product.id, SRMInventoryBalance.warehouse_id == warehouse.id).first()
    if not balance:
        balance = SRMInventoryBalance(organization_id=org_id, product_id=product.id, warehouse_id=warehouse.id, quantity=0, average_cost=data.rate)
        db.add(balance)
        db.flush()
    previous_value = _decimal(balance.quantity) * _decimal(balance.average_cost)
    balance.quantity = _decimal(balance.quantity) + _decimal(data.quantity)
    balance.average_cost = ((previous_value + _decimal(data.quantity) * _decimal(data.rate)) / _decimal(balance.quantity)).quantize(Decimal("0.0001")) if balance.quantity else data.rate
    db.add(movement)
    db.flush()
    _refresh_product_quantity(db, product, actor=current_user, source_movement=movement)
    if data.rate:
        product.average_cost = data.rate
    _audit(db, current_user, "inventory_movement", movement.id, "OPENING_STOCK", None, _serialize(movement))
    if commit:
        db.commit()
    else:
        db.flush()
    db.refresh(movement)
    db.refresh(product)
    return {"movement": _serialize(movement), "product": _product_payload(product), "balance": _serialize(balance)}


@router.post("/inventory/stock-movements", status_code=201)
def create_srm_stock_movement(
    data: SRMStockMovementCreate,
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
):
    return _create_stock_movement(data, db, current_user)


@router.post("/inventory/stock-movements/offline-create", status_code=201)
def create_srm_stock_movement_with_receipt(
    data: SRMStockMovementCreate,
    offline_operation: UUID = Header(alias="X-Offline-Operation"),
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
):
    return _create_stock_movement(data, db, current_user, offline_operation)


def _create_stock_movement(data, db, current_user, offline_operation=None):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    org_id = _org(current_user)
    movement_type = data.movement_type or "stock_in"
    if movement_type not in {"stock_in", "stock_out", "purchase_receipt", "delivery_note"}:
        raise HTTPException(status_code=400, detail="Unsupported stock movement type")
    product = _product_or_404(db, org_id, data.product_id)
    warehouse = _warehouse_or_404(db, org_id, data.warehouse_id)
    quantity_in = data.quantity if movement_type in {"stock_in", "purchase_receipt"} else Decimal("0")
    quantity_out = data.quantity if movement_type in {"stock_out", "delivery_note"} else Decimal("0")
    def record():
        movement = _post_stock_movement(
            db, org_id, product, warehouse.id, movement_type, quantity_in,
            quantity_out, data.rate, data.movement_date or date.today(),
            data.reference_number, data.notes, current_user,
        )
        _audit(db, current_user, "inventory_movement", movement.id, movement_type.upper(), None, _serialize(movement))
        db.flush()
        db.refresh(product)
        return {"movement": _serialize(movement), "product": _product_payload(product)}

    if isinstance(offline_operation, UUID):
        from app.access.service import check_background_access
        from app.shared.offline_operations import perform_offline_operation

        check_background_access(db, current_user, "srm", "create")

        def check_replay(receipt):
            movement = db.get(SRMInventoryMovement, receipt["movement"]["id"])
            if movement is None or movement.organization_id != org_id:
                raise HTTPException(404, "Stock movement not found")

        return perform_offline_operation(
            db, current_user, offline_operation, ("create_stock_movement", org_id),
            data.model_dump(mode="json"), record, check_replay,
        )
    result = record()
    db.commit()
    return result


@router.post("/inventory/stock-transfers", status_code=201)
def create_srm_stock_transfer(
    data: SRMStockTransferCreate,
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
):
    return _create_stock_transfer(data, db, current_user)


@router.post("/inventory/stock-transfers/offline-create", status_code=201)
def create_srm_stock_transfer_with_receipt(
    data: SRMStockTransferCreate,
    offline_operation: UUID = Header(alias="X-Offline-Operation"),
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
):
    from app.access.service import check_background_access
    from app.shared.offline_operations import perform_offline_operation

    check_background_access(db, current_user, "srm", "create")

    def check_replay(receipt):
        for row in receipt["movements"]:
            movement = db.get(SRMInventoryMovement, row["id"])
            if movement is None or movement.organization_id != _org(current_user):
                raise HTTPException(status_code=404, detail="Stock transfer not found")

    return perform_offline_operation(
        db, current_user, offline_operation, ("create_stock_transfer", _org(current_user)),
        data.model_dump(mode="json"),
        lambda: _create_stock_transfer(data, db, current_user, commit=False),
        check_replay,
    )


def _create_stock_transfer(data: SRMStockTransferCreate, db: Session, current_user: User, *, commit=True):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    org_id = _org(current_user)
    if data.from_warehouse_id == data.to_warehouse_id:
        raise HTTPException(status_code=400, detail="Transfer warehouses must be different")
    product = _product_or_404(db, org_id, data.product_id)
    from_warehouse = _warehouse_or_404(db, org_id, data.from_warehouse_id)
    to_warehouse = _warehouse_or_404(db, org_id, data.to_warehouse_id)
    movement_date = data.movement_date or date.today()
    ref = data.reference_number or _next_number(db, SRMInventoryMovement, "TRF", "movement_number", org_id, actor=current_user)
    out_movement = _post_stock_movement(db, org_id, product, from_warehouse.id, "stock_transfer_out", Decimal("0"), data.quantity, data.rate, movement_date, ref, data.notes, current_user)
    in_movement = _post_stock_movement(db, org_id, product, to_warehouse.id, "stock_transfer_in", data.quantity, Decimal("0"), _decimal(out_movement.rate), movement_date, ref, data.notes, current_user)
    _audit(db, current_user, "inventory_transfer", out_movement.id, "TRANSFER_OUT", None, _serialize(out_movement))
    _audit(db, current_user, "inventory_transfer", in_movement.id, "TRANSFER_IN", None, _serialize(in_movement))
    if commit:
        db.commit()
    else:
        db.flush()
    db.refresh(product)
    return {"reference_number": ref, "movements": [_serialize(out_movement), _serialize(in_movement)], "product": _product_payload(product)}


@router.post("/inventory/stock-adjustments", status_code=201)
def create_srm_stock_adjustment(data: SRMStockAdjustmentCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _create_stock_adjustment(data, db, current_user)


@router.post("/inventory/stock-adjustments/offline-create", status_code=201)
def create_srm_stock_adjustment_with_receipt(
    data: SRMStockAdjustmentCreate,
    offline_operation: UUID = Header(alias="X-Offline-Operation"),
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
):
    from app.access.service import check_background_access
    from app.shared.offline_operations import perform_offline_operation

    check_background_access(db, current_user, "srm", "create")
    if not (data.reason or "").strip():
        raise HTTPException(status_code=422, detail="Enter an adjustment reason")

    def check_replay(receipt):
        movement = db.get(SRMInventoryMovement, receipt["movement"]["id"])
        if movement is None or movement.organization_id != _org(current_user):
            raise HTTPException(status_code=404, detail="Stock adjustment not found")

    return perform_offline_operation(
        db, current_user, offline_operation, ("create_stock_adjustment", _org(current_user)),
        data.model_dump(mode="json"),
        lambda: _create_stock_adjustment(data, db, current_user, commit=False),
        check_replay,
    )


def _create_stock_adjustment(data: SRMStockAdjustmentCreate, db: Session, current_user: User, *, commit=True):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    org_id = _org(current_user)
    if _decimal(data.quantity_in) > 0 and _decimal(data.quantity_out) > 0:
        raise HTTPException(status_code=400, detail="Use either quantity_in or quantity_out for one adjustment")
    product = _product_or_404(db, org_id, data.product_id)
    warehouse = _warehouse_or_404(db, org_id, data.warehouse_id)
    movement_type = "stock_adjustment_in" if _decimal(data.quantity_in) > 0 else "stock_adjustment_out"
    movement = _post_stock_movement(
        db,
        org_id,
        product,
        warehouse.id,
        movement_type,
        data.quantity_in,
        data.quantity_out,
        data.rate,
        data.movement_date or date.today(),
        data.reference_number,
        data.notes or data.reason,
        current_user,
    )
    _audit(db, current_user, "inventory_adjustment", movement.id, movement_type.upper(), None, _serialize(movement))
    if commit:
        db.commit()
    else:
        db.flush()
    db.refresh(product)
    return {"movement": _serialize(movement), "product": _product_payload(product)}


@router.get("/inventory/batches")
def list_inventory_batches(product_id: int | None = None, status: str | None = None, search: str = Query("", max_length=180), page: int = Query(1, ge=1), per_page: int = Query(200, ge=1, le=200), db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    query = db.query(SRMInventoryBatch).options(
        selectinload(SRMInventoryBatch.product).selectinload(SRMProduct.category),
        selectinload(SRMInventoryBatch.product).selectinload(SRMProduct.default_warehouse),
        selectinload(SRMInventoryBatch.warehouse),
    ).filter(SRMInventoryBatch.organization_id == org_id)
    if product_id:
        query = query.filter(SRMInventoryBatch.product_id == product_id)
    if status:
        query = query.filter(SRMInventoryBatch.status == status)
    if search:
        escaped = search.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
        query = query.filter(SRMInventoryBatch.batch_number.ilike(f"%{escaped}%", escape="\\"))
    total = query.count()
    rows = query.order_by(
        case((SRMInventoryBatch.expiry_date.is_(None), 1), else_=0),
        SRMInventoryBatch.expiry_date.asc(),
        SRMInventoryBatch.id.desc(),
    ).offset((page - 1) * per_page).limit(per_page).all()
    counts = dict(db.query(SRMSerialNumber.batch_id, func.count(SRMSerialNumber.id)).filter(
        SRMSerialNumber.organization_id == org_id,
        SRMSerialNumber.batch_id.in_([row.id for row in rows]),
    ).group_by(SRMSerialNumber.batch_id).all()) if rows else {}
    return {"items": [_batch_payload(row, counts.get(row.id, 0)) for row in rows], "total": total, "page": page, "per_page": per_page, "has_more": page * per_page < total}


@router.post("/inventory/batches", status_code=201)
def create_inventory_batch(data: SRMInventoryBatchCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    product = _product_or_404(db, org_id, data.product_id)
    warehouse_id = data.warehouse_id or product.default_warehouse_id
    warehouse = _warehouse_or_404(db, org_id, warehouse_id) if warehouse_id else None
    if data.expiry_date and data.manufacture_date and data.expiry_date < data.manufacture_date:
        raise HTTPException(status_code=400, detail="Expiry date cannot be before manufacture date")
    if _decimal(data.quantity) < 0:
        raise HTTPException(status_code=400, detail="Batch quantity cannot be negative")
    if db.query(SRMInventoryBatch).filter(SRMInventoryBatch.organization_id == org_id, SRMInventoryBatch.product_id == product.id, SRMInventoryBatch.batch_number == data.batch_number).first():
        raise HTTPException(status_code=409, detail="Batch number already exists for this product")
    available = data.available_quantity if data.available_quantity is not None else data.quantity
    if _decimal(available) < 0 or _decimal(available) > _decimal(data.quantity):
        raise HTTPException(status_code=400, detail="Available quantity must be between zero and batch quantity")
    batch = SRMInventoryBatch(
        organization_id=org_id,
        product_id=product.id,
        warehouse_id=warehouse.id if warehouse else None,
        batch_number=data.batch_number,
        manufacture_date=data.manufacture_date,
        expiry_date=data.expiry_date,
        received_date=data.received_date or date.today(),
        quantity=data.quantity,
        available_quantity=available,
        unit_cost=data.unit_cost,
        status=data.status,
        notes=data.notes,
        metadata_json=data.metadata_json,
        created_by=current_user.id,
    )
    product.batch_tracking = True
    if data.expiry_date:
        product.expiry_tracking = True
    db.add(batch)
    db.flush()
    _audit(db, current_user, "inventory_batch", batch.id, "created", None, _batch_payload(batch))
    db.commit()
    db.refresh(batch)
    return _batch_payload(batch)


@router.get("/inventory/batches/{batch_id}")
def get_inventory_batch(batch_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    batch = db.query(SRMInventoryBatch).filter(SRMInventoryBatch.organization_id == _org(current_user), SRMInventoryBatch.id == batch_id).first()
    if not batch:
        raise HTTPException(status_code=404, detail="Batch not found")
    return _batch_payload(batch) | {"serials": [_serial_payload(row) for row in batch.serials]}


@router.get("/inventory/serial-numbers")
def list_serial_numbers(product_id: int | None = None, status: str | None = None, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    query = db.query(SRMSerialNumber).filter(SRMSerialNumber.organization_id == org_id)
    if product_id:
        query = query.filter(SRMSerialNumber.product_id == product_id)
    if status:
        query = query.filter(SRMSerialNumber.status == status)
    rows = query.order_by(SRMSerialNumber.id.desc()).limit(300).all()
    rows_statistics_total = count_rows_before_page(query.order_by(SRMSerialNumber.id.desc()).limit(300))
    return {"items": [_serial_payload(row) for row in rows], "total": rows_statistics_total}


@router.post("/inventory/serial-numbers", status_code=201)
def create_serial_number(data: SRMSerialNumberCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    product = _product_or_404(db, org_id, data.product_id)
    batch = None
    if data.batch_id:
        batch = db.query(SRMInventoryBatch).filter(SRMInventoryBatch.organization_id == org_id, SRMInventoryBatch.id == data.batch_id).first()
        if not batch:
            raise HTTPException(status_code=404, detail="Batch not found")
        if batch.product_id != product.id:
            raise HTTPException(status_code=400, detail="Serial batch must belong to the same product")
    warehouse_id = data.warehouse_id or (batch.warehouse_id if batch else None) or product.default_warehouse_id
    warehouse = _warehouse_or_404(db, org_id, warehouse_id) if warehouse_id else None
    if db.query(SRMSerialNumber).filter(SRMSerialNumber.organization_id == org_id, SRMSerialNumber.serial_number == data.serial_number).first():
        raise HTTPException(status_code=409, detail="Serial number already exists")
    serial = SRMSerialNumber(
        organization_id=org_id,
        product_id=product.id,
        warehouse_id=warehouse.id if warehouse else None,
        batch_id=batch.id if batch else None,
        serial_number=data.serial_number,
        status=data.status,
        received_date=data.received_date or date.today(),
        reference_number=data.reference_number,
        metadata_json=data.metadata_json,
        created_by=current_user.id,
    )
    product.serial_tracking = True
    db.add(serial)
    db.flush()
    _audit(db, current_user, "serial_number", serial.id, "created", None, _serial_payload(serial))
    db.commit()
    db.refresh(serial)
    return _serial_payload(serial)


@router.get("/inventory/manufacturing/bom")
def list_boms(search: str = Query("", max_length=180), page: int = Query(1, ge=1), per_page: int = Query(100, ge=1, le=100), db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    query = db.query(SRMBillOfMaterial).filter(SRMBillOfMaterial.organization_id == _org(current_user), SRMBillOfMaterial.deleted_at.is_(None))
    if search:
        escaped = search.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
        pattern = f"%{escaped}%"
        query = query.filter(SRMBillOfMaterial.bom_number.ilike(pattern, escape="\\") | SRMBillOfMaterial.bom_name.ilike(pattern, escape="\\"))
    total = query.count()
    rows = query.order_by(SRMBillOfMaterial.id.desc()).offset((page - 1) * per_page).limit(per_page).all()
    return {"items": [_bom_payload(row) for row in rows], "total": total, "page": page, "per_page": per_page, "has_more": page * per_page < total}


@router.post("/inventory/manufacturing/bom", status_code=201)
def create_bom(
    data: SRMBillOfMaterialCreate,
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
    offline_operation: UUID | None = Header(None, alias="X-Offline-Operation"),
):
    if isinstance(offline_operation, UUID):
        from app.access.service import check_background_access
        from app.shared.offline_operations import perform_offline_operation

        check_background_access(db, current_user, "srm", "create")
        return perform_offline_operation(
            db, current_user, offline_operation, ("create_bom", _org(current_user)),
            data.model_dump(mode="json"),
            lambda: _create_bom(data, db, current_user, commit=False),
            lambda receipt: get_bom(receipt["id"], db, current_user),
        )
    return _create_bom(data, db, current_user)


def _create_bom(data: SRMBillOfMaterialCreate, db: Session, current_user: User, *, commit: bool = True):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    org_id = _org(current_user)
    if not data.components:
        raise HTTPException(status_code=400, detail="BOM components are required")
    if _decimal(data.output_quantity) <= 0:
        raise HTTPException(status_code=400, detail="BOM output quantity must be greater than zero")
    finished = _product_or_404(db, org_id, data.finished_product_id)
    bom_number = data.bom_number or _next_number(db, SRMBillOfMaterial, "BOM", "bom_number", org_id, actor=current_user)
    if db.query(SRMBillOfMaterial).filter(SRMBillOfMaterial.organization_id == org_id, SRMBillOfMaterial.bom_number == bom_number, SRMBillOfMaterial.deleted_at.is_(None)).first():
        raise HTTPException(status_code=409, detail="BOM number already exists")
    bom = SRMBillOfMaterial(
        organization_id=org_id,
        bom_number=bom_number,
        bom_name=data.bom_name,
        finished_product_id=finished.id,
        output_quantity=data.output_quantity,
        status=data.status,
        notes=data.notes,
        metadata_json=data.metadata_json,
        created_by=current_user.id,
    )
    db.add(bom)
    db.flush()
    for component_data in data.components:
        component_product = _product_or_404(db, org_id, component_data.component_product_id)
        if component_product.id == finished.id:
            raise HTTPException(status_code=400, detail="Finished product cannot also be a component")
        if _decimal(component_data.quantity) <= 0:
            raise HTTPException(status_code=400, detail="Component quantity must be greater than zero")
        warehouse_id = component_data.warehouse_id or component_product.default_warehouse_id
        if warehouse_id is not None:
            _warehouse_or_404(db, org_id, warehouse_id)
        line_total = component_data.line_total if component_data.line_total is not None else _decimal(component_data.quantity) * _decimal(component_data.unit_cost or component_product.average_cost or component_product.purchase_rate or 0)
        component = SRMBOMComponent(
            bom_id=bom.id,
            component_product_id=component_product.id,
            warehouse_id=warehouse_id,
            quantity=component_data.quantity,
            scrap_percent=component_data.scrap_percent,
            unit_cost=component_data.unit_cost or component_product.average_cost or component_product.purchase_rate or 0,
            line_total=line_total,
            metadata_json=component_data.metadata_json,
        )
        db.add(component)
    db.flush()
    _audit(db, current_user, "bill_of_material", bom.id, "created", None, _bom_payload(bom))
    if commit:
        db.commit()
        db.refresh(bom)
    return _bom_payload(bom)


@router.get("/inventory/manufacturing/bom/{bom_id}")
def get_bom(bom_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    bom = db.query(SRMBillOfMaterial).filter(SRMBillOfMaterial.organization_id == _org(current_user), SRMBillOfMaterial.id == bom_id, SRMBillOfMaterial.deleted_at.is_(None)).first()
    if not bom:
        raise HTTPException(status_code=404, detail="BOM not found")
    return _bom_payload(bom)


@router.get("/inventory/manufacturing/orders")
def list_production_orders(search: str = Query("", max_length=180), page: int = Query(1, ge=1), per_page: int = Query(100, ge=1, le=100), open_only: bool = False, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    query = db.query(SRMProductionOrder).filter(SRMProductionOrder.organization_id == _org(current_user))
    if open_only:
        query = query.filter(SRMProductionOrder.status.in_(["planned", "partially_completed"]))
    if search:
        escaped = search.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
        query = query.filter(SRMProductionOrder.production_number.ilike(f"%{escaped}%", escape="\\"))
    total = query.count()
    rows = query.order_by(SRMProductionOrder.id.desc()).offset((page - 1) * per_page).limit(per_page).all()
    return {"items": [_production_order_payload(row) for row in rows], "total": total, "page": page, "per_page": per_page, "has_more": page * per_page < total}


@router.post("/inventory/manufacturing/orders", status_code=201)
def create_production_order(
    data: SRMProductionOrderCreate,
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
    offline_operation: UUID | None = Header(None, alias="X-Offline-Operation"),
):
    if isinstance(offline_operation, UUID):
        from app.access.service import check_background_access
        from app.shared.offline_operations import perform_offline_operation

        check_background_access(db, current_user, "srm", "create")
        org_id = _org(current_user)

        def verify_order(receipt):
            if not db.query(SRMProductionOrder.id).filter_by(
                id=receipt["id"], organization_id=org_id,
            ).first():
                raise HTTPException(status_code=404, detail="Production order not found")

        return perform_offline_operation(
            db, current_user, offline_operation, ("create_production_order", org_id),
            data.model_dump(mode="json"),
            lambda: _create_production_order(data, db, current_user, commit=False),
            verify_order,
        )
    return _create_production_order(data, db, current_user)


def _create_production_order(data: SRMProductionOrderCreate, db: Session, current_user: User, *, commit: bool = True):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    org_id = _org(current_user)
    bom = db.query(SRMBillOfMaterial).filter(SRMBillOfMaterial.organization_id == org_id, SRMBillOfMaterial.id == data.bom_id, SRMBillOfMaterial.deleted_at.is_(None)).first()
    if not bom:
        raise HTTPException(status_code=404, detail="BOM not found")
    if _decimal(data.planned_quantity) <= 0:
        raise HTTPException(status_code=400, detail="Planned quantity must be greater than zero")
    warehouse_id = data.warehouse_id or bom.finished_product.default_warehouse_id
    if warehouse_id is not None:
        _warehouse_or_404(db, org_id, warehouse_id)
    production_number = data.production_number or _next_number(db, SRMProductionOrder, "MFG", "production_number", org_id, actor=current_user)
    if db.query(SRMProductionOrder).filter(SRMProductionOrder.organization_id == org_id, SRMProductionOrder.production_number == production_number).first():
        raise HTTPException(status_code=409, detail="Production order number already exists")
    order = SRMProductionOrder(
        organization_id=org_id,
        production_number=production_number,
        bom_id=bom.id,
        finished_product_id=bom.finished_product_id,
        warehouse_id=warehouse_id,
        planned_quantity=data.planned_quantity,
        order_date=data.order_date or date.today(),
        notes=data.notes,
        metadata_json=data.metadata_json,
        created_by=current_user.id,
    )
    db.add(order)
    db.flush()
    _audit(db, current_user, "production_order", order.id, "created", None, _production_order_payload(order))
    if commit:
        db.commit()
        db.refresh(order)
    return _production_order_payload(order)


@router.post("/inventory/manufacturing/orders/{order_id}/post")
def post_production_order(
    order_id: int,
    data: SRMProductionPostRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
    offline_operation: UUID | None = Header(None, alias="X-Offline-Operation"),
):
    if isinstance(offline_operation, UUID):
        from app.access.service import check_background_access
        from app.shared.offline_operations import perform_offline_operation

        check_background_access(db, current_user, "srm", "create")
        org_id = _org(current_user)

        def current_order():
            order = db.query(SRMProductionOrder).filter_by(
                id=order_id, organization_id=org_id,
            ).first()
            if not order:
                raise HTTPException(status_code=404, detail="Production order not found")
            return order

        result = perform_offline_operation(
            db, current_user, offline_operation, ("post_production_order", org_id, order_id),
            data.model_dump(mode="json"),
            lambda: _post_production_order(order_id, data, db, current_user, commit=False),
            lambda _: current_order(),
        )
        return {**result, "production_order": _production_order_payload(current_order())}
    return _post_production_order(order_id, data, db, current_user)


def _post_production_order(order_id: int, data: SRMProductionPostRequest, db: Session, current_user: User, *, commit: bool = True):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    order = db.query(SRMProductionOrder).filter(SRMProductionOrder.organization_id == _org(current_user), SRMProductionOrder.id == order_id).with_for_update(of=SRMProductionOrder).first()
    if not order:
        raise HTTPException(status_code=404, detail="Production order not found")
    status = (order.status or "").lower()
    if status == "completed":
        raise HTTPException(status_code=409, detail="Production order is already completed")
    if status not in {"planned", "partially_completed"}:
        raise HTTPException(status_code=409, detail="Production order is not open for completion")
    completed_quantity = data.completed_quantity if data.completed_quantity is not None else (_decimal(order.planned_quantity) - _decimal(order.completed_quantity))
    movements = _post_production_inventory(db, order, completed_quantity, data.warehouse_id, current_user)
    _audit(db, current_user, "production_order", order.id, "posted", None, _production_order_payload(order))
    for movement in movements:
        _audit(db, current_user, "inventory_movement", movement.id, movement.movement_type.upper(), None, _serialize(movement))
    if commit:
        db.commit()
        db.refresh(order)
    return {"production_order": _production_order_payload(order), "movements": [_serialize(row) for row in movements]}


@router.get("/procurement/purchase-orders")
def list_purchase_orders(search: str | None = Query(default=None, max_length=220), page: int = Query(default=1, ge=1), per_page: int = Query(default=100, ge=1, le=100), receivable_only: bool = False, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    query = db.query(SRMPurchaseOrder).filter(SRMPurchaseOrder.organization_id == _org(current_user), SRMPurchaseOrder.deleted_at.is_(None))
    if receivable_only:
        query = query.filter(SRMPurchaseOrder.status.in_(["ordered", "partially_received"]))
    if search and search.strip():
        escaped = search.strip().lower().replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
        pattern = f"%{escaped}%"
        query = query.filter(func.lower(SRMPurchaseOrder.po_number).like(pattern, escape="\\") | func.lower(SRMPurchaseOrder.vendor_name).like(pattern, escape="\\"))
    total = query.count()
    rows = query.options(selectinload(SRMPurchaseOrder.lines)).order_by(SRMPurchaseOrder.id.desc()).offset((page - 1) * per_page).limit(per_page).all()
    return {"items": [_purchase_order_payload(row) for row in rows], "total": total, "page": page, "per_page": per_page, "has_more": page * per_page < total}


@router.post("/procurement/purchase-orders", status_code=201)
def create_purchase_order(data: SRMPurchaseOrderCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _save_purchase_order(data, db, current_user, draft=False)


@router.post("/procurement/purchase-orders/drafts", status_code=201)
def create_purchase_order_draft(data: SRMPurchaseOrderCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _save_purchase_order(data, db, current_user, draft=True)


@router.post("/procurement/purchase-orders/drafts/offline-create", status_code=201)
def create_purchase_order_draft_with_receipt(
    data: SRMPurchaseOrderCreate,
    offline_operation: UUID = Header(alias="X-Offline-Operation"),
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
):
    from app.access.service import check_background_access
    from app.apps.srm.services.commercial import lock_tenant
    from app.shared.offline_operations import perform_offline_operation

    check_background_access(db, current_user, "srm", "create")
    lock_tenant(db, current_user)
    org_id = _org(current_user)

    def apply():
        return _create_purchase_order(data, db, current_user, draft=True)

    def check_replay(receipt):
        existing = db.get(SRMPurchaseOrder, receipt["id"])
        if existing is None or existing.organization_id != org_id or existing.deleted_at is not None:
            raise HTTPException(404, "Purchase order not found")

    return perform_offline_operation(
        db,
        current_user,
        offline_operation,
        ("create_purchase_order_draft", org_id),
        data.model_dump(mode="json"),
        apply,
        check_replay,
    )


def _save_purchase_order(data: SRMPurchaseOrderCreate, db: Session, current_user: User, *, draft: bool):
    from app.apps.srm.services.commercial import lock_tenant

    lock_tenant(db, current_user)
    result = _create_purchase_order(data, db, current_user, draft=draft)
    db.commit()
    return result


def _create_purchase_order(data: SRMPurchaseOrderCreate, db: Session, current_user: User, *, draft: bool):
    org_id = _org(current_user)
    if not data.lines:
        raise HTTPException(status_code=400, detail="Purchase order lines are required")
    if data.po_number and db.query(SRMPurchaseOrder).filter(SRMPurchaseOrder.organization_id == org_id, SRMPurchaseOrder.po_number == data.po_number, SRMPurchaseOrder.deleted_at.is_(None)).first():
        raise HTTPException(status_code=409, detail="Purchase order number already exists")
    po = SRMPurchaseOrder(
        organization_id=org_id,
        po_number=data.po_number or _next_number(db, SRMPurchaseOrder, "PO", "po_number", org_id, actor=current_user),
        vendor_id=data.vendor_id,
        vendor_name=data.vendor_name,
        status="draft" if draft else "ordered",
        order_date=data.order_date or date.today(),
        expected_date=data.expected_date,
        notes=data.notes,
        metadata_json=data.metadata_json,
        created_by=current_user.id,
    )
    db.add(po)
    db.flush()
    subtotal = Decimal("0")
    tax = Decimal("0")
    total = Decimal("0")
    for line_data in data.lines:
        if _decimal(line_data.quantity) <= 0:
            raise HTTPException(status_code=400, detail="Purchase order quantity must be greater than zero")
        product = _product_or_404(db, org_id, line_data.product_id) if line_data.product_id is not None else None
        warehouse_id = line_data.warehouse_id if line_data.warehouse_id is not None else (product.default_warehouse_id if product else None)
        if warehouse_id is not None:
            _warehouse_or_404(db, org_id, warehouse_id)
        line_total = line_data.line_total if line_data.line_total is not None else _decimal(line_data.quantity) * _decimal(line_data.unit_price) + _decimal(line_data.tax_amount)
        line = SRMPurchaseOrderLine(
            purchase_order_id=po.id,
            product_id=line_data.product_id,
            warehouse_id=warehouse_id,
            item_code=line_data.item_code or (product.sku if product else None),
            description=line_data.description or (product.item_name if product else None),
            quantity=line_data.quantity,
            unit_price=line_data.unit_price,
            tax_amount=line_data.tax_amount,
            line_total=line_total,
            metadata_json=line_data.metadata_json,
        )
        db.add(line)
        subtotal += _decimal(line.quantity) * _decimal(line.unit_price)
        tax += _decimal(line.tax_amount)
        total += _decimal(line.line_total)
    po.subtotal = subtotal
    po.tax_amount = tax
    po.total_amount = total
    db.flush()
    db.refresh(po)
    _audit(db, current_user, "purchase_order", po.id, "created", None, _purchase_order_payload(po))
    return _purchase_order_payload(po)


@router.get("/procurement/purchase-orders/{po_id}")
def get_purchase_order(po_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    po = db.query(SRMPurchaseOrder).filter(SRMPurchaseOrder.organization_id == _org(current_user), SRMPurchaseOrder.id == po_id, SRMPurchaseOrder.deleted_at.is_(None)).first()
    if not po:
        raise HTTPException(status_code=404, detail="Purchase order not found")
    return _purchase_order_payload(po)


@router.get("/procurement/grn")
def list_goods_receipts(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    rows = (
        db.query(SRMGoodsReceipt)
        .options(selectinload(SRMGoodsReceipt.purchase_order), selectinload(SRMGoodsReceipt.lines))
        .filter(SRMGoodsReceipt.organization_id == _org(current_user))
        .order_by(SRMGoodsReceipt.id.desc())
        .limit(100)
        .all()
    )
    rows_statistics_total = count_rows_before_page(db.query(SRMGoodsReceipt).filter(SRMGoodsReceipt.organization_id == _org(current_user)).order_by(SRMGoodsReceipt.id.desc()).limit(100))
    return {"items": [_goods_receipt_payload(row) for row in rows], "total": rows_statistics_total}


@router.post("/procurement/grn", status_code=201)
def create_goods_receipt(data: SRMGoodsReceiptCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    org_id = _org(current_user)
    if not data.lines:
        raise HTTPException(status_code=400, detail="GRN lines are required")
    po = db.query(SRMPurchaseOrder).filter(SRMPurchaseOrder.organization_id == org_id, SRMPurchaseOrder.id == data.purchase_order_id, SRMPurchaseOrder.deleted_at.is_(None)).first() if data.purchase_order_id else None
    if data.purchase_order_id is not None and not po:
        raise HTTPException(status_code=404, detail="Purchase order not found")
    if po is not None and po.status not in {"ordered", "partially_received"}:
        raise HTTPException(status_code=409, detail="Only open purchase orders can receive goods")
    po_lines = {line.id: line for line in po.lines} if po else {}
    receipt = SRMGoodsReceipt(
        organization_id=org_id,
        grn_number=data.grn_number or _next_number(db, SRMGoodsReceipt, "GRN", "grn_number", org_id, actor=current_user),
        purchase_order_id=po.id if po else None,
        vendor_id=data.vendor_id or (po.vendor_id if po else None),
        vendor_name=data.vendor_name or (po.vendor_name if po else None),
        receipt_date=data.receipt_date or date.today(),
        reference_number=data.reference_number,
        notes=data.notes,
        metadata_json=data.metadata_json,
        created_by=current_user.id,
    )
    db.add(receipt)
    db.flush()
    subtotal = Decimal("0")
    tax = Decimal("0")
    total = Decimal("0")
    movements: list[SRMInventoryMovement] = []
    for line_data in data.lines:
        po_line = po_lines.get(line_data.purchase_order_line_id or 0)
        if line_data.purchase_order_line_id is not None and not po_line:
            raise HTTPException(status_code=422, detail="Choose a line from the selected purchase order")
        if po_line and line_data.product_id is not None and line_data.product_id != po_line.product_id:
            raise HTTPException(status_code=422, detail="Product must match the selected purchase order line")
        product_id = line_data.product_id if line_data.product_id is not None else (po_line.product_id if po_line else None)
        product = _product_or_404(db, org_id, product_id) if product_id is not None else None
        accepted = line_data.accepted_quantity if line_data.accepted_quantity is not None else line_data.quantity
        if _decimal(accepted) < 0 or _decimal(line_data.rejected_quantity) < 0:
            raise HTTPException(status_code=400, detail="GRN quantities cannot be negative")
        if _decimal(accepted) + _decimal(line_data.rejected_quantity) != _decimal(line_data.quantity):
            raise HTTPException(status_code=422, detail="Accepted and rejected quantities must add up to received quantity")
        if po_line:
            already_received = _received_quantity_for_po_line(db, po_line.id)
            if already_received + _decimal(accepted) > _decimal(po_line.quantity):
                raise HTTPException(status_code=409, detail=f"Received quantity exceeds ordered quantity for {po_line.description}")
        warehouse_id = line_data.warehouse_id if line_data.warehouse_id is not None else (po_line.warehouse_id if po_line else None) or (product.default_warehouse_id if product else None)
        if warehouse_id is not None:
            _warehouse_or_404(db, org_id, warehouse_id)
        line_total = line_data.line_total if line_data.line_total is not None else _decimal(accepted) * _decimal(line_data.unit_price or (po_line.unit_price if po_line else 0)) + _decimal(line_data.tax_amount)
        line = SRMGoodsReceiptLine(
            goods_receipt_id=receipt.id,
            purchase_order_line_id=po_line.id if po_line else None,
            product_id=product_id,
            warehouse_id=warehouse_id,
            item_code=line_data.item_code or (po_line.item_code if po_line else None) or (product.sku if product else None),
            description=line_data.description or (po_line.description if po_line else None) or (product.item_name if product else None),
            quantity=line_data.quantity,
            accepted_quantity=accepted,
            rejected_quantity=line_data.rejected_quantity,
            unit_price=line_data.unit_price or (po_line.unit_price if po_line else 0),
            tax_amount=line_data.tax_amount,
            line_total=line_total,
            metadata_json=line_data.metadata_json,
        )
        db.add(line)
        db.flush()
        movement = _stock_in_from_grn_line(db, receipt, line, current_user)
        if movement:
            movements.append(movement)
        subtotal += _decimal(line.accepted_quantity) * _decimal(line.unit_price)
        tax += _decimal(line.tax_amount)
        total += _decimal(line.line_total)
    receipt.subtotal = subtotal
    receipt.tax_amount = tax
    receipt.total_amount = total
    if po:
        _update_purchase_order_receipt_status(db, po)
    _audit(db, current_user, "goods_receipt", receipt.id, "posted", None, _goods_receipt_payload(receipt))
    for movement in movements:
        _audit(db, current_user, "inventory_movement", movement.id, "GRN_RECEIPT", None, _serialize(movement))
    db.commit()
    db.refresh(receipt)
    return _goods_receipt_payload(receipt)


@router.get("/procurement/grn/{grn_id}")
def get_goods_receipt(grn_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    receipt = db.query(SRMGoodsReceipt).filter(SRMGoodsReceipt.organization_id == _org(current_user), SRMGoodsReceipt.id == grn_id).first()
    if not receipt:
        raise HTTPException(status_code=404, detail="GRN not found")
    return _goods_receipt_payload(receipt)


@router.get("/pricing/price-lists")
def list_price_lists(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    rows = db.query(SRMPriceList).filter(SRMPriceList.organization_id == _org(current_user), SRMPriceList.deleted_at.is_(None)).order_by(SRMPriceList.priority.asc(), SRMPriceList.id.desc()).limit(100).all()
    rows_statistics_total = count_rows_before_page(db.query(SRMPriceList).filter(SRMPriceList.organization_id == _org(current_user), SRMPriceList.deleted_at.is_(None)).order_by(SRMPriceList.priority.asc(), SRMPriceList.id.desc()).limit(100))
    return {"items": [_price_list_payload(row) for row in rows], "total": rows_statistics_total}


@router.post("/pricing/price-lists", status_code=201)
def create_price_list(
    data: SRMPriceListCreate,
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
    offline_operation: UUID | None = Header(None, alias="X-Offline-Operation"),
):
    if isinstance(offline_operation, UUID):
        from app.access.service import check_background_access
        from app.shared.offline_operations import perform_offline_operation

        check_background_access(db, current_user, "srm", "create")
        return perform_offline_operation(
            db,
            current_user,
            offline_operation,
            ("create_price_list", _org(current_user)),
            data.model_dump(mode="json"),
            lambda: _create_price_list(data, db, current_user, commit=False),
            lambda receipt: get_price_list(receipt["id"], db, current_user),
        )
    return _create_price_list(data, db, current_user)


def _create_price_list(data: SRMPriceListCreate, db: Session, current_user: User, *, commit: bool = True):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    org_id = _org(current_user)
    if not data.lines:
        raise HTTPException(status_code=400, detail="Price list lines are required")
    code = data.price_list_code or _next_number(db, SRMPriceList, "PL", "price_list_code", org_id, actor=current_user)
    if db.query(SRMPriceList).filter(SRMPriceList.organization_id == org_id, SRMPriceList.price_list_code == code, SRMPriceList.deleted_at.is_(None)).first():
        raise HTTPException(status_code=409, detail="Price list code already exists")
    if data.effective_from and data.effective_to and data.effective_to < data.effective_from:
        raise HTTPException(status_code=400, detail="Effective-to date cannot be before effective-from date")
    price_list = SRMPriceList(
        organization_id=org_id,
        price_list_code=code,
        price_list_name=data.price_list_name,
        channel=data.channel,
        customer_type=data.customer_type,
        currency=data.currency,
        effective_from=data.effective_from,
        effective_to=data.effective_to,
        priority=data.priority,
        active=data.active,
        notes=data.notes,
        metadata_json=data.metadata_json,
        created_by=current_user.id,
    )
    db.add(price_list)
    db.flush()
    for line_data in data.lines:
        product = _product_or_404(db, org_id, line_data.product_id)
        if _decimal(line_data.min_quantity) <= 0:
            raise HTTPException(status_code=400, detail="Minimum quantity must be greater than zero")
        if _decimal(line_data.price) < 0:
            raise HTTPException(status_code=400, detail="Price cannot be negative")
        line = SRMPriceListLine(
            price_list_id=price_list.id,
            product_id=product.id,
            sku=product.sku,
            item_name=product.item_name,
            min_quantity=line_data.min_quantity,
            price=line_data.price,
            discount_percent=line_data.discount_percent,
            discount_amount=line_data.discount_amount,
            tax_inclusive=line_data.tax_inclusive,
            active=line_data.active,
            metadata_json=line_data.metadata_json,
        )
        db.add(line)
    db.flush()
    _audit(db, current_user, "price_list", price_list.id, "created", None, _price_list_payload(price_list))
    if commit:
        db.commit()
        db.refresh(price_list)
    return _price_list_payload(price_list)


@router.get("/pricing/price-lists/{price_list_id}")
def get_price_list(price_list_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    row = db.query(SRMPriceList).filter(SRMPriceList.organization_id == _org(current_user), SRMPriceList.id == price_list_id, SRMPriceList.deleted_at.is_(None)).first()
    if not row:
        raise HTTPException(status_code=404, detail="Price list not found")
    return _price_list_payload(row)


@router.post("/pricing/lookup")
def lookup_prices(data: SRMPriceLookupRequest, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    org_id = _org(current_user)
    price_date = data.price_date or date.today()
    quantity = _decimal(data.quantity)
    rows = []
    for product_id in data.product_ids:
        product = _product_or_404(db, org_id, product_id)
        line = _matching_price_line(db, org_id, product.id, data.channel, data.customer_type, price_date, quantity)
        list_row = line.price_list if line else None
        price = _decimal(line.price if line else product.sales_rate)
        discount_amount = _decimal(line.discount_amount if line else 0)
        discount_percent = _decimal(line.discount_percent if line else 0)
        if price < 0 or discount_amount < 0 or discount_amount > price or not Decimal("0") <= discount_percent <= Decimal("100"):
            raise HTTPException(status_code=409, detail="Configured pricing is invalid. Review the product or price list before quoting.")
        net_price = price - discount_amount
        if discount_percent:
            net_price = net_price - (net_price * discount_percent / Decimal("100"))
        rows.append({
            "product_id": product.id,
            "sku": product.sku,
            "item_name": product.item_name,
            "base_price": float(price),
            "net_price": float(net_price),
            "discount_percent": float(discount_percent),
            "discount_amount": float(discount_amount),
            "currency": list_row.currency if list_row else "INR",
            "price_list_id": list_row.id if list_row else None,
            "price_list_code": list_row.price_list_code if list_row else None,
            "price_list_name": list_row.price_list_name if list_row else "Default product sales rate",
            "tax_inclusive": bool(line.tax_inclusive) if line else False,
        })
    return {"items": rows, "total": len(rows), "price_date": price_date.isoformat()}


@router.get("/pos/sessions")
def list_pos_sessions(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    sessions = db.query(SRMPOSSession).filter(SRMPOSSession.organization_id == _org(current_user), SRMPOSSession.deleted_at == None).order_by(SRMPOSSession.id.desc()).limit(100).all()
    return [_pos_session_summary(db, item) for item in sessions]


@router.post("/pos/sessions", status_code=201)
def open_pos_session(data: SRMPOSSessionCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    from app.apps.srm.cash_movement_intents import require_schema
    require_schema(db)
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    from app.apps.srm.register_currency import KEY, valid_currency
    from app.models.company import Company
    if isinstance(data.metadata_json, dict) and KEY in data.metadata_json:
        raise HTTPException(422, 'Register cash currency is managed by the server')
    org_id = _org(current_user)
    open_session = db.query(SRMPOSSession).filter(SRMPOSSession.organization_id == org_id, SRMPOSSession.cashier_user_id == current_user.id, SRMPOSSession.status == "open", SRMPOSSession.deleted_at == None).first()
    if open_session:
        return _pos_session_summary(db, open_session)
    denomination = db.connection().execute(select(Company.default_currency).where(Company.id == org_id)).scalar_one_or_none()
    if not valid_currency(denomination):
        raise HTTPException(409, 'Configure a valid company currency before opening a register')
    item = SRMPOSSession(
        organization_id=org_id,
        session_number=_next_number(db, SRMPOSSession, "POS", "session_number", org_id, actor=current_user),
        branch=data.branch,
        register_name=data.register_name,
        cashier_user_id=current_user.id,
        opening_cash=data.opening_cash,
        expected_cash=data.opening_cash,
        notes=data.notes,
        metadata_json={**(data.metadata_json or {}), KEY: denomination},
        created_by=current_user.id,
    )
    db.add(item)
    db.flush()
    _audit(db, current_user, "pos_session", item.id, "opened", after=_serialize(item))
    db.commit()
    db.refresh(item)
    return _pos_session_summary(db, item)


@router.get("/pos/sessions/active")
def active_pos_session(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    item = db.query(SRMPOSSession).filter(SRMPOSSession.organization_id == _org(current_user), SRMPOSSession.cashier_user_id == current_user.id, SRMPOSSession.status == "open", SRMPOSSession.deleted_at == None).order_by(SRMPOSSession.id.desc()).first()
    if not item:
        return {"session": None, "sales_count": 0, "cash_sales": 0, "cash_in": 0, "cash_out": 0, "expected_cash": 0, "movements": [], "closing": None}
    return _pos_session_summary(db, item)


@router.post("/pos/cash-movements", status_code=201)
def create_pos_cash_movement(data: SRMPOSCashMovementCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    from app.apps.srm.cash_movement_intents import require_schema, create_intent
    require_schema(db)
    if data.request_key is not None:
        return create_intent(data, db, current_user)
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    session = _get_pos_session(db, data.session_id, current_user)
    if session.status != "open":
        raise HTTPException(status_code=400, detail="Cannot add cash movement to a closed session")
    from app.apps.srm.register_currency import require_cash_currency
    require_cash_currency(db, session)
    movement_type = data.movement_type if data.movement_type in {"cash_in", "cash_out"} else "cash_in"
    item = SRMPOSCashMovement(
        organization_id=_org(current_user),
        session_id=session.id,
        movement_type=movement_type,
        amount=data.amount,
        reason=data.reason,
        created_by=current_user.id,
    )
    db.add(item)
    db.flush()
    summary = _pos_session_summary(db, session)
    session.expected_cash = summary["expected_cash"]
    _audit(db, current_user, "pos_cash_movement", item.id, "created", after=_serialize(item))
    db.commit()
    db.refresh(session)
    return _pos_session_summary(db, session)


@router.post("/pos/cashier-closing", status_code=201)
def close_pos_session(data: SRMPOSCashierClosingCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    session = _get_pos_session(db, data.session_id, current_user)
    if session.status == "closed":
        return _pos_session_summary(db, session)
    from app.apps.srm.register_currency import require_cash_closing
    require_cash_closing(db, session, data.counted_cash)
    summary = _pos_session_summary(db, session)
    if summary['reconciliation_required']:
        raise HTTPException(409, 'Reconcile unassigned cash receipts before closing this register')
    expected_cash = _decimal(summary["expected_cash"])
    variance = _decimal(data.counted_cash) - expected_cash
    closing = SRMPOSCashierClosing(
        organization_id=_org(current_user),
        session_id=session.id,
        opening_cash=session.opening_cash,
        cash_sales=summary["cash_sales"],
        cash_in=summary["cash_in"],
        cash_out=summary["cash_out"],
        expected_cash=expected_cash,
        counted_cash=data.counted_cash,
        variance=variance,
        notes=data.notes,
        closed_by=current_user.id,
    )
    session.status = "closed"
    session.expected_cash = expected_cash
    session.counted_cash = data.counted_cash
    session.cash_variance = variance
    session.closed_at = datetime.now(timezone.utc)
    db.add(closing)
    db.flush()
    _audit(db, current_user, "pos_session", session.id, "closed", after=_serialize(session))
    db.commit()
    db.refresh(session)
    return _pos_session_summary(db, session)


@router.get("/pos/held-bills")
def list_pos_held_bills(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    rows = db.query(SRMPOSHeldBill).filter(
        SRMPOSHeldBill.organization_id == _org(current_user),
        SRMPOSHeldBill.status == "held",
        SRMPOSHeldBill.deleted_at.is_(None),
    ).order_by(SRMPOSHeldBill.id.desc()).limit(100).all()
    rows_statistics_total = count_rows_before_page(db.query(SRMPOSHeldBill).filter(SRMPOSHeldBill.organization_id == _org(current_user), SRMPOSHeldBill.status == 'held', SRMPOSHeldBill.deleted_at.is_(None)).order_by(SRMPOSHeldBill.id.desc()).limit(100))
    return {"items": [_held_bill_payload(row) for row in rows], "total": rows_statistics_total}


@router.post("/pos/held-bills", status_code=201)
def create_pos_held_bill(data: SRMPOSHeldBillCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    org_id = _org(current_user)
    if not data.cart_json:
        raise HTTPException(status_code=400, detail="Held bill cart cannot be empty")
    if data.session_id:
        _get_pos_session(db, data.session_id, current_user)
    row = SRMPOSHeldBill(
        organization_id=org_id,
        session_id=data.session_id,
        hold_number=_next_number(db, SRMPOSHeldBill, "HOLD", "hold_number", org_id, actor=current_user),
        customer_id=data.customer_id,
        customer_name=data.customer_name,
        notes=data.notes,
        cart_json=data.cart_json,
        amount=data.amount,
        item_count=data.item_count or len(data.cart_json),
        created_by=current_user.id,
    )
    db.add(row)
    db.flush()
    _audit(db, current_user, "pos_held_bill", row.id, "held", None, _held_bill_payload(row))
    db.commit()
    db.refresh(row)
    return _held_bill_payload(row)


@router.post("/pos/held-bills/{held_bill_id}/recall")
def recall_pos_held_bill(held_bill_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    row = db.query(SRMPOSHeldBill).filter(
        SRMPOSHeldBill.organization_id == _org(current_user),
        SRMPOSHeldBill.id == held_bill_id,
        SRMPOSHeldBill.status == "held",
        SRMPOSHeldBill.deleted_at.is_(None),
    ).first()
    if not row:
        raise HTTPException(status_code=404, detail="Held bill not found")
    before = _held_bill_payload(row)
    row.status = "recalled"
    row.recalled_by = current_user.id
    row.recalled_at = datetime.now(timezone.utc)
    _audit(db, current_user, "pos_held_bill", row.id, "recalled", before, _held_bill_payload(row))
    db.commit()
    db.refresh(row)
    return _held_bill_payload(row)


@router.delete("/pos/held-bills/{held_bill_id}")
def delete_pos_held_bill(held_bill_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    row = db.query(SRMPOSHeldBill).filter(
        SRMPOSHeldBill.organization_id == _org(current_user),
        SRMPOSHeldBill.id == held_bill_id,
        SRMPOSHeldBill.status == "held",
        SRMPOSHeldBill.deleted_at.is_(None),
    ).first()
    if not row:
        raise HTTPException(status_code=404, detail="Held bill not found")
    before = _held_bill_payload(row)
    row.status = "cancelled"
    row.deleted_at = datetime.now(timezone.utc)
    _audit(db, current_user, "pos_held_bill", row.id, "cancelled", before, _held_bill_payload(row))
    db.commit()
    return {"status": "cancelled", "id": held_bill_id}


@router.get("/pos/returns")
def list_pos_returns(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    rows = db.query(SRMPOSReturn).filter(SRMPOSReturn.organization_id == _org(current_user)).order_by(SRMPOSReturn.id.desc()).limit(100).all()
    rows_statistics_total = count_rows_before_page(db.query(SRMPOSReturn).filter(SRMPOSReturn.organization_id == _org(current_user)).order_by(SRMPOSReturn.id.desc()).limit(100))
    return {"items": [_return_payload(row) for row in rows], "total": rows_statistics_total}


@router.get("/pos/return-sales")
def list_pos_return_sales(search: str = Query("", max_length=220), page: int = Query(1, ge=1), per_page: int = Query(30, ge=1, le=100), db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    query = sales_order_query(db, current_user).filter(SRMSalesOrder.metadata_json["source"].as_string() == "pos")
    if search:
        escaped = search.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
        pattern = f"%{escaped}%"
        query = query.filter(SRMSalesOrder.order_number.ilike(pattern, escape="\\") | SRMSalesOrder.title.ilike(pattern, escape="\\"))
    total = query.count()
    orders = query.options(selectinload(SRMSalesOrder.lines)).order_by(SRMSalesOrder.id.desc()).offset((page - 1) * per_page).limit(per_page).all()
    line_ids = [line.id for order in orders for line in order.lines]
    returned = dict(db.query(SRMPOSReturnLine.sales_order_line_id, func.sum(SRMPOSReturnLine.quantity)).filter(SRMPOSReturnLine.sales_order_line_id.in_(line_ids)).group_by(SRMPOSReturnLine.sales_order_line_id).all()) if line_ids else {}
    items = []
    for order in orders:
        lines = []
        for line in order.lines:
            already_returned = _decimal(returned.get(line.id, 0))
            lines.append(_serialize(line) | {"returned_quantity": float(already_returned), "returnable_quantity": float(max(Decimal("0"), _decimal(line.quantity) - already_returned))})
        items.append({"id": order.id, "order_number": order.order_number, "title": order.title, "currency": order.currency, "customer_id": order.customer_id, "lines": lines})
    return {"items": items, "total": total, "page": page, "per_page": per_page, "has_more": page * per_page < total}


@router.post("/pos/returns", status_code=201)
def create_pos_return(
    data: SRMPOSReturnCreate,
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
    offline_operation: UUID | None = Header(None, alias="X-Offline-Operation"),
):
    if isinstance(offline_operation, UUID):
        from app.shared.offline_operations import perform_offline_operation
        return perform_offline_operation(
            db, current_user, offline_operation, ("pos_return", _org(current_user)),
            data.model_dump(mode="json"),
            lambda: _create_pos_return(data, db, current_user, commit=False),
            lambda result: get_pos_return(result["id"], db, current_user),
        )
    return _create_pos_return(data, db, current_user)


def _create_pos_return(data: SRMPOSReturnCreate, db: Session, current_user: User, *, commit=True):
    org_id = _org(current_user)
    from app.apps.srm.services.commercial import lock_tenant
    from decimal import ROUND_HALF_UP
    lock_tenant(db, current_user)
    if not data.lines:
        raise HTTPException(status_code=400, detail="Return lines are required")
    order = _resolve_return_order(db, data, org_id)
    if data.customer_id not in (None, 0) and data.customer_id != order.customer_id:
        raise HTTPException(422, "Return customer must match the original sale")
    if data.session_id:
        _get_pos_session(db, data.session_id, current_user)
    order_lines_by_id = {line.id: line for line in order.lines}
    order_lines_by_product = {}
    for line in order.lines:
        if line.product_id:
            order_lines_by_product.setdefault(line.product_id, []).append(line)
    return_doc = SRMPOSReturn(
        organization_id=org_id,
        return_number=_next_number(db, SRMPOSReturn, "RET", "return_number", org_id, actor=current_user),
        sales_order_id=order.id,
        session_id=data.session_id,
        customer_id=order.customer_id,
        customer_name=data.customer_name,
        refund_method=data.refund_method,
        refund_status=data.refund_status,
        reason=data.reason,
        metadata_json=data.metadata_json,
        created_by=current_user.id,
    )
    db.add(return_doc)
    db.flush()
    subtotal = Decimal("0")
    tax = Decimal("0")
    total = Decimal("0")
    movements: list[SRMInventoryMovement] = []
    for line_data in data.lines:
        source_line = None
        if line_data.sales_order_line_id is not None:
            source_line = order_lines_by_id.get(line_data.sales_order_line_id)
            if source_line is None:
                raise HTTPException(422, "Return line must identify a line from the original sale")
        elif line_data.product_id:
            candidates = order_lines_by_product.get(line_data.product_id, [])
            if len(candidates) > 1:
                raise HTTPException(422, "Choose the original sale line when a product appears more than once")
            source_line = candidates[0] if candidates else None
        if not source_line:
            raise HTTPException(status_code=400, detail="Return line does not match original sale")
        if line_data.product_id is not None and line_data.product_id != source_line.product_id:
            raise HTTPException(422, "Return product must match the original sale line")
        already_returned = _returned_quantity_for_order_line(db, source_line.id)
        requested = _decimal(line_data.quantity)
        if requested <= 0:
            raise HTTPException(status_code=400, detail="Return quantity must be greater than zero")
        if already_returned + requested > _decimal(source_line.quantity):
            raise HTTPException(status_code=409, detail=f"Return quantity exceeds sold quantity for {source_line.description}")
        ratio = requested / _decimal(source_line.quantity)
        cent = Decimal("0.01")
        original_total = _decimal(source_line.line_total)
        original_tax = _decimal(source_line.tax_amount)
        prior = db.query(SRMPOSReturnLine).filter(SRMPOSReturnLine.sales_order_line_id == source_line.id).all()
        remaining_total = original_total - sum((_decimal(row.line_total) for row in prior), Decimal(0))
        remaining_tax = original_tax - sum((_decimal(row.tax_amount) for row in prior), Decimal(0))
        final_return = already_returned + requested == _decimal(source_line.quantity)
        line_total = remaining_total if final_return else min(remaining_total, (original_total * ratio).quantize(cent, rounding=ROUND_HALF_UP))
        line_tax = remaining_tax if final_return else min(remaining_tax, (original_tax * ratio).quantize(cent, rounding=ROUND_HALF_UP))
        if line_total < 0 or line_tax < 0 or (line_data.line_total is not None and _decimal(line_data.line_total) > line_total) or _decimal(line_data.tax_amount) > line_tax or _decimal(line_data.unit_price) > _decimal(source_line.unit_price):
            raise HTTPException(422, "Refund cannot exceed the original sale's remaining value and tax")
        net_unit = ((original_total - original_tax) / _decimal(source_line.quantity)).quantize(cent, rounding=ROUND_HALF_UP)
        line = SRMPOSReturnLine(
            return_id=return_doc.id,
            sales_order_line_id=source_line.id,
            product_id=source_line.product_id,
            warehouse_id=line_data.warehouse_id or ((source_line.metadata_json or {}).get("warehouse_id") if source_line.metadata_json else None),
            item_code=line_data.item_code or source_line.item_code,
            description=line_data.description or source_line.description,
            quantity=requested,
            unit_price=net_unit,
            tax_amount=line_tax,
            line_total=line_total,
            condition=line_data.condition,
            restock=line_data.restock,
            metadata_json=line_data.metadata_json,
        )
        db.add(line)
        db.flush()
        movement = _restock_return_line(db, return_doc, line, order, current_user)
        if movement:
            movements.append(movement)
        subtotal += line_total - line_tax
        tax += _decimal(line.tax_amount)
        total += _decimal(line.line_total)
    from app.shared.follow_ups import FollowUp, audit as follow_up_audit
    for source_line in order.lines:
        if _returned_quantity_for_order_line(db, source_line.id) >= _decimal(source_line.quantity):
            linked_follow_ups = db.query(FollowUp).filter_by(organization_id=_org(current_user), order_id=order.id, order_line_id=source_line.id).with_for_update().all()
            for follow_up in linked_follow_ups:
                if follow_up.status not in {"Completed", "Cancelled"} and follow_up.configuration.get("cancellation_policy", "cancel") == "cancel":
                    follow_up.status = "Cancelled"
                    follow_up_audit(db, follow_up, current_user, "source_refunded", {"return_id": return_doc.id, "order_line_id": source_line.id})
    if data.refund_method.strip().lower()=="wallet":
        reference=str((data.metadata_json or {}).get("wallet_reference") or "").strip()
        if not reference or len(reference)>160:
            raise HTTPException(422,"Enter the wallet refund confirmation reference")
        prior=db.query(SRMPOSReturn).filter_by(organization_id=org_id,refund_method="wallet").filter(SRMPOSReturn.id!=return_doc.id)
        if prior.filter(SRMPOSReturn.metadata_json["wallet_reference"].as_string()==reference).first():
            raise HTTPException(409,"Wallet refund reference already used")
        paid=db.query(func.coalesce(func.sum(SRMReceiptAllocation.amount),0)).join(
            SRMReceipt,SRMReceipt.id==SRMReceiptAllocation.receipt_id).join(
            SRMInvoice,SRMInvoice.id==SRMReceiptAllocation.invoice_id).filter(
                SRMInvoice.sales_order_id==order.id,SRMInvoice.organization_id==org_id,
                SRMReceipt.organization_id==org_id,SRMReceipt.payment_method=="wallet",
                SRMReceipt.status.in_(["allocated","partially_allocated"]),SRMReceipt.currency==order.currency).scalar()
        refunded=sum(row.refund_amount for row in prior.filter_by(sales_order_id=order.id))
        if refunded+total>paid:
            raise HTTPException(409,"Refund exceeds the original wallet payment remaining")
        return_doc.refund_method="wallet"
        return_doc.metadata_json={**(data.metadata_json or {}),"wallet_reference":reference}
    return_doc.subtotal = subtotal
    return_doc.tax_amount = tax
    return_doc.refund_amount = total
    _audit(db, current_user, "pos_return", return_doc.id, "created", None, _return_payload(return_doc))
    for movement in movements:
        _audit(db, current_user, "inventory_movement", movement.id, "POS_RETURN", None, _serialize(movement))
    if commit:
        db.commit()
        db.refresh(return_doc)
    return _return_payload(return_doc)


@router.get("/pos/returns/{return_id}")
def get_pos_return(return_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    row = db.query(SRMPOSReturn).filter(SRMPOSReturn.organization_id == _org(current_user), SRMPOSReturn.id == return_id).first()
    if not row:
        raise HTTPException(status_code=404, detail="POS return not found")
    return _return_payload(row)


def _normalize_pos_order(db: Session, data: SRMSalesOrderCreate, org_id: int | None) -> SRMSalesOrderCreate:
    """Reuse commercial decimal arithmetic; snapshot the canonical item tax."""
    from decimal import ROUND_HALF_UP
    from app.apps.srm.services.commercial import money, normalize_lines
    from app.shared.offering_contracts import offering_kind
    if not data.lines:
        raise HTTPException(422, "POS requires at least one catalog item")
    from app.business_packs.pharma.fefo import supported
    pos_scope = db.info.get("business_pack_scope")
    is_pos = (data.metadata_json or {}).get("source") == "pos"
    prepared = []
    cent = Decimal("0.01")
    for line in data.lines:
        if not line.product_id:
            raise HTTPException(422, "POS lines require a canonical catalog item")
        product = _product_or_404(db, org_id, line.product_id)
        if not product.active:
            raise HTTPException(409, "Inactive catalog items cannot be sold")
        metadata = dict(line.metadata_json or {})
        if "warehouse_id" in metadata:
            try:
                raw = metadata["warehouse_id"]
                warehouse = int(str(raw))
                if warehouse <= 0 or isinstance(raw, bool):
                    raise ValueError()
            except (ValueError, TypeError):
                raise HTTPException(422, "Warehouse must be a positive identifier")
            _warehouse_or_404(db, org_id, warehouse)
            metadata["warehouse_id"] = warehouse
        if is_pos and not supported(pos_scope, product) and line.unit_price != _decimal(product.sales_rate):
            raise HTTPException(409, "POS price changed. Reload the catalogue and review the bill.")
        values = line.model_dump()
        values.update(description=line.description or product.item_name,
                      tax_rate=product.gst_rate or 0,
                      service_type=offering_kind(product))
        from app.shared.offering_sales import prepare_plan_line
        metadata = prepare_plan_line(product, metadata, data.customer_id or data.crm_company_id, line.quantity)
        metadata["tax_snapshot"] = {"gst_rate": str(product.gst_rate or 0), "hsn_code": product.hsn_code,
                                    "tax_inclusive": False}
        values["metadata_json"] = metadata
        prepared.append(normalize_lines([values])[0])
    # The existing POS sends total discount plus per-line discounts. Allocate
    # only the additional bill discount, keeping line tax and header totals equal.
    line_discounts = sum((row["discount_amount"] for row in prepared), Decimal(0))
    additional = max(money(data.discount_amount) - line_discounts, Decimal(0)).quantize(cent, rounding=ROUND_HALF_UP)
    bases = [(row["quantity"] * row["unit_price"]).quantize(cent, rounding=ROUND_HALF_UP) - row["discount_amount"] for row in prepared]
    taxable = sum(bases, Decimal(0))
    if additional > taxable:
        raise HTTPException(422, "Invoice discount exceeds the taxable subtotal")
    remaining = additional
    eligible = [i for i, base in enumerate(bases) if base > 0]
    for index in eligible:
        share = remaining if index == eligible[-1] else min(remaining, bases[index], (additional * bases[index] / taxable).quantize(cent, rounding=ROUND_HALF_UP))
        prepared[index]["discount_amount"] += share
        remaining -= share
    normalized = normalize_lines(prepared)
    lines = [original.model_copy(update={key: row[key] for key in ("description", "service_type", "quantity", "unit_price", "discount_amount", "tax_amount", "line_total", "metadata_json")}) for original, row in zip(data.lines, normalized)]
    return data.model_copy(update={"lines": lines})


@router.post("/sales-orders", status_code=201)
def create_sales_order(
    data: SRMSalesOrderCreate,
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_manage", "srm_admin")),
    offline_operation: UUID | None = Header(None, alias="X-Offline-Operation"),
):
    if isinstance(offline_operation, UUID):
        from app.access.service import check_background_access
        from app.shared.offline_operations import perform_offline_operation

        check_background_access(db, current_user, "srm", "create")

        def create_receipt():
            order = create_sales_order_operation(data, db, current_user, commit=False)
            return {"id": order["id"], "order_number": order["order_number"]}

        return perform_offline_operation(
            db, current_user, offline_operation, ("create_sales_order", _org(current_user)),
            data.model_dump(mode="json"), create_receipt,
            lambda receipt: get_sales_order_for_user(db, receipt["id"], current_user),
        )
    return create_sales_order_operation(data, db, current_user)


def create_sales_order_operation(data: SRMSalesOrderCreate, db: Session, current_user: User, *, commit: bool = True) -> dict:
    """Create a native order, optionally inside a caller-owned transaction."""
    from app.apps.srm.services.commercial import require
    from app.access.service import check_background_access
    if not current_user.is_active or db.info.get('security_write_request') is False:
        raise HTTPException(403, 'An active actor and writable operation are required')
    require(current_user, 'srm_manage', 'srm_admin')
    check_background_access(db, current_user, 'srm', 'create')
    org_id = _org(current_user)
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    deferred_tab = False
    from app.business_packs.pharma.quantity import validate as validate_sale_quantity
    for selected_line in data.lines:
        validate_sale_quantity(db, selected_line.product_id, selected_line.quantity)
    if getattr(db.info.get('business_pack_scope'), 'pack_key', None) == 'restaurant':
        from app.business_packs.restaurant.tabs import native_creation
        deferred_tab = native_creation(db, current_user, data)
    if data.order_number:
        existing = db.query(SRMSalesOrder).filter(SRMSalesOrder.organization_id == org_id, SRMSalesOrder.order_number == data.order_number, SRMSalesOrder.deleted_at == None).first()
        if existing:
            if (data.metadata_json or {}).get('source') == 'pos' and (existing.metadata_json or {}).get('pos_sale_id') == (data.metadata_json or {}).get('pos_sale_id') and existing.created_by == current_user.id:
                return _serialize(existing) | {"lines": [_serialize(line) for line in existing.lines]}
            raise HTTPException(status_code=409, detail="Sales order number already exists")
    if data.customer_id and data.crm_company_id and data.customer_id != data.crm_company_id:
        raise HTTPException(422, "Customer references must identify the same canonical customer")
    buyer_id = data.customer_id or data.crm_company_id
    if buyer_id:
        from app.apps.srm.services.commercial import customer
        customer(db, buyer_id, current_user)
    from app.shared.catalog_branches import assert_available
    for selected_line in data.lines:
        if selected_line.product_id:
            assert_available(_product_or_404(db, org_id, selected_line.product_id), current_user)
    if (data.metadata_json or {}).get("source") == "pos" or deferred_tab:
        from app.apps.srm.services.commercial import customer, record
        if data.crm_contact_id:
            from app.apps.crm.models import CRMContact
            contact = record(db, CRMContact, data.crm_contact_id, current_user)
            if buyer_id and contact.company_id and contact.company_id != buyer_id:
                raise HTTPException(422, "Billing contact belongs to a different customer")
        data = _normalize_pos_order(db, data, org_id)
    if not deferred_tab:
        _validate_pos_stock_available(db, data, org_id, actor=current_user)
    item = SRMSalesOrder(
        organization_id=org_id,
        order_number=data.order_number or _next_number(db, SRMSalesOrder, "SO", "order_number", org_id, actor=current_user),
        title=data.title,
        crm_deal_id=data.crm_deal_id,
        crm_quote_id=data.crm_quote_id,
        crm_company_id=data.crm_company_id,
        crm_contact_id=data.crm_contact_id,
        customer_id=data.customer_id or data.crm_company_id,
        assigned_user_id=data.assigned_user_id or current_user.id,
        created_by=current_user.id,
        currency=data.currency,
        subtotal=data.subtotal,
        discount_amount=data.discount_amount,
        tax_amount=data.tax_amount,
        total_amount=data.total_amount or (data.subtotal - data.discount_amount + data.tax_amount),
        expected_start_date=data.expected_start_date,
        expected_end_date=data.expected_end_date,
        terms=data.terms,
        metadata_json=data.metadata_json,
    )
    db.add(item)
    db.flush()
    if deferred_tab:
        from app.business_packs.restaurant.tabs import capture_native_order
        capture_native_order(db, current_user, item)
    for line_data in data.lines:
        if line_data.product_id:
            from app.shared.offering_sales import prepare_plan_line
            line_data.metadata_json = prepare_plan_line(_product_or_404(db, org_id, line_data.product_id), dict(line_data.metadata_json or {}), buyer_id, line_data.quantity)
        line_total = line_data.line_total if line_data.line_total is not None else (_decimal(line_data.quantity) * _decimal(line_data.unit_price) - _decimal(line_data.discount_amount) + _decimal(line_data.tax_amount))
        db.add(SRMSalesOrderLine(sales_order_id=item.id, line_total=line_total, **line_data.model_dump(exclude={"line_total"})))
    if data.lines:
        db.flush()
        subtotal, discount, tax, total = _total_from_lines(item.lines)
        item.subtotal = subtotal
        item.discount_amount = discount
        item.tax_amount = tax
        item.total_amount = total
    issued_movements = [] if deferred_tab else _issue_inventory_for_sales_order(db, item, current_user)
    from app.shared.follow_ups import create_for_order
    create_for_order(db, item, current_user)
    _audit(db, current_user, "sales_order", item.id, "created", after=_serialize(item))
    for movement in issued_movements:
        _audit(db, current_user, "inventory_movement", movement.id, movement.movement_type.upper(), None, _serialize(movement))
    if commit:
        db.commit()
        db.refresh(item)
    else:
        db.flush()
    return _serialize(item) | {"lines": [_serialize(line) for line in item.lines]}


@router.get("/sales-orders/{sales_order_id}")
def get_sales_order(sales_order_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    from app.apps.srm.access import has_any_permission

    item = get_sales_order_for_user(db, sales_order_id, current_user)
    invoices = []
    if has_any_permission(current_user, {"srm_invoice_view", "srm_invoice_create", "srm_invoice_approve", "srm_admin"}):
        fields = (
            SRMInvoice.id, SRMInvoice.invoice_number, SRMInvoice.status,
            SRMInvoice.currency, SRMInvoice.total_amount, SRMInvoice.due_date,
            SRMInvoice.paid_amount, SRMInvoice.balance_amount,
        )
        rows = authorized_invoice_query(db, current_user).filter(
            SRMInvoice.sales_order_id == item.id,
        ).order_by(SRMInvoice.id.desc()).limit(20).with_entities(*fields).all()
        invoices = [dict(row._mapping) for row in rows]
    selected=db.info.get('business_pack_scope') is not None
    if selected:
        from app.business_packs.financial_projections import assert_contextless_order
        assert_contextless_order(db,item)
        contract=engagement=billing_plan=project=None
    else:
        contract = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.sales_order_id == item.id, SRMContract.deleted_at == None).first()
        engagement = db.query(SRMEngagement).filter(SRMEngagement.sales_order_id == item.id, SRMEngagement.deleted_at == None).first()
        billing_plan = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user)).filter(SRMBillingPlan.engagement_id == engagement.id).first() if engagement else None
        project = None
        if engagement and engagement.pms_project_id:
            try:
                from app.apps.project_management.models import PMSProject

                project = db.query(PMSProject).filter(PMSProject.id == engagement.pms_project_id, PMSProject.deleted_at == None).first()
            except Exception:
                project = None
    audits = db.query(SRMAuditLog).filter(scoped(SRMAuditLog.organization_id, current_user)).filter(
        ((SRMAuditLog.entity_type == "sales_order") & (SRMAuditLog.entity_id == item.id))
        | ((SRMAuditLog.entity_type == "sales_order_line") & (SRMAuditLog.entity_id.in_([line.id for line in item.lines] or [0])))
    ).order_by(SRMAuditLog.created_at.desc()).limit(30).all()
    return _serialize(item) | {
        "lines": [_serialize(line) for line in item.lines],
        "contract": _serialize(contract),
        "engagement": _serialize(engagement),
        "billing_plan": _serialize(billing_plan),
        "pms_project": _serialize(project),
        "invoices": invoices,
        "audit": [_serialize(audit) for audit in audits],
    }


def _validate_schedule_dates(item, changes, start_field: str, end_field: str):
    start = changes.get(start_field, getattr(item, start_field))
    end = changes.get(end_field, getattr(item, end_field))
    if start is not None and end is not None and end < start:
        raise HTTPException(status_code=422, detail="End date must be on or after start date")


@router.patch("/sales-orders/{sales_order_id}")
def update_sales_order(sales_order_id: int, data: SRMSalesOrderUpdate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    item = get_sales_order_for_user(db, sales_order_id, current_user)
    _validate_schedule_dates(item, data.model_dump(exclude_unset=True), "expected_start_date", "expected_end_date")
    before = _serialize(item)
    for key, value in data.model_dump(exclude_unset=True).items():
        if key == "status":
            _assert_status(value, SALES_ORDER_STATUSES, "sales order")
            _transition(item.status, value, SALES_ORDER_TRANSITIONS, "sales order")
        setattr(item, key, value)
    if item.status == 'cancelled':
        from app.shared.follow_ups import cancel_for_order
        cancel_for_order(db, item.id, current_user)
    if item.status in {'confirmed', 'closed'}:
        from app.shared.follow_ups import create_for_order
        create_for_order(db, item, current_user)
    _audit(db, current_user, "sales_order", item.id, "updated", before=before, after=data.model_dump(mode="json", exclude_unset=True))
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.post("/sales-orders/{sales_order_id}/lines", status_code=201)
def add_sales_order_line(sales_order_id: int, data: SRMSalesOrderLineInput, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    order = get_sales_order_for_user(db, sales_order_id, current_user)
    if order.status not in {"draft", "pending_approval"}:
        raise HTTPException(status_code=400, detail="Sales order lines can only be changed before confirmation")
    if data.product_id:
        from app.shared.catalog_branches import assert_available
        assert_available(_product_or_404(db, _org(current_user), data.product_id), current_user)
    from app.business_packs.pharma.quantity import validate as validate_sale_quantity
    validate_sale_quantity(db, data.product_id, data.quantity)
    line_total = data.line_total if data.line_total is not None else (_decimal(data.quantity) * _decimal(data.unit_price) - _decimal(data.discount_amount) + _decimal(data.tax_amount))
    line = SRMSalesOrderLine(sales_order_id=order.id, line_total=line_total, **data.model_dump(exclude={"line_total"}))
    db.add(line)
    _recalculate_sales_order(db, order)
    _audit(db, current_user, "sales_order_line", line.id, "created", after=_serialize(line))
    db.commit()
    db.refresh(line)
    return _serialize(line)


@router.patch("/sales-orders/{sales_order_id}/lines/{line_id}")
def update_sales_order_line(sales_order_id: int, line_id: int, data: SRMSalesOrderLineUpdate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    order = get_sales_order_for_user(db, sales_order_id, current_user)
    if order.status not in {"draft", "pending_approval"}:
        raise HTTPException(status_code=400, detail="Sales order lines can only be changed before confirmation")
    line = db.query(SRMSalesOrderLine).filter(SRMSalesOrderLine.id == line_id, SRMSalesOrderLine.sales_order_id == order.id).first()
    if not line:
        raise HTTPException(status_code=404, detail="Sales order line not found")
    from app.business_packs.pharma.quantity import validate as validate_sale_quantity
    if data.quantity is not None or (data.product_id is not None and data.product_id != line.product_id):
        validate_sale_quantity(db, data.product_id or line.product_id, data.quantity if data.quantity is not None else line.quantity,
                               maximum=Decimal('9999999999.999'))
    before = _serialize(line)
    if data.product_id and data.product_id != line.product_id:
        from app.shared.catalog_branches import assert_available
        assert_available(_product_or_404(db, _org(current_user), data.product_id), current_user)
    for key, value in data.model_dump(exclude_unset=True).items():
        setattr(line, key, value)
    if data.line_total is None:
        line.line_total = _decimal(line.quantity) * _decimal(line.unit_price) - _decimal(line.discount_amount) + _decimal(line.tax_amount)
    _recalculate_sales_order(db, order)
    _audit(db, current_user, "sales_order_line", line.id, "updated", before=before, after=_serialize(line))
    db.commit()
    db.refresh(line)
    return _serialize(line)


@router.delete("/sales-orders/{sales_order_id}/lines/{line_id}")
def delete_sales_order_line(sales_order_id: int, line_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return delete_sales_order_line_operation(sales_order_id, line_id, db, current_user)


def delete_sales_order_line_operation(sales_order_id, line_id, db, current_user, *, commit=True):
    from app.apps.srm.services.commercial import require
    from app.access.service import check_background_access
    require(current_user, 'srm_manage', 'srm_admin')
    check_background_access(db, current_user, 'srm', 'delete', administrative_read=False, stamp=False)
    order = get_sales_order_for_user(db, sales_order_id, current_user)
    if order.status not in {"draft", "pending_approval"}:
        raise HTTPException(status_code=400, detail="Sales order lines can only be changed before confirmation")
    line = db.query(SRMSalesOrderLine).filter(SRMSalesOrderLine.id == line_id, SRMSalesOrderLine.sales_order_id == order.id).first()
    if not line:
        raise HTTPException(status_code=404, detail="Sales order line not found")
    before = _serialize(line)
    db.delete(line)
    from app.business_packs.restaurant.removals import reconcile_native_deletion
    if not reconcile_native_deletion(db, current_user, order, line):
        _recalculate_sales_order(db, order)
    _audit(db, current_user, "sales_order_line", line_id, "deleted", before=before)
    if commit:
        db.commit()
    return {"deleted": True, "id": line_id}


@router.post("/sales-orders/{sales_order_id}/submit")
def submit_sales_order(sales_order_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    item = get_sales_order_for_user(db, sales_order_id, current_user)
    if item.status not in {"draft", "pending_approval"}:
        raise HTTPException(status_code=400, detail="Only draft sales orders can be submitted")
    threshold_setting = db.query(SRMSetting).filter(SRMSetting.organization_id == item.organization_id, SRMSetting.key == "sales_order_approval_threshold").first()
    threshold = _decimal((threshold_setting.value_json or {}).get("amount")) if threshold_setting and isinstance(threshold_setting.value_json, dict) else Decimal("1000000")
    before = item.status
    if _decimal(item.total_amount) >= threshold:
        approval = ApprovalRequest(
            source_module="srm",
            approval_type="sales_order",
            entity_type="srm_sales_order",
            entity_id=item.id,
            title=f"Approve sales order {item.order_number}",
            description=f"{item.title} requires approval for {item.currency} {item.total_amount}",
            requester_user_id=current_user.id,
            assigned_role="srm_finance_manager",
            priority="High",
            status="Pending",
            sla_due_at=datetime.now(timezone.utc) + timedelta(days=2),
            context_json={"sales_order_id": item.id, "total_amount": float(_decimal(item.total_amount))},
        )
        db.add(approval)
        db.flush()
        db.add(ApprovalHistory(request_id=approval.id, event_type="created", actor_user_id=current_user.id, after_status="Pending"))
        item.approval_request_id = approval.id
        item.status = "pending_approval"
    else:
        item.status = "approved"
        item.approved_by = current_user.id
    _audit(db, current_user, "sales_order", item.id, "submitted", before={"status": before}, after={"status": item.status})
    from app.shared.pipeline_workspace import stage_entry
    stage_entry(db, current_user, "srm", "sales_order", item.id, before, item.status)
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.post("/sales-orders/{sales_order_id}/approve")
def approve_sales_order(sales_order_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_approve", "srm_admin"))):
    item = get_sales_order_for_user(db, sales_order_id, current_user)
    if item.status not in {"pending_approval", "approved"}:
        raise HTTPException(status_code=400, detail="Only pending sales orders can be approved")
    before = item.status
    item.status = "approved"
    item.approved_by = current_user.id
    if item.approval_request_id:
        approval = db.query(ApprovalRequest).filter(ApprovalRequest.id == item.approval_request_id).first()
        if approval:
            approval.status = "Approved"
            approval.decided_by = current_user.id
            approval.decided_at = datetime.now(timezone.utc)
            db.add(ApprovalHistory(request_id=approval.id, event_type="approved", actor_user_id=current_user.id, before_status="Pending", after_status="Approved"))
    _audit(db, current_user, "sales_order", item.id, "approved", before={"status": before}, after={"status": item.status})
    from app.shared.pipeline_workspace import stage_entry
    stage_entry(db, current_user, "srm", "sales_order", item.id, before, item.status)
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.post("/sales-orders/{sales_order_id}/confirm")
def confirm_sales_order(sales_order_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    item = get_sales_order_for_user(db, sales_order_id, current_user)
    if item.status not in {"approved", "confirmed"}:
        raise HTTPException(status_code=400, detail="Only approved sales orders can be confirmed")
    before = item.status
    item.status = "confirmed"
    issued_movements = _issue_inventory_for_sales_order(db, item, current_user)
    from app.shared.follow_ups import create_for_order
    create_for_order(db, item, current_user)
    engagement = db.query(SRMEngagement).filter(SRMEngagement.sales_order_id == item.id).first()
    if not engagement:
        engagement = SRMEngagement(
            organization_id=item.organization_id,
            engagement_number=_next_number(db, SRMEngagement, "ENG", "engagement_number", item.organization_id, actor=current_user),
            sales_order_id=item.id,
            customer_id=item.customer_id,
            crm_deal_id=item.crm_deal_id,
            crm_quote_id=item.crm_quote_id,
            assigned_user_id=item.assigned_user_id,
            name=item.title,
            status="project_pending",
            budget_amount=item.total_amount,
            currency=item.currency,
            created_by=current_user.id,
        )
        db.add(engagement)
        db.flush()
        for module, entity_type, entity_id in [
            ("crm", "deal", item.crm_deal_id),
            ("crm", "quote", item.crm_quote_id),
            ("srm", "sales_order", item.id),
        ]:
            if entity_id:
                db.add(SRMEngagementLink(engagement_id=engagement.id, linked_module=module, linked_entity_type=entity_type, linked_entity_id=entity_id, label=f"{module}:{entity_type}"))
    contract = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.sales_order_id == item.id, SRMContract.deleted_at == None).first()
    billing_plan = _ensure_billing_plan_from_sales_order(db, current_user, item, engagement, contract)
    _audit(db, current_user, "sales_order", item.id, "confirmed", after={"engagement_id": engagement.id, "billing_plan_id": billing_plan.id})
    for movement in issued_movements:
        _audit(db, current_user, "inventory_movement", movement.id, movement.movement_type.upper(), None, _serialize(movement))
    from app.shared.pipeline_workspace import stage_entry
    stage_entry(db, current_user, "srm", "sales_order", item.id, before, item.status)
    db.commit()
    return _serialize(item) | {"engagement": _serialize(engagement), "billing_plan": _serialize(billing_plan)}


@router.post("/sales-orders/{sales_order_id}/cancel")
def cancel_sales_order(sales_order_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    item = get_sales_order_for_user(db, sales_order_id, current_user)
    _transition(item.status, "cancelled", SALES_ORDER_TRANSITIONS, "sales order")
    before = item.status
    item.status = "cancelled"
    _audit(db, current_user, "sales_order", item.id, "cancelled", before={"status": before}, after={"status": item.status})
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.post("/sales-orders/{sales_order_id}/close")
def close_sales_order(sales_order_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    item = get_sales_order_for_user(db, sales_order_id, current_user)
    _transition(item.status, "closed", SALES_ORDER_TRANSITIONS, "sales order")
    before = item.status
    item.status = "closed"
    _audit(db, current_user, "sales_order", item.id, "closed", before={"status": before}, after={"status": item.status})
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.post("/handoff/crm-won/{deal_id}", status_code=201)
def handoff_crm_won(deal_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return create_sales_order_from_crm_deal_service(deal_id, db, current_user)


@router.post("/from-crm/deals/{deal_id}/create-sales-order", status_code=201)
def create_sales_order_from_crm_deal(deal_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return create_sales_order_from_crm_deal_service(deal_id, db, current_user)


@router.get("/by-crm-deal/{deal_id}")
def get_by_crm_deal(deal_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    if not sales_order_query(db, current_user).filter(SRMSalesOrder.crm_deal_id == deal_id).first() and not engagement_query(db, current_user).filter(SRMEngagement.crm_deal_id == deal_id).first():
        raise HTTPException(404, "SRM handoff not found")
    records = _find_handoff_records(db, deal_id, current_user)
    if not records["sales_order"] and not records["engagement"]:
        raise HTTPException(status_code=404, detail="SRM handoff not found for CRM deal")
    return _handoff_payload(records, idempotent=True)


@router.get("/contracts")
def list_contracts(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    return [_serialize(item) for item in db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.deleted_at == None).order_by(SRMContract.id.desc()).limit(200).all()]


@router.post("/contracts", status_code=201)
def create_contract(data: SRMContractCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    if data.sales_order_id:
        get_sales_order_for_user(db, data.sales_order_id, current_user)
    org_id = _org(current_user)
    if data.contract_number:
        existing = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.organization_id == org_id, SRMContract.contract_number == data.contract_number, SRMContract.deleted_at == None).first()
        if existing:
            raise HTTPException(status_code=409, detail="Contract number already exists")
    item = SRMContract(organization_id=org_id, contract_number=data.contract_number or _next_number(db, SRMContract, "CTR", "contract_number", org_id, actor=current_user), created_by=current_user.id, **data.model_dump(exclude={"contract_number"}))
    db.add(item)
    db.flush()
    _audit(db, current_user, "contract", item.id, "created", after=_serialize(item))
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.get("/contracts/{contract_id}")
def get_contract(contract_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    item = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.id == contract_id, SRMContract.deleted_at == None).first()
    if not item:
        raise HTTPException(status_code=404, detail="Contract not found")
    sales_order = db.query(SRMSalesOrder).filter(SRMSalesOrder.id == item.sales_order_id, SRMSalesOrder.deleted_at == None).first() if item.sales_order_id else None
    engagement = db.query(SRMEngagement).filter(SRMEngagement.contract_id == item.id, SRMEngagement.deleted_at == None).first()
    billing_plan = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user)).filter(SRMBillingPlan.engagement_id == engagement.id).first() if engagement else None
    invoices = authorized_invoice_query(db, current_user).filter(scoped(SRMInvoice.organization_id, current_user)).filter(SRMInvoice.engagement_id == engagement.id, SRMInvoice.deleted_at == None).order_by(SRMInvoice.id.desc()).limit(20).all() if engagement else []
    audits = db.query(SRMAuditLog).filter(scoped(SRMAuditLog.organization_id, current_user)).filter(SRMAuditLog.entity_type == "contract", SRMAuditLog.entity_id == item.id).order_by(SRMAuditLog.created_at.desc()).limit(30).all()
    return _serialize(item) | {
        "sales_order": _serialize(sales_order),
        "engagement": _serialize(engagement),
        "billing_plan": _serialize(billing_plan),
        "invoices": [_serialize(invoice) for invoice in invoices],
        "audit": [_serialize(audit) for audit in audits],
    }


@router.patch("/contracts/{contract_id}")
def update_contract(contract_id: int, data: SRMContractUpdate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    item = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.id == contract_id, SRMContract.deleted_at == None).first()
    if not item:
        raise HTTPException(status_code=404, detail="Contract not found")
    _validate_schedule_dates(item, data.model_dump(exclude_unset=True), "effective_date", "expiry_date")
    before = _serialize(item)
    for key, value in data.model_dump(exclude_unset=True).items():
        setattr(item, key, value)
    _audit(db, current_user, "contract", item.id, "updated", before=before, after=data.model_dump(mode="json", exclude_unset=True))
    db.commit()
    db.refresh(item)
    return _serialize(item)


def _contract_status(contract_id: int, target_status: str, action: str, db: Session, current_user: User):
    item = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.id == contract_id, SRMContract.deleted_at == None).first()
    if not item:
        raise HTTPException(status_code=404, detail="Contract not found")
    _transition(item.status, target_status, CONTRACT_TRANSITIONS, "contract")
    before = item.status
    item.status = target_status
    if target_status == "active":
        item.approved_by = current_user.id
    _audit(db, current_user, "contract", item.id, action, before={"status": before}, after={"status": item.status})
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.post("/contracts/{contract_id}/activate")
def activate_contract(contract_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _contract_status(contract_id, "active", "activated", db, current_user)


@router.post("/contracts/{contract_id}/expire")
def expire_contract(contract_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _contract_status(contract_id, "expired", "expired", db, current_user)


@router.post("/contracts/{contract_id}/terminate")
def terminate_contract(contract_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _contract_status(contract_id, "terminated", "terminated", db, current_user)


@router.post("/contracts/{contract_id}/renew")
def renew_contract(contract_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _contract_status(contract_id, "renewed", "renewed", db, current_user)


@router.get("/engagements")
def list_engagements(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    return [_serialize(item) for item in engagement_query(db, current_user).order_by(SRMEngagement.id.desc()).limit(200).all()]


def _require_open_engagement(engagement):
    if engagement and engagement.status in {"closed", "cancelled"}:
        raise HTTPException(409, "Closed or cancelled engagements cannot create delivery or billing activity")


def _change_engagement_status(db, item, target, reason=None, reopen=False):
    _assert_status(target, ENGAGEMENT_STATUSES, "engagement")
    if item.status == "cancelled":
        raise HTTPException(409, "Cancelled engagements cannot be reopened")
    if item.status == "closed" and not reopen:
        raise HTTPException(409, "Use the authorized reopen action for a closed engagement")
    if target == "cancelled":
        if not reason or not reason.strip():
            raise HTTPException(422, "Cancellation reason is required")
        if item.pms_project_id or db.query(SRMBillingPlan.id).filter_by(engagement_id=item.id).first() or db.query(SRMInvoice.id).filter(SRMInvoice.engagement_id==item.id, SRMInvoice.deleted_at==None).first():
            raise HTTPException(409, "Resolve existing project or billing dependencies before cancellation")
    if target == "closed":
        if db.query(SRMBillingPlan.id).filter(SRMBillingPlan.engagement_id==item.id, SRMBillingPlan.status.notin_(["completed","cancelled"])).first() or db.query(SRMInvoice.id).filter(SRMInvoice.engagement_id==item.id, SRMInvoice.deleted_at==None, SRMInvoice.status.notin_(["paid","cancelled"])).first():
            raise HTTPException(409, "Resolve open billing before closing the engagement")
        if item.pms_project_id:
            from app.apps.project_management.models import PMSProject
            project=db.get(PMSProject,item.pms_project_id)
            if project and str(project.status).lower() not in {"completed","closed","cancelled"}:
                raise HTTPException(409,"Complete the delivery project before closing")
    if reopen and item.sales_order_id:
        order=db.get(SRMSalesOrder,item.sales_order_id)
        if order and order.status=="cancelled":
            raise HTTPException(409,"A cancelled source order prevents reopening")
    item.status=target


@router.post("/engagements/{engagement_id}/lifecycle/{action}")
def transition_engagement_lifecycle(engagement_id: int, action: str, data: SRMLifecycleReason, db: Session=Depends(get_db), current_user: User=Depends(RequirePermission("srm_manage","srm_admin"))):
    lock_tenant(db,current_user)
    item=get_engagement_for_user(db,engagement_id,current_user)
    if not data.reason.strip(): raise HTTPException(422,"A reason is required")
    before=item.status
    if action=="reopen":
        if before!="closed": raise HTTPException(409,"Only closed engagements can be reopened")
        target="project_created" if item.pms_project_id else "created"
    elif action in {"cancel","close"}: target="cancelled" if action=="cancel" else "closed"
    else: raise HTTPException(404,"Unknown lifecycle action")
    _change_engagement_status(db,item,target,data.reason,reopen=action=="reopen")
    _audit(db,current_user,"engagement",item.id,action,before={"status":before},after={"status":target,"reason":data.reason.strip()})
    db.commit();db.refresh(item)
    return _serialize(item)


@router.post("/engagements", status_code=201)
def create_engagement(data: SRMEngagementCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return create_engagement_operation(data, db, current_user)


def create_engagement_operation(data: SRMEngagementCreate, db: Session, current_user: User, *, commit=True):
    """Canonical engagement creation, optionally inside a caller-owned command."""
    from app.apps.srm.services.commercial import lock_tenant
    lock_tenant(db, current_user)
    if data.sales_order_id:
        get_sales_order_for_user(db, data.sales_order_id, current_user)
    if data.contract_id:
        from app.apps.srm.services.commercial import record
        record(db, SRMContract, data.contract_id, current_user)
    org_id = _org(current_user)
    item = SRMEngagement(organization_id=org_id, engagement_number=data.engagement_number or _next_number(db, SRMEngagement, "ENG", "engagement_number", org_id, actor=current_user), created_by=current_user.id, **data.model_dump(exclude={"engagement_number"}))
    db.add(item)
    db.flush()
    _audit(db, current_user, "engagement", item.id, "created", after=_serialize(item))
    if commit:
        db.commit()
    else:
        db.flush()
    db.refresh(item)
    return _serialize(item)


@router.get("/engagements/{engagement_id}")
def get_engagement(engagement_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    item = get_engagement_for_user(db, engagement_id, current_user)
    links = db.query(SRMEngagementLink).filter(SRMEngagementLink.engagement_id == item.id).all()
    billing_plan = db.query(SRMBillingPlan).filter(
        scoped(SRMBillingPlan.organization_id, current_user),
        SRMBillingPlan.engagement_id == item.id,
    ).order_by(SRMBillingPlan.id).first()
    return _serialize(item) | {
        "links": [_serialize(link) for link in links],
        "billing_plan": _serialize(billing_plan),
    }


@router.patch("/engagements/{engagement_id}")
def update_engagement(engagement_id: int, data: SRMEngagementUpdate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    lock_tenant(db,current_user)
    if data.pms_project_id:
        from app.apps.srm.commercial_api import project as accessible_billing_project
        accessible_billing_project(db, data.pms_project_id, current_user)
    item = get_engagement_for_user(db, engagement_id, current_user)
    if item.status in {"closed","cancelled"} and any(key!="status" for key in data.model_fields_set):
        raise HTTPException(409,"Reopen the engagement before changing its delivery or commercial details")
    _validate_schedule_dates(item, data.model_dump(exclude_unset=True), "planned_start_date", "planned_end_date")
    before = _serialize(item)
    for key, value in data.model_dump(exclude_unset=True).items():
        if key == "status":
            _change_engagement_status(db,item,value)
        else: setattr(item, key, value)
    from app.shared.follow_ups import create_for_engagement
    create_for_engagement(db, item, current_user)
    _audit(db, current_user, "engagement", item.id, "updated", before=before, after=data.model_dump(mode="json", exclude_unset=True))
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.post("/engagements/{engagement_id}/links", status_code=201)
def link_engagement(engagement_id: int, data: SRMEngagementLinkCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    item = get_engagement_for_user(db, engagement_id, current_user)
    _require_open_engagement(item)
    existing = db.query(SRMEngagementLink).filter(
        SRMEngagementLink.engagement_id == item.id,
        SRMEngagementLink.linked_module == data.linked_module,
        SRMEngagementLink.linked_entity_type == data.linked_entity_type,
        SRMEngagementLink.linked_entity_id == data.linked_entity_id,
    ).first()
    if existing:
        raise HTTPException(status_code=409, detail="Engagement link already exists")
    link = SRMEngagementLink(engagement_id=item.id, **data.model_dump())
    db.add(link)
    db.flush()
    _audit(db, current_user, "engagement_link", link.id, "created", after=_serialize(link))
    db.commit()
    db.refresh(link)
    return _serialize(link)


@router.post("/engagements/{engagement_id}/status/{target_status}")
def update_engagement_status(engagement_id: int, target_status: str, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    lock_tenant(db,current_user)
    _assert_status(target_status, ENGAGEMENT_STATUSES, "engagement")
    item = get_engagement_for_user(db, engagement_id, current_user)
    before = item.status
    _change_engagement_status(db,item,target_status)
    from app.shared.follow_ups import create_for_engagement
    create_for_engagement(db, item, current_user)
    _audit(db, current_user, "engagement", item.id, "status_changed", before={"status": before}, after={"status": item.status})
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.get("/engagements/{engagement_id}/timeline")
def engagement_timeline(engagement_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    item = get_engagement_for_user(db, engagement_id, current_user)
    audits = db.query(SRMAuditLog).filter(scoped(SRMAuditLog.organization_id, current_user)).filter(
        ((SRMAuditLog.entity_type == "engagement") & (SRMAuditLog.entity_id == item.id))
        | ((SRMAuditLog.entity_type == "sales_order") & (SRMAuditLog.entity_id == item.sales_order_id))
    ).order_by(SRMAuditLog.created_at.asc()).all()
    links = db.query(SRMEngagementLink).filter(SRMEngagementLink.engagement_id == item.id).all()
    return {"engagement": _serialize(item), "links": [_serialize(link) for link in links], "audit": [_serialize(audit) for audit in audits]}


@router.get("/engagements/{engagement_id}/lifecycle")
def engagement_lifecycle(engagement_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    item = get_engagement_for_user(db, engagement_id, current_user)
    sales_order = db.query(SRMSalesOrder).filter(SRMSalesOrder.id == item.sales_order_id, SRMSalesOrder.deleted_at == None).first() if item.sales_order_id else None
    contract = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.id == item.contract_id, SRMContract.deleted_at == None).first() if item.contract_id else None
    billing_plan = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user)).filter(SRMBillingPlan.engagement_id == item.id).first()
    invoices = authorized_invoice_query(db, current_user).filter(scoped(SRMInvoice.organization_id, current_user)).filter(SRMInvoice.engagement_id == item.id, SRMInvoice.deleted_at == None).order_by(SRMInvoice.id.desc()).all()
    links = db.query(SRMEngagementLink).filter(SRMEngagementLink.engagement_id == item.id).all()
    audits = db.query(SRMAuditLog).filter(scoped(SRMAuditLog.organization_id, current_user)).filter(
        ((SRMAuditLog.entity_type == "engagement") & (SRMAuditLog.entity_id == item.id))
        | ((SRMAuditLog.entity_type == "sales_order") & (SRMAuditLog.entity_id == item.sales_order_id))
        | ((SRMAuditLog.entity_type == "billing_plan") & (SRMAuditLog.entity_id == (billing_plan.id if billing_plan else 0)))
    ).order_by(SRMAuditLog.created_at.asc()).all()
    project = None
    if item.pms_project_id:
        try:
            from app.apps.project_management.models import PMSProject

            project = db.query(PMSProject).filter(PMSProject.id == item.pms_project_id, PMSProject.deleted_at == None).first()
        except Exception:
            project = None
    return {
        "engagement": _serialize(item),
        "sales_order": _serialize(sales_order),
        "contract": _serialize(contract),
        "billing_plan": _serialize(billing_plan),
        "invoices": [_serialize(invoice) for invoice in invoices],
        "pms_project": _serialize(project),
        "links": [_serialize(link) for link in links],
        "audit": [_serialize(audit) for audit in audits],
    }


@router.post("/engagements/{engagement_id}/create-pms-project")
def create_pms_project(engagement_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    lock_tenant(db,current_user)
    _require_open_engagement(get_engagement_for_user(db,engagement_id,current_user))
    company_id = bos_company_id_for(current_user)
    if not is_module_enabled(db, "project_management", company_id):
        db.add(BOSLifecycleEvent(company_id=company_id, module_key="srm", entity_type="engagement", entity_id=str(engagement_id), event_name="srm_pms_handoff_skipped", status="skipped", message="PMS is not enabled", source_module="srm", target_module="project_management", actor_user_id=current_user.id))
        db.commit()
        return {"status": "skipped", "idempotent": True, "message": "PMS is not enabled", "engagement": None, "project": None}
    lock_tenant(db, current_user)
    engagement = get_engagement_for_user(db, engagement_id, current_user)
    if engagement.pms_project_id:
        try:
            from app.apps.project_management.models import PMSProject

            existing_project = db.query(PMSProject).filter(PMSProject.id == engagement.pms_project_id, PMSProject.organization_id == engagement.organization_id, PMSProject.deleted_at == None).first()
        except Exception:
            existing_project = None
        if not existing_project:
            raise HTTPException(409, "Linked delivery project is no longer available. Review the engagement link before retrying.")
        _audit(db, current_user, "engagement", engagement.id, "pms_project_idempotent", after={"pms_project_id": engagement.pms_project_id})
        db.commit()
        return {"idempotent": True, "engagement": _serialize(engagement), "project": _serialize(existing_project)}
    order = db.query(SRMSalesOrder).filter(SRMSalesOrder.id == engagement.sales_order_id, SRMSalesOrder.deleted_at == None).first() if engagement.sales_order_id else None
    if not order or order.status != "confirmed":
        raise HTTPException(status_code=400, detail="PMS project can only be created after the SRM sales order is confirmed")
    try:
        from app.apps.project_management.models import PMSMilestone, PMSProject, PMSProjectMember, PMSTask
    except Exception as exc:
        raise HTTPException(status_code=400, detail="PMS module is not available") from exc
    project_key = f"SRM{engagement.id}"
    project = PMSProject(
        organization_id=engagement.organization_id,
        manager_user_id=engagement.project_manager_user_id or current_user.id,
        owner_user_id=engagement.assigned_user_id or current_user.id,
        name=engagement.name,
        project_key=project_key,
        category="SRM Engagement",
        description=f"Created from SRM engagement {engagement.engagement_number}",
        status="Active",
        budget_amount=engagement.budget_amount,
        billing_status="Unbilled",
        is_client_visible=True,
    )
    db.add(project)
    db.flush()
    db.add(PMSProjectMember(project_id=project.id, user_id=project.manager_user_id, role="Project Manager", allocation_percent=100))
    kickoff = PMSMilestone(project_id=project.id, owner_user_id=project.manager_user_id, name="Kickoff", status="Not Started", progress_percent=0)
    db.add(kickoff)
    db.flush()
    lines = db.query(SRMSalesOrderLine).filter(SRMSalesOrderLine.sales_order_id == order.id).order_by(SRMSalesOrderLine.id.asc()).all()
    for index, line in enumerate(lines, start=1):
        milestone = PMSMilestone(
            project_id=project.id,
            owner_user_id=project.manager_user_id,
            name=line.description or f"Commercial line {index}",
            status="Not Started",
            progress_percent=0,
        )
        db.add(milestone)
        db.flush()
        from app.apps.srm.commercial_models import MilestoneBillingSource
        plans = db.query(SRMBillingPlan.id).filter(SRMBillingPlan.engagement_id == engagement.id)
        candidates = db.query(SRMBillingMilestone).filter(SRMBillingMilestone.billing_plan_id.in_(plans)).all()
        source = next((m for m in candidates if (m.metadata_json or {}).get("sales_order_line_id") == line.id), None)
        if source:
            db.add(MilestoneBillingSource(pms_milestone_id=milestone.id, billing_milestone_id=source.id))
        db.add(PMSTask(
            project_id=project.id,
            milestone_id=milestone.id,
            assignee_user_id=project.manager_user_id,
            reporter_user_id=current_user.id,
            title=line.description or f"Deliver service line {index}",
            description=f"Created from SRM sales order line {line.id}",
            task_key=f"{project.project_key}-{index}",
            status="To Do",
            priority="Medium",
            estimated_hours=8,
            is_client_visible=True,
        ))
    from app.apps.srm.commercial_models import ProjectCommercial, SalesTeamAssignment
    shared_assignment = db.get(SalesTeamAssignment, order.id)
    from app.apps.crm.models import CRMCompany, CRMContact
    buyer = db.query(CRMCompany).filter(CRMCompany.id == engagement.customer_id, scoped(CRMCompany.organization_id, current_user), CRMCompany.deleted_at.is_(None)).first()
    from app.models.company import Company
    from app.apps.srm.services.commercial import seller as authorized_seller
    source_seller_id = (order.metadata_json or {}).get("seller_id") or tenant(current_user)
    if not isinstance(source_seller_id, int) or isinstance(source_seller_id, bool):
        raise HTTPException(422, "Commercial seller must use an explicit legal entity ID")
    legal_entity = db.get(Company, source_seller_id)
    if (order.metadata_json or {}).get("seller_id"):
        authorized_seller(db, source_seller_id, current_user)
    if buyer and legal_entity:
        contact = db.query(CRMContact).filter(CRMContact.id == order.crm_contact_id, CRMContact.company_id == buyer.id, scoped(CRMContact.organization_id, current_user)).first() if order.crm_contact_id else None
        db.add(ProjectCommercial(project_id=project.id, customer_id=buyer.id, seller_id=source_seller_id, contact_id=contact.id if contact else None,
            team_id=shared_assignment.team_id if shared_assignment else buyer.assigned_team_id, currency=engagement.currency, opportunity_id=engagement.crm_deal_id, sales_order_id=order.id, engagement_id=engagement.id, updated_by=current_user.id))
    engagement.pms_project_id = project.id
    engagement.status = "project_created"
    db.add(SRMEngagementLink(engagement_id=engagement.id, linked_module="project_management", linked_entity_type="project", linked_entity_id=project.id, label=project.project_key))
    _audit(db, current_user, "engagement", engagement.id, "pms_project_created", after={"pms_project_id": project.id})
    _notify(db, project.manager_user_id, "PMS project created", f"{project.project_key} was created from SRM engagement {engagement.engagement_number}.", "project", project.id, f"/pms/projects/{project.id}")
    _notify(db, engagement.assigned_user_id, "SRM engagement linked to PMS", f"{engagement.engagement_number} is linked to PMS project {project.project_key}.", "engagement", engagement.id, f"/srm/engagements/{engagement.id}")
    db.commit()
    return {"idempotent": False, "engagement": _serialize(engagement), "project": _serialize(project)}


@router.get("/billing-plans")
def list_billing_plans(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    return [_serialize(item) for item in db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user)).order_by(SRMBillingPlan.id.desc()).limit(200).all()]


@router.post("/sales-orders/{sales_order_id}/billing-plan", status_code=201)
def create_billing_plan_from_sales_order(sales_order_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    order = get_sales_order_for_user(db, sales_order_id, current_user)
    engagement = db.query(SRMEngagement).filter(SRMEngagement.sales_order_id == order.id, SRMEngagement.deleted_at == None).first()
    if not engagement:
        raise HTTPException(status_code=400, detail="Sales order must have an SRM engagement before billing plan creation")
    contract = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.sales_order_id == order.id, SRMContract.deleted_at == None).first()
    plan = _ensure_billing_plan_from_sales_order(db, current_user, order, engagement, contract)
    db.commit()
    db.refresh(plan)
    milestones = db.query(SRMBillingMilestone).filter(SRMBillingMilestone.billing_plan_id == plan.id).all()
    return _serialize(plan) | {"milestones": [_serialize(milestone) for milestone in milestones]}


@router.post("/billing-plans", status_code=201)
def create_billing_plan(data: SRMBillingPlanCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    lock_tenant(db,current_user)
    engagement = get_engagement_for_user(db, data.engagement_id, current_user)
    _require_open_engagement(engagement)
    if data.billing_type not in {"fixed_fee", "milestone", "t&m", "time_and_material", "recurring", "hybrid"}:
        raise HTTPException(status_code=400, detail="Invalid billing plan type")
    item = SRMBillingPlan(organization_id=engagement.organization_id, created_by=current_user.id, **data.model_dump(exclude={"milestones"}))
    db.add(item)
    db.flush()
    for milestone in data.milestones:
        db.add(SRMBillingMilestone(billing_plan_id=item.id, **milestone.model_dump()))
    _audit(db, current_user, "billing_plan", item.id, "created", after=_serialize(item))
    db.commit()
    db.refresh(item)
    milestones = db.query(SRMBillingMilestone).filter(SRMBillingMilestone.billing_plan_id == item.id).all()
    return _serialize(item) | {"milestones": [_serialize(milestone) for milestone in milestones]}


@router.get("/billing-plans/{billing_plan_id}")
def get_billing_plan(billing_plan_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_manage", "srm_admin"))):
    item = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user)).filter(SRMBillingPlan.id == billing_plan_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Billing plan not found")
    engagement = get_engagement_for_user(db, item.engagement_id, current_user)
    sales_order = db.query(SRMSalesOrder).filter(SRMSalesOrder.id == engagement.sales_order_id, SRMSalesOrder.deleted_at == None).first() if engagement.sales_order_id else None
    contract = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.id == engagement.contract_id, SRMContract.deleted_at == None).first() if engagement.contract_id else None
    milestones = db.query(SRMBillingMilestone).filter(SRMBillingMilestone.billing_plan_id == item.id).all()
    invoices = authorized_invoice_query(db, current_user).filter(scoped(SRMInvoice.organization_id, current_user)).filter(SRMInvoice.engagement_id == engagement.id, SRMInvoice.deleted_at == None).order_by(SRMInvoice.id.desc()).limit(20).all()
    invoiced_value = sum(_decimal(invoice.total_amount) for invoice in invoices)
    audits = db.query(SRMAuditLog).filter(scoped(SRMAuditLog.organization_id, current_user)).filter(
        ((SRMAuditLog.entity_type == "billing_plan") & (SRMAuditLog.entity_id == item.id))
        | ((SRMAuditLog.entity_type == "billing_milestone") & (SRMAuditLog.entity_id.in_([milestone.id for milestone in milestones] or [0])))
    ).order_by(SRMAuditLog.created_at.desc()).limit(30).all()
    return _serialize(item) | {
        "sales_order": _serialize(sales_order),
        "engagement": _serialize(engagement),
        "contract": _serialize(contract),
        "milestones": [_serialize(milestone) for milestone in milestones],
        "invoices": [_serialize(invoice) for invoice in invoices],
        "invoiced_value": float(invoiced_value),
        "balance_value": float(_decimal(item.total_amount) - invoiced_value),
        "audit": [_serialize(audit) for audit in audits],
    }


@router.patch("/billing-plans/{billing_plan_id}")
def update_billing_plan(billing_plan_id: int, data: SRMBillingPlanUpdate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    item = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user)).filter(SRMBillingPlan.id == billing_plan_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Billing plan not found")
    get_engagement_for_user(db, item.engagement_id, current_user)
    before = _serialize(item)
    for key, value in data.model_dump(exclude_unset=True).items():
        setattr(item, key, value)
    _audit(db, current_user, "billing_plan", item.id, "updated", before=before, after=data.model_dump(exclude_unset=True))
    db.commit()
    db.refresh(item)
    return _serialize(item)


def _accessible_milestone(db, milestone_id, user):
    milestone=db.query(SRMBillingMilestone).filter_by(id=milestone_id).with_for_update().first()
    if not milestone: raise HTTPException(404,"Billing milestone not found")
    plan=db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id,user),SRMBillingPlan.id==milestone.billing_plan_id).first()
    if not plan: raise HTTPException(404,"Billing milestone not found")
    _require_open_engagement(get_engagement_for_user(db,plan.engagement_id,user))
    return milestone,plan


@router.patch("/billing-milestones/{milestone_id}")
def amend_billing_milestone(milestone_id: int,data: SRMBillingMilestoneAmend,db: Session=Depends(get_db),current_user: User=Depends(RequirePermission("srm_manage","srm_admin"))):
    lock_tenant(db,current_user)
    milestone,plan=_accessible_milestone(db,milestone_id,current_user)
    if milestone.invoice_draft_id or milestone.status=="invoiced": raise HTTPException(409,"An invoiced milestone cannot be amended")
    if not data.reason.strip(): raise HTTPException(422,"An amendment reason is required")
    if _decimal(milestone.amount)!=data.expected_amount or milestone.due_date!=data.expected_due_date: raise HTTPException(409,"Milestone changed; refresh before amending")
    before=_serialize(milestone)
    plan.total_amount=_decimal(plan.total_amount)+data.amount-_decimal(milestone.amount)
    milestone.amount,milestone.due_date,milestone.status=data.amount,data.due_date,"pending"
    _audit(db,current_user,"billing_milestone",milestone.id,"amended",before=before,after={"amount":str(data.amount),"due_date":str(data.due_date) if data.due_date else None,"reason":data.reason.strip(),"status":"pending"})
    db.commit();db.refresh(milestone)
    return _serialize(milestone)


@router.post("/billing-milestones/{milestone_id}/approve")
def approve_billing_milestone(milestone_id: int,db: Session=Depends(get_db),current_user: User=Depends(RequirePermission("srm_invoice_approve","srm_admin"))):
    lock_tenant(db,current_user)
    milestone,plan=_accessible_milestone(db,milestone_id,current_user)
    if milestone.invoice_draft_id or milestone.status=="invoiced": raise HTTPException(409,"Milestone is already invoiced")
    before=milestone.status;milestone.status="approved"
    _audit(db,current_user,"billing_milestone",milestone.id,"approved",before={"status":before},after={"status":"approved"})
    db.commit();db.refresh(milestone)
    return _serialize(milestone)


@router.get("/billing-plans/{billing_plan_id}/eligibility")
def billing_eligibility(billing_plan_id: int,date_from: date,date_to: date,db: Session=Depends(get_db),current_user: User=Depends(RequirePermission("srm_view","srm_manage","srm_admin"))):
    if date_to<date_from: raise HTTPException(422,"End date must not precede start date")
    plan=db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id,current_user),SRMBillingPlan.id==billing_plan_id).first()
    if not plan: raise HTTPException(404,"Billing plan not found")
    engagement=get_engagement_for_user(db,plan.engagement_id,current_user)
    rows=[]
    if engagement.status not in {"closed","cancelled"} and plan.status=="active":
        rows=db.query(SRMBillingMilestone).filter(SRMBillingMilestone.billing_plan_id==plan.id,SRMBillingMilestone.invoice_draft_id==None,SRMBillingMilestone.status.in_(["approved","ready","completed"]),SRMBillingMilestone.due_date>=date_from,SRMBillingMilestone.due_date<=date_to).all()
    return {"rule":"Active plan; approved, unbilled milestones with due dates in the inclusive range","milestones":[_serialize(row) for row in rows]}


@router.post("/billing-plans/{billing_plan_id}/milestones", status_code=201)
def add_billing_milestone(billing_plan_id: int, data: SRMBillingMilestoneInput, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    item = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user)).filter(SRMBillingPlan.id == billing_plan_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Billing plan not found")
    get_engagement_for_user(db, item.engagement_id, current_user)
    milestone = SRMBillingMilestone(billing_plan_id=item.id, **data.model_dump())
    db.add(milestone)
    item.total_amount = _decimal(item.total_amount) + _decimal(data.amount)
    db.flush()
    _audit(db, current_user, "billing_milestone", milestone.id, "created", after=_serialize(milestone))
    db.commit()
    db.refresh(milestone)
    return _serialize(milestone)


def _billing_plan_status(billing_plan_id: int, target_status: str, action: str, db: Session, current_user: User):
    item = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user)).filter(SRMBillingPlan.id == billing_plan_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Billing plan not found")
    get_engagement_for_user(db, item.engagement_id, current_user)
    _transition(item.status, target_status, BILLING_PLAN_TRANSITIONS, "billing plan")
    before = item.status
    item.status = target_status
    _audit(db, current_user, "billing_plan", item.id, action, before={"status": before}, after={"status": item.status})
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.post("/billing-plans/{billing_plan_id}/recurring-schedule")
def create_recurring_schedule(billing_plan_id: int, start_date: date | None = None, amount: Decimal | None = Query(default=None, gt=0), occurrences: int | None = Query(default=None, ge=1, le=120), payment_terms_days: int = Query(default=30, ge=0, le=365), automatic_drafts: bool = False, notify_on_creation: bool = True, never_expires: bool = False, interval: int = Query(default=1, ge=1, le=120), payment_mode_id: int | None = None, salesperson_id: int | None = None, order_number: str = Query(default="", max_length=80), end_date: date | None = None, invoice_template: Literal["standard", "compact", "detailed"] = "standard", subject: str = Query(default="", max_length=180), customer_notes: str = Query(default="", max_length=4000), terms: str = Query(default="", max_length=4000), payload: SRMRecurringScheduleInput | None = Body(default=None), db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    if payload is not None:
        start_date, amount, occurrences = payload.start_date, payload.amount, payload.occurrences
        payment_terms_days, automatic_drafts, never_expires = payload.payment_terms_days, payload.automatic_drafts, payload.never_expires
        payment_mode_id, salesperson_id, order_number = payload.payment_mode_id, payload.salesperson_id, payload.order_number
        end_date, invoice_template, subject = payload.end_date, payload.invoice_template, payload.subject
        customer_notes, terms = payload.customer_notes, payload.terms
        interval = payload.interval
        notify_on_creation = payload.notify_on_creation
    if start_date is None or amount is None or occurrences is None:
        raise HTTPException(422, "Start date, amount and occurrences are required")
    from app.apps.srm.services.recurrence import occurrence_dates
    from app.apps.srm.services.commercial import money
    money(amount)
    if amount != amount.quantize(Decimal("0.01")):
        raise HTTPException(422, "Recurring amounts support two decimal places")
    lock_tenant(db, current_user)
    if never_expires and end_date is not None: raise HTTPException(422, "Choose an end date or never expires")
    if automatic_drafts:
        from app.apps.srm.services.commercial import require
        require(current_user, "srm_invoice_create", "srm_admin")
    plan = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user), SRMBillingPlan.id == billing_plan_id).with_for_update().first()
    if not plan:
        raise HTTPException(404, "Billing plan not found")
    engagement = get_engagement_for_user(db, plan.engagement_id, current_user)
    if automatic_drafts:
        from app.apps.srm.services.commercial import customer
        if not engagement.customer_id: raise HTTPException(422, "Link a customer to the engagement before enabling automatic invoices")
        customer(db, engagement.customer_id, current_user)
    from app.shared.form_defaults import reference_queries
    references = reference_queries(db, _org(current_user))
    presentation = {"order_number": order_number, "notify_on_creation": notify_on_creation}
    for key, ident, label_key in [("payment_modes", payment_mode_id, "payment_method"), ("users", salesperson_id, "salesperson_name")]:
        if ident is not None:
            query, label = references[key]
            model = query.column_descriptions[0]["entity"]
            row = query.filter(model.id == ident).first()
            if row is None: raise HTTPException(422, "Selected payment mode or salesperson is unavailable")
            presentation[label_key] = getattr(row, label)
            presentation["payment_mode_id" if key == "payment_modes" else "salesperson_id"] = ident
    if plan.status in {"completed", "cancelled"}:
        raise HTTPException(409, "This billing plan is closed")
    try:
        dates = occurrence_dates(start_date, occurrences, plan.recurrence_rule or "", interval=interval)
    except ValueError as exc:
        raise HTTPException(422, str(exc))
    if end_date is not None:
        if end_date < start_date: raise HTTPException(422, "End date must not precede start date")
        dates = [due for due in dates if due <= end_date]
    existing = {row.due_date for row in db.query(SRMBillingMilestone).filter(SRMBillingMilestone.billing_plan_id == plan.id).all()}
    created = []
    for due in dates:
        if due in existing:
            continue
        row = SRMBillingMilestone(billing_plan_id=plan.id, name=f"{subject or plan.name} · {due.isoformat()}", due_date=due, amount=amount, status="ready" if automatic_drafts else "pending", metadata_json={**presentation, "recurring": True, "payment_terms_days": payment_terms_days, "automatic_drafts": automatic_drafts, "invoice_template": invoice_template, "subject": subject, "customer_notes": customer_notes, "terms": terms})
        db.add(row)
        created.append(row)
    from app.shared.models import ServicePolicy
    key = f"recurring-profile:{plan.organization_id or 1}:{plan.id}"
    profile = db.query(ServicePolicy).filter_by(scope_key=key, organization_id=plan.organization_id or 1).with_for_update().first()
    profile_before = profile.values_json if profile else None
    if profile is None:
        metadata = {**presentation, "recurring": True, "payment_terms_days": payment_terms_days, "automatic_drafts": automatic_drafts, "invoice_template": invoice_template, "subject": subject, "customer_notes": customer_notes, "terms": terms}
        profile = ServicePolicy(scope_key=key, organization_id=plan.organization_id or 1, module_key="srm", kind="recurring_profile", updated_by=current_user.id, values_json={"ongoing": never_expires, "interval": interval, "start_date": start_date.isoformat(), "next_index": occurrences, "amount": str(amount), "rule": plan.recurrence_rule, "metadata": metadata})
        db.add(profile)
    elif never_expires and profile.values_json.get("start_date") != start_date.isoformat():
        raise HTTPException(409, "An ongoing schedule already exists for this plan")
    elif never_expires and not profile.values_json.get("ongoing", True):
        metadata = {**presentation, "recurring": True, "payment_terms_days": payment_terms_days, "automatic_drafts": automatic_drafts, "invoice_template": invoice_template, "subject": subject, "customer_notes": customer_notes, "terms": terms}
        profile.values_json = {**profile.values_json, "ongoing": True, "interval": interval, "metadata": metadata, "amount": str(amount), "rule": plan.recurrence_rule}
        profile.updated_by = current_user.id
        profile.version += 1
    plan.total_amount = _decimal(plan.total_amount) + amount * len(created)
    db.flush()
    _audit(db, current_user, "billing_plan", plan.id, "recurring_schedule_created", before={"profile": profile_before}, after={"created": len(created), "start_date": start_date.isoformat(), "profile": profile.values_json, "profile_version": profile.version})
    db.commit()
    return {"created": len(created), "skipped": len(dates) - len(created), "milestones": [_serialize(row) for row in created]}


@router.post("/billing-plans/{billing_plan_id}/activate")
def activate_billing_plan(billing_plan_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _billing_plan_status(billing_plan_id, "active", "activated", db, current_user)


@router.post("/billing-plans/{billing_plan_id}/pause")
def pause_billing_plan(billing_plan_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _billing_plan_status(billing_plan_id, "paused", "paused", db, current_user)


@router.post("/billing-plans/{billing_plan_id}/complete")
def complete_billing_plan(billing_plan_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _billing_plan_status(billing_plan_id, "completed", "completed", db, current_user)


@router.post("/billing-plans/{billing_plan_id}/cancel")
def cancel_billing_plan(billing_plan_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_admin"))):
    return _billing_plan_status(billing_plan_id, "cancelled", "cancelled", db, current_user)


def _create_invoice_from_lines(
    db: Session,
    user: User,
    source_type: str,
    source_id: int | None,
    engagement: SRMEngagement | None,
    sales_order: SRMSalesOrder | None,
    lines: list[dict],
    currency: str,
    billing_plan_id: int | None = None,
) -> SRMInvoice:
    lock_tenant(db, user)
    _require_open_engagement(engagement)
    from app.apps.srm.industry_api import guard_billing_mode
    guard_billing_mode(db, user, source_type, sales_order=sales_order, engagement=engagement)
    from app.apps.srm.services.commercial import currency_code
    currency_code(currency)
    lines = normalize_lines(lines, currency)
    _assert_invoice_source_available(db, source_type, source_id)
    if not lines:
        raise HTTPException(status_code=400, detail="At least one invoice line is required")
    for line in lines:
        line_source_type = line.get("source_type") or source_type
        line_source_id = line.get("source_id") if line.get("source_id") is not None else source_id
        _assert_invoice_source_available(db, line_source_type, line_source_id)
    subtotal = sum((_decimal(line.get("quantity", 1)) * _decimal(line.get("unit_price", 0))).quantize(currency_unit(currency), rounding=ROUND_HALF_UP) for line in lines)
    discount = sum(_decimal(line.get("discount_amount", 0)) for line in lines)
    tax = sum(_decimal(line.get("tax_amount", 0)) for line in lines)
    total = sum(_decimal(line.get("line_total")) if line.get("line_total") is not None else (_decimal(line.get("quantity", 1)) * _decimal(line.get("unit_price", 0)) + _decimal(line.get("tax_amount", 0))) for line in lines)
    from app.apps.srm.services.commercial import money
    for value in [subtotal, tax, discount, total]:
        money(value)
    org_id = (engagement.organization_id if engagement else None) or (sales_order.organization_id if sales_order else _org(user))
    draft = SRMInvoiceDraft(
        organization_id=org_id,
        sales_order_id=sales_order.id if sales_order else None,
        engagement_id=engagement.id if engagement else None,
        billing_plan_id=billing_plan_id,
        customer_id=(engagement.customer_id if engagement else None) or (sales_order.customer_id if sales_order else None),
        source_type=source_type,
        currency=currency,
        subtotal=subtotal,
        discount_amount=discount,
        tax_amount=tax,
        total_amount=total,
        created_by=user.id,
    )
    db.add(draft)
    db.flush()
    from app.shared.form_defaults import effective as form_defaults
    branch = getattr(user, "_suite_branch_id", None)
    defaults = form_defaults(db, org_id, "srm", branch if isinstance(branch, int) else None)["values"]
    invoice = SRMInvoice(
        organization_id=org_id,
        invoice_number=_next_number(db, SRMInvoice, "INV", "invoice_number", org_id, actor=user),
        invoice_draft_id=draft.id,
        sales_order_id=draft.sales_order_id,
        engagement_id=draft.engagement_id,
        customer_id=draft.customer_id,
        status="draft",
        issue_date=date.today(),
        due_date=date.today() + timedelta(days=defaults["payment_terms_days"]),
        currency=currency,
        subtotal=subtotal,
        discount_amount=discount,
        tax_amount=tax,
        total_amount=total,
        balance_amount=total,
        created_by=user.id,
    )
    db.add(invoice)
    db.flush()
    from app.shared.form_defaults import capture_document_defaults
    capture_document_defaults(db, org_id, "srm", "invoice", invoice.id, user)
    for line in lines:
        db.add(SRMInvoiceLine(
            invoice_id=invoice.id,
            source_type=line.get("source_type") or source_type,
            source_id=line.get("source_id") if line.get("source_id") is not None else source_id,
            description=line["description"],
            quantity=line.get("quantity", 1),
            unit_price=line.get("unit_price", 0),
            discount_amount=line.get("discount_amount", 0),
            tax_amount=line.get("tax_amount", 0),
            line_total=line.get("line_total"),
        ))
    db.add(SRMInvoiceHistory(invoice_id=invoice.id, to_status="draft", actor_user_id=user.id, notes="Invoice draft created"))
    _audit(db, user, "invoice", invoice.id, "draft_created", after={"source_type": source_type, "source_id": source_id})
    _notify(db, user.id, "Invoice draft created", f"{invoice.invoice_number} is ready for review.", "invoice", invoice.id, f"/srm/invoices/{invoice.id}", source_record=invoice)
    return invoice


def _create_invoice_from_amount(db: Session, user: User, source_type: str, source_id: int, engagement: SRMEngagement | None, sales_order: SRMSalesOrder | None, amount: Decimal, description: str, currency: str, billing_plan_id: int | None = None) -> SRMInvoice:
    return _create_invoice_from_lines(
        db,
        user,
        source_type,
        source_id,
        engagement,
        sales_order,
        [{"description": description, "quantity": 1, "unit_price": amount, "line_total": amount}],
        currency,
        billing_plan_id=billing_plan_id,
    )


@router.post("/invoices/draft-from-sales-order/{sales_order_id}", status_code=201)
def draft_from_sales_order(sales_order_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_create", "srm_admin"))):
    order = get_sales_order_for_user(db, sales_order_id, current_user)
    invoice = _create_invoice_from_lines(db, current_user, "sales_order", order.id, None, order,
        [{"source_type": "sales_order_line", "source_id": line.id, "description": line.description or order.title, "quantity": line.quantity, "unit_price": line.unit_price, "tax_amount": line.tax_amount, "discount_amount": line.discount_amount} for line in order.lines] or [{"description": order.title, "quantity": 1, "unit_price": order.total_amount}], order.currency)
    db.commit()
    db.refresh(invoice)
    return _invoice_payload(invoice)


@router.post("/invoices/draft-from-engagement/{engagement_id}", status_code=201)
def draft_from_engagement(engagement_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_create", "srm_admin"))):
    engagement = get_engagement_for_user(db, engagement_id, current_user)
    invoice = _create_invoice_from_amount(db, current_user, "engagement", engagement.id, engagement, None, _decimal(engagement.budget_amount), engagement.name, engagement.currency)
    db.commit()
    db.refresh(invoice)
    return _invoice_payload(invoice)


def billing_milestone_line(db: Session, milestone: SRMBillingMilestone) -> dict:
    """Carry the agreed gross installment and explicit order-line tax basis."""
    amount = _decimal(milestone.amount)
    tax = discount = Decimal("0")
    source_id = (milestone.metadata_json or {}).get("sales_order_line_id")
    if source_id:
        line = db.get(SRMSalesOrderLine, source_id)
        plan = db.get(SRMBillingPlan, milestone.billing_plan_id)
        engagement = db.get(SRMEngagement, plan.engagement_id) if plan else None
        if not line or not engagement or line.sales_order_id != engagement.sales_order_id:
            raise HTTPException(422, "Billing milestone has an invalid commercial source mapping")
        gross = _decimal(line.line_total)
        if gross > 0:
            tax = (amount * _decimal(line.tax_amount) / gross).quantize(Decimal(".01"), rounding=ROUND_HALF_UP)
            discount = (amount * _decimal(line.discount_amount) / gross).quantize(Decimal(".01"), rounding=ROUND_HALF_UP)
    return {"source_type": "billing_milestone", "source_id": milestone.id, "description": milestone.name, "quantity": 1, "unit_price": amount - tax + discount, "tax_amount": tax, "discount_amount": discount}


@router.post("/invoices/draft-from-billing-milestone/{milestone_id}", status_code=201)
def draft_from_billing_milestone(milestone_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_create", "srm_admin"))):
    lock_tenant(db, current_user)
    milestone = db.query(SRMBillingMilestone).filter(SRMBillingMilestone.id == milestone_id).with_for_update().first()
    if not milestone:
        raise HTTPException(status_code=404, detail="Billing milestone not found")
    plan = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user)).filter(SRMBillingPlan.id == milestone.billing_plan_id).first()
    if not plan or not plan.engagement_id:
        raise HTTPException(422, "Billing milestone must belong to an accessible engagement")
    engagement = get_engagement_for_user(db, plan.engagement_id, current_user)
    _require_open_engagement(engagement)
    if milestone.due_date and milestone.due_date>date.today(): raise HTTPException(409,"Milestone is not yet due for billing")
    if milestone.invoice_draft_id:
        raise HTTPException(status_code=409, detail="Billing milestone is already invoiced")
    order = db.query(SRMSalesOrder).filter(SRMSalesOrder.id == engagement.sales_order_id).first() if engagement and engagement.sales_order_id else None
    if milestone.status not in {"approved", "ready", "completed"}:
        raise HTTPException(status_code=400, detail="Billing milestone must be approved or completed before invoicing")
    invoice = _create_invoice_from_lines(db, current_user, "billing_milestone", milestone.id, engagement, order, [billing_milestone_line(db, milestone)], plan.currency, billing_plan_id=plan.id)
    db.flush()
    from app.apps.srm.services.recurrence import apply_invoice_settings
    apply_invoice_settings(db, invoice, milestone)
    milestone.invoice_draft_id = invoice.invoice_draft_id
    milestone.status = "invoiced"
    _audit(db, current_user, "billing_milestone", milestone.id, "invoiced", after={"invoice_id": invoice.id, "invoice_draft_id": invoice.invoice_draft_id})
    db.commit()
    db.refresh(invoice)
    return _invoice_payload(invoice)


@router.get("/recurring-invoices/options")
def recurring_invoice_options(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_manage", "srm_invoice_create", "srm_admin"))):
    from app.shared.form_defaults import reference_queries
    references = reference_queries(db, _org(current_user))
    result = {}
    for key in ("payment_modes", "users"):
        query, label = references[key]
        result[key] = [{"value": row.id, "label": getattr(row, label)} for row in query.all()]
    return result


@router.post("/recurring-invoices/process-due")
def process_due_recurring_invoices(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_create", "srm_admin")), schedule_owner_id: int | None = None, schedule_plan_id: int | None = None):
    """Create eligible recurring drafts without approving or posting invoices."""
    lock_tenant(db, current_user)
    from app.apps.srm.services.recurrence import billing_today
    today = billing_today(db, current_user)
    query = db.query(SRMBillingMilestone, SRMBillingPlan).join(SRMBillingPlan, SRMBillingPlan.id == SRMBillingMilestone.billing_plan_id).filter(
        scoped(SRMBillingPlan.organization_id, current_user), SRMBillingPlan.status == "active",
        SRMBillingPlan.engagement_id.in_(engagement_query(db, current_user).with_entities(SRMEngagement.id)),
        SRMBillingMilestone.metadata_json["recurring"].as_boolean() == True,
        SRMBillingMilestone.due_date <= today, SRMBillingMilestone.invoice_draft_id == None,
        SRMBillingMilestone.status.in_(["approved", "ready", "completed"]),
    )
    if schedule_owner_id is not None:
        query = query.filter(SRMBillingPlan.created_by == schedule_owner_id)
    if schedule_plan_id is not None:
        query = query.filter(SRMBillingPlan.id == schedule_plan_id)
    rows = query.order_by(SRMBillingMilestone.due_date, SRMBillingMilestone.id).limit(100).with_for_update().all()
    invoices = []
    for milestone, plan in rows:
        if not (milestone.metadata_json or {}).get("recurring"):
            continue
        engagement = get_engagement_for_user(db, plan.engagement_id, current_user)
        if engagement.status in {"closed", "cancelled"}:
            continue
        from app.apps.srm.services.commercial import customer
        if not engagement.customer_id: raise HTTPException(409, "Recurring engagement has no linked customer")
        customer(db, engagement.customer_id, current_user)
        order = db.get(SRMSalesOrder, engagement.sales_order_id) if engagement.sales_order_id else None
        invoice = _create_invoice_from_lines(db, current_user, "billing_milestone", milestone.id, engagement, order, [billing_milestone_line(db, milestone)], plan.currency, billing_plan_id=plan.id)
        from app.apps.srm.services.recurrence import apply_invoice_settings
        apply_invoice_settings(db, invoice, milestone)
        milestone.invoice_draft_id = invoice.invoice_draft_id
        milestone.status = "invoiced"
        if (milestone.metadata_json or {}).get("notify_on_creation", True):
            _notify(db, current_user.id, "Recurring invoice draft created",
                    f"Review {invoice.invoice_number} before approval and sending.",
                    "invoice", invoice.id, f"/srm/invoices/{invoice.id}", company_id=invoice.organization_id)
        _audit(db, current_user, "billing_milestone", milestone.id, "recurring_invoice_created", after={"invoice_id": invoice.id})
        invoices.append(invoice.id)
    db.commit()
    return {"created": len(invoices), "invoice_ids": invoices}


@router.post("/invoices/draft-from-pms-milestone/{pms_milestone_id}", status_code=201)
def draft_from_pms_milestone(pms_milestone_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_create", "srm_admin"))):
    try:
        from app.apps.project_management.models import PMSMilestone
    except Exception as exc:
        raise HTTPException(status_code=400, detail="PMS milestones are not available") from exc
    milestone = db.query(PMSMilestone).filter(PMSMilestone.id == pms_milestone_id).first()
    if not milestone:
        raise HTTPException(status_code=404, detail="PMS milestone not found")
    from app.apps.srm.commercial_api import project as accessible_billing_project
    accessible_billing_project(db, milestone.project_id, current_user)
    if str(milestone.client_approval_status or "").lower() not in {"approved", "client approved", "accepted"} and not milestone.client_approved_at:
        raise HTTPException(status_code=400, detail="PMS milestone must be client-approved before invoicing")
    engagement = db.query(SRMEngagement).filter(SRMEngagement.pms_project_id == milestone.project_id, SRMEngagement.deleted_at == None).first()
    if not engagement:
        raise HTTPException(status_code=404, detail="No SRM engagement is linked to this PMS project")
    get_engagement_for_user(db, engagement.id, current_user)
    order = db.query(SRMSalesOrder).filter(SRMSalesOrder.id == engagement.sales_order_id).first() if engagement.sales_order_id else None
    from app.apps.srm.commercial_models import MilestoneBillingSource
    mapping = db.get(MilestoneBillingSource, milestone.id)
    if not mapping:
        raise HTTPException(422, "Map this milestone to a commercial billing milestone; names and project budgets cannot determine an invoice amount")
    return draft_from_billing_milestone(mapping.billing_milestone_id, db, current_user)


@router.post("/invoices/draft-from-timesheets", status_code=201)
def draft_from_timesheets(data: SRMTimeLogInvoiceRequest, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_create", "srm_admin"))):
    try:
        from app.apps.project_management.models import PMSTimeLog
    except Exception as exc:
        raise HTTPException(status_code=400, detail="PMS time logs are not available") from exc
    lock_tenant(db, current_user)
    logs = db.query(PMSTimeLog).filter(PMSTimeLog.id.in_(data.time_log_ids), PMSTimeLog.is_billable == True, PMSTimeLog.approval_status.in_(["Approved", "approved"])).all() if data.time_log_ids else []
    if len(logs) != len(set(data.time_log_ids)):
        raise HTTPException(status_code=400, detail="All selected time logs must be approved and billable")
    from app.apps.project_management.access import get_project_for_action
    from app.apps.srm.commercial_models import TimeBillingAllocation
    for project_id in {log.project_id for log in logs}:
        project = get_project_for_action(db, project_id, current_user, "browse")
        if not (project.organization_id == tenant(current_user) or project.organization_id is None and tenant(current_user) == 1):
            raise HTTPException(404, "Time source project not found")
    if len({log.project_id for log in logs}) > 1:
        raise HTTPException(422, "Invoice time from one project at a time")
    if db.query(TimeBillingAllocation).filter(TimeBillingAllocation.time_log_id.in_(data.time_log_ids)).first():
        raise HTTPException(409, "Time already reserved through project billing")
    minutes = sum(log.duration_minutes for log in logs)
    if not minutes:
        raise HTTPException(status_code=400, detail="No billable time logs selected")
    engagement = get_engagement_for_user(db, data.engagement_id, current_user) if data.engagement_id else None
    amount = Decimal(str(minutes)) / Decimal("60") * data.hourly_rate
    for time_log_id in data.time_log_ids:
        _assert_invoice_source_available(db, "pms_time_log", time_log_id)
    invoice = _create_invoice_from_lines(
        db,
        current_user,
        "timesheet",
        abs(hash(tuple(sorted(data.time_log_ids)))) % 100000000,
        engagement,
        None,
        [{
            "source_type": "pms_time_log",
            "source_id": log.id,
            "description": log.description or f"Billable time log {log.id}",
            "quantity": Decimal(str(log.duration_minutes)) / Decimal("60"),
            "unit_price": data.hourly_rate,
            "line_total": Decimal(str(log.duration_minutes)) / Decimal("60") * data.hourly_rate,
        } for log in logs],
        data.currency,
    )
    db.commit()
    db.refresh(invoice)
    return _invoice_payload(invoice) | {"time_log_ids": data.time_log_ids}


@router.post("/invoices/manual", status_code=201)
def manual_invoice(data: SRMManualInvoiceCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_create", "srm_admin"))):
    from uuid import UUID, uuid4
    from app.apps.srm.services.commercial import customer, seller, record
    from app.apps.srm.commercial_models import InvoiceContext
    from app.apps.crm.models import CRMContact
    lock_tenant(db, current_user)
    try:
        request_key = f"manual:{current_user.id}:" + str(UUID(data.request_id)) if data.request_id else str(uuid4())
    except ValueError:
        raise HTTPException(422, "Use a UUID request_id")
    previous = db.query(InvoiceContext).join(SRMInvoice, SRMInvoice.id == InvoiceContext.invoice_id).filter(InvoiceContext.request_id == request_key, scoped(SRMInvoice.organization_id, current_user), SRMInvoice.created_by == current_user.id).first()
    if previous:
        return _invoice_payload(invoice_for(db, previous.invoice_id, current_user), db)
    if data.customer_id:
        customer(db, data.customer_id, current_user)
    if data.seller_id:
        seller(db, data.seller_id, current_user)
    engagement = get_engagement_for_user(db, data.engagement_id, current_user) if data.engagement_id else None
    order = get_sales_order_for_user(db, data.sales_order_id, current_user) if data.sales_order_id else None
    lines = []
    for line in data.lines:
        payload = line.model_dump()
        if payload.get("source_type") not in {None, "manual", "external_adjustment"} or (payload.get("source_id") is not None and payload.get("source_type") != "external_adjustment"):
            raise HTTPException(422, "Manual invoices cannot reserve billing sources; use the source billing endpoint")
        if payload.get("source_type") == "external_adjustment":
            payload["source_type"] = f"external_adjustment_t{tenant(current_user)}"
        payload["source_type"] = payload.get("source_type") or "manual"
        lines.append(payload)
    invoice = _create_invoice_from_lines(db, current_user, "manual", None, engagement, order, lines, data.currency)
    effective_customer = data.customer_id or invoice.customer_id
    if data.customer_id and invoice.customer_id and data.customer_id != invoice.customer_id:
        raise HTTPException(422, "Invoice customer must match the commercial source")
    if data.contact_id and record(db, CRMContact, data.contact_id, current_user).company_id != effective_customer:
        raise HTTPException(422, "Billing contact must belong to the invoice customer")
    invoice.customer_id = effective_customer
    db.add(InvoiceContext(invoice_id=invoice.id, seller_id=data.seller_id or tenant(current_user), contact_id=data.contact_id, request_id=request_key, origin="srm"))
    if data.issue_date:
        invoice.issue_date = data.issue_date
    if data.due_date:
        invoice.due_date = data.due_date
    db.commit()
    db.refresh(invoice)
    return _invoice_payload(invoice)


@router.get("/invoice-drafts")
def list_invoice_drafts(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_view", "srm_invoice_create", "srm_invoice_approve", "srm_admin"))):
    drafts = db.query(SRMInvoiceDraft).filter(scoped(SRMInvoiceDraft.organization_id, current_user)).order_by(SRMInvoiceDraft.id.desc()).limit(200).all()
    invoices = {item.invoice_draft_id: item for item in authorized_invoice_query(db, current_user).filter(SRMInvoice.invoice_draft_id.in_([draft.id for draft in drafts])).all()} if drafts else {}
    return [{**_serialize(item), "invoice_id": invoices[item.id].id, "invoice_number": invoices[item.id].invoice_number, "invoice_status": invoices[item.id].status} for item in drafts if item.id in invoices]


@router.get("/invoices")
def list_invoices(summary_only: bool = False, search: str = Query("", max_length=220),
                  db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_view", "srm_invoice_create", "srm_invoice_approve", "srm_admin"))):
    from sqlalchemy.orm import selectinload
    from app.apps.srm.commercial_models import InvoiceContext, InvoiceDelivery
    from app.branches.presentation import prefetch_branch_names, record_branch_id
    query = authorized_invoice_query(db, current_user)
    term = search.strip()
    if term:
        query = query.filter(or_(
            SRMInvoice.invoice_number.icontains(term, autoescape=True),
            SRMInvoice.status.icontains(term, autoescape=True),
        ))
    query = query.order_by(SRMInvoice.id.desc()).limit(200)
    items = (query if summary_only else query.options(selectinload(SRMInvoice.lines))).all()
    if not items:
        return []
    prefetch_branch_names(db, items)
    selected = db.info.get('business_pack_scope') is not None
    if selected and not summary_only:
        return [_invoice_payload(item,db) for item in items]
    identities = [item.id for item in items]
    deliveries = {}
    if not selected:
        for row in db.query(InvoiceDelivery).filter(InvoiceDelivery.invoice_id.in_(identities)).order_by(InvoiceDelivery.id.desc()):
            deliveries.setdefault(row.invoice_id, row)
    if summary_only:
        from app.business_packs.financial_projections import delivery_status

        fields = ("id", "invoice_number", "status", "currency", "issue_date", "due_date", "updated_at",
                  "subtotal", "tax_amount", "total_amount", "paid_amount", "balance_amount")
        summaries = []
        for item in items:
            row = _serialize(item)
            latest = deliveries.get(item.id)
            delivery = delivery_status(db, item) if selected else (
                latest.status if latest else "legacy_sent" if item.sent_at else "not_sent"
            )
            summaries.append(
                {key: row[key] for key in fields}
                | {"branch_id": record_branch_id(item)}
                | _invoice_statuses(item, delivery)
            )
        return summaries
    contexts = {row.invoice_id: row for row in db.query(InvoiceContext).filter(InvoiceContext.invoice_id.in_(identities))}
    companies = {int(item.organization_id or 1) for item in items}
    jobs = {}
    for row in db.query(FAMPostingJob).filter(FAMPostingJob.company_id.in_(companies), FAMPostingJob.source_module == 'srm', FAMPostingJob.source_record_type == 'invoice', FAMPostingJob.source_record_id.in_(identities)).order_by(FAMPostingJob.id.desc()):
        jobs.setdefault((row.company_id, row.source_record_id), row)
    mappings = {}
    for row in db.query(FAMSRMMapping).filter(FAMSRMMapping.company_id.in_(companies), FAMSRMMapping.srm_record_type == 'invoice', FAMSRMMapping.srm_record_id.in_(identities)):
        mappings.setdefault((row.company_id, row.srm_record_id), []).append(row)
    accounting = {}
    for item in items:
        key = (int(item.organization_id or 1), item.id)
        job = jobs.get(key)
        accounting[item.id] = {'status': job.status if job else 'not_posted', 'voucher_id': job.voucher_id if job else None, 'job_id': job.id if job else None,
            'mappings': [{'fam_record_type': row.fam_record_type, 'fam_record_id': row.fam_record_id, 'mapping_status': row.mapping_status} for row in mappings.get(key, [])]}
    related = {'contexts': contexts, 'deliveries': deliveries, 'accounting': accounting}
    return [_invoice_payload(item, db, related) for item in items]


@router.get("/invoices/{invoice_id}")
def get_invoice(invoice_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_view", "srm_invoice_create", "srm_invoice_approve", "srm_admin"))):
    from app.apps.srm.access import has_any_permission
    from app.apps.srm.payments import can_record
    invoice = _get_invoice(db, invoice_id, current_user)
    payload = _invoice_payload(invoice, db)
    payload["can_request_payment"] = (
        payload["document_status"] == "issued"
        and payload["seller_id"] in {None, tenant(current_user)}
        and has_any_permission(current_user, {"srm_collection_create", "srm_admin"})
    )
    payload["can_record_payment"] = payload["document_status"] == "issued" and can_record(db, current_user)
    return payload


@router.patch("/invoices/{invoice_id}")
def patch_invoice(invoice_id: int, data: SRMInvoicePatch, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_create", "srm_admin"))):
    invoice = invoice_for(db, invoice_id, current_user, lock=True)
    if invoice.status not in {"draft", "pending_approval"}:
        raise HTTPException(409, "Issued invoices are immutable; use the accounting adjustment flow")
    updates = data.model_dump(exclude_unset=True)
    if set(updates) - {"issue_date", "due_date"}:
        raise HTTPException(422, "Only draft dates can be patched; totals are calculated from lines and finance approval issues the invoice")
    before = _serialize(invoice)
    for key, value in updates.items():
        setattr(invoice, key, value)
    _audit(db, current_user, "invoice", invoice.id, "updated", before=before, after=data.model_dump(mode="json", exclude_unset=True))
    db.commit()
    db.refresh(invoice)
    return _serialize(invoice)


@router.post("/invoices/{invoice_id}/lines", status_code=201)
def add_invoice_line(invoice_id: int, data: SRMInvoiceLineInput, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_create", "srm_admin"))):
    invoice = invoice_for(db, invoice_id, current_user, lock=True)
    if invoice.status not in {"draft", "pending_approval"}:
        raise HTTPException(status_code=400, detail="Invoice lines can only be changed before approval")
    if data.source_type and data.source_id:
        existing = db.query(SRMInvoiceLine).filter(SRMInvoiceLine.source_type == data.source_type, SRMInvoiceLine.source_id == data.source_id).first()
        if existing:
            raise HTTPException(status_code=409, detail="Invoice line source already billed")
    if data.source_type=="project_expense":
        raise HTTPException(422,"Reserve expenses through project billing")
    payload = normalize_lines([data.model_dump()],invoice.currency)[0]
    line = SRMInvoiceLine(invoice_id=invoice.id, **payload)
    db.add(line)
    _recalculate_invoice(db, invoice)
    _audit(db, current_user, "invoice_line", line.id, "created", after=_serialize(line))
    db.commit()
    db.refresh(line)
    return _serialize(line)


@router.post("/invoices/{invoice_id}/approve")
def approve_invoice(invoice_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_approve", "srm_admin"))):
    return approve_invoice_operation(invoice_id, db, current_user)


def approve_invoice_operation(invoice_id: int, db: Session, current_user: User, *, commit: bool = True) -> dict:
    """Issue the native invoice without committing a caller-owned checkout."""
    from app.apps.srm.services.commercial import require
    from app.access.service import check_background_access
    if not current_user.is_active or db.info.get('security_write_request') is False:
        raise HTTPException(403, 'An active actor and writable operation are required')
    require(current_user, 'srm_invoice_approve', 'srm_admin')
    check_background_access(db, current_user, 'srm', 'approve')
    invoice = invoice_for(db, invoice_id, current_user, lock=True)
    if invoice.status not in {"draft", "pending_approval", "approved"}:
        raise HTTPException(status_code=400, detail="Only draft or pending invoices can be approved")
    if invoice.approved_at:
        return _invoice_payload(invoice, db)
    issue_snapshot(db, invoice, current_user)
    before = invoice.status
    invoice.status = "approved"
    invoice.approved_by = current_user.id
    invoice.approved_at = datetime.now(timezone.utc)
    db.add(SRMInvoiceHistory(invoice_id=invoice.id, from_status=before, to_status="approved", actor_user_id=current_user.id))
    _audit(db, current_user, "invoice", invoice.id, "approved", before={"status": before}, after={"status": invoice.status})
    if commit:
        db.commit()
        db.refresh(invoice)
    else:
        db.flush()
    return _serialize(invoice)


@router.post("/invoices/{invoice_id}/send")
def send_invoice(invoice_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_create", "srm_admin"))):
    invoice = invoice_for(db, invoice_id, current_user, lock=True)
    from app.apps.srm.services.commercial import send
    from app.apps.srm.commercial_models import InvoiceDelivery
    lock_tenant(db, current_user)
    existing = db.query(InvoiceDelivery).filter_by(invoice_id=invoice.id).populate_existing().order_by(InvoiceDelivery.id.desc()).first()
    key = existing.request_id if existing else "initial-delivery"
    result = send(db, invoice, current_user, key)
    return _invoice_payload(invoice, db) | {"delivery": result}


@router.get("/invoices/{invoice_id}/pdf")
def invoice_pdf(invoice_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_invoice_view", "srm_invoice_create", "srm_invoice_approve", "srm_admin"))):
    invoice = _get_invoice(db, invoice_id, current_user)
    content = invoice_document(db, invoice)
    db.commit()  # Persist the generated file locator; invoice values remain unchanged.
    return Response(content=content, media_type="application/pdf", headers={"Content-Disposition": f'inline; filename="{invoice.invoice_number}.pdf"', "Cache-Control": "private, no-store"})


@router.post("/receipts", status_code=201)
def create_receipt(data: SRMReceiptCreate, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_collection_create", "srm_admin"))):
    return create_receipt_operation(data, db, current_user)


def create_receipt_operation(data, db, current_user, *, commit=True):
    lock_tenant(db, current_user)
    org_id = _org(current_user)
    exact_amount(data.amount,data.currency)
    if data.payment_method.strip().lower()=="wallet":
        from app.apps.srm.services.commercial import check_wallet_reference
        data.payment_method="wallet"
        data.reference_number=(data.reference_number or "").strip()
        check_wallet_reference(db,org_id,data.reference_number)
    item = SRMReceipt(organization_id=org_id, receipt_number=data.receipt_number or _next_number(db, SRMReceipt, "RCT", "receipt_number", org_id, actor=current_user), created_by=current_user.id, unallocated_amount=data.amount, **data.model_dump(exclude={"receipt_number"}))
    db.add(item)
    db.flush()
    _audit(db, current_user, "receipt", item.id, "created", after=_serialize(item))
    if commit:
        db.commit()
        db.refresh(item)
    else:
        db.flush()
    return _serialize(item)


@router.get("/receipts")
def list_receipts(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_collection_view", "srm_collection_create", "srm_admin"))):
    return [_serialize(item) | {"accounting_status": _srm_accounting_status(db, item.organization_id, "receipt", item.id,source=item)} for item in db.query(SRMReceipt).filter(scoped(SRMReceipt.organization_id, current_user)).order_by(SRMReceipt.id.desc()).limit(200).all()]


@router.get("/receipts/{receipt_id}")
def get_receipt(receipt_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_collection_view", "srm_collection_create", "srm_admin"))):
    item = db.query(SRMReceipt).filter(scoped(SRMReceipt.organization_id, current_user)).filter(SRMReceipt.id == receipt_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Receipt not found")
    allocations = db.query(SRMReceiptAllocation).filter(SRMReceiptAllocation.receipt_id == item.id).all()
    return _serialize(item) | {"allocations": [_serialize(allocation) | {"accounting_status": _srm_accounting_status(db, item.organization_id, "allocation", allocation.id,source=allocation)} for allocation in allocations], "accounting_status": _srm_accounting_status(db, item.organization_id, "receipt", item.id,source=item)}


@router.post("/receipts/{receipt_id}/confirm")
def confirm_receipt(receipt_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_collection_create", "srm_admin"))):
    return confirm_receipt_operation(receipt_id, db, current_user)


def confirm_receipt_operation(receipt_id, db, current_user, *, commit=True):
    receipt = db.query(SRMReceipt).filter(scoped(SRMReceipt.organization_id, current_user)).filter(SRMReceipt.id == receipt_id, scoped(SRMReceipt.organization_id, current_user)).with_for_update().first()
    if not receipt:
        raise HTTPException(status_code=404, detail="Receipt not found")
    _transition(receipt.status, "confirmed", RECEIPT_TRANSITIONS, "receipt")
    before = receipt.status
    receipt.status = "confirmed"
    _audit(db, current_user, "receipt", receipt.id, "confirmed", before={"status": before}, after={"status": receipt.status})
    if commit:
        db.commit()
        db.refresh(receipt)
    else:
        db.flush()
    return _serialize(receipt)


@router.post("/receipts/{receipt_id}/allocate")
def allocate_receipt(receipt_id: int, data: SRMReceiptAllocationRequest, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_collection_create", "srm_admin"))):
    return allocate_receipt_operation(receipt_id, data, db, current_user)


def allocate_receipt_operation(receipt_id, data, db, current_user, *, commit=True):
    lock_tenant(db, current_user)
    receipt = db.query(SRMReceipt).filter(scoped(SRMReceipt.organization_id, current_user)).filter(SRMReceipt.id == receipt_id).with_for_update().populate_existing().first()
    invoice = invoice_for(db, data.invoice_id, current_user, lock=True)
    if not receipt or not invoice:
        raise HTTPException(status_code=404, detail="Receipt or invoice not found")
    if data.request_id:
        previous = db.query(SRMReceiptAllocation).filter_by(receipt_id=receipt.id, request_id=str(data.request_id)).first()
        if previous:
            if previous.invoice_id != invoice.id or previous.amount != data.amount:
                raise HTTPException(409, "Allocation request key was already used with different details")
            return {"receipt": _serialize(receipt), "invoice": _serialize(invoice), "allocation": _serialize(previous)}
    if receipt.status not in {"draft", "confirmed", "partially_allocated", "allocated"}:
        raise HTTPException(409, "Cancelled or reversed receipts cannot be allocated")
    from app.apps.srm.commercial_models import InvoiceContext, ReceiptContext
    invoice_ctx, receipt_ctx = db.get(InvoiceContext, invoice.id), db.get(ReceiptContext, receipt.id)
    invoice_seller = invoice_ctx.seller_id if invoice_ctx else (invoice.organization_id or 1)
    receipt_seller = receipt_ctx.seller_id if receipt_ctx else (receipt.organization_id or 1)
    if invoice_seller != receipt_seller:
        raise HTTPException(422, "Receipt and invoice must use the same seller legal entity")
    if receipt.customer_id != invoice.customer_id or receipt.currency != invoice.currency or invoice.status in {"draft", "pending_approval", "cancelled"}:
        raise HTTPException(422, "Apply a matching customer/currency receipt to an issued invoice")
    if data.amount <= 0:
        raise HTTPException(status_code=400, detail="Allocation amount must be positive")
    exact_amount(data.amount,invoice.currency)
    if _decimal(receipt.unallocated_amount) < data.amount:
        raise HTTPException(status_code=400, detail="Receipt does not have enough unallocated amount")
    if _decimal(invoice.balance_amount) < data.amount:
        raise HTTPException(status_code=400, detail="Allocation amount exceeds invoice balance")
    if receipt.status == "draft":
        receipt.status = "confirmed"
    allocation = SRMReceiptAllocation(receipt_id=receipt.id, invoice_id=invoice.id, amount=data.amount, request_id=str(data.request_id) if data.request_id else None, allocated_by=current_user.id)
    db.add(allocation)
    receipt.unallocated_amount = _decimal(receipt.unallocated_amount) - data.amount
    receipt.status = "allocated" if receipt.unallocated_amount <= 0 else "partially_allocated"
    invoice.paid_amount = _decimal(invoice.paid_amount) + data.amount
    invoice.balance_amount = _decimal(invoice.total_amount) - _decimal(invoice.paid_amount)
    invoice.status = "paid" if invoice.balance_amount <= 0 else "partially_paid"
    from app.shared.offering_sales import fulfill_paid_invoice
    fulfill_paid_invoice(db, current_user, invoice)
    db.add(SRMRevenueEvent(organization_id=invoice.organization_id, engagement_id=invoice.engagement_id, invoice_id=invoice.id, event_type="cash_collected", amount=data.amount, currency=invoice.currency, recognized_on=date.today()))
    engagement = db.query(SRMEngagement).filter(SRMEngagement.id == invoice.engagement_id).first() if invoice.engagement_id else None
    if engagement:
        _create_profitability_snapshot(db, engagement, current_user)
    _audit(db, current_user, "receipt", receipt.id, "allocated", after={"invoice_id": invoice.id, "amount": float(data.amount)})
    if commit:
        db.commit()
    else:
        db.flush()
    return {"receipt": _serialize(receipt), "invoice": _serialize(invoice), "allocation": _serialize(allocation)}


def _mark_invoice_collection_status(invoice: SRMInvoice, status_value: str) -> None:
    if invoice.status in {"paid", "cancelled"}:
        return
    if status_value == "escalated":
        invoice.status = "overdue"
    elif status_value == "written_off":
        invoice.status = "cancelled"


@router.post("/collections/{invoice_id}/escalate")
def escalate_collection(invoice_id: int, data: SRMReminderRequest | None = None, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_collection_create", "srm_admin"))):
    invoice = invoice_for(db, invoice_id, current_user, lock=True)
    if invoice.balance_amount <= 0:
        raise HTTPException(status_code=400, detail="Paid invoices cannot be escalated")
    before = invoice.status
    _mark_invoice_collection_status(invoice, "escalated")
    reminder = SRMCollectionReminder(
        organization_id=invoice.organization_id,
        customer_id=invoice.customer_id,
        invoice_id=invoice.id,
        status="sent",
        reminder_type="escalation",
        scheduled_at=datetime.now(timezone.utc),
        sent_at=datetime.now(timezone.utc),
        message=(data.message if data else None) or "Collection escalation raised",
        created_by=current_user.id,
    )
    db.add(reminder)
    db.flush()
    _audit(db, current_user, "invoice", invoice.id, "collection_escalated", before={"status": before}, after={"status": invoice.status, "reminder_id": reminder.id})
    _notify(db, invoice.created_by, "Collection escalated", f"{invoice.invoice_number} has been escalated for collection.", "invoice", invoice.id, f"/srm/invoices/{invoice.id}")
    db.commit()
    return {"invoice": _serialize(invoice), "escalation": _serialize(reminder)}


@router.post("/collections/{invoice_id}/write-off-request")
def write_off_request(invoice_id: int, data: SRMWriteOffRequest | None = None, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_collection_create", "srm_admin"))):
    invoice = invoice_for(db, invoice_id, current_user, lock=True)
    if invoice.balance_amount <= 0:
        raise HTTPException(status_code=400, detail="Paid invoices cannot be written off")
    amount = data.amount if data and data.amount is not None else _decimal(invoice.balance_amount)
    if amount <= 0 or amount > _decimal(invoice.balance_amount):
        raise HTTPException(status_code=400, detail="Write-off amount must be within invoice balance")
    reminder = SRMCollectionReminder(
        organization_id=invoice.organization_id,
        customer_id=invoice.customer_id,
        invoice_id=invoice.id,
        status="queued",
        reminder_type="write_off_request",
        scheduled_at=datetime.now(timezone.utc),
        message=(data.reason if data else None) or "Write-off approval requested",
        created_by=current_user.id,
    )
    db.add(reminder)
    db.flush()
    _audit(db, current_user, "invoice", invoice.id, "write_off_requested", after={"amount": float(amount), "reason": data.reason if data else None, "request_id": reminder.id})
    _notify(db, invoice.created_by, "Write-off requested", f"{invoice.invoice_number} has a write-off request.", "invoice", invoice.id, f"/srm/invoices/{invoice.id}")
    db.commit()
    return {"invoice": _serialize(invoice), "write_off_request": _serialize(reminder)}


@router.get("/collections/aging")
def collections_aging(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_collection_view", "srm_collection_create", "srm_admin"))):
    from app.services.metrics.queries import business_day
    today = business_day(db,current_user)
    invoices = authorized_invoice_query(db, current_user).filter(scoped(SRMInvoice.organization_id, current_user)).filter(SRMInvoice.deleted_at == None, SRMInvoice.balance_amount > 0, SRMInvoice.status.notin_(["draft", "pending_approval", "cancelled", "written_off"])).all()
    buckets: dict[int, dict] = {}
    for invoice in invoices:
        customer_id = invoice.customer_id or 0
        code=(invoice.currency or "Unknown").strip().upper() or "Unknown"
        bucket = buckets.setdefault((customer_id,code), {"customer_id": customer_id,"currency":code, **{key: Decimal("0.00") for key in ("current_amount", "days_1_30", "days_31_60", "days_61_90", "days_90_plus", "total_outstanding")}})
        overdue_days = (today - invoice.due_date).days if invoice.due_date else 0
        amount = _decimal(invoice.balance_amount)
        if overdue_days <= 0:
            bucket["current_amount"] += amount
        elif overdue_days <= 30:
            bucket["days_1_30"] += amount
        elif overdue_days <= 60:
            bucket["days_31_60"] += amount
        elif overdue_days <= 90:
            bucket["days_61_90"] += amount
        else:
            bucket["days_90_plus"] += amount
        bucket["total_outstanding"] += amount
    # A read-only report must not overwrite a currency-less aging cache.
    return list(buckets.values())


@router.get("/collections/customer/{customer_id}")
def customer_collections(customer_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_collection_view", "srm_collection_create", "srm_admin"))):
    invoices = authorized_invoice_query(db, current_user).filter(scoped(SRMInvoice.organization_id, current_user)).filter(SRMInvoice.customer_id == customer_id, SRMInvoice.deleted_at == None).all()
    receipts = db.query(SRMReceipt).filter(scoped(SRMReceipt.organization_id, current_user)).filter(SRMReceipt.customer_id == customer_id).all()
    reminders = db.query(SRMCollectionReminder).filter(scoped(SRMCollectionReminder.organization_id, current_user)).filter(SRMCollectionReminder.customer_id == customer_id).all()
    return {"invoices": [_serialize(item) for item in invoices], "receipts": [_serialize(item) for item in receipts], "reminders": [_serialize(item) for item in reminders]}


@router.post("/collections/reminders/send")
def send_collection_reminder(data: SRMReminderRequest, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_collection_create", "srm_admin"))):
    invoice = authorized_invoice_query(db, current_user).filter(
        SRMInvoice.id == data.invoice_id,
    ).with_for_update(of=SRMInvoice).populate_existing().first() if data.invoice_id else None
    if not invoice:
        raise HTTPException(404, 'An authorized invoice is required for a payment reminder')
    if data.customer_id and data.customer_id != invoice.customer_id:
        raise HTTPException(422, 'Customer does not match the invoice')
    from app.apps.srm.services.collections import reminder_block_reason
    if reminder_block_reason(invoice):
        raise HTTPException(409, 'Only an issued invoice with an outstanding balance can be reminded')
    company = _org(current_user)
    now = datetime.now(timezone.utc)
    recent = db.query(SRMCollectionReminder).filter(
        SRMCollectionReminder.organization_id == company,
        SRMCollectionReminder.invoice_id == invoice.id,
        SRMCollectionReminder.reminder_type == "email",
        SRMCollectionReminder.scheduled_at >= now - timedelta(hours=1),
    ).order_by(SRMCollectionReminder.scheduled_at.desc(), SRMCollectionReminder.id.desc()).first()
    if recent:
        return _serialize(recent)

    from app.apps.communication.customer_models import CustomerRecipient
    from app.apps.communication.customer_service import bound_recipient_ids, queue_delivery, preference_allowed
    from app.apps.communication.customer_events import values
    bound = db.query(CustomerRecipient).filter_by(organization_id=company, active=True).filter(
        CustomerRecipient.role.in_({"billing", "primary"}),
        CustomerRecipient.id.in_(bound_recipient_ids("invoice", invoice.id, invoice, company)),
    )
    recipients = [recipient for recipient in bound if preference_allowed(db, recipient, "email", "transactional")]
    if not recipients:
        raise HTTPException(409, 'Link an opted-in billing recipient to this invoice or its sales order in Customer communications')
    item = SRMCollectionReminder(
        organization_id=company,
        customer_id=invoice.customer_id,
        invoice_id=invoice.id,
        status="queued",
        reminder_type="email",
        scheduled_at=now,
        sent_at=None,
        message=data.message or "Payment reminder",
        created_by=current_user.id,
    )
    db.add(item)
    db.flush()
    for recipient in recipients:
        queue_delivery(db, recipient, key=f'collection:{item.id}:{recipient.id}', kind='invoice', identity=invoice.id,
            snapshot=values(invoice), actor=current_user.id, reminder_id=item.id,
            subject='Payment reminder: {{reference}}', body=data.message or 'Hello {{name}}, payment of {{amount}} {{currency}} is pending for invoice {{reference}}.')
    _audit(db, current_user, "collection_reminder", item.id, "queued", after=_serialize(item))
    db.commit()
    db.refresh(item)
    return _serialize(item)


@router.get("/profitability")
def profitability(
    engagement_id: int | None = Query(default=None),
    project_id: int | None = Query(default=None),
    customer_id: int | None = Query(default=None),
    crm_deal_id: int | None = Query(default=None),
    sales_order_id: int | None = Query(default=None),
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_profitability_view", "srm_admin")),
):
    query = engagement_query(db, current_user)
    if engagement_id or project_id or customer_id or crm_deal_id or sales_order_id:
        if engagement_id:
            query = query.filter(SRMEngagement.id == engagement_id)
        if project_id:
            query = query.filter(SRMEngagement.pms_project_id == project_id)
        if customer_id:
            query = query.filter(SRMEngagement.customer_id == customer_id)
        if crm_deal_id:
            query = query.filter(SRMEngagement.crm_deal_id == crm_deal_id)
        if sales_order_id:
            query = query.filter(SRMEngagement.sales_order_id == sales_order_id)
        engagements = query.order_by(SRMEngagement.id).limit(101).all()
        if not engagements:
            raise HTTPException(status_code=404, detail="No profitability records found for the requested scope")
        if len(engagements) > 100:
            raise HTTPException(status_code=422, detail="Narrow the profitability filters to at most 100 engagements")
        results = [_profitability_payload(_calculate_profitability_snapshot(db, engagement, current_user)) for engagement in engagements]
        return results[0] if len(results) == 1 else results
    latest = db.query(SRMProfitabilitySnapshot).filter(scoped(SRMProfitabilitySnapshot.organization_id, current_user)).order_by(SRMProfitabilitySnapshot.snapshot_at.desc()).limit(100).all()
    return [_profitability_payload(item) for item in latest]


def _can_view_profitability(user: User) -> bool:
    from app.apps.srm.access import SRM_PROFITABILITY_PERMISSIONS, has_any_permission
    return has_any_permission(user, SRM_PROFITABILITY_PERMISSIONS)


@router.get("/reports")
def reports(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_profitability_view", "srm_admin"))):
    from app.apps.srm.services.recurrence import recurring_details
    aging = collections_aging(db, current_user)
    from app.services.metrics.sales import latest_profitability_query,invoice_statistics,scalar_currency
    from app.services.metrics.queries import business_day,business_context,amounts_by_currency
    invoices=authorized_invoice_query(db,current_user).filter(SRMInvoice.deleted_at.is_(None))
    values=invoice_statistics(invoices,business_day(db,current_user))
    payload = {"context":business_context(db,current_user),"currency_policy":"No conversion; unlike or unknown currencies have no scalar total. Latest profitability snapshot per engagement only.",
        "sales_order_report":{"count":sales_order_query(db,current_user).count()},
        "contract_report":{"count":db.query(SRMContract).filter(scoped(SRMContract.organization_id,current_user),SRMContract.deleted_at.is_(None)).count()},
        "invoice_register":{"count":invoices.count(),"total":scalar_currency(values["total_invoiced_value"]),"by_currency":values["total_invoiced_value"]},
        "recurring_invoice_details":recurring_details(db,current_user),
        "invoice_aging":aging,"collection_aging":aging,
        "customer_outstanding":{"total_outstanding":scalar_currency(values["outstanding_value"]),"by_currency":values["outstanding_value"],"customers":aging},
        "lead_to_cash_report":lead_to_cash_report(db,current_user)}
    if _can_view_profitability(current_user):
        query = latest_profitability_query(db, current_user)
        snapshots = [_profitability_payload(row) for row in query.all()]
        margins = query.join(SRMEngagement, SRMEngagement.id == SRMProfitabilitySnapshot.engagement_id)
        gross = amounts_by_currency(margins, SRMEngagement.currency, SRMProfitabilitySnapshot.gross_margin_amount)
        cash = amounts_by_currency(margins, SRMEngagement.currency, SRMProfitabilitySnapshot.cash_margin_amount)
        payload.update(
            engagement_profitability=snapshots,
            project_profitability=[row for row in snapshots if row.get("engagement_id")],
            customer_profitability=snapshots,
            sales_to_delivery_margin={"gross_margin_total": scalar_currency(gross), "by_currency": gross},
            cash_margin_report={"collected_total": scalar_currency(values["total_collected_value"]),
                "collected_by_currency": values["total_collected_value"], "cash_margin_total": scalar_currency(cash), "by_currency": cash},
        )
    return payload


def _dashboard_payload(db: Session, current_user: User, period: Literal["all", "3", "12", "custom"] = "all", start_date: date | None = None, end_date: date | None = None) -> dict:
    from app.services.metrics.sales import latest_profitability_query,invoice_statistics,scalar_currency
    from app.services.metrics.queries import business_context,business_day,amounts_by_currency
    org_id = _org(current_user)
    today = business_day(db,current_user)
    period_start = None
    period_end = None
    if period == "custom":
        if start_date is None or end_date is None:
            raise HTTPException(status_code=422, detail="Custom reporting requires both start_date and end_date.")
        if start_date > end_date:
            raise HTTPException(status_code=422, detail="Start date must be on or before end date.")
        period_start, period_end = start_date, end_date
    elif start_date is not None or end_date is not None:
        raise HTTPException(status_code=422, detail="Dates are only supported with period=custom.")
    elif period != "all":
        month_index = today.year * 12 + today.month - int(period)
        period_start = date(month_index // 12, month_index % 12 + 1, 1)
        period_end = today
    sales_orders = sales_order_query(db, current_user)
    if period_start is not None:
        from zoneinfo import ZoneInfo
        zone = ZoneInfo(business_context(db, current_user)["timezone"])
        start_instant = datetime.combine(period_start, datetime.min.time(), tzinfo=zone).astimezone(timezone.utc).replace(tzinfo=None)
        end_instant = datetime.combine(period_end, datetime.max.time(), tzinfo=zone).astimezone(timezone.utc).replace(tzinfo=None)
        sales_orders = sales_orders.filter(SRMSalesOrder.created_at >= start_instant, SRMSalesOrder.created_at <= end_instant)
    engagements = engagement_query(db, current_user)
    sales_order_ids = [item.id for item in sales_orders.with_entities(SRMSalesOrder.id).order_by(SRMSalesOrder.id).limit(20)]
    engagement_id_query = engagements.with_entities(SRMEngagement.id).order_by(None)
    engagement_ids = [item.id for item in engagement_id_query.order_by(SRMEngagement.id).limit(20)]

    invoice_query = authorized_invoice_query(db, current_user).filter(scoped(SRMInvoice.organization_id, current_user)).filter(SRMInvoice.deleted_at == None)
    invoice_draft_query = db.query(SRMInvoiceDraft).filter(scoped(SRMInvoiceDraft.organization_id,current_user))
    contract_query = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.deleted_at == None)
    billing_plan_query = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user))
    revenue_query = db.query(SRMRevenueEvent).filter(scoped(SRMRevenueEvent.organization_id, current_user))
    snapshot_query = latest_profitability_query(db,current_user)
    if not current_user.is_superuser:
        invoice_query = invoice_query.filter(SRMInvoice.organization_id == org_id)
        invoice_draft_query = invoice_draft_query.filter(SRMInvoiceDraft.organization_id == org_id)
        contract_query = contract_query.filter(SRMContract.organization_id == org_id)
        billing_plan_query = billing_plan_query.filter(SRMBillingPlan.organization_id == org_id)
        revenue_query = revenue_query.filter(SRMRevenueEvent.organization_id == org_id)
        snapshot_query = snapshot_query.filter(SRMProfitabilitySnapshot.organization_id == org_id)
    if engagement_ids:
        billing_plan_query = billing_plan_query.filter(SRMBillingPlan.engagement_id.in_(engagement_id_query))
        snapshot_query = snapshot_query.filter((SRMProfitabilitySnapshot.engagement_id.in_(engagement_id_query)) | (SRMProfitabilitySnapshot.engagement_id == None))
    elif not current_user.is_superuser:
        billing_plan_query = billing_plan_query.filter(SRMBillingPlan.engagement_id == None)

    # Preserve authorization and currency grouping while selecting an invoice cohort.
    # Paid/balance amounts are current values, not historical cash flow snapshots.
    if period_start is not None:
        invoice_query = invoice_query.filter(SRMInvoice.issue_date >= period_start, SRMInvoice.issue_date <= period_end)
        revenue_query = revenue_query.filter(SRMRevenueEvent.recognized_on >= period_start, SRMRevenueEvent.recognized_on <= period_end)

    total_invoiced = _decimal(invoice_query.with_entities(func.coalesce(func.sum(SRMInvoice.total_amount), 0)).scalar())
    total_collected = _decimal(invoice_query.with_entities(func.coalesce(func.sum(SRMInvoice.paid_amount), 0)).scalar())
    outstanding = _decimal(invoice_query.with_entities(func.coalesce(func.sum(SRMInvoice.balance_amount), 0)).scalar())
    overdue = _decimal(invoice_query.filter(SRMInvoice.balance_amount > 0, SRMInvoice.due_date < today).with_entities(func.coalesce(func.sum(SRMInvoice.balance_amount), 0)).scalar())

    recent_orders = sales_orders.order_by(SRMSalesOrder.created_at.desc()).limit(5).all()
    recent_invoices = invoice_query.order_by(SRMInvoice.created_at.desc()).limit(5).all()
    overdue_invoices = invoice_query.filter(SRMInvoice.balance_amount > 0, SRMInvoice.due_date < today).order_by(SRMInvoice.due_date.asc()).limit(5).all()

    revenue_rows = revenue_query.order_by(SRMRevenueEvent.recognized_on.desc(), SRMRevenueEvent.created_at.desc()).limit(12).all()
    revenue_trend = [
        {
            "date": item.recognized_on.isoformat() if item.recognized_on else None,
            "event_type": item.event_type,
            "amount": float(_decimal(item.amount)),
            "currency": item.currency,
        }
        for item in reversed(revenue_rows)
    ]
    collection_alerts = [
        _serialize(item) | {"overdue_days": (today - item.due_date).days if item.due_date else None}
        for item in overdue_invoices
    ]
    linked_crm_orders = sales_orders.filter(SRMSalesOrder.crm_deal_id != None).count()
    linked_pms_engagements = engagement_query(db, current_user).filter(SRMEngagement.pms_project_id != None).count()

    payload = {
        "total_sales_orders": _count_query(sales_orders),
        "pending_approvals": sales_orders.filter(SRMSalesOrder.status == "pending_approval").count(),
        "confirmed_sales_orders": sales_orders.filter(SRMSalesOrder.status == "confirmed").count(),
        "active_contracts": contract_query.filter(SRMContract.status == "active").count(),
        "active_engagements": engagement_query(db, current_user).filter(SRMEngagement.status.in_(["created", "project_pending", "project_created", "delivery_in_progress", "billing_in_progress"])).count(),
        "active_billing_plans": billing_plan_query.filter(SRMBillingPlan.status == "active").count(),
        "invoice_drafts_pending": invoice_draft_query.filter(SRMInvoiceDraft.status.in_(["draft", "pending_approval"])).count(),
        "approved_invoices": invoice_query.filter(SRMInvoice.status == "approved").count(),
        "sent_invoices": invoice_query.filter(SRMInvoice.status.in_(["sent", "partially_paid", "paid", "overdue"])).count(),
        "total_invoiced_value": float(total_invoiced),
        "total_collected_value": float(total_collected),
        "outstanding_value": float(outstanding),
        "overdue_value": float(overdue),
        "collection_risk": "high" if overdue > 0 else ("watch" if outstanding > 0 else "normal"),
        "recent_sales_orders": [_serialize(item) for item in recent_orders],
        "recent_invoices": [_invoice_payload(item) for item in recent_invoices],
        "collection_alerts": collection_alerts,
        "revenue_trend": revenue_trend,
        "linked_activity_summary": {
            "crm_linked_sales_orders": linked_crm_orders,
            "pms_linked_engagements": linked_pms_engagements,
            "sales_order_ids": sales_order_ids,
            "engagement_ids": engagement_ids,
        },
        "crm_pms_activity_summary": {
            "crm_linked_sales_orders": linked_crm_orders,
            "pms_linked_engagements": linked_pms_engagements,
        },
    }
    currency_totals=invoice_statistics(invoice_query,today)
    for key,rows in currency_totals.items():payload[key]=scalar_currency(rows)
    payload["currency_totals"]=currency_totals
    payload["context"]=business_context(db,current_user)
    payload["reporting_period"] = {
        "value": period,
        "start_date": period_start.isoformat() if period_start else None,
        "end_date": period_end.isoformat() if period_end else None,
        "label": f"{period_start.isoformat()} to {period_end.isoformat()}" if period == "custom" else ("All time" if period == "all" else f"Last {period} calendar months through today"),
        "invoice_date_field": "issue_date",
        "sales_order_date_field": "created_at",
        "balance_basis": "Current paid and outstanding balances of invoices issued in the selected period; overdue assessed today.",
    }
    payload["currency_policy"]="No conversion. Invoice values are grouped by currency. Profit totals use only the latest snapshot per authorized engagement; historical snapshots do not preserve currency changes."
    if _can_view_profitability(current_user):
        gross_margin = _decimal(snapshot_query.with_entities(func.coalesce(func.sum(SRMProfitabilitySnapshot.gross_margin_amount), 0)).scalar())
        margin_query = snapshot_query.join(SRMEngagement, SRMEngagement.id == SRMProfitabilitySnapshot.engagement_id)
        margin_values = {
            "gross_margin": amounts_by_currency(margin_query, SRMEngagement.currency, SRMProfitabilitySnapshot.gross_margin_amount),
            "cash_margin": amounts_by_currency(margin_query, SRMEngagement.currency, SRMProfitabilitySnapshot.cash_margin_amount),
        }
        margins = {key: scalar_currency(rows) for key, rows in margin_values.items()}
        payload.update(margins)
        payload["profitability_summary"] = {
            **margins,
            "by_currency": margin_values,
            "margin_status": "at_risk" if gross_margin < 0 or overdue > 0 else "healthy",
        }
    events=revenue_query.with_entities(func.extract("year",SRMRevenueEvent.recognized_on),func.extract("month",SRMRevenueEvent.recognized_on),SRMRevenueEvent.currency,SRMRevenueEvent.event_type,func.sum(SRMRevenueEvent.amount)).group_by(func.extract("year",SRMRevenueEvent.recognized_on),func.extract("month",SRMRevenueEvent.recognized_on),SRMRevenueEvent.currency,SRMRevenueEvent.event_type).order_by(func.extract("year",SRMRevenueEvent.recognized_on),func.extract("month",SRMRevenueEvent.recognized_on)).all()
    payload["revenue_time_series"]=[{"date":f"{int(y):04d}-{int(m):02d}-01","currency":code or "Unknown","event_type":kind,"amount":str(amount or 0)} for y,m,code,kind,amount in events if y and m]
    payload.update({
        "sales_order_count": payload["total_sales_orders"],
        "engagement_count": _count_query(engagements),
        "invoice_total": payload["total_invoiced_value"],
        "collected_total": payload["total_collected_value"],
        "outstanding_total": payload["outstanding_value"],
    })
    return payload


def _find_customer_id_for_360(
    db: Session,
    current_user: User,
    customer_id: int | None = None,
    crm_deal_id: int | None = None,
    sales_order_id: int | None = None,
    engagement_id: int | None = None,
    q: str | None = None,
) -> int | None:
    if customer_id is not None:
        return customer_id
    order = None
    engagement = None
    if sales_order_id is not None:
        order = sales_order_query(db, current_user).filter(SRMSalesOrder.id == sales_order_id).first()
    if engagement_id is not None:
        engagement = engagement_query(db, current_user).filter(SRMEngagement.id == engagement_id).first()
    if crm_deal_id is not None:
        order = sales_order_query(db, current_user).filter(SRMSalesOrder.crm_deal_id == crm_deal_id).first()
        engagement = engagement or engagement_query(db, current_user).filter(SRMEngagement.crm_deal_id == crm_deal_id).first()
    if q:
        value = q.strip()
        if value.isdigit():
            numeric = int(value)
            order = order or sales_order_query(db, current_user).filter((SRMSalesOrder.id == numeric) | (SRMSalesOrder.customer_id == numeric) | (SRMSalesOrder.crm_deal_id == numeric)).first()
            engagement = engagement or engagement_query(db, current_user).filter((SRMEngagement.id == numeric) | (SRMEngagement.customer_id == numeric) | (SRMEngagement.crm_deal_id == numeric)).first()
            if order and order.customer_id:
                return order.customer_id
            if engagement and engagement.customer_id:
                return engagement.customer_id
            return numeric
        order = order or sales_order_query(db, current_user).filter((SRMSalesOrder.order_number.icontains(value, autoescape=True)) | (SRMSalesOrder.title.icontains(value, autoescape=True))).first()
        engagement = engagement or engagement_query(db, current_user).filter((SRMEngagement.engagement_number.icontains(value, autoescape=True)) | (SRMEngagement.name.icontains(value, autoescape=True))).first()
        contract = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.deleted_at == None, (SRMContract.contract_number.icontains(value, autoescape=True)) | (SRMContract.title.icontains(value, autoescape=True))).first()
        invoice = authorized_invoice_query(db, current_user).filter(scoped(SRMInvoice.organization_id, current_user)).filter(SRMInvoice.deleted_at == None, SRMInvoice.invoice_number.icontains(value, autoescape=True)).first()
        for item in (order, engagement, contract, invoice):
            if item and getattr(item, "customer_id", None) is not None:
                return item.customer_id
    if order and order.customer_id:
        return order.customer_id
    if engagement and engagement.customer_id:
        return engagement.customer_id
    return None


def _customer_360_payload(db: Session, current_user: User, customer_id: int | None, filters: dict) -> dict:
    if customer_id is None:
        return {
            "matched": False,
            "filters": filters,
            "customer_id": None,
            "message": "No matching SRM customer record found.",
            "crm_references": {},
            "sales_orders": [],
            "contracts": [],
            "engagements": [],
            "billing_plans": [],
            "invoices": [],
            "receipts": [],
            "outstanding_amount": 0,
            "aging": None,
            "collection_reminders": [],
            "profitability": [],
            "pms_projects": [],
            "timeline": [],
            "audit_trail": [],
        }

    from app.shared.master_data import owner
    from app.apps.srm.access import has_any_permission, SRM_INVOICE_PERMISSIONS, SRM_COLLECTION_PERMISSIONS, SRM_PROFITABILITY_PERMISSIONS
    owner(db, current_user, 'company', customer_id, 'srm')
    can_invoice = has_any_permission(current_user, SRM_INVOICE_PERMISSIONS | SRM_COLLECTION_PERMISSIONS)
    can_collect = has_any_permission(current_user, SRM_COLLECTION_PERMISSIONS)
    can_profit = has_any_permission(current_user, SRM_PROFITABILITY_PERMISSIONS)
    orders = sales_order_query(db, current_user).filter(SRMSalesOrder.customer_id == customer_id).all()
    engagements = engagement_query(db, current_user).filter(SRMEngagement.customer_id == customer_id).all()
    engagement_ids = [item.id for item in engagements]
    order_ids = [item.id for item in orders]
    contracts = db.query(SRMContract).filter(scoped(SRMContract.organization_id, current_user)).filter(SRMContract.customer_id == customer_id, SRMContract.deleted_at == None).all()
    billing_plans = db.query(SRMBillingPlan).filter(scoped(SRMBillingPlan.organization_id, current_user)).filter(SRMBillingPlan.engagement_id.in_(engagement_ids)).all() if engagement_ids else []
    invoices = authorized_invoice_query(db, current_user).filter(scoped(SRMInvoice.organization_id, current_user)).filter(SRMInvoice.customer_id == customer_id, SRMInvoice.deleted_at == None).all() if can_invoice else []
    receipts = db.query(SRMReceipt).filter(scoped(SRMReceipt.organization_id, current_user)).filter(SRMReceipt.customer_id == customer_id).all() if can_collect else []
    reminders = db.query(SRMCollectionReminder).filter(scoped(SRMCollectionReminder.organization_id, current_user)).filter(SRMCollectionReminder.customer_id == customer_id).order_by(SRMCollectionReminder.created_at.desc()).limit(20).all() if can_collect else []
    aging = db.query(SRMCustomerAging).filter(scoped(SRMCustomerAging.organization_id, current_user)).filter(scoped(SRMCustomerAging.organization_id, current_user), SRMCustomerAging.customer_id == customer_id).first() if can_collect else None
    profitability_rows = db.query(SRMProfitabilitySnapshot).filter(scoped(SRMProfitabilitySnapshot.organization_id, current_user)).filter(SRMProfitabilitySnapshot.customer_id == customer_id).order_by(SRMProfitabilitySnapshot.snapshot_at.desc()).limit(20).all() if can_profit else []
    audits = []
    if order_ids:
        audits.extend(db.query(SRMAuditLog).filter(scoped(SRMAuditLog.organization_id, current_user)).filter(SRMAuditLog.entity_type == "sales_order", SRMAuditLog.entity_id.in_(order_ids)).order_by(SRMAuditLog.created_at.desc()).limit(20).all())
    if engagement_ids:
        audits.extend(db.query(SRMAuditLog).filter(scoped(SRMAuditLog.organization_id, current_user)).filter(SRMAuditLog.entity_type == "engagement", SRMAuditLog.entity_id.in_(engagement_ids)).order_by(SRMAuditLog.created_at.desc()).limit(20).all())
    from app.shared.record_360 import projects_for_customer
    try:
        pms_projects = projects_for_customer(db, current_user, customer_id)
        pms_state = 'ready'
    except HTTPException as exc:
        if exc.status_code not in (403, 404):
            raise
        pms_projects, pms_state = [], 'restricted'

    outstanding_by_currency = {}
    for invoice in invoices:
        code = invoice.currency or 'Unknown'
        outstanding_by_currency[code] = outstanding_by_currency.get(code, Decimal('0')) + _decimal(invoice.balance_amount)
    outstanding = float(next(iter(outstanding_by_currency.values()))) if len(outstanding_by_currency) == 1 else 0 if not outstanding_by_currency else None
    crm_references = {
        "crm_deal_ids": sorted({item.crm_deal_id for item in [*orders, *engagements] if item.crm_deal_id}),
        "crm_quote_ids": sorted({item.crm_quote_id for item in [*orders, *engagements] if item.crm_quote_id}),
        "crm_company_ids": sorted({item.crm_company_id for item in orders if item.crm_company_id}),
        "crm_contact_ids": sorted({item.crm_contact_id for item in orders if item.crm_contact_id}),
    }
    timeline = sorted(
        [_serialize(item) | {"type": "audit"} for item in audits]
        + [_serialize(item) | {"type": "sales_order"} for item in orders]
        + [_serialize(item) | {"type": "invoice"} for item in invoices],
        key=lambda item: item.get("created_at") or "",
        reverse=True,
    )[:30]
    return {
        "matched": True,
        "filters": filters,
        "customer_id": customer_id,
        "crm_references": crm_references,
        "sales_orders": [_serialize(item) for item in orders],
        "contracts": [_serialize(item) for item in contracts],
        "engagements": [_serialize(item) for item in engagements],
        "billing_plans": [_serialize(item) for item in billing_plans],
        "invoices": [_invoice_payload(item) for item in invoices],
        "receipts": [_serialize(item) for item in receipts],
        "outstanding_amount": outstanding if can_invoice else None,
        "outstanding_by_currency": [{"currency": key, "amount": float(value)} for key, value in sorted(outstanding_by_currency.items())],
        "sections": {"invoices": "ready" if can_invoice else "restricted", "collections": "ready" if can_collect else "restricted", "profitability": "ready" if can_profit else "restricted", "projects": pms_state},
        "aging": _serialize(aging) if len(outstanding_by_currency) <= 1 else None,
        "collection_reminders": [_serialize(item) for item in reminders],
        "profitability": [_profitability_payload(item) for item in profitability_rows],
        "pms_projects": [_serialize(item) for item in pms_projects],
        "timeline": timeline,
        "audit_trail": [_serialize(item) for item in audits],
    }

@router.get("/dashboard")
def srm_dashboard(period: Literal["all", "3", "12", "custom"] = Query(default="all"), start_date: date | None = Query(default=None), end_date: date | None = Query(default=None), db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_profitability_view", "srm_invoice_view", "srm_collection_view", "srm_admin"))):
    return _dashboard_payload(db, current_user, period, start_date, end_date)


@router.get("/customer-360")
def customer_360_search(
    customer_id: int | None = Query(default=None),
    crm_deal_id: int | None = Query(default=None),
    sales_order_id: int | None = Query(default=None),
    engagement_id: int | None = Query(default=None),
    q: str | None = Query(default=None),
    db: Session = Depends(get_db),
    current_user: User = Depends(RequirePermission("srm_view", "srm_invoice_view", "srm_collection_view", "srm_profitability_view", "srm_admin")),
):
    filters = {"customer_id": customer_id, "crm_deal_id": crm_deal_id, "sales_order_id": sales_order_id, "engagement_id": engagement_id, "q": q}
    resolved_customer_id = _find_customer_id_for_360(db, current_user, customer_id, crm_deal_id, sales_order_id, engagement_id, q)
    return _customer_360_payload(db, current_user, resolved_customer_id, filters)


@router.get("/customer-360/{customer_id}")
def customer_360(customer_id: int, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_invoice_view", "srm_collection_view", "srm_admin"))):
    return _customer_360_payload(db, current_user, customer_id, {"customer_id": customer_id})


@router.get("/reports/dashboard")
def dashboard(period: Literal["all", "3", "12", "custom"] = Query(default="all"), start_date: date | None = Query(default=None), end_date: date | None = Query(default=None), db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_profitability_view", "srm_admin"))):
    return _dashboard_payload(db, current_user, period, start_date, end_date)


@router.get("/reports/lead-to-cash")
def lead_to_cash_report(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_profitability_view", "srm_admin"))):
    orders = sales_order_query(db,current_user).count()
    engagements = engagement_query(db,current_user).count()
    invoices = authorized_invoice_query(db, current_user).filter(scoped(SRMInvoice.organization_id, current_user)).filter(SRMInvoice.deleted_at == None).count()
    receipts = db.query(SRMReceipt).filter(scoped(SRMReceipt.organization_id, current_user)).count()
    return {"definition":"Independent scoped record volumes; these are not matched cohort conversion rates", "crm_won_to_sales_order": orders, "sales_order_to_engagement": engagements, "engagement_to_invoice": invoices, "invoice_to_collection": receipts}


@router.get("/settings")
def list_settings(db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_view", "srm_settings_manage", "srm_admin"))):
    return [_serialize(item) for item in db.query(SRMSetting).filter(scoped(SRMSetting.organization_id, current_user)).order_by(SRMSetting.key).all()]


@router.put("/settings/{key}")
def upsert_setting(key: str, data: SRMSettingUpsert, db: Session = Depends(get_db), current_user: User = Depends(RequirePermission("srm_settings_manage", "srm_admin"))):
    org_id = _org(current_user)
    item = db.query(SRMSetting).filter(SRMSetting.organization_id == org_id, SRMSetting.key == key).first()
    if not item:
        item = SRMSetting(organization_id=org_id, key=key)
        db.add(item)
    item.value_json = data.value_json
    item.updated_by = current_user.id
    _audit(db, current_user, "setting", item.id, "upserted", after={"key": key})
    db.commit()
    db.refresh(item)
    return _serialize(item)

from app.apps.srm.commercial_api import router as commercial_router
router.include_router(commercial_router)
from app.apps.srm.reporting_api import router as reporting_router
router.include_router(reporting_router)
from app.apps.srm.dashboard_workspace import router as dashboard_workspace_router
router.include_router(dashboard_workspace_router)
from app.apps.srm.document_records import router as document_records_router
router.include_router(document_records_router)


@router.put('/inventory/warehouses/{identity}')
def update_srm_warehouse(identity:int,data:SRMWarehouseCreate,db:Session=Depends(get_db),user:User=Depends(RequirePermission('srm_manage','srm_admin'))):
    row=db.query(SRMWarehouse).filter_by(id=identity,organization_id=_org(user),active=True).with_for_update().first()
    if not row:raise HTTPException(404,'Warehouse not found')
    before=_serialize(row)
    for key,value in data.model_dump().items():setattr(row,key,value)
    _audit(db,user,'warehouse',row.id,'UPDATE',before,_serialize(row));db.commit();return _serialize(row)
@router.delete('/inventory/warehouses/{identity}',status_code=204)
def retire_srm_warehouse(identity:int,db:Session=Depends(get_db),user:User=Depends(RequirePermission('srm_manage','srm_admin'))):
    row=db.query(SRMWarehouse).filter_by(id=identity,organization_id=_org(user),active=True).with_for_update().first()
    if not row:raise HTTPException(404,'Warehouse not found')
    before=_serialize(row);row.active=False;_audit(db,user,'warehouse',row.id,'RETIRE',before,_serialize(row));db.commit()


# Delete unused commercial drafts; retain anything with delivery/billing history.
def _commercial_delete(path,model):
    @router.delete('/'+path+'/{identity}',status_code=204)
    def delete_commercial_draft(identity:int,db:Session=Depends(get_db),user:User=Depends(RequirePermission('srm_manage','srm_admin'))):
        query=db.query(model).filter(scoped(model.organization_id,user),model.id==identity)
        if hasattr(model,'deleted_at'):query=query.filter(model.deleted_at.is_(None))
        row=query.with_for_update().first()
        if not row:raise HTTPException(404,'Commercial record not found')
        if str(row.status or '').lower() not in {'draft','planned','created'}:raise HTTPException(409,'Only unused drafts can be deleted; cancel or close this active record instead')
        dependencies={SRMSalesOrder:[(SRMContract,'sales_order_id'),(SRMEngagement,'sales_order_id'),(SRMInvoiceDraft,'sales_order_id'),(SRMInvoice,'sales_order_id')],SRMContract:[(SRMEngagement,'contract_id')],SRMEngagement:[(SRMBillingPlan,'engagement_id'),(SRMInvoiceDraft,'engagement_id'),(SRMInvoice,'engagement_id')],SRMBillingPlan:[(SRMBillingMilestone,'billing_plan_id'),(SRMInvoiceDraft,'billing_plan_id')]}
        for child,key in dependencies[model]:
            if hasattr(child,key) and db.query(child).filter(getattr(child,key)==row.id).first():raise HTTPException(409,'This record has linked delivery or billing records; retain it and use its lifecycle actions')
        if model==SRMEngagement and row.pms_project_id:raise HTTPException(409,'A delivery project is linked; retain the engagement')
        before=_serialize(row)
        if hasattr(row,'deleted_at'):row.deleted_at=datetime.now(timezone.utc)
        else:db.delete(row)
        _audit(db,user,path,identity,'deleted',before,None);db.commit()
for _path,_model in [('sales-orders',SRMSalesOrder),('contracts',SRMContract),('engagements',SRMEngagement),('billing-plans',SRMBillingPlan)]:_commercial_delete(_path,_model)

