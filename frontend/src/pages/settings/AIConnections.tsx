import { useState } from "react"
import { Link, useLocation } from "react-router-dom"
import { useQuery } from "@tanstack/react-query"
import { ArrowLeft, ShieldCheck } from "lucide-react"
import { Button } from "@/components/ui/button"
import { useRecordScope } from "@/lib/record-scope"
import { api } from "@/services/api"
import { clearConnection, resumeConnection } from "./ConnectionLogin"
import ProposalReviews from "./ProposalReviews"

const base = "/ai-operator/suite/connections"
type Permissions = Record<string, string>
type Review = {
  name: string, company: number, pack?: string | null, branch: number | null, destination: string,
  permissions: Permissions, review: string
}
type Overview = {
  enabled: boolean, url: string, permissions: Permissions,
  pack?: boolean,
  apps?: {id: string, name: string, confidential: boolean}[],
  connections: {id: string, name: string, scopes: string[], expires: number, branch: number | null}[],
  events: {at: number, client: string, action: string, outcome: string, count: number | null}[]
}
const card = "rounded-xl border bg-card p-5 shadow-sm space-y-4"
const date = (time: number) => new Date(time * 1000).toLocaleString()
const areas = [
  ["fam", "Finance and accounting"],
  ["analytics", "Business analytics"],
  ["industry", "Business Pack"],
  ["crm", "Customers and sales"],
  ["pms", "Projects and time"],
  ["hrms", "Employee services"],
  ["srm", "Inventory and invoices"],
] as const

export default function AIConnections() {
  const scope = useRecordScope()
  const { hash, search } = useLocation()
  const resume = new URLSearchParams(search).get("resume")
  const ticket = resume ? resumeConnection(resume) : new URLSearchParams(hash.slice(1)).get("request")
  if (resume && !ticket) return <p role="alert">Connection request expired. Restart it from your AI app.</p>
  return <main className="min-h-screen bg-background text-foreground">
    <div className="mx-auto max-w-2xl space-y-6 px-5 py-10">
      <Link className="inline-flex items-center gap-2 text-sm" to="/settings"><ArrowLeft size={16}/> Settings</Link>
      <h1 className="flex items-center gap-3 text-2xl font-semibold"><ShieldCheck/> AI connections</h1>
      {ticket ? <Consent key={scope + ticket} ticket={ticket}/> : <OverviewPanel key={scope} scope={scope}/>}
    </div>
  </main>
}

function Consent({ticket}: {ticket: string}) {
  const [selected, select] = useState<string[]>([])
  const [busy, setBusy] = useState(false)
  const [failed, setFailed] = useState(false)
  const scope = useRecordScope()
  const {data, isError} = useQuery({
    queryKey: ["mcp-consent", scope, ticket], retry: false, gcTime: 0, refetchOnWindowFocus: false,
    queryFn: () => api.post<Review>(base + "/consent", {ticket}, {recordSync: false}).then(r => r.data)
  })
  async function decide(scopes: string[]) {
    setBusy(true)
    try {
      const result = await api.post<{redirect: string}>(base + "/consent", {ticket, scopes, review: data?.review}, {recordSync: false})
      clearConnection(ticket)
      window.location.replace(result.data.redirect)
    } catch {
      setFailed(true)
      setBusy(false)
    }
  }
  if (isError || failed) return <p role="alert">This request expired or is unavailable for your account. Restart the connection from your AI app.</p>
  if (!data) return <p role="status">Checking access…</p>
  return <section className={card}>
    <h2 className="text-xl font-semibold">Connect {data.name}?</h2>
    <p className="text-sm text-muted-foreground">Company {data.company} · {data.pack && data.pack + " · "} {data.branch ? "Branch " + data.branch : "Current branch access"} · Returns to {data.destination}</p>
    <p>Choose permissions for up to 30 days, while your sign-in remains active. Your Business Suite permissions still apply.</p>
    {Object.keys(data.permissions).some(key => key.endsWith(".propose")) &&
      <p className="rounded-md bg-muted p-3 text-sm">Proposal permissions let the app send requests for your review. Only you can approve them in Business Suite. Unapproved requests expire after 15 minutes.</p>}
    {areas.map(([prefix, title]) => {
      const choices = Object.entries(data.permissions).filter(([key]) => key.startsWith(prefix + "."))
      if (!choices.length) return null
      return <fieldset key={prefix} disabled={busy} className="divide-y">
        <legend className="font-semibold">{title}</legend>
        {choices.map(([key, label]) => <label key={key} className="flex cursor-pointer items-center gap-3 py-3">
          <input className="h-4 w-4 shrink-0" type="checkbox" checked={selected.includes(key)}
            onChange={e => select(e.target.checked ? [...selected, key] : selected.filter(k => k !== key))}/>
          {label}
        </label>)}
      </fieldset>
    })}
    {!Object.keys(data.permissions).length && <p>No requested permissions are available.</p>}
    <p className="text-sm text-muted-foreground">Results go to {data.name} under its data retention policy. Disconnecting stops future access. It cannot erase results already shared.</p>
    <div className="flex flex-wrap gap-3">
      <Button disabled={busy || !selected.length} onClick={() => decide(selected)}>Allow selected ({selected.length})</Button>
      <Button disabled={busy} variant="outline" onClick={() => decide([])}>Deny</Button>
    </div>
  </section>
}

