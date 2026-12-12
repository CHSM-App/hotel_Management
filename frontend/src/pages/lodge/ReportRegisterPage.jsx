import { useEffect, useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { ApiError, apiGet } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatRange, handedRange, presetRange } from '../../lib/accountsApi';
import { DateRangeBar, ExportButtons, Stat, StatRow } from './accounts/AccountsKit';
import { KpiCheck, KpiPie, KpiRupee } from '../../components/KpiGlyphs';
import { formatPrice } from './priceFormat';
import './ReportsPanel.css';
import { BOOKING_STATUS_LABEL, DOCUMENT_TYPE_LABEL, tendersLabel } from './bookingReportFile';

const n = (v) => Number(v) || 0;
const stamp = (v) => (v ? new Date(v).toLocaleString('en-IN', { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '');
const label = (s) => (s ? s[0] + String(s).slice(1).toLowerCase().replace(/_/g, ' ') : '');
const pct = (part, whole) => (whole ? `${Math.round((part / whole) * 100)}%` : '0%');
const col = (name, get, o = {}) => ({ label: name, get, ...o });
// A plain YYYY-MM-DD as "7 Dec 2026", the way the booking register has always shown it.
const dateOnly = (d) => (d ? new Date(`${d}T00:00:00Z`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' }) : '');
// Actual arrival / departure time; carries its date when it fell on another day than planned.
function clockTime(value, plannedIso) {
  const d = new Date(value);
  const time = d.toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: true });
  const onDate = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  return onDate === plannedIso ? time : `${dateOnly(onDate)}, ${time}`;
}
const orNull = (v) => (v == null ? 0 : n(v));
const money = (name, get, o = {}) => col(name, get, { money: true, ...o });
const num = (name, get) => col(name, get, { num: true });

// One entry per Sales-report tab: where its numbers come from and the two sheets the
// tab links to ("orders" = every row, "items" = the same rows added up by item).
// All of it reads the response the tab already loads, so there is nothing new on the server.
const SHEETS = {
  bookings: {
    back: 'Room Bookings',
    endpoint: 'bookings',
    orders: {
      title: 'All bookings',
      sub: 'Every stay in the period, one row each',
      search: 'Search guest, room or bill number',
      rows: (d) => d.bookings || [],
      text: (b) => `${b.guestName} ${b.roomNumber} ${b.invoiceNumber || ''}`,
      columns: [
        col('Bill no.', (b) => b.invoiceNumber || '', { primary: true }),
        col('Guest', (b) => b.guestName || '', { primary: true, sub: (b) => b.guestPhone }),
        col('Room', (b) => b.roomNumber || '', { sub: (b) => b.categoryName }),
        col('Check-in', (b) => dateOnly(b.checkInDate), { sub: (b) => (b.actualCheckInAt ? `In ${clockTime(b.actualCheckInAt, b.checkInDate)}` : 'Not arrived') }),
        col('Check-out', (b) => dateOnly(b.checkOutDate), { sub: (b) => (b.actualCheckOutAt ? `Out ${clockTime(b.actualCheckOutAt, b.checkOutDate)}` : 'Not checked out') }),
        num('Nights', (b) => n(b.nights)),
        col('Status', (b) => BOOKING_STATUS_LABEL[b.status] || label(b.status)),
        money('Advance', (b) => n(b.advanceAmount), { sub: (b) => (b.advanceAmount && b.advanceTenders?.length ? tendersLabel(b.advanceTenders) : '') }),
        money('Discount', (b) => orNull(b.discountAmount), { tax: true }),
        money('Taxable value', (b) => orNull(b.taxableValue), { tax: true }),
        money('CGST', (b) => orNull(b.cgstAmount), { tax: true }),
        money('SGST', (b) => orNull(b.sgstAmount), { tax: true }),
        money('Round off', (b) => orNull(b.roundOff), { tax: true }),
        money('Room billed', (b) => orNull(b.billedAmount), {
          sub: (b) => (b.billedAmount != null ? DOCUMENT_TYPE_LABEL[b.documentType] || b.documentType : b.status === 'CANCELLED' ? 'Cancelled · not billed' : `Not billed · booked ${formatPrice(b.totalPrice)}`),
        }),
        money('Balance', (b) => n(b.balanceCollected), { sub: (b) => (b.balanceCollected && b.balanceTenders?.length ? tendersLabel(b.balanceTenders) : '') }),
      ],
      taxToggle: true,
      sum: ['Nights', 'Advance', 'Discount', 'Taxable value', 'CGST', 'SGST', 'Round off', 'Room billed', 'Balance'],
      tiles: (r) => [['Room billed', formatPrice(r.reduce((t, b) => t + n(b.billedAmount), 0)), KpiRupee], ['Stays', String(r.length), KpiPie], ['Nights', String(r.reduce((t, b) => t + n(b.nights), 0)), KpiCheck]],
    },
    items: {
      title: 'Room wise sale',
      sub: 'What each room earned in the period',
      search: 'Search room or category',
      rows: (d) => {
        const by = new Map();
        for (const b of d.bookings || []) {
          if (b.status === 'CANCELLED') continue;
          const k = b.roomNumber || '—';
          const r = by.get(k) || { room: k, category: b.categoryName || '', stays: 0, nights: 0, billed: 0 };
          r.stays += 1;
          r.nights += n(b.nights);
          r.billed += n(b.billedAmount);
          by.set(k, r);
        }
        return [...by.values()].sort((a, b) => b.billed - a.billed);
      },
      text: (r) => `${r.room} ${r.category}`,
      columns: (total) => [
        col('Room', (r) => r.room, { primary: true }),
        col('Category', (r) => r.category),
        num('Stays', (r) => r.stays),
        num('Nights', (r) => r.nights),
        money('Room billed', (r) => r.billed),
        num('Share of sales', (r) => pct(r.billed, total)),
      ],
      amount: (r) => r.billed,
      sum: ['Stays', 'Nights', 'Room billed'],
    },
  },
  events: {
    back: 'Events & Functions',
    endpoint: 'events',
    orders: {
      title: 'All events',
      sub: 'Every function in the period, one row each',
      search: 'Search function, organiser or bill number',
      rows: (d) => d.events || [],
      text: (e) => `${e.title} ${e.organiserName} ${e.invoiceNumber || ''} ${e.venueName}`,
      columns: [
        col('Bill no.', (e) => e.invoiceNumber || '', { primary: true }),
        col('Function', (e) => e.title || '', { primary: true, sub: (e) => label(e.eventType) }),
        col('Organiser', (e) => e.organiserName || '', { sub: (e) => e.organiserPhone }),
        col('Venue', (e) => e.venueName || ''),
        col('Date', (e) => stamp(e.startAt)),
        num('Pax', (e) => n(e.finalPax ?? e.guaranteedPax ?? e.expectedPax)),
        col('Status', (e) => label(e.status)),
        money('Advance', (e) => n(e.advanceAmount)),
        money('Total', (e) => n(e.totalAmount)),
        money('On credit', (e) => n(e.creditAmount), { sub: (e) => (e.creditAmount ? e.creditParty : '') }),
        money('Balance due', (e) => n(e.balanceDue)),
      ],
      sum: ['Pax', 'Advance', 'Total', 'On credit', 'Balance due'],
      tiles: (r) => [['Total', formatPrice(r.reduce((t, e) => t + n(e.totalAmount), 0)), KpiRupee], ['Events', String(r.length), KpiPie], ['Balance due', formatPrice(r.reduce((t, e) => t + n(e.balanceDue), 0)), KpiCheck]],
    },
    items: {
      title: 'Event type wise sale',
      sub: 'Functions added up by type',
      search: 'Search event type',
      rows: (d) => {
        const by = new Map();
        for (const e of d.events || []) {
          if (e.status === 'CANCELLED') continue;
          const k = e.eventType || 'OTHER';
          const r = by.get(k) || { type: label(k), events: 0, pax: 0, total: 0 };
          r.events += 1;
          r.pax += n(e.finalPax ?? e.guaranteedPax ?? e.expectedPax);
          r.total += n(e.totalAmount);
          by.set(k, r);
        }
        return [...by.values()].sort((a, b) => b.total - a.total);
      },
      text: (r) => r.type,
      columns: (total) => [
        col('Event type', (r) => r.type, { primary: true }),
        num('Events', (r) => r.events),
        num('Pax', (r) => r.pax),
        money('Total', (r) => r.total),
        num('Share of sales', (r) => pct(r.total, total)),
      ],
      amount: (r) => r.total,
      sum: ['Events', 'Pax', 'Total'],
    },
  },
  services: {
    back: 'Other services',
    endpoint: 'services',
    orders: {
      title: 'All service uses',
      sub: 'Every use of a service in the period',
      search: 'Search service, guest or bill number',
      rows: (d) => d.usages || [],
      text: (u) => `${u.serviceName} ${u.guestName || ''} ${u.invoiceNumber || ''} ${u.roomNumber || ''}`,
      columns: [
        col('Started', (u) => stamp(u.startedAt)),
        col('Service', (u) => `${u.serviceName} × ${u.quantity}`, { primary: true }),
        col('Guest', (u) => u.guestName || '', { primary: true }),
        col('Room', (u) => u.roomNumber || ''),
        col('Status', (u) => (u.voided ? 'Voided' : label(u.status))),
        col('Bill no.', (u) => u.invoiceNumber || (u.onRoomBill ? 'Room bill' : '')),
        money('Amount', (u) => n(u.lineTotal)),
      ],
      sum: ['Amount'],
      tiles: (r) => [['Amount', formatPrice(r.reduce((t, u) => t + n(u.lineTotal), 0)), KpiRupee], ['Uses', String(r.length), KpiPie]],
    },
    items: {
      title: 'Service wise sale',
      sub: 'What each service earned in the period',
      search: 'Search service',
      rows: (d) => [...(d.byService || [])].sort((a, b) => n(b.value) - n(a.value)),
      text: (s) => s.serviceName,
      columns: (total) => [
        col('Service', (s) => s.serviceName, { primary: true }),
        num('Uses', (s) => n(s.uses)),
        num('Quantity', (s) => n(s.quantity)),
        money('Value', (s) => n(s.value)),
        num('Share of sales', (s) => pct(n(s.value), total)),
      ],
      amount: (s) => n(s.value),
      sum: ['Uses', 'Quantity', 'Value'],
    },
  },
  laundry: {
    back: 'Laundry',
    endpoint: 'laundry',
    orders: {
      title: 'All laundry orders',
      sub: 'Every guest laundry order taken in the period',
      search: 'Search tag or guest',
      rows: (d) => d.guest?.orders || [],
      text: (o) => `${o.tagNumber} ${o.guestName || ''} ${o.roomNumber || ''}`,
      columns: [
        col('Tag', (o) => o.tagNumber, { primary: true }),
        col('Guest', (o) => o.guestName || '', { primary: true }),
        col('Room', (o) => o.roomNumber || 'Walk-in'),
        num('Pieces', (o) => n(o.pieces)),
        col('Status', (o) => label(o.status)),
        col('Taken in', (o) => stamp(o.receivedAt)),
        col('Handed over', (o) => stamp(o.deliveredAt)),
        money('Amount', (o) => n(o.total)),
        money('Profit', (o) => (o.profit == null ? 0 : n(o.profit))),
      ],
      sum: ['Pieces', 'Amount', 'Profit'],
      tiles: (r) => [['Amount', formatPrice(r.reduce((t, o) => t + n(o.total), 0)), KpiRupee], ['Orders', String(r.length), KpiPie], ['Pieces', String(r.reduce((t, o) => t + n(o.pieces), 0)), KpiCheck]],
    },
    items: {
      title: 'Linen item wise report',
      sub: 'Each linen item through the wash',
      search: 'Search item',
      rows: (d) => d.linen?.byItem || [],
      text: (i) => i.name,
      columns: () => [
        col('Item', (i) => i.name, { primary: true }),
        num('Changed in rooms', (i) => n(i.changed)),
        num('Sent', (i) => n(i.sent)),
        num('Received', (i) => n(i.received)),
        num('Lost', (i) => n(i.lost)),
        num('Damaged', (i) => n(i.damaged)),
        num('Owned now', (i) => n(i.owned)),
        num('In wash now', (i) => n(i.inWashNow)),
      ],
      amount: () => 0,
      sum: ['Changed in rooms', 'Sent', 'Received', 'Lost', 'Damaged'],
      tiles: (r) => [['Items', String(r.length), KpiPie], ['Sent to wash', String(r.reduce((t, i) => t + n(i.sent), 0)), KpiCheck], ['Lost or damaged', String(r.reduce((t, i) => t + n(i.lost) + n(i.damaged), 0)), KpiRupee]],
    },
  },
};

const right = (c) => (c.money || c.num ? 'is-right' : '');

// A Sales-report tab's full register, or its item-wise sheet, as a ledger-style table.
export default function ReportRegisterPage({ tab, kind, lodge }) {
  const token = getSession()?.token;
  const [, setParams] = useSearchParams();
  const cfg = SHEETS[tab];
  const sheet = cfg[kind];
  const [range, setRange] = useState(() => handedRange() || { preset: 'This month', ...presetRange('This month') });
  const [search, setSearch] = useState('');
  const [showTax, setShowTax] = useState(true);
  const [state, setState] = useState({ key: '', data: null, error: '' });
  const key = `${tab}|${range.from}|${range.to}`;
  const data = state.key === key ? state.data : null;
  const error = state.key === key ? state.error : '';

  useEffect(() => {
    let live = true;
    apiGet(`/reports/${cfg.endpoint}?fromDate=${range.from}&toDate=${range.to}`, { token })
      .then((d) => live && setState({ key, data: d, error: '' }))
      .catch((e) => live && setState({ key, data: null, error: e instanceof ApiError ? e.message : 'Could not load this report.' }));
    return () => {
      live = false;
    };
  }, [key, cfg.endpoint, range.from, range.to, token]);

  // The dashboard replaces history entries, so Back would leave it: go to the tab by URL.
  const goBack = () =>
    setParams(
      (prev) => {
        const next = new URLSearchParams(prev);
        next.set('section', 'report-sales');
        next.set('tab', tab);
        next.set('rfrom', range.from);
        next.set('rto', range.to);
        return next;
      },
      { replace: true }
    );

  const q = search.trim().toLowerCase();
  const all = useMemo(() => (data ? sheet.rows(data) : []), [data, sheet]);
  const total = useMemo(() => (sheet.amount ? all.reduce((t, r) => t + sheet.amount(r), 0) : 0), [all, sheet]);
  const columns = useMemo(() => {
    const all = typeof sheet.columns === 'function' ? sheet.columns(total) : sheet.columns;
    return showTax ? all : all.filter((c) => !c.tax);
  }, [sheet, total, showTax]);
  const rows = useMemo(() => all.filter((r) => !q || sheet.text(r).toLowerCase().includes(q)), [all, q, sheet]);
  const sums = (c) => (sheet.sum.includes(c.label) ? rows.reduce((t, r) => t + n(c.get(r)), 0) : null);

  const tiles = sheet.tiles
    ? sheet.tiles(rows)
    : kind === 'items'
      ? [[columns.find((c) => c.money)?.label || 'Total', formatPrice(rows.reduce((t, r) => t + n(sheet.amount(r)), 0)), KpiRupee], ['Rows', String(rows.length), KpiPie]]
      : [];

  const getTable = () => ({
    title: sheet.title,
    period: `${formatRange(range.from, range.to)}${q ? ' (filtered)' : ''}`,
    fileName: `${sheet.title.replace(/\s+/g, '-')}-${range.from}-to-${range.to}`,
    lodgeName: lodge?.name,
    columns: columns.map((c) => ({ label: c.label, flex: c.primary ? 130 : 90, money: c.money })),
    rows: rows.map((r) => columns.map((c) => c.get(r))),
    totals: columns.map((c, i) => (i === 0 ? 'Total' : sums(c) ?? '')),
  });

  return (
    <div>
      <div className="acc-heading">
        <div className="food-register__head">
          <button type="button" className="food-register__back" aria-label={`Back to ${cfg.back} report`} title="Back" onClick={goBack}>
            <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M19 12H5M12 19l-7-7 7-7" /></svg>
          </button>
          <div>
            <h2 className="acc-heading__title">{sheet.title}</h2>
            <p className="acc-heading__sub">{sheet.sub}</p>
          </div>
        </div>
        <div className="acc-heading__end">
          <ExportButtons getTable={getTable} disabled={!rows.length} />
        </div>
      </div>

      <div className="inv-bar">
        <div className="inv-bar__row asset-toolbar-row">
          <div className="asset-toolbar-row__filters">
            <div className="inv-search">
              <span className="inv-search__icon" />
              <input placeholder={sheet.search} value={search} onChange={(e) => setSearch(e.target.value)} />
            </div>
            <DateRangeBar value={range} onChange={setRange} />
            {sheet.taxToggle && (
              <label className="reports-panel__tax-toggle">
                <input type="checkbox" checked={showTax} onChange={(e) => setShowTax(e.target.checked)} />
                Tax columns
              </label>
            )}
          </div>
        </div>
      </div>

      {data && tiles.length > 0 && (
        <StatRow>
          {tiles.map(([name, value, Glyph]) => <Stat key={name} label={name} value={value} glyph={Glyph} />)}
        </StatRow>
      )}

      {error ? (
        <div className="dash-card"><div className="dash-state"><p>{error}</p></div></div>
      ) : !data ? (
        <div className="dash-card"><div className="dash-state">Loading…</div></div>
      ) : rows.length === 0 ? (
        <p className="inv-panel__hint">Nothing for these dates. Try another date range or clear the search.</p>
      ) : (
        <div className="asset-table-wrap acc-ledger-wrap register-scroll">
          <table className="asset-table finance-table acc-ledger">
            <thead>
              <tr>{columns.map((c) => <th key={c.label} className={right(c)}>{c.label}</th>)}</tr>
            </thead>
            <tbody>
              {rows.map((r, i) => (
                <tr key={i}>
                  {columns.map((c) => {
                    const v = c.get(r);
                    const sub = c.sub?.(r);
                    return (
                      <td key={c.label} className={`${right(c)}${c.primary || c.money ? ' acc-strong' : ''}`}>
                        {c.money ? (v ? formatPrice(v) : '') : v}
                        {sub ? (
                          <>
                            <br />
                            <span className="reports-panel__muted">{sub}</span>
                          </>
                        ) : null}
                      </td>
                    );
                  })}
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr className="acc-total">
                {columns.map((c, i) => {
                  const s = sums(c);
                  return (
                    <td key={c.label} className={right(c)}>
                      {i === 0 ? 'Total' : s == null ? '' : c.money ? formatPrice(s) : s}
                    </td>
                  );
                })}
              </tr>
            </tfoot>
          </table>
        </div>
      )}
    </div>
  );
}
