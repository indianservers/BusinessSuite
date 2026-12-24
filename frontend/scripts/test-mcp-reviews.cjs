const assert = require("node:assert/strict")
const path = require("node:path")
const { build } = require("esbuild")
const { chromium } = require("playwright")

async function main() {
  const root = path.resolve(__dirname, "..")
  const source = `
    import {createRoot} from "react-dom/client"
    import {MemoryRouter} from "react-router-dom"
    import {QueryClient, QueryClientProvider} from "@tanstack/react-query"
    import Reviews from "./src/pages/settings/ProposalReviews"
    const client = new QueryClient()
    createRoot(document.getElementById("root")).render(
      <MemoryRouter initialEntries={["/settings/ai-connections?proposal=71"]}>
        <QueryClientProvider client={client}><Reviews scope="demo" /></QueryClientProvider>
      </MemoryRouter>
    )
  `
  const bundle = await build({
    stdin: {contents: source, loader: "tsx", resolveDir: root}, bundle: true, write: false,
    platform: "browser", format: "iife", jsx: "automatic", alias: {"@": path.join(root, "src")},
    define: {"import.meta.env": "{}"}, loader: {".css": "empty"},
    plugins: [{name: "fixture", setup(builder) {
      builder.onResolve({filter: /^@\/services\/api$/}, () => ({path: "api", namespace: "mock"}))
      builder.onLoad({filter: /.*/, namespace: "mock"}, () => ({contents: `
        const item = {id: 71, status: "awaiting_approval", company: 2, branch: 3, title: "Draft invoice",
          app: "Test app", plan_hash: "reviewed", expires: 2000000000,
          invoice: {customer: "Sample account", total: "USD 48.00"},
          step: {tool: "srm.draft_invoice", payload: {currency: "USD",
            lines: [{description: "Product", quantity: "2", unit_price: "24"}]}}}
        window.decisions = []
        export const api = {async post(url, data, options) {
          if (url.endsWith("/connections/proposals") && options.params.proposal === "71")
            return {data: {items: [{...item}]}}
          window.decisions.push({url, data})
          item.status = url.endsWith("/approve") ? "queued" : "cancelled"
        }}
      `}))
    }}],
  })
  const browser = await chromium.launch({headless: true, channel: process.env.PLAYWRIGHT_CHANNEL || undefined})
  try {
    for (const approve of [true, false]) {
      const page = await browser.newPage({viewport: {width: 390, height: 844}})
      page.setDefaultTimeout(5000)
      await page.setContent('<div id="root"></div>')
      await page.addScriptTag({content: bundle.outputFiles[0].text})
      await page.getByText(/USD 48.00/).waitFor()
      assert.deepEqual(await page.evaluate(() => window.decisions), [])
      await page.getByRole("button", {name: approve ? "Approve and queue" : "Decline"}).click()
      await page.getByText(approve ? "Approved · queued" : "Declined").waitFor()
      assert.deepEqual(await page.evaluate(() => window.decisions), [{
        url: "/ai-operator/suite/runs/71/" + (approve ? "approve" : "cancel"),
        data: approve ? {plan_hash: "reviewed"} : {},
      }])
      assert.equal(await page.getByRole("button", {name: "Approve and queue"}).count(), 0)
      await page.close()
    }
  } finally { await browser.close() }
  console.log("MCP review decisions passed")
}
main().catch(error => { console.error(error); process.exitCode = 1 })
