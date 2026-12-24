# Phase 3 · Reviewed proposals

Seven optional proposal tools join the 32 reads. A proposal saves one pending Suite plan. An MCP client cannot approve it. The initiating user must review it in Business Suite and the normal worker executes approved actions under that user's authority.

## Rollout

1. Deploy the backend, web interface and Suite worker together. Use the existing Phase 1 connection tables, Suite runs and AI approvals. There is no new database migration. This integration uses the operator module installed with project_management. The full Power Apps worker must be running for the target company with the same MCP settings as the API. Its Telegram-only mode skips these jobs.
2. Choose individual scopes from the table for each approved client. Add them to MCP_CLIENTS without removing existing grants. Reauthorize the client to opt in. Refresh alone cannot grant additional scopes.
3. Verify the user has access to the native AI review flow and the underlying action. Exercise one request in a test company, decline it, then submit a fresh one and inspect the approved result. A queued state means execution is pending.
4. Test disconnect during review and after approval, before the worker starts. A disconnect blocks subsequent dispatch. It cannot undo a write already in progress.

| OAuth scope | Tool | Input beyond request_key |
|---|---|---|
| crm.leads.propose | crm_propose_lead | First name, optional last name, company name, email and phone |
| crm.tasks.propose | crm_propose_task | Title, optional priority, due date and owner user ID |
| crm.assignment.propose | crm_propose_assignment | Existing CRM task ID and new owner user ID |
| pms.tasks.propose | pms_propose_task | Project ID, task key and title, optional assignee user ID, priority and due date |
| hrms.leave.propose | hrms_propose_leave | Leave type ID and inclusive start and end dates, optional reason |
| hrms.helpdesk.propose | hrms_propose_ticket | Subject and description, optional category ID and priority |
| srm.invoices.propose | srm_propose_invoice | Customer ID, currency, issue date, due date and 1–20 lines with description, quantity and unit price |

Task reassignment applies to existing CRM tasks. Project tasks support assignment at creation. Leave covers full days, up to 366 days, and stays subject to the native employee and approval rules. Invoices stay in draft. This tool does not issue, email, collect payment or post entries. It supports simple manual lines without tax or discount inputs.

## Client workflow

Use tools/list to see the exact schema after consent. Generate a unique request_key with 8–64 letters, digits, underscores or hyphens for each proposal. Reuse the key and payload only for retries on that connection. Changing the payload under the same key is rejected.

Example arguments for pms_propose_task

```json
{
  "request_key": "roadmap-453-review",
  "project_id": 12,
  "task_key": "OPS-453",
  "title": "Review warehouse counts",
  "assignee_user_id": 42,
  "priority": "High"
}
```

Show the returned review_url to the user. The receipt includes the proposal ID and status. Do not report a proposal as completed. The link carries no approval capability.

In Settings → AI connections, use the original session, company and branch. Review the exact fields and IDs, then choose **Approve and queue** or **Decline**. The review window is at most 15 minutes and the worker must start before expiry. Native permissions, session, connection and approval integrity are checked again. The worker checks guarded CRM task and project snapshots. Invoice review shows the customer and the total calculated with the native rounding rules.

To correct a proposal, decline it and submit another with a new key. If a result requires reconciliation, inspect the record in Suite before resubmitting. The connection activity log records proposal calls. Suite's existing approval history and worker receipts track execution. Proposal fields are stored as Suite plan data, so omit unnecessary personal details.
