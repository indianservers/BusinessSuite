# Phase 2 operations

Apply Alembic revision `pg_20261219_134_phase2` after Phase 1. It adds a reservation per Finance claim and widens monetary columns on existing invoices, receipts and accounting records. Test on a PostgreSQL copy before rollout and schedule the table changes for a maintenance window. Downgrade blocks if reservations or third-decimal balances would be lost.

## Sales and Finance

- Choose Wallet on a connected POS register, alone or in a split. Supply the external transaction reference. Compare wallet receipts per currency to the provider report. Gross wallet receipts do not count toward cash in the drawer. Record a confirmed refund against the original sale with the provider refund reference. The application records external transactions and does not call a wallet provider.
- Project and manual invoices support KWD, BHD and OMR to three decimal places. Receipts and allocations must match the invoice currency and precision. Finance posting requires the same base currency. No exchange rates or additional country tax rules are provided. POS baskets and inventory costing retain their existing precision.
- In Project billing, link the seller and customer. Under Rebill posted expenses, a project editor with Finance expense management access can approve a posted claim by its internal ID. Select the claim before saving the invoice draft. The full posted amount, including any expense tax, becomes a single reimbursement line with no extra sales tax. The seller must be the current company. Approval applies to that customer. Drafts reserve claims immediately. A cancelled invoice retains the reservation pending review.

## Project management

- In Workflow schemes, add intermediate statuses and define transitions. Save a private draft to review it later. Save workflow publishes the current rules and clears your draft. A competing publication invalidates an older draft. Existing terminal statuses retain their completion rules.
- In Advanced scheduling, enable resource leveling. Enter the exact employee skill for unassigned tasks. Matching ignores case. Preview uses eligible workspace members, dependencies, prior allocations in this project, working hours, holidays and leave. Review the suggested owners and dates before applying. Existing assignments stay fixed. The plan does not reserve capacity from other projects.
- In Forms, enable PMS task creation. Choose the project, required title question, optional project member, priority and days until due. Enable public responses and publish. The public link omits task routing. The existing response protections and replay checks still apply.
