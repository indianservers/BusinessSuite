# Phase 4 · Finance, analytics and Business Packs

This release adds 17 reads across 13 optional scopes. It adds no mutations, posting, payments, dispensing, recall actions or filings. The combined catalog contains 49 reads and seven proposals. Discovery returns only authorized tools.

## Rollout

Follow [Phase 1](PHASE1.md) for server and client registration. Deploy the API and web interface together. No new database migration is required. Add individual scopes to the registered client's `MCP_CLIENTS` configuration only for approved companies. Existing grants keep their original scope set. Restart authorization and select the new permissions in Suite. Disconnect under AI Connections to stop access.

| Scope | MCP tools | What is shared |
| --- | --- | --- |
| fam.books.read | fam_branches, fam_financial_years, fam_cost_centers | Company accounting structure, dates and status |
| fam.ledgers.read | fam_ledgers | Codes, names, groups, types and status |
| fam.vouchers.read | fam_voucher_types, fam_vouchers, fam_voucher | Type, date, branch, year and status. List covers the most recent 200. Detail requires voucher_id. |
| fam.balances.read | fam_dashboard | Current company ledger totals and outstanding and overdue balances, with base currency when configured |
| analytics.volumes.read | analytics_funnel | Lead, deal and invoice record counts. These counts cannot establish conversion rates. |
| analytics.amounts.read | analytics_forecast | Current open pipeline, all-time invoiced amounts and company receipts by currency |
| analytics.collections.read | analytics_collections | Latest 100 visible invoice IDs, status, currency and outstanding amounts |
| industry.retail_stock.read | industry_retail_stock | Branch quantities, stock status and reorder levels |
| industry.retail_daily.read | industry_retail_daily | Sales count, gross and tax by currency for an optional YYYY-MM-DD day in company time |
| industry.pharma_batches.read | industry_pharma_batches | Batch numbers, products, warehouses, expiry, status and available quantities |
| industry.pharma_recalls.read | industry_pharma_recalls | Recall and batch status, lot number and expiry |
| industry.restaurant_tabs.read | industry_restaurant_tabs | Active order IDs, tables and state |
| industry.accounting_periods.read | industry_accounting_periods | Practice work periods, deadlines and status |

Finance setup stays in Suite. Complete it before interpreting totals. Analytics uses the native analytics and SRM access checks. Cross-module counts and amounts additionally require CRM deal access. Both monetary tools require financial analytics or analytics admin permission. Keep currencies separate.

Finance and analytics lists accept page and limit. The has_more flag covers the native result window. Pack lists accept limit and return an after cursor when another page is available. Pass that value as after on the next call. Lists default to 25 items with a maximum of 50. Daily retail totals carry a complete flag.

## Pack selection and verification

Select the branch and pack in Suite before granting consent. A pack connection offers only the matching industry tools. A separate connection outside a pack is required for other tools. Consent, token rotation and each delegated read bind to the verified context and grant revisions. Reconnect after an assignment changes. Administrative access alone does not supply a pack role.

In staging, grant one scope at a time and compare results with the same user's native view. Verify revocation and assignment changes with a fresh tool call. Run `python -m pytest tests/test_suite_mcp.py tests/test_mcp_insights.py tests/test_mcp_proposals.py tests/test_business_pack_request_operations.py` from backend.
