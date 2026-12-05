import { ArrowRight, ClipboardList, FileText, Receipt, Truck, Wallet } from "lucide-react";
import { Link } from "react-router-dom";

const steps = [
  { title: "Quotation", description: "Prepare a quote. Once accepted, open its linked sales order and create an invoice draft.", to: "/srm/quotes", icon: ClipboardList },
  { title: "GST invoice", description: "Review tax and line items on the draft, then issue and share the invoice.", to: "/srm/invoices", icon: Receipt },
  { title: "Dispatch documents", description: "Open the inventory delivery-note workspace for goods being dispatched.", to: "/srm/inventory/delivery-notes", icon: Truck },
  { title: "E-way bill", description: "Check provider readiness in Finance before attempting an online submission.", to: "/fam/gst/ewaybill", icon: FileText },
  { title: "Payment", description: "Open an issued invoice to record payment against it, or review outstanding balances.", to: "/srm/collections", icon: Wallet },
] as const;

export default function GSTBillingHome() {
  return (
    <main className="mx-auto w-full max-w-5xl space-y-6 p-4 sm:p-6">
      <header className="space-y-3 rounded-2xl border bg-card p-5 sm:p-7">
        <h1 className="text-2xl font-semibold tracking-tight sm:text-3xl">GST Billing</h1>
        <p className="max-w-xl text-sm text-muted-foreground">
          Start with a quotation or bill a counter sale directly. Use the issued invoice to share the bill and record payment.
        </p>
        <div className="flex flex-wrap gap-3">
          <Link className="inline-flex min-h-11 items-center rounded-md bg-primary px-4 text-sm font-medium text-primary-foreground" to="/srm/pos">
            Bill a sale
          </Link>
          <Link className="inline-flex min-h-11 items-center rounded-md border px-4 text-sm font-medium" to="/srm/invoice-drafts">
            Open invoice drafts
          </Link>
        </div>
      </header>
      <ol className="grid gap-3 sm:grid-cols-2">
        {steps.map(({ title, description, to, icon: Icon }) => (
          <li key={to}>
            <Link to={to} className="flex h-full items-start gap-3 rounded-xl border bg-card p-4 transition-colors hover:bg-accent focus-visible:outline focus-visible:outline-2 focus-visible:outline-primary">
              <Icon aria-hidden="true" className="mt-0.5 size-5 shrink-0 text-primary" />
              <span className="min-w-0 flex-1">
                <span className="block font-medium">{title}</span>
                <span className="mt-1 block text-sm text-muted-foreground">{description}</span>
              </span>
              <ArrowRight aria-hidden="true" className="mt-0.5 size-4 shrink-0" />
            </Link>
          </li>
        ))}
      </ol>
    </main>
  );
}
