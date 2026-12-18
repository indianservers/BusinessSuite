"""Preserve invoice and payment minor units and reserve project expenses."""

from alembic import op
import sqlalchemy as sa

revision = "pg_20261219_134_phase2"
down_revision = "pg_20261219_133_phase1"
branch_labels = depends_on = None
cols = {
    "srm_profitability_snapshots": "quoted_amount order_amount contract_amount billing_amount invoiced_amount collected_amount outstanding_amount overdue_amount cost_amount gross_margin_amount cash_margin_amount",
    "srm_customer_aging": "current_amount days_1_30 days_31_60 days_61_90 days_90_plus total_outstanding",
    "fam_vouchers": "total_debit total_credit",
    "fam_voucher_lines": "debit_amount credit_amount",
    "fam_opening_balances": "debit_amount credit_amount",
    "fam_ledgers": "opening_balance_dr opening_balance_cr current_balance_dr current_balance_cr",
    "fam_ledger_entries": "debit_amount credit_amount running_balance",
    "fam_bill_references": "original_amount outstanding_amount",
    "fam_bill_allocations": "allocated_amount",
    "srm_invoice_drafts": "subtotal discount_amount tax_amount total_amount",
    "srm_invoices": "subtotal discount_amount tax_amount total_amount paid_amount balance_amount",
    "srm_invoice_lines": "unit_price discount_amount tax_amount line_total",
    "srm_receipts": "amount unallocated_amount",
    "srm_receipt_allocations": "amount",
    "srm_revenue_events": "amount",
}


def upgrade():
    for table, columns in cols.items():
        for name in columns.split():
            op.alter_column(
                table, name, existing_type=sa.Numeric(14, 2), type_=sa.Numeric(15, 3)
            )
    op.create_table(
        "business_project_expenses",
        sa.Column(
            "claim_id",
            sa.Integer,
            sa.ForeignKey("fam_expense_claims.id"),
            primary_key=True,
        ),
        sa.Column(
            "project_id",
            sa.Integer,
            sa.ForeignKey("pms_projects.id"),
            nullable=False,
            index=True,
        ),
        sa.Column(
            "customer_id", sa.Integer, sa.ForeignKey("crm_companies.id"), nullable=False
        ),
        sa.Column("approved_by", sa.Integer, sa.ForeignKey("users.id"), nullable=False),
        sa.Column(
            "approved_at", sa.DateTime(timezone=True), server_default=sa.func.now()
        ),
        sa.Column("invoice_id", sa.Integer, sa.ForeignKey("srm_invoices.id")),
    )


def downgrade():
    conn = op.get_bind()
    if conn.execute(sa.text("SELECT 1 FROM business_project_expenses LIMIT 1")).first():
        raise RuntimeError("Cannot discard expense reservations")
    for table, columns in cols.items():
        for name in columns.split():
            if conn.execute(
                sa.text(
                    f"SELECT 1 FROM {table} WHERE {name} != round({name},2) LIMIT 1"
                )
            ).first():
                raise RuntimeError("Cannot discard currency precision")
            op.alter_column(
                table, name, existing_type=sa.Numeric(15, 3), type_=sa.Numeric(14, 2)
            )
    op.drop_table("business_project_expenses")
