# Phase 2 · Business data and reports

The authenticated server now offers 32 read-only tools across 20 consent choices. The [Phase 1 deployment](PHASE1.md) and database tables still apply. Deploy backend and frontend together. No new migration is needed for an existing Phase 1 database.

## Enabling additional reads

Add only the agreed scopes below to the relevant client's existing MCP_CLIENTS scopes list. Keep the previous entries to preserve current grants. Each client has one configured scope list across its approved companies. Use separate registrations for companies with different policies.

An existing grant cannot gain the new scopes by refreshing. Start a new authorization from the client with the desired scope names, select the reads in **Settings → AI connections**, then verify the available tools. Disconnect a superseded connection after verifying the replacement. The user must also have the underlying Suite module and record permissions.

| New OAuth scope | MCP tools | Data returned |
|---|---|---|
| crm.accounts.read | crm_companies, crm_contacts | Owned company names and industry, contact names, titles and company IDs |
| crm.details.read | crm_lead, crm_deal | Owned record names, stage or status and relevant dates |
| pms.time.self | pms_timer, pms_time_summary | Active timer status and personal recorded minutes by project |
| hrms.ticket.self | hrms_ticket | Own ticket category, priority and status |
| hrms.policies.read | hrms_policies | Published policy titles, categories, versions and effective dates |
| hrms.attendance.self | hrms_attendance | Own attendance status and hours by day |
| hrms.roster.self | hrms_roster | Own published shifts and scheduled hours |
| hrms.expenses.self | hrms_expenses | Own claim numbers, expense dates and status |
| srm.warehouses.read | srm_warehouse_stock | Warehouse, SKU, item and quantity |
| srm.replenishment.read | srm_stock_summary, srm_reorder | Stock levels and thresholds, with a low-stock list |
| crm.reports.read | crm_report | My task or deal counts by status |
| pms.reports.read | pms_report | Visible task counts by status in one project |
| hrms.reports.self | hrms_report | My leave request counts by status |
| srm.reports.read | srm_report | Authorized invoice counts by status |

## Queries and limits

- Lists accept page and limit, defaulting to 25 rows and capped at 50. Supply lead_id, deal_id or ticket_id for the corresponding detail tool. Both personal time tools require project_id.
- Attendance, roster, time summaries and reports require start and end in YYYY-MM-DD format, inclusive, up to 31 days. Recorded minutes exclude running timers. Billable flags do not establish invoicing or approval.
- CRM reports require entity set to tasks or deals. Project reports require project_id. Dates use the native report basis, due dates for tasks and invoices, expected close dates for deals and start dates for leave. Report date handling uses Asia/Kolkata.
- Reports return status counts only. They scan up to 200 authorized rows within Suite limits and return at most 50 groups. If complete is false, describe the counts as partial. Never infer a company total from partial results. No export, customer breakdown, invoice amount or raw source row is returned.
- The company AI result byte limit applies after projection. Request a smaller page or narrower window if the response exceeds it. Native warehouse and reorder reports can still compute the full authorized inventory internally before paging.

For example, call pms_time_summary with `{"project_id":12,"start":"2026-01-01","end":"2026-01-31"}` or crm_report with `{"entity":"deals","start":"2026-01-01","end":"2026-01-31"}`.

## Controls

Existing Suite reads use the same tool controls as the native AI operator. Six dedicated adapters use the mcp prefix in the AI security policy, covering attendance, roster, expenses, warehouse stock, stock summary and reorder. These adapters are unavailable to the general agent executor. Tool discovery and execution both recheck authorization. The connection activity count for reports is the number of status groups returned.

Test hosted clients separately using synthetic records, scoped users and the target company's database configuration before rollout.
