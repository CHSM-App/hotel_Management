import { useEffect, useMemo, useState } from 'react';
import { KpiCheck, KpiClock, KpiPie, KpiRupee } from '../../../components/KpiGlyphs';
import { ApiError, apiGet } from '../../../lib/api';
import { getSession } from '../../../lib/auth';
import { TONE, handedRange, formatDay, formatRange, isoDate, presetRange, todayIso } from '../../../lib/accountsApi';
import { formatPrice } from '../priceFormat';
import { channelInfo } from '../otaChannels';
import OtaBadge from '../OtaBadge';
import { Chip, ChipRow, DateRangeBar, ExportButtons, Pill, Stat, StatRow } from './AccountsKit';

const PRESETS = ['This month', 'Last month', 'Next month'];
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

// Indirect sales: every booking that came through an online platform and what
// was sold on it. Only listed for a property with online bookings switched on.
export default function OnlineSalesPage({ lodge }) {
  const token = getSession()?.token;
  const [handed] = useState(handedRange);
  const [range, setRange] = useState(() => handed || { preset: 'This month', ...presetRange('This month') });
  // Reached from a report, which counts sales by bill date.
  const [byBillDate, setByBillDate] = useState(Boolean(handed));
  const [search, setSearch] = useState('');
  const [platform, setPlatform] = useState(null);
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
  const rows = found.filter((s) => !platform || channelInfo(s.booking.channel).name === platform);
  const live = rows.filter((s) => !s.cancelled);
  const value = live.reduce((sum, s) => sum + s.value, 0);
  // A cancelled stay can still carry a bill (a cancellation charge): that is a sale.
  const billed = rows.reduce((sum, s) => sum + s.sales, 0);
  const unbilled = live.filter((s) => !s.billed).reduce((sum, s) => sum + s.value, 0);
  const filtered = Boolean(q) || platform != null;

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
    ]),
    totals: ['Total', '', '', '', '', '', '', value, billed],
  });

  return (
    <div>
      <div className="acc-heading">
        <div>
          <h2 className="acc-heading__title">Indirect Sales</h2>
          <p className="acc-heading__sub">Bookings that came through an online platform</p>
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
              <input placeholder="Search guest, booking or bill number" value={search} onChange={(e) => setSearch(e.target.value)} />
            </div>
            <DateRangeBar value={range} onChange={setRange} presets={PRESETS} />
          </div>
        </div>
      </div>

      <ChipRow>
        <Chip on={!byBillDate} onClick={() => setByBillDate(false)}>By check-in date</Chip>
        <Chip on={byBillDate} onClick={() => setByBillDate(true)}>By bill date</Chip>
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
                  </tr>
                </thead>
                <tbody>
                  {rows.map((s) => {
                    const [label, tone] = statusOf(s.booking);
                    return (
                      <tr key={s.booking.id}>
                        <td>{formatDay(s.booking.checkInDate)}</td>
                        <td><OtaBadge booking={s.booking} /></td>
                        <td className="acc-strong">{s.booking.guestName || ''}</td>
                        <td>{s.booking.bookingNumber || ''}</td>
                        <td>{s.booking.externalBookingId || ''}</td>
                        <td><Pill tone={tone}>{label}</Pill></td>
                        <td>{s.billNumbers}</td>
                        <td className="is-right" style={s.cancelled ? { color: 'var(--text-muted)' } : undefined}>{formatPrice(s.value)}</td>
                        <td className="is-right">{s.billed ? formatPrice(s.sales) : ''}</td>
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
                  </tr>
                </tfoot>
              </table>
            </div>
          )}
        </>
      )}
    </div>
  );
}
