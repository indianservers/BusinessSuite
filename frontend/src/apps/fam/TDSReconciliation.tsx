import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api } from "@/services/api";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { useRecordScope } from "@/shared/records/Record360Workspace";
import { dealError } from "@/apps/crm/deals/deal-utils";
import { useFinanceWrite } from "./useFinanceWrite";

type Statement = {
  period: string;
  entries: Record<string, string | number>[];
  digest: string;
  errors: string[];
  changed: boolean;
  acknowledgement?: { number: string };
};
type Deposit = {
  reference: string;
  details: { paid_on: string; amount: string; transaction_ids: number[] };
};

function exportRows(data: Statement) {
  const headers = Object.keys(data.entries[0]);
  const quoted = (value: unknown) => {
    const text = String(value ?? "");
    return (
      '"' +
      (/^[=+@\s-]/.test(text) ? "'" : "") +
      text.replace(/"/g, '""') +
      '"'
    );
  };
  const csv = [
    headers,
    ...data.entries.map((row) => headers.map((key) => row[key])),
  ]
    .map((row) => row.map(quoted).join(","))
    .join("\r\n");
  const link = document.createElement("a");
  link.href = URL.createObjectURL(
    new Blob(["\ufeff", csv], { type: "text/csv;charset=utf-8" }),
  );
  link.download = "TDS-" + data.period + ".csv";
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 1000);
}

export default function TDSReconciliation({ items }: { items: unknown }) {
  const scope = useRecordScope();
  return (
    <Reconciliation
      key={scope}
      scope={scope}
      items={Array.isArray(items) ? items : []}
    />
  );
}

