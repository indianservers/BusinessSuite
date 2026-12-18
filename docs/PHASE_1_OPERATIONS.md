# Phase 1 operations

Apply the PostgreSQL Alembic revision `pg_20261219_133_phase1` before deploying the API. The migration creates three tables and leaves existing stock and tax history unchanged. Downgrade refuses to drop populated tables.

## Finance inventory

Choose the costing method when creating an item. Existing items keep their method. Batch issues use FIFO within the selected batch. Use one unit per serial line. The code identifies a cost allocation within one Finance stock item. Physical expiry checks and Pharma lot handling remain separate.

Transfers carry each receipt's date, quantity and cost to the destination warehouse. To return a sale, open Stock in and select the original issue under Movement purpose. For a purchase return use Stock out and select the original receipt. Enter the same tracking code for a tracked item. The original cost overrides the entered rate. Posted two-sided inventory vouchers reverse against their original accounts. A stock-only source has no voucher to reverse. Returns do not issue customer or vendor credit notes.

A historical sale without stored allocations cannot be reversed automatically. Investigate and reconcile missing history before proceeding. Never substitute today's average cost.

## Vendor TDS

Open TDS payable. Match one external deposit to the exact total of one or more whole deductions. Bank accounting remains separate. The quarterly review uses the start year of the April financial year. Download JSON for the review snapshot or CSV for the deduction rows. Resolve unmatched challans and missing identifiers before recording an external acknowledgement.

These exports are preparation aids. Use the applicable [Protean return preparation and validation utilities](https://tinpan.proteantech.in/services/etds-etcs/) and file externally. The acknowledgement is user-entered evidence. A later change to a deduction or vendor identifier flags the snapshot for review. Split deposits, amended statements and direct filing are outside this workflow.

## Project management

In Custom field manager, expand Project field permissions and choose a project. Restrict project-owned fields, then assign named roles and grant read or edit. Unassigned members cannot view restricted values. The strongest assigned grant applies within existing record permissions. Project managers retain access. Company-wide fields and built-in fields are outside this policy. Restricted fields are omitted from project copies.

In External automation delivery, open History to inspect the last 100 outcomes and manual actions per delivery. Only confirmed failures can be replayed. For ambiguous outcomes, reconcile the delivery ID with the receiver.
