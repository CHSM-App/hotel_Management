import { useEffect, useState } from 'react';
import { apiGet } from '../../lib/api';
import PageLoader from '../../components/PageLoader';
import { Field, Note } from './BarBits';
import { barToken, errText, firstOfMonthIso, todayIso } from './barFormat';
import ListViewToggle from './ListViewToggle';
import './chartSections.css';
import './Billing.css';
import './OrdersPanel.css';
import BarBillModal from './BarBillModal';
import { formatPrice } from './priceFormat';
import './forms.css';
import './Bar.css';

const daysAgoIso = (n) => new Date(Date.now() + 5.5 * 3600 * 1000 - n * 86400000).toISOString().slice(0, 10);
const day = (d) => String(d).slice(0, 10);
const sourceLabel = (o) => (o.source === 'TABLE' ? `Table ${o.tableLabel ?? ''}` : o.source === 'ROOM' ? `Room ${o.roomNumber ?? ''}` : 'Counter');

// The restaurant bills list's columns, for a bar bill.
const BILL_COLUMNS = [
  { key: 'no', label: 'Bill no.', value: (b) => Number(b.billNumber) },
  { key: 'date', label: 'Date', value: (b) => String(b.billDate) },
  { key: 'for', label: 'Billed for', value: (b) => b.billedFor ?? '' },
  { key: 'guest', label: 'Guest / Table', value: (b) => b.customerName || b.tableLabel || '' },
  { key: 'room', label: 'Room', value: (b) => b.roomNumber ?? '' },
  { key: 'doc', label: 'Document', value: (b) => b.documentType ?? '' },
  { key: 'status', label: 'Status', value: () => '' },
  { key: 'amount', label: 'Amount', className: 'history-table__num', value: (b) => b.total },
  { key: 'credit', label: 'On credit', className: 'history-table__num', value: (b) => b.creditAmount || 0 },
];
const billDate = (d) => new Date(`${day(d)}T00:00:00Z`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' });

// Issued bills (view and reprint) and every billed or cancelled order, by date.
// mode 'bills': every issued bill (view and reprint). mode 'orders': billed and cancelled orders.
export default function BarHistory({ canBill, mode = 'orders', listView: ordersView = 'sheet' }) {
  const token = barToken();
  const view = mode;
  const ALL = { from: '2000-01-01', to: todayIso() };
  const [range, setRange] = useState(mode === 'bills' ? ALL : { from: todayIso(), to: todayIso() });
  const key = `${view}|${range.from}|${range.to}`;
  const [result, setResult] = useState({ key: '', data: null, error: '' });
  const [bill, setBill] = useState(null);
  const [billError, setBillError] = useState('');
  const data = result.key === key ? result.data : null;
  const error = result.key === key ? result.error : '';

  useEffect(() => {
    let live = true;
    const path = view === 'bills' ? '/bar/bills' : '/bar/orders/history';
    apiGet(`${path}?from=${range.from}&to=${range.to}`, { token })
      .then((d) => live && setResult({ key, data: d, error: '' }))
      .catch((e) => live && setResult({ key, data: null, error: errText(e, 'Could not load history.') }));
    return () => {
      live = false;
    };
  }, [key, view, range, token]);

  const openBill = async (id) => {
    setBillError('');
    try {
      setBill(await apiGet(`/bar/bills/${id}`, { token }));
    } catch (e) {
      setBillError(errText(e, 'Could not open the bill.'));
    }
  };

  const [search, setSearch] = useState('');
  const [listView, setListView] = useState('sheet');
  const [openRows, setOpenRows] = useState({}); // order history rows with their item list dropped down
  const query = search.trim().toLowerCase();
  const visible = (data?.bills ?? []).filter((b) => `${b.billNumber} ${b.customerName ?? ''} ${b.tableLabel ?? ''}`.toLowerCase().includes(query));
  const [sort, setSort] = useState({ key: 'no', dir: -1 });
  const sortValue = BILL_COLUMNS.find((c) => c.key === sort.key).value;
  const sorted = [...visible].sort((a, b) => {
    const [x, y] = [sortValue(a), sortValue(b)];
    return (x > y ? 1 : x < y ? -1 : 0) * sort.dir;
  });

  const lastMonthEnd = new Date(Date.parse(firstOfMonthIso()) - 86400000).toISOString().slice(0, 10);
  const presets =
    mode === 'bills'
      ? [
          ['Today', { from: todayIso(), to: todayIso() }],
          ['Last 7 days', { from: daysAgoIso(6), to: todayIso() }],
          ['This month', { from: firstOfMonthIso(), to: todayIso() }],
          ['Last month', { from: `${lastMonthEnd.slice(0, 8)}01`, to: lastMonthEnd }],
          ['All time', ALL],
        ]
      : [
          ['Today', { from: todayIso(), to: todayIso() }],
          ['Yesterday', { from: daysAgoIso(1), to: daysAgoIso(1) }],
          ['Last 7 days', { from: daysAgoIso(6), to: todayIso() }],
        ];
  const isPreset = (r) => r.from === range.from && r.to === range.to;

  return (
    <div className={view === 'bills' ? 'bar billing-panel' : 'bar'}>
      <div className={view === 'bills' ? 'chart-section' : undefined}>
      {view === 'bills' ? (
        <div className="billing-panel__toolbar">
          <div className="billing-panel__bill-tools">
            <div className="billing-panel__bill-range">
              {/* "All time" shows empty boxes, as on the restaurant list. */}
              <div className="field"><input type="date" aria-label="Bills issued from" value={isPreset(ALL) ? '' : range.from} max={range.to} onChange={(e) => e.target.value && setRange({ ...range, from: e.target.value })} /></div>
              <span className="billing-panel__bill-range-dash" aria-hidden="true">–</span>
              <div className="field"><input type="date" aria-label="Bills issued up to" value={isPreset(ALL) ? '' : range.to} min={isPreset(ALL) ? undefined : range.from} onChange={(e) => e.target.value && setRange({ from: e.target.value < range.from ? e.target.value : range.from, to: e.target.value })} /></div>
            </div>
            <div className="billing-panel__bill-presets">
              {presets.map(([label, r]) => (
                <button key={label} type="button" className="billing-panel__bill-preset" aria-pressed={isPreset(r)} onClick={() => setRange(r)}>{label}</button>
              ))}
            </div>
          </div>
          <div className="billing-panel__bill-search-row billing-panel__bill-search-row--compact billing-panel__bill-search-row--first">
            <div className="field billing-panel__bill-search">
              <svg className="billing-panel__bill-search-icon" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true">
                <circle cx="11" cy="11" r="7" />
                <path d="m20 20-3.5-3.5" />
              </svg>
              <input aria-label="Search bills" value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Bill no., guest, table or room" />
              {search && <button type="button" className="billing-panel__bill-search-clear" onClick={() => setSearch('')} aria-label="Clear search">×</button>}
            </div>
            <span className="billing-panel__ready-view">
              <ListViewToggle view={listView} onChange={setListView} />
            </span>
          </div>
        </div>
      ) : (
      <div className="bar-filter">
        <div className="bar-filter__presets" role="group" aria-label="Period">
          {presets.map(([label, r]) => (
            <button key={label} type="button" aria-pressed={isPreset(r)} onClick={() => setRange(r)}>{label}</button>
          ))}
        </div>
        <div className="bar-filter__dates">
          <Field label="From"><input type="date" value={range.from} max={range.to} onChange={(e) => e.target.value && setRange({ ...range, from: e.target.value })} /></Field>
          <span className="bar-filter__dash" aria-hidden="true">–</span>
          <Field label="To"><input type="date" value={range.to} min={range.from} onChange={(e) => e.target.value && setRange({ ...range, to: e.target.value })} /></Field>
        </div>
      </div>
      )}
      {error && <Note kind="error">{error}</Note>}
      {billError && <Note kind="error">{billError}</Note>}
      {!data && !error && <PageLoader label="Loading history" />}

      {bill && <BarBillModal bill={bill} onClose={() => setBill(null)} />}

      {data && view === 'bills' && (
        visible.length === 0 ? (
          <div className="billing-empty">
            <h4 className="billing-empty__title">No bills found</h4>
            <p className="billing-empty__text">Try a wider date range or clear the search.</p>
          </div>
        ) : listView === 'sheet' && (
          <section className="history-sheet billing-sheet billing-sheet__page-scroll">
            <div className="history-table-wrap">
              <table className="history-table">
                <thead>
                  <tr>
                    {BILL_COLUMNS.map((c) => (
                      <th key={c.key} className={c.className} aria-sort={sort.key === c.key ? (sort.dir === 1 ? 'ascending' : 'descending') : undefined}>
                        <button type="button" className="billing-sheet__sort" onClick={() => setSort((x) => ({ key: c.key, dir: x.key === c.key ? -x.dir : 1 }))} title={`Sort by ${c.label}`}>
                          {c.label}
                          <span className="billing-sheet__sort-icon" aria-hidden="true">{sort.key === c.key ? (sort.dir === 1 ? '▲' : '▼') : '⇅'}</span>
                        </button>
                      </th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {sorted.map((b) => (
                    <tr key={b.id} className="history-table__row billing-sheet__row" tabIndex={0} onClick={() => openBill(b.id)} onKeyDown={(e) => e.key === 'Enter' && openBill(b.id)}>
                      <td className="history-table__strong">{b.billNumber}</td>
                      <td>{billDate(b.billDate)}</td>
                      <td>{b.billedFor ? <span className={`bill-tag bill-tag--${b.billedFor === 'Room' ? 'room' : 'table'}`}>{b.billedFor}</span> : '—'}</td>
                      <td>
                        {b.customerName || b.tableLabel || '—'}
                        {b.customerName && b.tableLabel && <div className="history-table__note">{b.tableLabel}</div>}
                      </td>
                      <td>{b.roomNumber || '—'}</td>
                      <td><span className={`bill-tag bill-tag--${b.documentType === 'TAX_INVOICE' ? 'tax' : 'cash'}`}>{b.documentType === 'TAX_INVOICE' ? 'Tax invoice' : 'Cash receipt'}</span></td>
                      <td><span className="billing-sheet__ok">Issued</span></td>
                      <td className="history-table__num history-table__strong">{formatPrice(b.total)}</td>
                      <td className="history-table__num">{b.creditAmount > 0 ? formatPrice(b.creditAmount) : '—'}</td>
                    </tr>
                  ))}
                </tbody>
                <tfoot>
                  <tr>
                    <td colSpan={7}>{visible.length} bill{visible.length === 1 ? '' : 's'}</td>
                    <td className="history-table__num">{formatPrice(visible.reduce((n, b) => n + b.total, 0))}</td>
                    <td className="history-table__num">{formatPrice(visible.reduce((n, b) => n + (b.creditAmount || 0), 0))}</td>
                  </tr>
                </tfoot>
              </table>
            </div>
          </section>
        )
      )}

      {data && view === 'bills' && visible.length > 0 && listView === 'cards' && (
        <div className="chart-list">
          {sorted.map((b) => (
            <button key={b.id} type="button" className="chart-row billing-panel__invoice-row billing-panel__invoice-row--table" onClick={() => openBill(b.id)}>
              <span className="chart-row__name">
                <span className="billing-panel__invoice-id">
                  {b.billNumber}
                  {b.billedFor && <span className={`bill-tag bill-tag--${b.billedFor === 'Room' ? 'room' : 'table'}`}>{b.billedFor}</span>}
                </span>
                <span className="chart-row__dates">{[b.customerName, b.tableLabel, billDate(b.billDate)].filter(Boolean).join(' · ')}</span>
              </span>
              <span className="billing-panel__queue-actions">
                <span className={`bill-tag bill-tag--${b.documentType === 'TAX_INVOICE' ? 'tax' : 'cash'}`}>{b.documentType === 'TAX_INVOICE' ? 'Tax invoice' : 'Cash receipt'}</span>
                <span className="chart-row__value">{formatPrice(b.total)}</span>
              </span>
            </button>
          ))}
        </div>
      )}

      </div>

      {data && view === 'orders' && ordersView === 'cards' && (
        data.orders.length === 0 ? <p className="bar-empty">No orders in this period.</p> : (
          <div className="history-list">
            {data.orders.map((o) => {
              const cancelled = o.status !== 'BILLED';
              const lines = [
                ...o.items.map((i) => ({ key: `d${i.id}`, qty: i.quantity, name: `${i.name} ${i.size}`, total: i.lineTotal })),
                ...o.foodItems.map((f) => ({ key: `f${f.id}`, qty: f.quantity, name: `${f.name}${f.portion ? ` (${f.portion})` : ''}`, total: f.lineTotal })),
              ];
              return (
                <div className={`history-row history-row--${cancelled ? 'cancelled' : 'delivered'}`} key={o.id}>
                  <div className="history-row__head">
                    <span className="history-row__number">#{o.orderNumber}</span>
                    <span className="history-row__target">{sourceLabel(o)}</span>
                    {o.guestName && <span className="order-customer">{o.guestName}</span>}
                    <span className="history-row__badge">{cancelled ? 'Cancelled' : o.roomInvoiceNumber ? 'On room bill' : 'Billed'}</span>
                    <span className="history-row__total">{formatPrice(o.subtotal)}</span>
                  </div>
                  <div className="history-row__times">
                    <span>{billDate(o.orderDate)}</span>
                    {!cancelled && (o.roomInvoiceNumber || o.billNumber) && <span>Bill {o.roomInvoiceNumber || o.billNumber}</span>}
                  </div>
                  <ul className="history-row__items">
                    {lines.map((i) => (
                      <li key={i.key}>
                        <span className="history-row__qty">{i.qty}×</span>
                        <span>{i.name}</span>
                        <span className="order-card__item-price">{formatPrice(i.total)}</span>
                      </li>
                    ))}
                  </ul>
                  {!cancelled && !o.roomInvoiceNumber && o.billId && canBill && (
                    <div className="history-row__actions">
                      <button type="button" className="order-btn" onClick={() => openBill(o.billId)}>View bill</button>
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        )
      )}

      {data && view === 'orders' && ordersView === 'sheet' && (
        <section className="bar-card">
          <h3 className="bar-card__title">Order history <span className="bar-oc__count">{data.orders.length}</span></h3>
          <div className="bar-table-wrap">
            <table className="bar-table">
              <thead><tr><th>Order</th><th>Date</th><th>For</th><th>Items</th><th>Status</th><th className="is-num">Total</th></tr></thead>
              <tbody>
                {data.orders.map((o) => {
                  const isOpen = openRows[o.id] ?? false;
                  const groups = [
                    ['Drinks', o.items.map((i) => ({ key: `d${i.id}`, text: `${i.quantity}× ${i.name} ${i.size}`, qty: i.quantity, total: i.lineTotal }))],
                    ['Dishes', o.foodItems.map((f) => ({ key: `f${f.id}`, text: `${f.quantity}× ${f.name}${f.portion ? ` (${f.portion})` : ''}`, qty: f.quantity, total: f.lineTotal }))],
                  ]
                    .filter(([, list]) => list.length > 0)
                    .map(([name, list]) => ({ name, list, count: list.reduce((c, i) => c + i.qty, 0) }));
                  return [
                  <tr key={o.id}>
                    <td className="bar-strong">#{o.orderNumber}</td>
                    <td>{day(o.orderDate)}</td>
                    <td>{sourceLabel(o)}{o.guestName ? <div className="bar-muted">{o.guestName}</div> : null}</td>
                    <td>
                      {groups.length === 0 ? '—' : (
                        <div className="sumline">
                          <button type="button" className="sumline__toggle" aria-expanded={isOpen} aria-label={`${isOpen ? 'Collapse' : 'Expand'} order ${o.orderNumber}`} onClick={() => setOpenRows((r) => ({ ...r, [o.id]: !isOpen }))}>
                            <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden="true"><path d="M3 1l4 4-4 4" fill="none" stroke="currentColor" strokeWidth="1.8" /></svg>
                          </button>
                          <span className="sumline__frags">
                            {groups.map((g, n) => <span key={g.name}>{n > 0 && ' · '}{g.name} <i>{g.count}</i></span>)}
                          </span>
                        </div>
                      )}
                    </td>
                    <td>
                      {o.status === 'BILLED' && o.roomInvoiceNumber ? (
                        <span className="bar-chip bar-chip--brand">On room bill · {o.roomInvoiceNumber}</span>
                      ) : o.status === 'BILLED' ? (
                        o.billId && canBill ? <button type="button" className="bar-link" onClick={() => openBill(o.billId)}>Billed · {o.billNumber}</button> : <span className="bar-chip bar-chip--ok">Billed{o.billNumber ? ` · ${o.billNumber}` : ''}</span>
                      ) : (
                        <span className="bar-chip bar-chip--out">Cancelled</span>
                      )}
                    </td>
                    <td className="is-num bar-strong">{o.status === 'CANCELLED' ? '—' : formatPrice(o.subtotal)}</td>
                  </tr>,
                  isOpen && groups.length > 0 && (
                    <tr key={`${o.id}-items`} className="queue-sub">
                      <td />
                      <td colSpan={5}>
                        {groups.map((g) => (
                          <div className="queue-sub__row" key={g.name}>
                            <span className="queue-sub__tag">{g.name} <b>{g.count}</b></span>
                            {g.list.map((i) => (
                              <span key={i.key} className="history-table__item">
                                {i.text}
                                <span className="queue-sub__price">{formatPrice(i.total)}</span>
                              </span>
                            ))}
                          </div>
                        ))}
                      </td>
                    </tr>
                  ),
                  ];
                })}
                {data.orders.length === 0 && <tr><td colSpan={6} className="bar-empty">No orders in this period.</td></tr>}
              </tbody>
            </table>
          </div>
        </section>
      )}
    </div>
  );
}
