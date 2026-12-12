import { useEffect, useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { ApiError, apiGet } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatDayLong, formatRange, handedRange, presetRange } from '../../lib/accountsApi';
import { DateRangeBar, ExportButtons, Stat, StatRow } from './accounts/AccountsKit';
import { KpiCheck, KpiPie, KpiRupee } from '../../components/KpiGlyphs';
import { formatPrice } from './priceFormat';
import './ReportsPanel.css';

const n = (v) => Number(v) || 0;
const day = (d) => String(d).slice(0, 10);

const BILL_COLUMNS = [
  { label: 'Bill', get: (b) => b.billNumber, primary: true },
  { label: 'Customer', get: (b) => b.customerName || '', primary: true },
  { label: 'Drinks tax', get: (b) => n(b.taxAmount), money: true },
  { label: 'Food GST', get: (b) => n(b.foodTaxAmount), money: true },
  { label: 'Discount', get: (b) => n(b.discountAmount), money: true },
  { label: 'On credit', get: (b) => n(b.creditAmount), money: true },
  { label: 'Total', get: (b) => n(b.total), money: true },
];

const ITEM_COLUMNS = (total) => [
  { label: 'Item', get: (i) => i.name + (i.size ? ` (${i.size})` : ''), primary: true },
  { label: 'Category', get: (i) => i.category || '' },
  { label: 'Total orders', get: (i) => n(i.orders), num: true },
  { label: 'Qty sold', get: (i) => n(i.quantity), num: true },
  { label: 'ml sold', get: (i) => n(i.ml), num: true },
  { label: 'Sale amount', get: (i) => n(i.amount), money: true },
  { label: 'Share of sales', get: (i) => (total ? `${Math.round((n(i.amount) / total) * 100)}%` : '0%'), num: true },
];

const right = (c) => (c.money || c.num ? 'is-right' : '');

