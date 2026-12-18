"""Receipt allocations, deposit evidence and project field roles."""

from alembic import op
import sqlalchemy as sa

revision = "pg_20261219_133_phase1"
down_revision = "pg_20261126_132_invoice_challans"
branch_labels = depends_on = None


def upgrade():
    op.create_table(
        "fam_cost_slices",
        sa.Column("id", sa.Integer, primary_key=True),
        sa.Column("company_id", sa.Integer, nullable=False, index=True),
        sa.Column("item_id", sa.Integer, nullable=False, index=True),
        sa.Column(
            "line_id",
            sa.Integer,
            sa.ForeignKey("fam_stock_movement_lines.id"),
            nullable=False,
            index=True,
        ),
        sa.Column(
            "layer_id",
            sa.Integer,
            sa.ForeignKey("fam_inventory_valuation_layers.id"),
            nullable=False,
            index=True,
        ),
        sa.Column("origin_line_id", sa.Integer, nullable=False),
        sa.Column("received", sa.Date, nullable=False),
        sa.Column("tracking_code", sa.String(100)),
        sa.Column("quantity", sa.Numeric(14, 3), nullable=False),
        sa.Column("amount", sa.Numeric(14, 2), nullable=False),
        sa.Column("returned", sa.Numeric(14, 3), nullable=False),
        sa.Column("refunded_cost", sa.Numeric(14, 2), nullable=False),
        sa.Column("source_line_id", sa.Integer),
    )
    op.create_table(
        "fam_tds_records",
        sa.Column("id", sa.Integer, primary_key=True),
        sa.Column("company_id", sa.Integer, nullable=False, index=True),
        sa.Column("kind", sa.String(20), nullable=False),
        sa.Column("reference", sa.String(100), nullable=False),
        sa.Column("details", sa.JSON, nullable=False),
        sa.Column("created_by", sa.Integer, nullable=False),
        sa.Column(
            "created_at", sa.DateTime(timezone=True), server_default=sa.func.now()
        ),
        sa.UniqueConstraint("company_id", "kind", "reference"),
    )
    op.create_table(
        "pms_field_policies",
        sa.Column(
            "project_id",
            sa.Integer,
            sa.ForeignKey("pms_projects.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("rules", sa.JSON, nullable=False),
        sa.Column("updated_by", sa.Integer, nullable=False),
        sa.Column("version", sa.Integer, nullable=False),
    )


def downgrade():
    for table in ("pms_field_policies", "fam_tds_records", "fam_cost_slices"):
        if (
            op.get_bind()
            .execute(sa.select(sa.literal(1)).select_from(sa.table(table)).limit(1))
            .first()
        ):
            raise RuntimeError(
                "Cannot discard posted allocations, evidence or active policies"
            )
    for table in ("pms_field_policies", "fam_tds_records", "fam_cost_slices"):
        op.drop_table(table)
