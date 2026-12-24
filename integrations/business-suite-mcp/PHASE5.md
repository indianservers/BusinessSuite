# Phase 5 · Remote connector rollout

This is a deployment checklist. A local pass does not certify a hosted connection. Keep each company disabled until it has approved its client, data scopes and retention policy.

## 1. Register the pilot

Use [Phase 1](PHASE1.md) to configure the HTTPS issuer, web origin, independent signing key, database tables and workers. The endpoint is `https://<issuer-host>/mcp`. Use predefined OAuth clients. Begin with a synthetic test user and one read scope. Each client ID must be unique, with an exact callback URL, an explicit company list and known scopes. In the following example replace the ChatGPT callback with the exact value from the client before deployment.

```json
{
  "suite-chatgpt": {
    "name": "ChatGPT",
    "redirect_uri": "https://replace.example.org/actual-chatgpt-callback",
    "companies": ["legacy:1"],
    "scopes": ["crm.tasks.read"]
  },
  "suite-claude": {
    "name": "Claude",
    "redirect_uri": "https://claude.ai/api/mcp/auth_callback",
    "companies": ["legacy:1"],
    "scopes": ["crm.tasks.read"]
  }
}
```

Use the JSON as the value of `MCP_CLIENTS`. The example uses public clients with S256 PKCE. For a confidential client set a distinct random `secret` of at least 32 characters through the secret manager and configure it once in the client administration interface. Both HTTP Basic and form-post authentication are supported. Never paste secrets into chat. Keep registration IDs to letters, numbers, periods, underscores, hyphens and tildes. Leave out the secret field entirely for public clients.

- **ChatGPT** — In a workspace supporting custom MCP connections, use the predefined OAuth client and copy its exact production redirect URI from the management page. Match the issuer across discovery and the authorization response. See [OpenAI authentication](https://developers.openai.com/apps-sdk/build/auth/).
- **Claude** — Add a custom connector, choose OAuth and “Your own OAuth client”, then supply the registered ID and optional secret. Confirm the callback against [Claude's custom connector instructions](https://support.claude.com/en/articles/11175166-get-started-with-custom-connectors-using-remote-mcp).
- **Other clients** — Require Streamable HTTP JSON responses, OAuth authorization code with S256 PKCE, state and the exact MCP resource in the authorization and token requests. Dynamic client registration and client metadata document lookup are disabled.

## 2. Check the deployment

From backend with the same environment as the deployed API, run the following for the shared database or substitute the tenant UUID. This reads schema metadata without creating tables or issuing tokens.

```sh
python -m app.suite_mcp.readiness --database legacy
```

A nonzero exit means the readiness check failed. The check covers registration format, the target database, rate limiting, required columns and primary keys. Verify company IDs, callbacks and active modules separately. A signing key rotation invalidates outstanding tokens.

Deploy the API and frontend together. For DigitalOcean, install the updated proxy and service files, validate the active server configuration with `nginx -t` or `apachectl configtest`, then reload using the existing deployment procedure. The templates exclude connector requests from access logs and disable Uvicorn's duplicate access log. Keep other proxy logs and Suite audit events enabled. For Vercel, deploy the root rewrites. Confirm that hosting, monitoring and error logs redact request parameters, bodies and authorization headers. Use HTTPS throughout.

Before inviting users, verify these responses through the public host.

| Request | Expected result |
| --- | --- |
| GET /.well-known/oauth-protected-resource/mcp | JSON with the exact resource and issuer |
| GET /.well-known/oauth-authorization-server | JSON with S256 and the registered token methods |
| POST /mcp without credentials | HTTP 401 with Bearer resource_metadata |
| GET /settings/ai-connections | Suite sign-in or the authenticated settings page |

HTML at a discovery endpoint indicates a frontend fallback. Resolve routing before continuing.

## 3. Verify each hosted client

1. Open Settings → AI connections. Copy the server URL and confirm the client ID appears for the selected company.
2. Start OAuth in the AI app. Sign in, check the callback host, company, branch and pack. Approve only the pilot scope.
3. Ask for task status on a synthetic owned task. Compare with Suite and check Recent activity. Confirm unrelated tools are absent.
4. Verify refresh, then disconnect in Suite. Confirm the client loses access. Repeat independently for each client and tenant.
5. Expand only after the checks pass. Use [read scopes](PHASE2.md), [reviewed proposals](PHASE3.md) and [finance and industry](PHASE4.md) as needed. Verify the approval worker before enabling any proposal.

To pause a client remove its registration on all workers. To invalidate grants permanently disconnect them before restoring the registration. Keep the audit and connection tables during rollback.

## Local regression checks

Run `python -m pytest tests/test_suite_mcp.py tests/test_mcp_rollout.py tests/test_mcp_insights.py tests/test_mcp_proposals.py` in backend. Run `node scripts/test-mcp-rollout.cjs` and `node scripts/test-mcp-reviews.cjs` in frontend with Playwright Chromium installed, or select an installed channel through `PLAYWRIGHT_CHANNEL`. The browser checks use synthetic responses.
