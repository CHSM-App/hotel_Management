import { useEffect, useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { ApiError, apiGet } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatDayLong, formatRange, handedRange, presetRange } from '../../lib/accountsApi';
import { DateRangeBar, ExportButtons, Pill, Stat, StatRow } from './accounts/AccountsKit';
import { KpiCheck, KpiPie, KpiRupee } from '../../components/KpiGlyphs';
import { formatPrice } from './priceFormat';
import './ReportsPanel.css';
import { ORDER_SOURCE_LABEL, ORDER_STATUS_LABEL } from './foodOrderReportFile';

const n = (v) => Number(v) || 0;
const placeOf = (o) => o.roomNumber || o.tableLabel || '';
const statusOf = (o) => (o.voided ? 'Voided' : ORDER_STATUS_LABEL[o.status] || o.status);
const countedOrder = (o) => o.status !== 'CANCELLED' && !o.voided;

// Columns for each register. `get` is text, or a number for a money column.
const ORDER_COLUMNS = [
  { label: 'Order', get: (o) => `#${o.orderNumber}`, primary: true },
  { label: 'Placed', get: (o) => (o.placedAt ? new Date(o.placedAt).toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit' }) : '') },
  { label: 'Source', get: (o) => ORDER_SOURCE_LABEL[o.source] || o.source },
  { label: 'Room / Table', get: placeOf },
  { label: 'Guest', get: (o) => o.guestName || '', primary: true },
  { label: 'Items', get: (o) => o.itemCount, num: true },
  { label: 'Status', get: statusOf },
  { label: 'Bill no.', get: (o) => o.invoiceNumber || '' },
  { label: 'Amount', get: (o) => n(o.subtotal), money: true },
];

const ITEM_COLUMNS = (total) => [
  { label: 'Item', get: (i) => i.name + (i.kind === 'DRINK' ? ' (drink)' : ''), primary: true },
  { label: 'Category', get: (i) => i.category || '' },
  { label: 'Total orders', get: (i) => n(i.orders), num: true },
  { label: 'Qty sold', get: (i) => n(i.quantity), num: true },
  { label: 'Sale amount', get: (i) => n(i.amount), money: true },
  { label: 'Share of sales', get: (i) => (total ? `${Math.round((n(i.amount) / total) * 100)}%` : '0%'), num: true },
];

const right = (c) => (c.money || c.num ? 'is-right' : '');

// The Restaurant report's full registers as a ledger-style sheet: every food order
// (grouped by day) or item-wise sales, for the date range handed over from the report.
export default function FoodRegisterPage({ kind, lodge }) {
  const token = getSession()?.token;
  const [, setParams] = useSearchParams();
  const items = kind === 'items';
  const [range, setRange] = useState(() => handedRange() || { preset: 'This month', ...presetRange('This month') });
  const [search, setSearch] = useState('');
  const [state, setState] = useState({ key: '', data: null, error: '' });
  const key = `${range.from}|${range.to}`;
  const data = state.key === key ? state.data : null;
  const error = state.key === key ? state.error : '';

  useEffect(() => {
    let live = true;
    apiGet(`/reports/food-orders?fromDate=${range.from}&toDate=${range.to}`, { token })
      .then((d) => live && setState({ key, data: d, error: '' }))
      .catch((e) => live && setState({ key, data: null, error: e instanceof ApiError ? e.message : 'Could not load this report.' }));
    return () => {
      live = false;
    };
  }, [key, range.from, range.to, token]);

  // The dashboard replaces history entries, so Back would leave it: go to the Restaurant tab by URL.
  const goBack = () =>
    setParams(
      (prev) => {
        const next = new URLSearchParams(prev);
        next.set('section', 'report-sales');
        next.set('tab', 'food');
        next.set('rfrom', range.from);
        next.set('rto', range.to);
        return next;
      },
      { replace: true }
    );

  const q = search.trim().toLowerCase();
  const itemTotal = useMemo(() => (data?.byItem || []).reduce((t, i) => t + n(i.amount), 0), [data]);
  const columns = useMemo(() => (items ? ITEM_COLUMNS(itemTotal) : ORDER_COLUMNS), [items, itemTotal]);

  const itemRows = useMemo(
    () => (data?.byItem || []).filter((i) => !q || `${i.name} ${i.portion}`.toLowerCase().includes(q)),
    [data, q]
  );
  const days = useMemo(() => {
    const byDay = new Map();
    for (const o of data?.orders || []) {
      if (q && !`#${o.orderNumber} ${o.guestName || ''} ${placeOf(o)} ${o.invoiceNumber || ''}`.toLowerCase().includes(q)) continue;
      if (!byDay.has(o.orderDate)) byDay.set(o.orderDate, []);
      byDay.get(o.orderDate).push(o);
    }
    return [...byDay.entries()].sort((a, b) => (a[0] < b[0] ? 1 : -1)).map(([date, rows]) => ({ date, rows }));
  }, [data, q]);

  const orderTotal = (rows) => rows.filter(countedOrder).reduce((t, o) => t + n(o.subtotal), 0);
  const allOrders = days.flatMap((d) => d.rows);
  const grand = orderTotal(allOrders);
  const itemQty = itemRows.reduce((t, i) => t + n(i.quantity), 0);
  const itemAmount = itemRows.reduce((t, i) => t + n(i.amount), 0);

  const title = items ? 'Item wise sale' : 'All food orders';
  const getTable = () => ({
    title,
    period: `${formatRange(range.from, range.to)}${q ? ' (filtered)' : ''}`,
    fileName: `${title.replace(/\s+/g, '-')}-${range.from}-to-${range.to}`,
    lodgeName: lodge?.name,
    columns: [...(items ? [] : [{ label: 'Date', flex: 80 }]), ...columns.map((c) => ({ label: c.label, flex: c.primary ? 130 : 90, money: c.money }))],
    rows: items
      ? itemRows.map((i) => columns.map((c) => c.get(i)))
      : days.flatMap((d) => d.rows.map((o) => [d.date, ...columns.map((c) => c.get(o))])),
    totals: items
      ? ['Total', '', '', itemQty, itemAmount, '']
      : ['Total', ...columns.map((c) => (c.label === 'Amount' ? grand : ''))],
  });

  const empty = items ? itemRows.length === 0 : allOrders.length === 0;

  return (
    <div>
      <div className="acc-heading">
        <div className="food-register__head">
          <button type="button" className="food-register__back" aria-label="Back to Restaurant report" title="Back" onClick={goBack}>
            <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M19 12H5M12 19l-7-7 7-7" /></svg>
          </button>
          <div>
          <h2 className="acc-heading__title">{title}</h2>
          <p className="acc-heading__sub">{items ? 'Every dish and drink sold, with orders, quantity and share of sales' : 'Every food order placed, day by day'}</p>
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
              <input placeholder={items ? 'Search item' : 'Search order, guest, table or bill number'} value={search} onChange={(e) => setSearch(e.target.value)} />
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
                <Stat key="a" label="Billed value" value={formatPrice(grand)} glyph={KpiRupee} />,
                <Stat key="b" label="Orders" value={String(allOrders.length)} glyph={KpiPie} />,
                <Stat key="c" label="Delivered" value={String(allOrders.filter((o) => o.status === 'DELIVERED').length)} glyph={KpiCheck} />,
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
                    <tr key={`${i.kind}|${i.name}|${i.portion}`}>
                      {columns.map((c) => (
                        <td key={c.label} className={`${right(c)}${c.primary || c.money ? ' acc-strong' : ''}`}>
                          {c.money ? formatPrice(c.get(i)) : c.get(i)}
                        </td>
                      ))}
                    </tr>
                  ))
                : days.map((d) => (
                    <DayRows key={d.date} day={d} columns={columns} total={orderTotal(d.rows)} />
                  ))}
            </tbody>
            <tfoot>
              <tr className="acc-total">
                {columns.map((c, i) => (
                  <td key={c.label} className={right(c)}>
                    {i === 0
                      ? 'Total'
                      : items
                        ? { 'Qty sold': itemQty, 'Sale amount': formatPrice(itemAmount) }[c.label] ?? ''
                        : c.label === 'Amount'
                          ? formatPrice(grand)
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

function DayRows({ day, columns, total }) {
  return (
    <>
      <tr className="acc-day">
        {columns.map((c, i) => (
          <td key={c.label} className={right(c)}>
            {i === 0 ? formatDayLong(day.date) : i === 1 ? `${day.rows.length} ${day.rows.length === 1 ? 'order' : 'orders'}` : c.label === 'Amount' ? formatPrice(total) : ''}
          </td>
        ))}
      </tr>
      {day.rows.map((o) => (
        <tr key={o.id} className={countedOrder(o) ? '' : 'acc-row--cancelled'}>
          {columns.map((c) => (
            <td key={c.label} className={`${right(c)}${c.primary || c.money ? ' acc-strong' : ''}`}>
              {c.label === 'Status' ? <Pill tone={o.voided || o.status === 'CANCELLED' ? 'bad' : 'off'}>{c.get(o)}</Pill> : c.money ? formatPrice(c.get(o)) : c.get(o)}
            </td>
          ))}
        </tr>
      ))}
    </>
  );
}
