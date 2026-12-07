import { useState } from "react";
import { ArrowRight, BarChart3, Layers3, Warehouse } from "lucide-react";
import { Link } from "react-router-dom";
import { NativeSelect } from "@/components/ui/native-select";
import "./inventory-summary.css";

type ReportRow = Record<string, string | number | boolean | null>;
type Metric = readonly [field: string, label: string];

const movementMetrics: readonly Metric[] = [["quantity_in", "Quantity in"], ["quantity_out", "Quantity out"], ["value", "Recorded cost"]];
const metricsByReport: Record<string, readonly Metric[]> = {
  ledger: movementMetrics,
  purchases: movementMetrics,
  sales: [["quantity_out", "Quantity out"], ["quantity_in", "Quantity in"], ["value", "Recorded cost"]],
  adjustments: movementMetrics,
  transfers: movementMetrics,
  valuation: [["stock_value", "Stock value"], ["average_cost", "Average unit cost"], ["quantity", "On-hand quantity"]],
  reorder: [["quantity", "On-hand quantity"], ["reorder_level", "Reorder level"]],
  aging: [["age_days", "Age in days"], ["remaining_quantity", "Remaining quantity"]],
  expiry: [["days_until_expiry", "Days until expiry"], ["quantity", "Batch quantity"], ["stock_value", "Stock value"]],
  "dead-stock": [["stock_value", "Stock value"], ["quantity", "On-hand quantity"]],
  reconciliation: [["quantity_difference", "Quantity difference"], ["value_difference", "Value difference"]],
};

const numberFormat = new Intl.NumberFormat(undefined, { maximumFractionDigits: 4 });
const title = (row: ReportRow) => String(row.movement_number || row.item_name || row.sku || row.batch_number || "Stock record");
const subtitle = (row: ReportRow) => [row.movement_date, row.sku, row.warehouse_name].filter(Boolean).join(" · ");
const labelFor = (field: string) => field.replace(/_/g, " ").replace(/^./, char => char.toUpperCase());
const moneyFields = new Set(["value", "stock_value", "average_cost", "rate", "value_difference"]);
const formatValue = (row: ReportRow, field: string) => {
  const value = row[field];
  if (value == null) return "Unavailable";
  if (typeof value !== "number" && (typeof value !== "string" || !Number.isFinite(Number(value)))) return String(value).replace(/_/g, " ");
  const amount = numberFormat.format(Number(value));
  return moneyFields.has(field) && row.currency ? `${row.currency} ${amount}` : amount;
};

const movementDetails = ["reference_number", "movement_type", "opening_quantity", "quantity_in", "quantity_out", "closing_quantity", "rate", "value"];
const positionDetails = ["warehouse_name", "quantity", "average_cost", "stock_value", "valuation_method"];