// The Bar report's full registers as a ledger-style sheet: every bar bill (day by day)
// or item-wise sales, for the date range handed over from the report.
export default function BarRegisterPage({ kind, lodge }) {
  const token = getSession()?.token;
  const [, setParams] = useSearchParams();
  const items = kind === 'items';
  const [range, setRange] = useState(() => handedRange() || { preset: 'This month', ...presetRange('This month') });
  const [search, setSearch] = useState('');
  const [state, setState] = useState({ key: '', data: null, error: '' });
  const key = `${kind}|${range.from}|${range.to}`;
  const data = state.key === key ? state.data : null;
  const error = state.key === key ? state.error : '';

  useEffect(() => {
    let live = true;
    apiGet(`/bar/reports/${items ? 'sales' : 'bills'}?from=${range.from}&to=${range.to}`, { token })
      .then((d) => live && setState({ key, data: d, error: '' }))
      .catch((e) => live && setState({ key, data: null, error: e instanceof ApiError ? e.message : 'Could not load this report.' }));
    return () => {
      live = false;
    };
  }, [key, items, range.from, range.to, token]);

  // The dashboard replaces history entries, so Back would leave it: go to the Bar tab by URL.
  const goBack = () =>
    setParams(
      (prev) => {
        const next = new URLSearchParams(prev);
        next.set('section', 'report-sales');
        next.set('tab', 'bar');
        next.set('rfrom', range.from);
        next.set('rto', range.to);
        return next;
      },
      { replace: true }
    );

  const q = search.trim().toLowerCase();
  // The same dish can arrive from counter and room bills: add them together.
  const merged = useMemo(() => {
    const by = new Map();
    for (const i of items ? data?.byItem || [] : []) {
      const k = `${i.kind}|${i.name}|${i.size}`;
      const have = by.get(k);
      if (have) {
        have.orders += n(i.orders);
        have.quantity += n(i.quantity);
        have.ml += n(i.ml);
        have.amount += n(i.amount);
      } else by.set(k, { ...i, orders: n(i.orders), quantity: n(i.quantity), ml: n(i.ml), amount: n(i.amount) });
    }
    return [...by.values()].sort((a, b) => b.amount - a.amount);
  }, [data, items]);
  const itemTotal = merged.reduce((t, i) => t + i.amount, 0);
  const columns = useMemo(() => (items ? ITEM_COLUMNS(itemTotal) : BILL_COLUMNS), [items, itemTotal]);

  const itemRows = useMemo(() => merged.filter((i) => !q || `${i.name} ${i.size} ${i.category}`.toLowerCase().includes(q)), [merged, q]);
  const days = useMemo(() => {
    const byDay = new Map();
    for (const b of items ? [] : data?.bills || []) {
      if (q && !`${b.billNumber} ${b.customerName || ''}`.toLowerCase().includes(q)) continue;
      const d = day(b.billDate);
      if (!byDay.has(d)) byDay.set(d, []);
      byDay.get(d).push(b);
    }
    return [...byDay.entries()].sort((a, b) => (a[0] < b[0] ? 1 : -1)).map(([date, rows]) => ({ date, rows }));
  }, [data, q, items]);

  const allBills = days.flatMap((d) => d.rows);
  const sumBills = (rows, f) => rows.reduce((t, b) => t + n(b[f]), 0);
  const itemQty = itemRows.reduce((t, i) => t + i.quantity, 0);
  const itemAmount = itemRows.reduce((t, i) => t + i.amount, 0);
  const sumCols = { 'Drinks tax': 'taxAmount', 'Food GST': 'foodTaxAmount', Discount: 'discountAmount', 'On credit': 'creditAmount', Total: 'total' };

  const title = items ? 'Bar item wise sale' : 'All bar orders';
  const getTable = () => ({
    title,
    period: `${formatRange(range.from, range.to)}${q ? ' (filtered)' : ''}`,
    fileName: `${title.replace(/\s+/g, '-')}-${range.from}-to-${range.to}`,
    lodgeName: lodge?.name,
    columns: [...(items ? [] : [{ label: 'Date', flex: 80 }]), ...columns.map((c) => ({ label: c.label, flex: c.primary ? 130 : 90, money: c.money }))],
    rows: items ? itemRows.map((i) => columns.map((c) => c.get(i))) : days.flatMap((d) => d.rows.map((b) => [d.date, ...columns.map((c) => c.get(b))])),
    totals: items
      ? ['Total', '', '', itemQty, itemRows.reduce((t, i) => t + i.ml, 0), itemAmount, '']
      : ['Total', ...columns.map((c) => (sumCols[c.label] ? sumBills(allBills, sumCols[c.label]) : ''))],
  });

  const empty = items ? itemRows.length === 0 : allBills.length === 0;

  return (
    <div>
      <div className="acc-heading">
        <div className="food-register__head">
          <button type="button" className="food-register__back" aria-label="Back to Bar report" title="Back" onClick={goBack}>
            <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M19 12H5M12 19l-7-7 7-7" /></svg>
          </button>
          <div>
            <h2 className="acc-heading__title">{title}</h2>
            <p className="acc-heading__sub">{items ? 'Every drink and dish sold on the bar, with orders, quantity and share of sales' : 'Every bar bill, day by day'}</p>
          </div>
        </div>
        <div className="acc-heading__end">
          <ExportButtons getTable={getTable} disabled={empty} />
        </div>
      </div>

      <div className="inv-bar">
        <div className="inv-bar__row asset-toolbar-row">
          <div className="asset-toolbar-row__filters">
            <div className="inv-search">
              <span className="inv-search__icon" />
              <input placeholder={items ? 'Search item or category' : 'Search bill number or customer'} value={search} onChange={(e) => setSearch(e.target.value)} />
            </div>
            <DateRangeBar value={range} onChange={setRange} />
          </div>
        </div>
      </div>

      {data && (
        <StatRow>
          {items
            ? [
                <Stat key="a" label="Sale amount" value={formatPrice(itemAmount)} glyph={KpiRupee} />,
                <Stat key="b" label="Quantity sold" value={String(itemQty)} glyph={KpiCheck} />,
                <Stat key="c" label="Items" value={String(itemRows.length)} glyph={KpiPie} />,
              ]
            : [
                <Stat key="a" label="Billed" value={formatPrice(sumBills(allBills, 'total'))} glyph={KpiRupee} />,
                <Stat key="b" label="Bills" value={String(allBills.length)} glyph={KpiPie} />,
                <Stat key="c" label="On credit" value={formatPrice(sumBills(allBills, 'creditAmount'))} glyph={KpiCheck} />,
              ]}
        </StatRow>
      )}

      {error ? (
        <div className="dash-card"><div className="dash-state"><p>{error}</p></div></div>
      ) : !data ? (
        <div className="dash-card"><div className="dash-state">Loading…</div></div>
      ) : empty ? (
        <p className="inv-panel__hint">Nothing for these dates. Try another date range or clear the search.</p>
      ) : (
        <div className="asset-table-wrap acc-ledger-wrap register-scroll">
          <table className="asset-table finance-table acc-ledger">
            <thead>
              <tr>{columns.map((c) => <th key={c.label} className={right(c)}>{c.label}</th>)}</tr>
            </thead>
            <tbody>
              {items
                ? itemRows.map((i) => (
                    <tr key={`${i.kind}|${i.name}|${i.size}`}>
                      {columns.map((c) => (
                        <td key={c.label} className={`${right(c)}${c.primary || c.money ? ' acc-strong' : ''}`}>
                          {c.money ? formatPrice(c.get(i)) : c.get(i)}
                        </td>
                      ))}
                    </tr>
                  ))
                : days.map((d) => (
                    <BillDay key={d.date} day={d} columns={columns} sumCols={sumCols} sumBills={sumBills} />
                  ))}
            </tbody>
            <tfoot>
              <tr className="acc-total">
                {columns.map((c, i) => (
                  <td key={c.label} className={right(c)}>
                    {i === 0
                      ? 'Total'
                      : items
                        ? { 'Qty sold': itemQty, 'ml sold': itemRows.reduce((t, r) => t + r.ml, 0), 'Sale amount': formatPrice(itemAmount) }[c.label] ?? ''
                        : sumCols[c.label]
                          ? formatPrice(sumBills(allBills, sumCols[c.label]))
                          : ''}
                  </td>
                ))}
              </tr>
            </tfoot>
          </table>
        </div>
      )}
    </div>
  );
}

function BillDay({ day: d, columns, sumCols, sumBills }) {
  return (
    <>
      <tr className="acc-day">
        {columns.map((c, i) => (
          <td key={c.label} className={right(c)}>
            {i === 0 ? formatDayLong(d.date) : i === 1 ? `${d.rows.length} ${d.rows.length === 1 ? 'bill' : 'bills'}` : sumCols[c.label] ? formatPrice(sumBills(d.rows, sumCols[c.label])) : ''}
          </td>
        ))}
      </tr>
      {d.rows.map((b) => (
        <tr key={b.id}>
          {columns.map((c) => (
            <td key={c.label} className={`${right(c)}${c.primary || c.money ? ' acc-strong' : ''}`}>
              {c.money ? (c.get(b) ? formatPrice(c.get(b)) : '') : c.get(b)}
            </td>
          ))}
        </tr>
      ))}
    </>
  );
}