function Reconciliation({
  items,
  scope,
}: {
  items: { id: number; tds_amount: number }[];
  scope: string;
}) {
  const qc = useQueryClient();
  const now = new Date();
  const [year, setYear] = useState(
    now.getFullYear() - Number(now.getMonth() < 3),
  );
  const [quarter, setQuarter] = useState(
    Math.floor(((now.getMonth() + 9) % 12) / 3) + 1,
  );
  const [ids, setIds] = useState<number[]>([]);
  const [ref, setRef] = useState(""),
    [date, setDate] = useState(""),
    [amount, setAmount] = useState("");
  const [ack, setAck] = useState("");
  const manage = useFinanceWrite(["fam_admin", "fam_tds_manage"], "create");
  const url = "/fam/tds/returns/" + year + "/" + quarter;
  const deposits = useQuery({
    queryKey: ["fam", "deposits", scope],
    queryFn: async () =>
      (await api.get<Deposit[]>("/fam/tds/challans", { recordCache: false }))
        .data,
  });
  const report = useQuery({
    queryKey: ["fam", url, scope],
    enabled: year >= 2000 && year <= 2098,
    queryFn: async () =>
      (await api.get<Statement>(url, { recordCache: false })).data,
  });
  const data = report.data;
  const save = useMutation({
    mutationFn: async (type: "match" | "ack") => {
      if (type === "match")
        await api.post("/fam/tds/challans", {
          reference: ref,
          paid_on: date,
          amount,
          transaction_ids: ids,
        });
      else
        await api.post(url + "/acknowledgement", {
          number: ack,
          digest: data?.digest,
        });
    },
    onSuccess: async (_, type) => {
      if (type === "match") {
        setIds([]);
        setRef("");
        setAmount("");
        setDate("");
      } else setAck("");
      await qc.invalidateQueries({ queryKey: ["fam"] });
    },
  });
  return (
    <section className="mt-5 space-y-4 border-t pt-4">
      <h3 className="font-semibold">Challan reconciliation</h3>
      <p className="text-sm">
        Match an external deposit to full deductions. Record the bank payment
        separately in the ledger.
      </p>
      {manage && items.length > 0 && (
        <form
          onSubmit={(e) => {
            e.preventDefault();
            save.mutate("match");
          }}
        >
          <fieldset
            disabled={save.isPending}
            className="grid gap-3 sm:grid-cols-2"
          >
            <div className="max-h-44 overflow-auto sm:col-span-2">
              {items.map((row) => (
                <label className="block" key={row.id}>
                  <input
                    type="checkbox"
                    checked={ids.includes(row.id)}
                    onChange={(e) =>
                      setIds(
                        e.target.checked
                          ? [...ids, row.id]
                          : ids.filter((i) => i !== row.id),
                      )
                    }
                  />{" "}
                  Deduction #{row.id} · {row.tds_amount}
                </label>
              ))}
            </div>
            <label>
              Challan reference
              <Input
                required
                value={ref}
                onChange={(e) => setRef(e.target.value.toUpperCase())}
              />
            </label>
            <label>
              Deposit date
              <Input
                required
                type="date"
                value={date}
                onChange={(e) => setDate(e.target.value)}
              />
            </label>
            <label>
              Amount deposited
              <Input
                required
                type="number"
                min="0.01"
                step="0.01"
                value={amount}
                onChange={(e) => setAmount(e.target.value)}
              />
            </label>
            <Button className="self-end" disabled={!ids.length}>
              Match selected deductions
            </Button>
          </fieldset>
        </form>
      )}
      <details>
        <summary>Recorded deposits</summary>
        {deposits.isError && <p>Could not load deposits.</p>}
        {deposits.data?.map((d) => (
          <p key={d.reference}>
            {d.reference} · {d.details.paid_on} · {d.details.amount} ·
            Deductions {d.details.transaction_ids.join(", ")}
          </p>
        ))}
      </details>
      <h3 className="font-semibold">Quarterly vendor statement</h3>
      <p className="text-sm">
        Download the workpaper for external preparation and validation. Use the{" "}
        <a
          className="underline"
          href="https://tinpan.proteantech.in/services/etds-etcs/"
          target="_blank"
          rel="noreferrer"
        >
          official preparation and validation utilities
        </a>{" "}
        before filing externally.
      </p>
      <div className="flex flex-wrap gap-3">
        <label>
          Financial year starting April
          <Input
            type="number"
            min={2000}
            max={2098}
            value={year}
            onChange={(e) => {
              setYear(Number(e.target.value));
              setAck("");
            }}
          />
        </label>
        <label>
          Quarter
          <select
            className="block h-10 rounded border bg-background"
            value={quarter}
            onChange={(e) => {
              setQuarter(Number(e.target.value));
              setAck("");
            }}
          >
            {["Apr–Jun", "Jul–Sep", "Oct–Dec", "Jan–Mar"].map((q, i) => (
              <option key={q} value={i + 1}>
                {q}
              </option>
            ))}
          </select>
        </label>
      </div>
      {report.isError && <p role="alert">Statement unavailable</p>}
      {data && (
        <>
          <p>{data.entries.length} deductions</p>
          {data.errors.map((e) => (
            <p key={e} className="text-destructive">
              {e}
            </p>
          ))}
          <Button
            variant="outline"
            onClick={() => {
              const link = document.createElement("a");
              link.download = "TDS-" + data.period + ".json";
              link.href = URL.createObjectURL(
                new Blob([JSON.stringify(data, null, 2)], {
                  type: "application/json",
                }),
              );
              link.click();
              setTimeout(() => URL.revokeObjectURL(link.href), 1000);
            }}
          >
            Download workpaper
          </Button>{" "}
          <Button
            variant="outline"
            disabled={!data.entries.length}
            onClick={() => exportRows(data)}
          >
            Export deductions CSV
          </Button>
          {data.acknowledgement ? (
            <p>
              External acknowledgement {data.acknowledgement.number}{" "}
              {data.changed && "· Statement changed since recording"}
            </p>
          ) : (
            manage &&
            !data.errors.length && (
              <form
                className="flex flex-wrap items-end gap-2"
                onSubmit={(e) => {
                  e.preventDefault();
                  save.mutate("ack");
                }}
              >
                <label>
                  External acknowledgement number
                  <Input
                    required
                    value={ack}
                    onChange={(e) => setAck(e.target.value.toUpperCase())}
                  />
                </label>
                <Button disabled={save.isPending || report.isFetching}>
                  Record acknowledgement
                </Button>
              </form>
            )
          )}
        </>
      )}
      {save.isError && <p role="alert">{dealError(save.error)}</p>}
      {save.isSuccess && <p role="status">Record saved.</p>}
    </section>
  );
}
