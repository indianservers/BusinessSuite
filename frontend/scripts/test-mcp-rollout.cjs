const assert = require("node:assert/strict")
const path = require("node:path")
const {build} = require("esbuild")
const {chromium} = require("playwright")

async function main() {
  const root = path.resolve(__dirname, "..")
  const source = `
    import {createRoot} from "react-dom/client"
    import {BrowserRouter, Routes, Route} from "react-router-dom"
    import {QueryClient, QueryClientProvider} from "@tanstack/react-query"
    import {ConnectionLogin} from "./src/pages/settings/ConnectionLogin"
    import Connections from "./src/pages/settings/AIConnections"
    import {loginDestination} from "./src/lib/login"
    const client = new QueryClient()
    function Login() {
      return <button onClick={() => location.replace(loginDestination(new URLSearchParams(location.search).get("next")))}>Sign in</button>
    }
    createRoot(document.getElementById("root")).render(
      <BrowserRouter><QueryClientProvider client={client}>
        <Routes>
          <Route path="/start" element={<ConnectionLogin hash={location.hash} />} />
          <Route path="/login" element={<Login />} />
          <Route path="/settings/ai-connections" element={<Connections />} />
        </Routes>
      </QueryClientProvider></BrowserRouter>
    )
  `
  const bundle = await build({
    stdin: {contents: source, loader: "tsx", resolveDir: root}, bundle: true, write: false,
    platform: "browser", format: "iife", jsx: "automatic", alias: {"@": path.join(root, "src")},
    define: {"import.meta.env": "{}"}, loader: {".css": "empty"},
    plugins: [{name: "fixture", setup(builder) {
      builder.onResolve({filter: /^@\/(services\/api|lib\/record-scope)$/}, ({path}) => ({path, namespace: "mock"}))
      builder.onLoad({filter: /.*/, namespace: "mock"}, () => ({contents: `
        export const useRecordScope = () => "company"
        export const api = {
          async get() {return {data: {enabled:true, pack:true, apps:[{name:"ChatGPT",id:"chat-client"}],
            url:"https://suite.test/mcp", connections:[], events:[]}}},
          async post(url, body) {
            if(body.ticket !== "signed-request") throw Error("Wrong request")
            if(body.scopes) {
              sessionStorage.setItem("decision", JSON.stringify(body.scopes))
              return {data: {redirect:"https://suite.test/done"}}
            }
            return {data: {name:"ChatGPT", company:1, branch:2, destination:"chatgpt.com",
              permissions:{"crm.tasks.read":"Task status", "fam.books.read":"Financial years"},review:"preview"}}
          }
        }
      `}))
    }}],
  })
  const browser = await chromium.launch({headless:true, channel:process.env.PLAYWRIGHT_CHANNEL || undefined})
  try {
    const page = await browser.newPage({viewport:{width:390,height:844}})
    page.setDefaultTimeout(5000)
    const requests = []
    await page.route("**/*", route => {
      requests.push(route.request().url())
      return route.fulfill({contentType:"text/html",body:'<div id="root"></div>'})
    })
    const render = () => page.addScriptTag({content:bundle.outputFiles[0].text})
    await page.goto("https://suite.test/start#request=signed-request")
    await render()
    await page.getByText("Sign in").waitFor()
    assert(!page.url().includes("signed-request"))
    await page.getByText("Sign in").click()
    await page.waitForURL("**/settings/ai-connections?resume=*")
    await render()
    await page.getByText("Connect ChatGPT?").waitFor()
    assert(await page.getByText("Allow selected (0)").isDisabled())
    await page.getByLabel("Task status").check()
    await page.getByText("Allow selected (1)").click()
    await page.waitForURL("**/done")
    assert.deepEqual(await page.evaluate(() => JSON.parse(sessionStorage.decision)), ["crm.tasks.read"])
    assert.equal(await page.evaluate(() => sessionStorage.getItem("suite-mcp-pending")), null)
    assert(requests.every(url => !url.includes("signed-request")))
    await page.goto("https://suite.test/settings/ai-connections")
    await render()
    await page.getByText("chat-client").waitFor()
    await page.getByText("Copy server URL").waitFor()
    console.log("MCP mobile login, consent and setup passed")
  } finally { await browser.close() }
}
main().catch(error => { console.error(error); process.exitCode = 1 })
