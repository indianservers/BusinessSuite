import { useEffect, useState } from "react"
import { Navigate } from "react-router-dom"

// Keep the signed request out of login, SSO and signup query strings.
const storageKey = "suite-mcp-pending"
export function ConnectionLogin({ hash }: { hash: string }) {
  const [target, setTarget] = useState("")
  useEffect(() => {
    const ticket = new URLSearchParams(hash.slice(1)).get("request")
    try {
      if (!ticket || ticket.length > 12000) throw new Error()
      const id = crypto.randomUUID()
      sessionStorage.setItem(storageKey, JSON.stringify({id, ticket, expires: Date.now() + 600000}))
      setTarget("/login?next=" + encodeURIComponent("/settings/ai-connections?resume=" + id))
    } catch {
      setTarget("failed")
    }
  }, [hash])
  if (target === "failed") return <p role="alert">Sign in to Business Suite first, then restart the connection.</p>
  return target ? <Navigate to={target} replace/> : null
}

export function resumeConnection(id: string) {
  try {
    const pending = JSON.parse(sessionStorage.getItem(storageKey) || "null")
    if (pending?.id === id && pending.expires > Date.now()) return pending.ticket as string
  } catch { /* Storage unavailable. Ask the user to restart. */ }
  return null
}

export function clearConnection(ticket: string) {
  try {
    if (JSON.parse(sessionStorage.getItem(storageKey) || "null")?.ticket === ticket)
      sessionStorage.removeItem(storageKey)
  } catch { /* A completed OAuth decision still needs its redirect. */ }
}
