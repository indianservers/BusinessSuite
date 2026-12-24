# Phase 1 rollout

The inbound server is part of [the Suite backend](../../backend/app/suite_mcp/api.py). The standalone server.py in this folder remains a local product catalog with no business access. Do not expose that preview.

## Deployment

1. Use an HTTPS backend origin and an HTTPS web origin. The frontend must use this same backend for sign-in and the connections API. Preserve the public Host and Authorization headers, disable proxy caching and redact OAuth query strings, request bodies and credentials in access logs. Route the following paths to FastAPI.
   - POST /mcp
   - GET /.well-known/oauth-protected-resource/mcp and /.well-known/oauth-protected-resource
   - GET /.well-known/oauth-authorization-server
   - GET /oauth/authorize and POST /oauth/token
   - The existing /api/v1 routes, including /api/v1/ai-operator/suite/connections
2. Provision the two additive tables in each participating database before enabling the feature. From backend with the normal deployment environment, run `python -m app.suite_mcp.models --database legacy` for a shared database or replace legacy with the tenant UUID. The command uses SQLAlchemy check-first creation for suite_mcp_connections and suite_mcp_events. It does not alter existing tables. Verify the normal Suite security rate tables already exist.
3. Set the following backend environment values on every worker. Use the secret manager for key material. Generate a separate random signing key of at least 32 bytes. Leaving these values unset keeps public access closed.

```dotenv
MCP_ISSUER=https://api.example.org
MCP_WEB_ORIGIN=https://suite.example.org
MCP_SIGNING_KEY=<independent-random-key>
MCP_CLIENTS={"pilot-client":{"name":"Pilot AI app","redirect_uri":"https://client.example.org/oauth/callback","companies":["legacy:1"],"scopes":["crm.tasks.read","pms.progress.read"]}}
```

Use a distinct client ID per approved integration. Enter the exact HTTPS callback path supplied by the client, without query parameters, fragments or wildcards. For database-per-company installations use `<tenant-uuid>:<company-id>` in companies. To require confidential client authentication add a distinct random `secret` of at least 32 characters to the client configuration and configure client_secret_post or client_secret_basic in the AI app. See [Phase 5](PHASE5.md) for readiness checks and client setup. Otherwise the client is public. Both require S256 PKCE. Dynamic registration is disabled. Review the configured scopes with each company administrator.

4. In ChatGPT or Claude, choose a custom remote MCP app with predefined OAuth client credentials if available for the workspace. Use the backend origin followed by /mcp. The OAuth client must send the resource URL during authorization and token exchange, plus state and an exact registered callback. Use the configured scopes. Check [OpenAI authentication](https://developers.openai.com/plugins/build/auth) and [Claude connector configuration](https://support.claude.com/en/articles/11176164-use-connectors-to-extend-claude-s-capabilities) for client-specific options.
5. Use a test account and synthetic data. Verify the app, callback host, company and branch at Settings → AI connections. Select only the necessary reads. Compare the resulting tools and records to the same account in Suite. Disconnect, confirm subsequent reads fail, and repeat independently for each client.

## Read permissions

| OAuth scope | Tools |
|---|---|
| crm.pipeline.read | crm_leads, crm_deals |
| crm.tasks.read | crm_tasks, crm_task |
| pms.progress.read | pms_projects, pms_tasks, pms_milestones, pms_milestone |
| hrms.leave.self | hrms_leave_balance, hrms_leave_types, hrms_my_leave |
| hrms.helpdesk.self | hrms_ticket_categories, hrms_my_tickets |
| srm.stock.read | srm_inventory |

Use page and limit for lists. Default 25, maximum 50 records per page. Detail reads take task_id or milestone_id. Project tasks and milestone lists take project_id. IDs are native numeric references and never grant authority. CRM is limited to owned records. Stock reflects native branch POS availability where tracked. No mutations, unrestricted text search, attachments, or raw API responses are exposed. Titles and names are free text and can contain sensitive material. Grant only to providers approved for that data.

## Lifecycle and verification

- Authorization request and review expire in 10 minutes. Single-use authorization codes expire in 90 seconds. Access tokens last up to 10 minutes. Refresh rotates both tokens. Grants expire after 30 days or lose access earlier when the originating Suite session ends. Sign in again to reconnect.
- Users can disconnect and see their last 20 events in Settings → AI connections. Audit rows contain the user, company, app, connection, event, time, outcome and optional result count. Apply the company's retention policy to events and expired grants.
- To suspend an app remove its client entry and restart workers. Remove a company key to suspend that company's access. Disconnect grants permanently before restoring the same configuration. Rotating the independent signing key invalidates outstanding MCP tokens.
- Run `python -m pytest tests/test_suite_mcp.py tests/test_agent_mcp.py tests/test_ai_authority_snapshot.py` in backend. Test the hosted flow on each target client and tenant database before wider release. Local tests use synthetic Suite users and do not certify hosted clients.