function OverviewPanel({scope}: {scope: string}) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(false)
  const [copy, setCopy] = useState("")
  const {data, isError, refetch} = useQuery({
    queryKey: ["mcp-connections", scope], retry: false, gcTime: 0,
    queryFn: () => api.get<Overview>(base, {_recordSyncBypass: true}).then(r => r.data)
  })
  async function disconnect(id: string) {
    setBusy(true)
    setError(false)
    try {
      await api.post(base + "/" + id + "/revoke")
      await refetch()
    } catch { setError(true) }
    finally { setBusy(false) }
  }
  if (isError) return <p role="alert">Unable to load connections. Check your company and AI access.</p>
  if (!data) return <p role="status">Loading connections…</p>
  if (!data.enabled) return <p>External AI connections are disabled for this installation.</p>
  return <>
    {!data.pack && <ProposalReviews scope={scope} key={data.connections.map(c => c.id).join(",")}/>}
    <section className={card}>
      <h2 className="font-semibold">Connect an approved app</h2>
      <p>In your AI app, add a remote MCP server with OAuth and select a predefined client.</p>
      <code className="block break-all rounded-md bg-muted p-3">{data.url}</code>
      <Button variant="outline" onClick={async () => {
        try { await navigator.clipboard.writeText(data.url); setCopy("URL copied") }
        catch { setCopy("Select and copy the URL above.") }
      }}>Copy server URL</Button>
      <span className="ml-2 text-sm" role="status">{copy}</span>
      {data.apps?.length === 0 && <p>No AI apps are configured for this company.</p>}
      {data.apps?.map(app => <div key={app.id} className="border-t pt-3">
        <strong>{app.name}</strong>
        <p className="break-all text-sm">Client ID <code>{app.id}</code></p>
        {app.confidential && <p className="text-sm text-muted-foreground">An administrator must configure the client secret in the AI app.</p>}
      </div>)}
    </section>
    <section className={card}>
      <h2 className="font-semibold">Connected apps</h2>
      {error && <p role="alert">Could not disconnect. Please try again.</p>}
      {!data.connections.length && <p>No apps connected.</p>}
      {data.connections.map(c => <article key={c.id} className="space-y-2 border-t pt-4">
        <strong>{c.name}</strong>
        <p className="text-sm text-muted-foreground">{c.branch && "Branch " + c.branch + " · "}Expires {date(c.expires)}</p>
        <ul className="list-disc pl-5">{c.scopes.map(s => <li key={s}>{data.permissions[s]}</li>)}</ul>
        <Button variant="outline" disabled={busy} onClick={() => disconnect(c.id)}>Disconnect</Button>
      </article>)}
    </section>
    {!!data.events.length && <section className={card}>
      <h2 className="font-semibold">Recent activity</h2>
      {data.events.map((e, i) => <div key={i} className="break-words border-t pt-3 text-sm">
        <strong>{e.client}</strong> · {e.action} · {e.outcome}{e.count !== null && " (" + e.count + ")"}
        <div className="text-muted-foreground">{date(e.at)}</div>
      </div>)}
    </section>}
  </>
}
