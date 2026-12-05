import { useState } from "react";
import { useMutation } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { api } from "@/services/api";

type Draft = {
  snapshot: {
    invoice_number: string;
    dispatch_address: string;
    purpose: string;
    lines: { description: string; quantity: string }[];
    mastergst_sandbox?: { status: string; number?: string };
  };
};

export default function InvoiceDispatch({ invoiceId, draft, canCreate, sandboxAvailable, reload }: {
  invoiceId: string;
  draft?: Draft | null;
  canCreate: boolean;
  sandboxAvailable: boolean;
  reload: () => void;
}) {
  const [address, setAddress] = useState("");
  const [purpose, setPurpose] = useState("");
  const save = useMutation({
    mutationFn: () => api.post<Draft>(`/srm/business/invoices/${invoiceId}/challan-draft`, {
      dispatch_address: address.trim(), purpose: purpose.trim(),
    }),
    onSuccess: reload,
  });
  const snapshot = (draft ?? save.data?.data)?.snapshot;
  const generate = useMutation({
    mutationFn: () => api.post<{ status: string; number?: string }>(`/srm/business/invoices/${invoiceId}/mastergst-sandbox`),
    onSettled: reload,
  });
  const sandbox = generate.data?.data ?? snapshot?.mastergst_sandbox;
  const download = useMutation({
    mutationFn: () => api.get<Blob>(`/srm/business/invoices/${invoiceId}/challan-draft/pdf`, { responseType: "blob" }),
    onSuccess: ({ data }) => {
      const url = URL.createObjectURL(data);
      const link = document.createElement("a");
      link.href = url;
      link.download = `delivery-challan-invoice-${invoiceId}.pdf`;
      link.click();
      setTimeout(() => URL.revokeObjectURL(url), 60_000);
    },
  });
  return (
    <Card>
      <CardHeader><CardTitle>Dispatch and e-way bill</CardTitle></CardHeader>
      <CardContent className="space-y-4">
        {snapshot ? (
          <section className="space-y-2 rounded-lg border p-3" aria-label="Saved delivery challan draft">
            <h3 className="font-medium">Delivery challan draft · {snapshot.invoice_number}</h3>
            <p className="whitespace-pre-line break-words text-sm">{snapshot.dispatch_address}</p>
            <p className="break-words text-sm">{snapshot.purpose}</p>
            <ul className="list-disc space-y-1 pl-5 text-sm">
              {snapshot.lines.map((line, index) => (
                <li key={index}>{line.description} × {line.quantity}</li>
              ))}
            </ul>
            <Button type="button" variant="outline" disabled={download.isPending} onClick={() => download.mutate()}>
              {download.isPending ? "Preparing PDF…" : "Download dispatch copy"}
            </Button>
            {download.isError && <p role="alert" className="text-sm text-destructive">Could not download the dispatch copy.</p>}
          </section>
        ) : canCreate && (
          <form className="grid gap-3" onSubmit={event => { event.preventDefault(); save.mutate(); }}>
            <label className="grid gap-1 text-sm">
              Delivery address
              <textarea className="rounded-md border bg-background p-2" required minLength={3} maxLength={500} value={address} onChange={event => setAddress(event.target.value)} />
            </label>
            <label className="grid gap-1 text-sm">
              Purpose of movement
              <input className="rounded-md border bg-background p-2" required minLength={3} maxLength={200} value={purpose} onChange={event => setPurpose(event.target.value)} />
            </label>
            <Button className="justify-self-start" type="submit" disabled={save.isPending || address.trim().length < 3 || purpose.trim().length < 3}>
              {save.isPending ? "Saving…" : "Create delivery challan draft"}
            </Button>
            {save.isError && <p role="alert" className="text-sm text-destructive">Could not save the challan draft. Reload the invoice and try again.</p>}
          </form>
        )}
        {sandbox?.number ? (
          <p role="status">MasterGST sandbox e-way bill: <strong>{sandbox.number}</strong></p>
        ) : sandbox ? (
          <p role="status">Submission unconfirmed. Reconcile it in MasterGST before trying again.</p>
        ) : sandboxAvailable && snapshot ? (
          <Button type="button" disabled={generate.isPending} onClick={() => generate.mutate()}>
            {generate.isPending ? "Submitting…" : "Generate MasterGST sandbox e-way bill"}
          </Button>
        ) : (
          <Link className="text-sm font-medium text-primary underline" to="/fam/gst/ewaybill">Open e-way bill setup</Link>
        )}
        {generate.isError && !sandbox && <p role="alert" className="text-sm text-destructive">MasterGST could not confirm generation. Check the sandbox settings and invoice test data.</p>}
      </CardContent>
    </Card>
  );
}
