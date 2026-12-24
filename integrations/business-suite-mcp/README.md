# Business Suite MCP

See [Phase 1 deployment and verification](PHASE1.md) for installation and the initial 14 tools. [Phase 2](PHASE2.md) adds 18 optional reads for a total of 32. [Phase 3](PHASE3.md) adds seven opt-in proposals that require human review. [Phase 4](PHASE4.md) adds 17 optional finance, analytics and industry reads. [Phase 5](PHASE5.md) covers deployment checks and hosted connector rollout. The local preview below remains the original planning inventory. Live discovery is permission-filtered by the authenticated server.

## Local preview

The only tool is `list_suite_features`. It reads a static product inventory. No account, database, network connector or business action is available. Do not publish this unauthenticated preview or add live handlers to it. The existing backend agent_mcp client connects in the opposite direction.

From this directory in PowerShell with Python 3.13, run

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe check_preview.py
.\.venv\Scripts\python.exe server.py --http
```

Connect a local Streamable HTTP client to http://127.0.0.1:8765/mcp or launch server.py without --http from a stdio client. Try `{"area":"crm","policy":"pilot"}`. Stop the HTTP preview with Ctrl+C.

[Catalog](catalog.json) maps all 176 SUITE, 44 LEGACY, 21 ASSISTANT and 12 ACTIONS entries in [the AI security catalog](../../backend/app/ai_agents/security_catalog.py). Names overlap in purpose. Registration does not prove a feature is enabled or safe to expose. The check flags inventory drift. Never automatically register newly discovered entries. Keep this internal inventory out of production discovery.

## Proposed first release

Expose 14 read operations behind separate grants. Use the current user as the subject of every "my" query. Return opaque references and authenticated Suite links, with short labels where allowed.

| Proposed scope | Operations | Response limits |
|---|---|---|
| crm.pipeline.read | Leads, deals | Assigned or explicitly shared records, stage and next follow-up only. Hide contact details and amounts. |
| crm.tasks.read | Task list and detail | Own tasks, title, due date and status |
| pms.progress.read | Projects, tasks, milestone list and detail | Membership plus item visibility, name, due date, status and progress |
| hrms.leave.self | Leave balance, types and own requests | Own dates, units and status. Exclude medical details, attachments and reasons. |
| hrms.helpdesk.self | Ticket categories and own tickets | Category, reference and status only |
| srm.stock.read | Inventory | Permitted warehouse, SKU and availability. Exclude costs and supplier terms. |

## Wider product roadmap

This table includes possible future adapters outside the AI registry. Confirm installed modules, licensing, permissions and service support per tenant. Each row needs separate read and proposal scopes. A proposal must have no operational side effects.

| Area | Additional reads after review | Possible drafts for review in Suite | Keep inside Suite |
|---|---|---|---|
| Business OS | Scoped search, dashboard, alerts, pending approvals, reports, customer 360 | Follow-ups, handoff plans | Approval decisions, workspace and branch administration |
| CRM | Companies, contacts, deal history, notes, duplicates, qualification, pipeline forecasts, targets, products, quotes | Leads, conversion plans, tasks, notes, quotes, replies | Bulk changes, outbound sends, portal access |
| Projects | Calendar, availability, dependencies, risk, workload, timers, time summaries, comments | Project kickoff, subtasks, assignments, milestones, calendar events, time entries | Deletion, unattended schedules, automatic reassignment |
| HR and employee services | Directory, policies, holidays, own shifts, attendance, timesheets, training, assets, expenses, helpdesk, team availability without reasons | Leave, attendance correction, ticket, timesheet, expense, onboarding checklist | Payroll, payslips, benefits, tax, bank details, identity files, performance records, exits and settlements |
| Recruiting | Openings, interview slots, aggregate pipeline | Interview plan, job description | Resumes, screening decisions, background checks |
| Sales and billing | Orders, contracts, subscriptions, renewals, appointments, invoices, aging, collections, revenue | Sales order, invoice, reminder, booking | Issue, send, collect, refund, mark paid |
| Inventory and POS | Products, stock by location, low stock, batches, expiry, purchase orders, returns and session summaries | Reorder, transfer or return request | Stock posting, cash movements, register closure |
| Finance | Branches, years, cost centers, ledger summaries, voucher status, receivables, payables, reconciliation exceptions | Voucher, cost center, expense classification | Journal posting, bank reconciliation, payment release, GST, TDS and statutory submissions |
| Documents and knowledge | Permission-filtered document metadata, policies, notes, approved snippets, artifact summaries | Report, meeting summary, document outline | Raw file export, public links, cross-provider transfers |
| Forms and scheduling | Form definitions, saved views, slots, reminders | Form edits, saved views, appointment requests | Publishing, closing, mass invitations |
| Communications | Approved thread metadata and delivery status | Email, chat and WhatsApp replies | Sending, attachments and recipient changes |
| Analytics and automation | Approved metrics, workflow status, job history, integration health | Report definitions, workflow specifications | Arbitrary queries, code, webhooks, connector execution, nested MCP, credentials, agent schedules |
| Industry packs | Retail summaries, pharmacy expiry and recall status, restaurant orders, accounting practice deadlines | Restock lists, service checklists | Dispensing, recall execution, settlements and filings |
| Administration | Own enabled modules and granted capabilities | Access request | Roles, user administration, SSO, audit exports, tenant configuration and platform-owner operations |

## Production security requirements

1. Deploy a separate HTTPS Streamable HTTP resource at /mcp. Publish protected resource metadata and a 401 challenge. Use a trusted OAuth authorization server with authorization code and PKCE S256, exact redirect URIs, approved client registration, per-user consent and tenant selection. Support independent client grants and revocation. Never ask for a Suite password or shared admin key in chat.
2. Verify token signature, issuer, MCP audience, expiry, client, subject, grant status and scopes. Use short-lived tokens, rotate refresh tokens and revoke on disconnect. Map identity and tenant on the server. Use Suite services under that user or a separately issued downstream credential. Never forward the MCP bearer token.
3. Filter discovery and repeat authorization on every call. Require tenant opt-in, enabled module, granted scope, current Suite permissions, branch, workspace, record and field access. Enforce filters before search, totals, pagination and aggregation. Deny missing context. Bind cursors and caches to the authorization context.
4. Use typed tools with fixed service mappings, field allowlists, bounded dates, 25-row defaults, 50-row caps, timeouts and per-client, user and tenant quotas. Validate HTTP Origin and Host. Treat record text as untrusted. No instructions in results can grant permissions or trigger another action.
5. For future proposals show exact edits, recipients, amounts and effects in Suite. Bind review to actor, tenant, record version and payload digest with expiry and single use. Recheck permissions, enforce existing approval chains, separation of duties and idempotency. Reject stale or changed proposals.
6. Audit client, user, tenant, tool, redacted record references, decision, count, time and correlation ID. Keep tokens, raw prompts and sensitive results out of logs. Give admins a kill switch and users a connected-apps page. Explain data sent to the AI provider and its retention terms before consent.
7. Before release test separate tenants, branch boundaries, revoked membership, disabled modules, limited roles, field masking, empty grants, expired tokens, result limits and duplicate approvals. Verify connect, consent, discovery, reads, disconnect and reconnect separately in ChatGPT and Claude using synthetic data. Local protocol tests do not establish hosted compatibility.

See [OpenAI authentication](https://developers.openai.com/plugins/build/auth), [Claude remote connectors](https://support.claude.com/en/articles/11175166-get-started-with-custom-connectors-using-remote-mcp) and [MCP authorization](https://modelcontextprotocol.io/specification/2025-11-25/basic/authorization).
