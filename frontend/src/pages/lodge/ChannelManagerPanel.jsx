import { useEffect, useState } from 'react';
import { apiGet, apiPut, apiPost, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import './forms.css';
import './RoomsAndRates.css';
import './ChannelManagerPanel.css';
import PageLoader from '../../components/PageLoader';
import { ONLINE_CHANGED } from './useOnlineAttention';

// Setup and day-to-day care for the Aiosell channel manager: which Aiosell
// hotel this property is, how each Aiosell room type maps to one of our room
// categories, whether rooms and prices are reaching the platforms, and the
// online bookings that need the desk.

const blankRow = { roomCode: '', categoryId: '', rateplanCodes: '' };

const money = (n, currency) => (n == null || n === '' ? null : `${currency || ''} ${Number(n).toLocaleString('en-IN')}`.trim());

// What the booking site sent, as label/value pairs. Empty values are left out
// because many sites withhold the guest's phone, email and address.
function detailRows(p) {
  const g = p.guest || {};
  const a = p.amount || {};
  const address = [g.address?.line1, g.address?.city, g.address?.state, g.address?.zipCode, g.address?.country].filter(Boolean).join(', ');
  return [
    ['Booking site', p.channel],
    ['Booking ID', p.bookingId],
    ['Site reference', p.cmBookingId],
    ['Booked on', p.bookedOn],
    ['Check-in', p.checkin],
    ['Check-out', p.checkout],
    ['Guest', [g.firstName, g.lastName].filter(Boolean).join(' ')],
    ['Phone', g.phone],
    ['Email', g.email],
    ['Address', address],
    ['Payment', p.pah == null ? null : p.pah ? 'Pay at hotel' : 'Prepaid'],
    ['Total (with tax)', money(a.amountAfterTax, a.currency)],
    ['Before tax', money(a.amountBeforeTax, a.currency)],
    ['Tax', money(a.tax, a.currency)],
    ['TCS', money(a.tcs, a.currency)],
    ['TDS', money(a.tds, a.currency)],
    ['Site commission', money(a.commission, a.currency)],
    ['Special requests', p.specialRequests],
  ].filter(([, v]) => v != null && v !== '');
}

function BookingDetails({ payload }) {
  const rooms = Array.isArray(payload.rooms) ? payload.rooms : [];
  return (
    <div className="channel__details">
      <dl>
        {detailRows(payload).map(([label, value]) => (
          <div key={label}>
            <dt>{label}</dt>
            <dd>{String(value)}</dd>
          </div>
        ))}
      </dl>
      {rooms.map((r, i) => (
        <div className="channel__detail-room" key={i}>
          <strong>Room {i + 1}: {r.roomCode}</strong>
          {r.rateplanCode ? <span className="channel__hint"> ({r.rateplanCode})</span> : null}
          <div className="channel__hint">
            {r.occupancy?.adults ?? 0} adult(s), {r.occupancy?.children ?? 0} child(ren)
            {r.prices?.length ? ` · ${r.prices.map((x) => `${x.date}: ${Number(x.sellRate).toLocaleString('en-IN')}`).join(', ')}` : ''}
          </div>
        </div>
      ))}
    </div>
  );
}

export default function ChannelManagerPanel() {
  const token = getSession()?.token;
  const [data, setData] = useState(null);
  const [hotelCode, setHotelCode] = useState('');
  const [isEnabled, setIsEnabled] = useState(true);
  const [rows, setRows] = useState([]);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [busy, setBusy] = useState('');
  // Which attention items have their details open, and what was fetched for them.
  const [open, setOpen] = useState({});
  const [details, setDetails] = useState({});

  const toggleDetails = async (id) => {
    setOpen((o) => ({ ...o, [id]: !o[id] }));
    if (details[id]) return;
    try {
      const { payload } = await apiGet(`/channel/events/${id}`, { token });
      setDetails((d) => ({ ...d, [id]: payload }));
    } catch (err) {
      setDetails((d) => ({ ...d, [id]: { error: err instanceof ApiError ? err.message : 'Could not load the details.' } }));
    }
  };

  const load = (next) => {
    setData(next);
    setHotelCode(next.connection?.hotelCode ?? '');
    setIsEnabled(next.connection?.isEnabled ?? true);
    setRows(next.maps.map((m) => ({ ...m, categoryId: String(m.categoryId) })));
    // The menu badge counts what is on this screen.
    window.dispatchEvent(new Event(ONLINE_CHANGED));
  };

  useEffect(() => {
    apiGet('/channel', { token })
      .then(load)
      .catch((err) => setError(err instanceof ApiError ? err.message : 'Could not load the channel manager.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const run = async (name, work, done) => {
    setError('');
    setNotice('');
    setBusy(name);
    try {
      const result = await work();
      const message = typeof done === 'function' ? done(result) : done;
      if (message) setNotice(message);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Something went wrong. Try again.');
    } finally {
      setBusy('');
    }
  };

  const saveConnection = () =>
    run('connection', async () => load(await apiPut('/channel/connection', { isEnabled }, { token })), 'Saved.');

  const saveMaps = () =>
    run(
      'maps',
      async () => {
        const maps = rows
          .filter((r) => r.roomCode.trim() && r.categoryId)
          .map((r) => ({ roomCode: r.roomCode.trim(), categoryId: Number(r.categoryId), rateplanCodes: r.rateplanCodes }));
        load(await apiPut('/channel/room-maps', { maps }, { token }));
      },
      'Room mapping saved.'
    );

  const fillFromAiosell = () =>
    run(
      'fill',
      async () => {
        const { rooms } = await apiGet('/channel/property-details', { token });
        setRows((current) =>
          rooms.map((r) => {
            const existing = current.find((c) => c.roomCode === r.roomCode);
            return existing ?? { roomCode: r.roomCode, categoryId: '', rateplanCodes: r.rateplanCodes.join(', ') };
          })
        );
      },
      'Room types loaded. Choose a category for each, then save.'
    );

  const retryPush = () =>
    run(
      'push',
      async () => load(await apiPost('/channel/retry-push', {}, { token })),
      'Sent. If it failed again, the message above says why.'
    );

  const checkMissed = () =>
    run(
      'reconcile',
      async () => {
        const result = await apiPost('/channel/reconcile', {}, { token });
        load(result);
        return result.counts;
      },
      (c) =>
        c.added + c.cancelled > 0
          ? `Found ${c.added} missed ${c.added === 1 ? 'booking' : 'bookings'}${c.cancelled ? ` and ${c.cancelled} missed cancellation${c.cancelled === 1 ? '' : 's'}` : ''}, and applied them.`
          : `Checked ${c.checked} online ${c.checked === 1 ? 'reservation' : 'reservations'}. Nothing was missing.`
    );

  const retryItem = (id) =>
    run(
      `item-${id}`,
      async () => {
        const result = await apiPost(`/channel/events/${id}/retry`, {}, { token });
        load(result);
        return result;
      },
      (r) => (r.placed ? 'Placed. The booking is on the chart.' : 'Still could not place it. The reason is in the list.')
    );

  const resolveItem = (id) =>
    run(`item-${id}`, async () => load(await apiPost(`/channel/events/${id}/resolve`, {}, { token })), 'Marked as handled.');

  const setRow = (i, patch) => setRows((rs) => rs.map((r, j) => (j === i ? { ...r, ...patch } : r)));

  if (!data) {
    return (
      <div className="dash-card">
        {error ? <div className="dash-state">{error}</div> : <PageLoader inline label="Loading the channel manager" />}
      </div>
    );
  }

  return (
    <div className="dash-card channel">
      <header>
        <h2 className="channel__title">Online bookings</h2>
        <p className="channel__lede">
          Bookings from Booking.com, Agoda, MakeMyTrip and other sites arrive here automatically, and your free rooms and
          prices are sent back to them.
        </p>
        {!data.configured && (
          <p className="channel__warn">
            The booking connection is not set up on this server yet, so nothing is sent out. Incoming bookings still work once the booking service
            has your webhook address.
          </p>
        )}
      </header>

      {data.connection?.errorCount > 0 && (
        <div className="channel__error" role="alert">
          <strong>Rooms and prices are not reaching the booking sites.</strong>{' '}
          {data.connection.lastError}
          {data.connection.lastErrorAt && (
            <span className="channel__hint"> (last tried {new Date(data.connection.lastErrorAt).toLocaleString()})</span>
          )}
          <div className="channel__actions">
            <button type="button" className="btn-accent" onClick={retryPush} disabled={Boolean(busy)}>
              {busy === 'push' ? 'Trying…' : 'Try again'}
            </button>
          </div>
        </div>
      )}

      {error && <div className="channel__error" role="alert">{error}</div>}
      {notice && <div className="channel__notice" role="status">{notice}</div>}

      <section className="channel__section">
        <h3>Needs your attention</h3>
        {data.attention.length === 0 ? (
          <p className="channel__hint">Nothing. Every online booking has been placed.</p>
        ) : (
          <ul className="channel__events">
            {data.attention.map((e) => (
              <li key={e.id}>
                <strong>{e.channel} · {e.bookingId}</strong>{' '}
                <span className="channel__hint">({e.action}, {new Date(e.receivedAt).toLocaleString()})</span>
                <div>{e.message}</div>
                <div className="channel__actions channel__actions--left">
                  <button type="button" className="btn-accent" onClick={() => retryItem(e.id)} disabled={Boolean(busy)}>
                    {busy === `item-${e.id}` ? 'Trying…' : 'Try placing again'}
                  </button>
                  <button type="button" className="btn-secondary" onClick={() => resolveItem(e.id)} disabled={Boolean(busy)}>
                    I have handled it
                  </button>
                  <button type="button" className="btn-secondary" onClick={() => toggleDetails(e.id)} aria-expanded={Boolean(open[e.id])}>
                    {open[e.id] ? 'Hide details' : 'View details'}
                  </button>
                </div>
                {open[e.id] &&
                  (details[e.id] ? (
                    details[e.id].error ? (
                      <p className="channel__hint">{details[e.id].error}</p>
                    ) : (
                      <BookingDetails payload={details[e.id]} />
                    )
                  ) : (
                    <p className="channel__hint">Loading…</p>
                  ))}
              </li>
            ))}
          </ul>
        )}
      </section>

      <section className="channel__section">
        <h3>Connection</h3>
        <div className="channel__connection">
          <div>
            <span className="channel__label">Hotel code</span>
            <strong className="channel__code">{hotelCode || 'Not set yet'}</strong>
            <p className="channel__hint">
              {hotelCode
                ? 'Set by Vengurla Tech. Ask them if it is wrong.'
                : 'Vengurla Tech will set this once your property is registered for online bookings.'}
            </p>
          </div>
          <label className="channel__check">
            <input type="checkbox" checked={isEnabled} onChange={(e) => setIsEnabled(e.target.checked)} />
            Receive and send online bookings
          </label>
        </div>
        <div className="channel__actions">
          {data.connection?.lastSyncAt && (
            <span className="channel__hint channel__push-left">Last sync {new Date(data.connection.lastSyncAt).toLocaleString()}</span>
          )}
          <button type="button" className="btn-accent" onClick={saveConnection} disabled={!data.connection || Boolean(busy)}>
            {busy === 'connection' ? 'Saving…' : 'Save connection'}
          </button>
        </div>
      </section>

      <section className="channel__section">
        <h3>Room types</h3>
        <p className="channel__hint">
          Match each online room type to a category here. Rate plan codes are the ones the price is sent to
          (for example executive-d-ep, executive-d-cp).
        </p>
        <div className="channel__table">
          <div className="channel__row channel__row--head">
            <span>Online room code</span>
            <span>Our category</span>
            <span>Rate plan codes</span>
            <span />
          </div>
          {rows.map((r, i) => (
            <div className="channel__row" key={i}>
              <input aria-label="Online room code" value={r.roomCode} onChange={(e) => setRow(i, { roomCode: e.target.value })} />
              <select aria-label="Our category" value={r.categoryId} onChange={(e) => setRow(i, { categoryId: e.target.value })}>
                <option value="">Choose…</option>
                {data.categories.map((c) => (
                  <option key={c.id} value={c.id}>{c.name}</option>
                ))}
              </select>
              <input aria-label="Rate plan codes" value={r.rateplanCodes} onChange={(e) => setRow(i, { rateplanCodes: e.target.value })} />
              <button type="button" className="btn-secondary" onClick={() => setRows((rs) => rs.filter((_, j) => j !== i))}>
                Remove
              </button>
            </div>
          ))}
          {rows.length === 0 && <p className="channel__hint">No room types yet.</p>}
        </div>
        <div className="channel__actions">
          <button type="button" className="btn-secondary" onClick={() => setRows((rs) => [...rs, { ...blankRow }])}>
            Add a row
          </button>
          <button type="button" className="btn-secondary channel__push-right" onClick={fillFromAiosell} disabled={!data.connection || !data.configured || Boolean(busy)}>
            {busy === 'fill' ? 'Loading…' : 'Load room types'}
          </button>
          <button type="button" className="btn-accent" onClick={saveMaps} disabled={!data.connection || Boolean(busy)}>
            {busy === 'maps' ? 'Saving…' : 'Save room types'}
          </button>
        </div>
      </section>

      <section className="channel__section">
        <h3>Keep booking sites up to date</h3>
        <p className="channel__hint">
          Rooms and prices are sent within a minute of any change, and the system checks every few hours for bookings
          it may have missed. These buttons do it right now.
        </p>
        <div className="channel__actions channel__actions--left">
          <button type="button" className="btn-secondary" onClick={checkMissed} disabled={!data.connection || !data.configured || Boolean(busy)}>
            {busy === 'reconcile' ? 'Checking…' : 'Check for missed bookings'}
          </button>
          <button type="button" className="btn-secondary" onClick={retryPush} disabled={!data.connection || !data.configured || Boolean(busy)}>
            {busy === 'push' ? 'Sending…' : 'Send rooms and prices now'}
          </button>
        </div>
      </section>
    </div>
  );
}
