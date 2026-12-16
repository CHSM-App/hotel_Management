import { useEffect, useMemo, useState } from 'react';
import { KpiCheck, KpiClock, KpiPie, KpiRupee } from '../../../components/KpiGlyphs';
import { ApiError, apiDelete, apiGet } from '../../../lib/api';
import { getSession } from '../../../lib/auth';
import { RANGE_PRESETS, TONE, handedRange, formatDay, formatRange, isoDate, presetRange, todayIso } from '../../../lib/accountsApi';
import { formatPrice } from '../priceFormat';
import { channelInfo } from '../otaChannels';
import OtaBadge from '../OtaBadge';
import Bookings from '../Bookings';
import OtaPayoutModal from './OtaPayoutModal';
import { Chip, ChipRow, DateRangeBar, ExportButtons, Pill, Stat, StatRow } from './AccountsKit';

// The ledgers' ranges, plus next month for arrivals still to come.
const PRESETS = [...RANGE_PRESETS, 'Next month'];
const n = (v) => Number(v) || 0;
const STATUS = { CHECKED_IN: ['Checked in', 'info'], CHECKED_OUT: ['Checked out', 'good'], CANCELLED: ['Cancelled', 'bad'] };
const statusOf = (b) => STATUS[b.status] || ['Booked', 'low'];

const shiftDays = (iso, days) => {
  const d = new Date(`${iso}T00:00:00`);
  d.setDate(d.getDate() + days);
  return isoDate(d);
};

// One online booking and the bills raised against it.
function toSale(booking, bills) {
  const sales = bills.reduce((sum, i) => sum + n(i.totalAmount), 0);
  const billed = bills.length > 0;
  return {
    booking,
    sales,
    billed,
    cancelled: booking.status === 'CANCELLED',
    // What the booking is worth: its bills once raised, its price until then.
    value: billed ? sales : n(booking.totalPrice),
    billNumbers: bills.map((i) => i.invoiceNumber).filter(Boolean).join(', '),
    // Paid online by the guest and not yet paid on to the property.
    payoutPending: booking.status !== 'CANCELLED' && n(booking.otaPrepaidAmount) > 0 && !booking.otaPayoutDate,
    payoutDue: n(booking.otaPrepaidAmount) - n(booking.otaCommission),
  };
}

// The online bookings that check in between from and to, newest stay first,
// each with its issued bills. The booking list also returns stays that only
// overlap the range, which are dropped so no stay counts in two months. With
// byBillDate, the invoices are the bills dated in the range instead, and every
// online booking one of them belongs to is listed.
function onlineSales(bookings, invoices, from, to, byBillDate) {
  const bills = new Map();
  for (const i of invoices) {
    if (i.status === 'ISSUED' && i.bookingId != null) bills.set(i.bookingId, [...(bills.get(i.bookingId) || []), i]);
  }
  return bookings
    .filter((b) => {
      if (b.source !== 'OTA') return false;
      if (byBillDate) return bills.has(b.id);
      const day = b.checkInDate || '';
      return day >= from && day <= to;
    })
    .map((b) => toSale(b, bills.get(b.id) || []))
    .sort((a, b) => String(b.booking.checkInDate || '').localeCompare(String(a.booking.checkInDate || '')));
}

const payoutText = (s) => {
  const b = s.booking;
  if (b.otaPayoutDate) return `${formatPrice(b.otaPayoutAmount)} · ${formatDay(b.otaPayoutDate)}`;
  return s.payoutPending ? `Pending ${formatPrice(s.payoutDue)}` : '';
};

