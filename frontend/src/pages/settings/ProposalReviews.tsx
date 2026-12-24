import { useState } from "react"
import { Link, useLocation } from "react-router-dom"
import { useQuery } from "@tanstack/react-query"
import { Button } from "@/components/ui/button"
import { api } from "@/services/api"

const root = "/ai-operator/suite"
const statuses: Record<string, string> = {
  awaiting_approval: "Awaiting your decision", queued: "Approved · queued", executing: "In progress",
  succeeded: "Completed", cancelled: "Declined", expired: "Expired", unavailable: "Access changed",
  failed: "Failed", paused: "Paused", needs_reconciliation: "Check the record before trying again",
}
type Line = {description: string, quantity: string, unit_price: string}
type Step = {tool: string, record_id?: number, payload: Record<string, string | number | Line[]>}
type Proposal = {
  id: number, app: string, title: string, branch: number | null, company: number,
  status: string, expires: number, plan_hash?: string, step?: Step
  invoice?: {customer: string, total: string} | null
}

function Details({step}: {step: Step}) {
  return <dl className="divide-y rounded-md border bg-muted/30 px-3 text-sm">
    {step.record_id && <div className="flex justify-between gap-3 py-2">
      <dt>{step.tool === "pms.create_task" ? "Project ID" : "Task ID"}</dt><dd>{step.record_id}</dd>
    </div>}
    {Object.entries(step.payload).map(([key, value]) => <div key={key} className="flex flex-wrap justify-between gap-2 py-2">
      <dt className="text-muted-foreground first-letter:uppercase">{key.replace(/_/g, " ")}</dt>
      {Array.isArray(value) ? <dd className="w-full">
        <ol className="space-y-2">{value.map((line, i) => <li key={i} className="break-words">
          <bdi>{line.description}</bdi>
          <div className="font-medium">{line.quantity} × {step.payload.currency as string} {line.unit_price}</div>
        </li>)}</ol>
      </dd> : <dd className="max-w-full whitespace-pre-wrap break-words font-medium"><bdi>{value}</bdi></dd>}
    </div>)}
  </dl>
}

export default function ProposalReviews({scope}: {scope: string}) {
  const proposal = new URLSearchParams(useLocation().search).get("proposal")
  const [busy, setBusy] = useState(false)
  const [failure, setFailure] = useState(false)
  const {data, isError, refetch} = useQuery({
    queryKey: ["mcp-reviews", scope, proposal], gcTime: 0, retry: false,
    queryFn: () => api.post<{items: Proposal[]}>(root + "/connections/proposals", {},
      {params: proposal ? {proposal} : {}, recordSync: false}).then(r => r.data.items),
    refetchInterval: query => query.state.data?.some(item => ["queued", "executing"].includes(item.status)) ? 5000 : false,
  })
  async function decide(item: Proposal, action: "approve" | "cancel") {
    setBusy(true)
    setFailure(false)
    try {
      await api.post(root + "/runs/" + item.id + "/" + action,
        action === "approve" ? {plan_hash: item.plan_hash} : {}, {recordSync: false})
    } catch { setFailure(true) }
    finally {
      await refetch()
      setBusy(false)
    }
  }
  if (isError) return <p role="alert">Could not load proposals. Check your company and sign-in.</p>
  if (!data) return <p role="status">Loading proposals…</p>
  if (!data.length && !proposal) return null
  return <section className="space-y-4 rounded-xl border bg-card p-5 shadow-sm">
    <div className="flex flex-wrap items-center justify-between gap-3">
      <h2 className="font-semibold">Review proposals</h2>
      {proposal && <Link className="text-sm underline" to="/settings/ai-connections">All proposals</Link>}
      <Button variant="outline" disabled={busy} onClick={() => void refetch()}>Refresh</Button>
    </div>
    {!data.length && <p>Proposal unavailable. Use the same account, company and sign-in that connected the app.</p>}
    {failure && <p role="alert">Could not confirm the decision. Check the current status before retrying.</p>}
    {data.map(item => <article key={item.id} className="space-y-3 border-t pt-4">
      <p className="text-sm text-muted-foreground">{item.app} · #{item.id} · Company {item.company}{item.branch && " · Branch " + item.branch}</p>
      <h3 className="font-semibold">{item.title}</h3>
      <p role="status" className="text-sm">{statuses[item.status] ?? item.status}</p>
      {item.step && item.plan_hash && item.status === "awaiting_approval" && <>
        <Details step={item.step}/>
        {item.invoice && <p className="break-words font-semibold">Draft total for <bdi>{item.invoice.customer}</bdi> · {item.invoice.total}</p>}
        <p className="text-sm text-muted-foreground">Check all fields and recipient IDs. Approval queues this action under your account. Review by {new Date(item.expires * 1000).toLocaleString()}.</p>
        <div className="flex flex-wrap gap-3">
          <Button disabled={busy} onClick={() => decide(item, "approve")}>Approve and queue</Button>
          <Button variant="outline" disabled={busy} onClick={() => decide(item, "cancel")}>Decline</Button>
        </div>
      </>}
    </article>)}
  </section>
}