export default function InventoryReportInsights({ report, rows, total, ledgerHref, movementHref }: {
  report: string;
  rows: ReportRow[];
  total: number;
  ledgerHref: (row: ReportRow) => string;
  movementHref: (row: ReportRow) => string;
}) {
  const metrics = metricsByReport[report];
  const [metricField, setMetricField] = useState("");
  const [selectedIndex, setSelectedIndex] = useState(0);
  const [currency, setCurrency] = useState("");
  if (!metrics) return null;

  const [field, metricLabel] = metrics.find(metric => metric[0] === metricField) ?? metrics[0];
  const currencies = moneyFields.has(field) ? [...new Set(rows.map(row => String(row.currency || "")).filter(Boolean))] : [];
  const currencyFilter = currencies.length ? currencies.includes(currency) ? currency : currencies[0] : "";
  const eligible = rows.map((row, index) => ({row, index})).filter(({row}) =>
    row[field] != null && Number.isFinite(Number(row[field])) && (!currencyFilter || row.currency === currencyFilter));
  const ranked = [...eligible].sort((a, b) => Math.abs(Number(b.row[field])) - Math.abs(Number(a.row[field]))).slice(0, 6);
  const max = Math.max(1, ...ranked.map(({row}) => Math.abs(Number(row[field]))));
  const selection = rows[selectedIndex];
  const detailFields = [...new Set([
    ...(selection?.movement_id ? movementDetails : positionDetails),
    ...metrics.map(([key]) => key),
    ...(report === "expiry" ? ["batch_number", "expiry_date", "status"] : []),
    ...(report === "aging" ? ["receipt_date", "age_bucket"] : []),
    ...(report === "reconciliation" ? ["issue_type", "investigation"] : []),
  ])].filter(key => selection?.[key] != null);
  const warehouseCount = new Set(rows.map(row => row.warehouse_id ?? row.warehouse_name).filter(value => value != null)).size;

  return <section className="stock-insights" aria-label="Inventory report insights">
    <div className="stock-metrics">
      <div className="stock-metric"><span className="stock-metric-icon"><Layers3 size={18}/></span><span>Matching records</span><strong>{numberFormat.format(total)}</strong><small>{numberFormat.format(rows.length)} on this page</small></div>
      <div className="stock-metric"><span className="stock-metric-icon"><Warehouse size={18}/></span><span>Warehouses on this page</span><strong>{numberFormat.format(warehouseCount)}</strong></div>
      <div className="stock-metric"><span className="stock-metric-icon"><BarChart3 size={18}/></span><span>{metricLabel}{currencyFilter && ` · ${currencyFilter}`}</span><strong>{ranked.length ? formatValue(ranked[0].row, field) : "—"}</strong><small>Largest magnitude on this page</small></div>
    </div>
    <div className="stock-visuals">
      <section className="stock-panel" aria-label="Inventory report chart">
        <header><div><h3>Compare records</h3><p>Up to six results from this page</p></div></header>
        <div className="stock-chart-controls">
          <NativeSelect aria-label="Chart metric" value={field} onChange={event=>setMetricField(event.target.value)}>
            {metrics.map(([key, label]) => <option key={key} value={key}>{label}</option>)}
          </NativeSelect>
          {currencies.length > 1 && <NativeSelect aria-label="Chart currency" value={currencyFilter} onChange={event=>setCurrency(event.target.value)}>
            {currencies.map(code => <option key={code}>{code}</option>)}
          </NativeSelect>}
        </div>
        {ranked.length ? <div className="stock-ranking">{ranked.map(({row,index}) => <button type="button" key={String(row.id ?? index)} aria-pressed={index === selectedIndex} onClick={()=>setSelectedIndex(index)}>
          <span className="stock-rank-title"><span>{title(row)}</span><strong>{formatValue(row, field)}</strong></span>
          <small>{subtitle(row)}</small>
          <span className="stock-rank-track" aria-hidden="true"><span data-negative={Number(row[field]) < 0} style={{width:`${Math.abs(Number(row[field])) / max * 100}%`}}/></span>
        </button>)}</div> : <p>No records with values for this metric.</p>}
      </section>
      <section className="stock-panel stock-flow" aria-label="Selected inventory record">
        <header><div><h3>Record details</h3>{selection && <p>{subtitle(selection)}</p>}</div></header>
        {selection ? <>
          <NativeSelect aria-label="Inspect report record" value={String(selectedIndex)} onChange={event=>setSelectedIndex(Number(event.target.value))}>
            {rows.map((row,index)=><option key={String(row.id ?? index)} value={index}>{[title(row), subtitle(row)].filter(Boolean).join(" · ")}</option>)}
          </NativeSelect>
          <dl className="stock-inspection-fields">{detailFields.map(key=><div key={key}><dt>{labelFor(key)}</dt><dd>{formatValue(selection,key)}</dd></div>)}</dl>
          <footer>
            {selection.movement_id && <Link to={movementHref(selection)}>Open ledger entry <ArrowRight size={16}/></Link>}
            {selection.product_id && <Link to={ledgerHref(selection)}>Open stock ledger <ArrowRight size={16}/></Link>}
          </footer>
        </> : <p>Matching records will be available here for inspection.</p>}
      </section>
    </div>
  </section>;
}