// Indirect sales: every booking that came through an online platform, what was
// sold on it and whether the platform has paid.
export default function OnlineSalesPage({ lodge, canBook = false, onBillStay }) {
  const token = getSession()?.token;
  const [handed] = useState(handedRange);
  const [range, setRange] = useState(() => handed || { preset: 'This month', ...presetRange('This month') });
  // Reached from a report, which counts sales by bill date.
  const [byBillDate, setByBillDate] = useState(Boolean(handed));
  const [search, setSearch] = useState('');
  const [platform, setPlatform] = useState(null);
  const [pendingOnly, setPendingOnly] = useState(false);
  const [adding, setAdding] = useState(false);
  const [openId, setOpenId] = useState(null);
  const [paying, setPaying] = useState(false);
  const [all, setAll] = useState(null);
  const [error, setError] = useState('');
  const [reload, setReload] = useState(0);

  const { from, to } = range;
  useEffect(() => {
    let ignore = false;
    // A stay's bill is dated on or after its check-in, often after the range ends.
    const billsTo = to > todayIso() ? to : todayIso();
    const bookingsPath = byBillDate
      ? `/bookings?fromDate=${shiftDays(from, -365)}&toDate=${shiftDays(to, 365)}`
      : `/bookings?fromDate=${from}&toDate=${to}`;
    // ponytail: by bill date, a bill dated over a year away from its stay would be missed.
    const invoicesPath = byBillDate ? `/billing/invoices?from=${from}&to=${to}` : `/billing/invoices?from=${from}&to=${billsTo}`;
    Promise.all([apiGet(bookingsPath, { token }), apiGet(invoicesPath, { token })])
      .then(([b, i]) => {
        if (ignore) return;
        setAll(onlineSales(b.bookings || [], i.invoices || [], from, to, byBillDate));
        setError('');
      })
      .catch((err) => !ignore && setError(err instanceof ApiError ? err.message : 'Could not load indirect sales.'));
    return () => {
      ignore = true;
    };
  }, [token, from, to, byBillDate, reload]);

  const q = search.trim().toLowerCase();
  const found = useMemo(
    () =>
      (all || []).filter((s) => {
        if (!q) return true;
        const b = s.booking;
        return [b.guestName, b.guestPhone, b.bookingNumber, b.externalBookingId, s.billNumbers].some((v) => String(v || '').toLowerCase().includes(q));
      }),
    [all, q]
  );
  const counts = useMemo(() => {
    const map = new Map();
    for (const s of found) {
      const name = channelInfo(s.booking.channel).name;
      map.set(name, (map.get(name) || 0) + 1);
    }
    return [...map.entries()];
  }, [found]);
  const onPlatform = found.filter((s) => !platform || channelInfo(s.booking.channel).name === platform);
  const pending = onPlatform.filter((s) => s.payoutPending);
  const rows = pendingOnly ? pending : onPlatform;
  const due = pending.reduce((sum, s) => sum + s.payoutDue, 0);
  const received = rows.reduce((sum, s) => sum + n(s.booking.otaPayoutAmount), 0);
  const live = rows.filter((s) => !s.cancelled);
  const value = live.reduce((sum, s) => sum + s.value, 0);
  // A cancelled stay can still carry a bill (a cancellation charge): that is a sale.
  const billed = rows.reduce((sum, s) => sum + s.sales, 0);
  const unbilled = live.filter((s) => !s.billed).reduce((sum, s) => sum + s.value, 0);
  const filtered = Boolean(q) || platform != null || pendingOnly;
  const refresh = () => setReload((x) => x + 1);

  const undoPayout = async (s) => {
    if (!window.confirm(`Undo the payout of ${payoutText(s)} for ${s.booking.guestName}? It leaves the money ledger.`)) return;
    try {
      await apiDelete(`/accounts/ota-payouts/${s.booking.id}`, { token });
      refresh();
    } catch (err) {
      window.alert(err instanceof ApiError ? err.message : 'Could not undo the payout.');
    }
  };
  const payoutCell = (s) => (
    <>
      {payoutText(s)}
      {s.booking.otaPayoutDate && (
        <button type="button" className="bookings-panel__link-btn" style={{ marginLeft: 8 }} onClick={(e) => { e.stopPropagation(); undoPayout(s); }}>Undo</button>
      )}
    </>
  );

  const getTable = () => ({
    title: 'Indirect Sales',
    period: `${formatRange(range.from, range.to)}${filtered ? ' (filtered)' : ''}`,
    fileName: `Indirect-Sales-${range.from}-to-${range.to}`,
    lodgeName: lodge?.name,
    columns: [
      { label: 'Check-in', flex: 90 },
      { label: 'Platform', flex: 100 },
      { label: 'Guest', flex: 140 },
      { label: 'Booking no.', flex: 110 },
      { label: 'Platform ref.', flex: 110 },
      { label: 'Status', flex: 90 },
      { label: 'Bill no.', flex: 120 },
      { label: 'Booking value', flex: 100, money: true },
      { label: 'Billed sales', flex: 100, money: true },
      { label: 'Payout', flex: 140 },
    ],
    rows: rows.map((s) => [
      s.booking.checkInDate || '',
      channelInfo(s.booking.channel).name,
      s.booking.guestName || '',
      s.booking.bookingNumber || '',
      s.booking.externalBookingId || '',
      statusOf(s.booking)[0],
      s.billNumbers,
      // Cancelled stays are not in the total, so they carry no value here.
      s.cancelled ? '' : s.value,
      s.billed ? s.sales : '',
      payoutText(s),
    ]),
    totals: ['Total', '', '', '', '', '', '', value, billed, ''],
  });

  return (
    <div>
      <div className="acc-heading">
        <div>
          <h2 className="acc-heading__title">Indirect Sales</h2>
          <p className="acc-heading__sub">Bookings that came through an online platform</p>
        </div>
        <div className="acc-heading__end">
          {canBook && (
            <button type="button" className="btn-accent" onClick={() => setAdding(true)}>Add OTA booking</button>
          )}
          {pending.length > 0 && (
            <button type="button" className="btn-secondary" onClick={() => setPaying(true)}>Mark payout received</button>
          )}
          <ExportButtons getTable={getTable} disabled={!rows.length} />
        </div>
      </div>

      <div className="inv-bar">
        <div className="inv-bar__row asset-toolbar-row">
          <div className="asset-toolbar-row__filters">
            <div className="inv-search">
              <span className="inv-search__icon" />
              <input placeholder="Search guest, booking or bill number" value={search} onChange={(e) => setSearch(e.target.value)} />
            </div>
            <DateRangeBar value={range} onChange={setRange} presets={PRESETS} />
          </div>
        </div>
      </div>

      <ChipRow>
        <Chip on={!byBillDate} onClick={() => setByBillDate(false)}>By check-in date</Chip>
        <Chip on={byBillDate} onClick={() => setByBillDate(true)}>By bill date</Chip>
        <Chip on={pendingOnly} count={pending.length} onClick={() => setPendingOnly((v) => !v)}>Payout pending</Chip>
      </ChipRow>

      {error ? (
        <div className="dash-card">
          <div className="dash-state">
            <p>{error}</p>
            <button type="button" className="btn-secondary" onClick={() => setReload((x) => x + 1)}>Try again</button>
          </div>
        </div>
      ) : all === null ? (
        <div className="dash-card"><div className="dash-state">Loading…</div></div>
      ) : (
        <>
          {counts.length > 0 && (
            <ChipRow>
              <Chip on={platform == null} count={found.length} onClick={() => setPlatform(null)}>All platforms</Chip>
              {counts.map(([name, count]) => (
                <Chip key={name} on={platform === name} count={count} onClick={() => setPlatform(name)}>{name}</Chip>
              ))}
            </ChipRow>
          )}
          <StatRow>
            <Stat label="Bookings" value={String(live.length)} glyph={KpiPie} />
            <Stat label="Booking value" value={formatPrice(value)} glyph={KpiRupee} />
            <Stat label="Billed sales" value={formatPrice(billed)} glyph={KpiCheck} tone={TONE.in} />
            <Stat label="Not billed yet" value={formatPrice(unbilled)} glyph={KpiClock} tone={TONE.wait} />
            <Stat label="Payout pending" value={formatPrice(due)} glyph={KpiClock} tone={TONE.wait} />
            <Stat label="Payout received" value={formatPrice(received)} glyph={KpiRupee} tone={TONE.in} />
          </StatRow>

          {rows.length === 0 ? (
            <p className="inv-panel__hint">No online bookings. Try another date range or clear the filters.</p>
          ) : (
            <div className="asset-table-wrap acc-ledger-wrap">
              <table className="asset-table finance-table acc-ledger">
                <thead>
                  <tr>
                    <th>Check-in</th>
                    <th>Platform</th>
                    <th>Guest</th>
                    <th>Booking no.</th>
                    <th>Platform ref.</th>
                    <th>Status</th>
                    <th>Bill no.</th>
                    <th className="is-right">Booking value</th>
                    <th className="is-right">Billed sales</th>
                    <th>Payout</th>
                  </tr>
                </thead>
                <tbody>
                  {rows.map((s) => {
                    const [label, tone] = statusOf(s.booking);
                    return (
                      <tr key={s.booking.id} tabIndex={0} style={{ cursor: 'pointer' }} onClick={() => setOpenId(s.booking.id)} onKeyDown={(e) => e.key === 'Enter' && e.target === e.currentTarget && setOpenId(s.booking.id)}>
                        <td>{formatDay(s.booking.checkInDate)}</td>
                        <td><OtaBadge booking={s.booking} /></td>
                        <td className="acc-strong">{s.booking.guestName || ''}</td>
                        <td>{s.booking.bookingNumber || ''}</td>
                        <td>{s.booking.externalBookingId || ''}</td>
                        <td><Pill tone={tone}>{label}</Pill></td>
                        <td>{s.billNumbers}</td>
                        <td className="is-right" style={s.cancelled ? { color: 'var(--text-muted)' } : undefined}>{formatPrice(s.value)}</td>
                        <td className="is-right">{s.billed ? formatPrice(s.sales) : ''}</td>
                        <td>{payoutCell(s)}</td>
                      </tr>
                    );
                  })}
                </tbody>
                <tfoot>
                  <tr className="acc-total">
                    <td>Total</td>
                    <td colSpan={6} />
                    <td className="is-right">{formatPrice(value)}</td>
                    <td className="is-right">{formatPrice(billed)}</td>
                    <td />
                  </tr>
                </tfoot>
              </table>
            </div>
          )}
        </>
      )}

      {adding && <Bookings modalOnly otaEntry onModalClose={() => { setAdding(false); refresh(); }} />}
      {openId != null && <Bookings key={openId} modalOnly openBookingId={openId} onBillStay={onBillStay} onModalClose={() => { setOpenId(null); refresh(); }} />}
      {paying && (
        <OtaPayoutModal
          pending={pending.map((s) => s.booking)}
          onClose={() => setPaying(false)}
          onSaved={() => { setPaying(false); refresh(); }}
        />
      )}
    </div>
  );
}
