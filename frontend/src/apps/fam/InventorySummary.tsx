import { useState } from "react";
import { ArrowDownLeft, ArrowRight, ArrowUpRight, Boxes, BarChart3, Package, Warehouse } from "lucide-react";
import { Link } from "react-router-dom";
import { NativeSelect } from "@/components/ui/native-select";
import "./inventory-summary.css";

type StockRow = Record<string, string | number | boolean | null>;

const format = new Intl.NumberFormat(undefined, { maximumFractionDigits: 4 });
const quantity = (value: StockRow[string]) => value == null ? "Unavailable" : format.format(Number(value));
const money = (value: StockRow[string], currency: StockRow[string]) =>
  value == null || !currency ? "Unavailable" : `${currency} ${format.format(Number(value))}`;

const movements = [
  ["Purchases", "purchases", 1],
  ["Purchase returns", "purchase_returns", -1],
  ["Sales", "sales", -1],
  ["Sales returns", "sales_returns", 1],
  ["Transfers in", "transfers_in", 1],
  ["Transfers out", "transfers_out", -1],
  ["Adjustments and other", "adjustments_and_other", 1],
] as const;

const positionName = (row: StockRow) => `${row.item_name || row.sku} · ${row.warehouse_name || "Unassigned warehouse"}`;

export default function InventorySummary({ rows, total, ledgerHref }: {
  rows: StockRow[];
  total: number;
  ledgerHref: (row: StockRow) => string;
}) {
  const [positionId, setPositionId] = useState("");
  const [selectedCurrency, setSelectedCurrency] = useState("");
  const position = rows.find(row => String(row.id) === positionId) ?? rows[0];
  if (!position) return null;

  const warehouses = new Set(rows.map(row => row.warehouse_id ?? row.warehouse_name));
  const currencies = [...new Set(rows.filter(row => row.currency && row.stock_value != null).map(row => String(row.currency)))];
  const currency = currencies.includes(selectedCurrency) ? selectedCurrency : currencies[0];
  const priced = rows.filter(row => row.currency === currency && row.stock_value != null);
  const stockValue = priced.reduce((total, row) => total + Number(row.stock_value), 0);
  const ranked = [...priced].sort((a, b) => Number(b.stock_value) - Number(a.stock_value)).slice(0, 5);
  const maxValue = Math.max(1, ...ranked.map(row => Math.abs(Number(row.stock_value))));
  const changes = movements.map(([label, field, direction]) => ({ label, value: Number(position[field] ?? 0) * direction }));
  const maxChange = Math.max(1, ...changes.map(change => Math.abs(change.value)));
  const unit = position.unit ? ` ${position.unit}` : "";

  return <section className="stock-insights" aria-label="Stock analysis">
    <div className="stock-metrics">
      <div className="stock-metric">
        <span className="stock-metric-icon"><Boxes size={18} /></span>
        <span>Stock positions</span>
        <strong>{format.format(total)}</strong>
        <small>{format.format(rows.length)} on this page</small>
      </div>
      <div className="stock-metric">
        <span className="stock-metric-icon"><Warehouse size={18} /></span>
        <span>Warehouses on this page</span>
        <strong>{format.format(warehouses.size)}</strong>
        <small>Across visible positions</small>
      </div>
      <div className="stock-metric">
        <span className="stock-metric-icon"><Package size={18} /></span>
        <span>{currency ? `Stock value · ${currency}` : "Stock value"}</span>
        <strong>{currency ? money(stockValue, currency) : "Unavailable"}</strong>
        <small>{priced.length} valued positions on this page</small>
      </div>
    </div>
    <div className="stock-visuals">
      <section className="stock-panel" aria-label="Stock value by position">
        <header>
          <div><h3>Stock value by position</h3><p>Top positions on this page</p></div>
          {currencies.length > 1 && <NativeSelect aria-label="Value chart currency" value={currency} onChange={event => setSelectedCurrency(event.target.value)}>
            {currencies.map(code => <option key={code}>{code}</option>)}
          </NativeSelect>}
        </header>
        {ranked.length ? <div className="stock-ranking">
          {ranked.map(row => <button key={String(row.id)} type="button" aria-pressed={row.id === position.id}
            onClick={() => setPositionId(String(row.id))}>
            <span className="stock-rank-title"><span>{row.item_name || row.sku}</span><strong>{money(row.stock_value, row.currency)}</strong></span>
            <small>{row.warehouse_name || "Unassigned warehouse"}</small>
            <span className="stock-rank-track" aria-hidden="true"><span data-negative={Number(row.stock_value) < 0}
              style={{ width: `${Math.abs(Number(row.stock_value)) / maxValue * 100}%` }} /></span>
          </button>)}
        </div> : <p className="stock-empty">No valued positions on this page.</p>}
      </section>
      <section className="stock-panel stock-flow" aria-label="Stock movement breakdown">
        <header><div><h3><BarChart3 size={18} /> Stock movement breakdown</h3><p>Opening, movements and closing stock for one position</p></div></header>
        <NativeSelect aria-label="Stock position" value={String(position.id)} onChange={event => setPositionId(event.target.value)}>
          {rows.map(row => <option key={String(row.id)} value={String(row.id)}>{positionName(row)}</option>)}
        </NativeSelect>
        <div className="stock-flow-balances">
          <div><span>Opening stock</span><strong>{quantity(position.opening_quantity)}{unit}</strong></div>
          <div><span>Closing stock</span><strong>{quantity(position.quantity)}{unit}</strong></div>
        </div>
        <ul className="stock-flow-list">
          {changes.map(({label, value}) => <li key={label}>
            <span>{label}</span>
            <span className="stock-flow-track" aria-hidden="true"><span data-negative={value < 0} style={{width: `${Math.abs(value) / maxChange * 100}%`}} /></span>
            <strong data-negative={value < 0}>{value > 0 ? "+" : ""}{format.format(value)}</strong>
          </li>)}
        </ul>
        <footer><span><ArrowDownLeft size={14} /> Inflow</span><span><ArrowUpRight size={14} /> Outflow</span>
          {position.product_id && <Link to={ledgerHref(position)}>Open stock ledger <ArrowRight size={16} /></Link>}
        </footer>
      </section>
    </div>
  </section>;
}
