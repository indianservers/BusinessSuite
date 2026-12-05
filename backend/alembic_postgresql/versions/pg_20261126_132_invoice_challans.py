"""Persist invoice-linked delivery challan drafts."""
from alembic import op
import sqlalchemy as sa

revision = "pg_20261126_132_invoice_challans"
down_revision = "pg_20261121_131_note_sync"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "srm_invoice_challan_drafts",
        sa.Column("invoice_id", sa.Integer(), sa.ForeignKey("srm_invoices.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("snapshot", sa.JSON(), nullable=False),
        sa.Column("created_by", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )


def downgrade():
    op.drop_table("srm_invoice_challan_drafts")
