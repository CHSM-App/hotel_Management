import { useEffect, useState } from 'react';
import { apiGet, apiPost, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import './Billing.css';

/**
 * "Add to room bill" for a service use (or a laundry order's uses). A use
 * already tied to a stay shows that guest so the desk can confirm who it is
 * going on; a walk-in offers the guests staying in-house. Shared by Laundry >
 * Guest laundry and Other services > Service use.
 */
export default function ServiceRoomPick({ usage, onClose, onAdded }) {
  const token = getSession()?.token;
  const usageIds = usage.usageIds ?? [usage.id];
  const fixed = Boolean(usage.bookingId);
  const [guests, setGuests] = useState(null);
  const [bookingId, setBookingId] = useState(usage.bookingId ?? '');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    if (fixed) return;
    apiGet('/billing/food-tabs/in-house-guests', { token })
      .then((data) => setGuests(data.guests))
      .catch(() => {
        setGuests([]);
        setError('Could not load guests.');
      });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const add = async () => {
    setBusy(true);
    try {
      await apiPost('/billing/services/add-to-room', { usageIds, bookingId: Number(bookingId) }, { token });
      onAdded();
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not add to the room bill.');
      setBusy(false);
    }
  };

  return (
    <div className="glass-backdrop billing-panel__backdrop" onClick={onClose}>
      <div className="glass-panel billing-panel__modal billing-panel__modal--room-pick" onClick={(e) => e.stopPropagation()}>
        <div className="billing-panel__detail-header">
          <h3>Add to room bill</h3>
          <button type="button" className="bill-close" onClick={onClose} aria-label="Close">
            ×
          </button>
        </div>
        <p className="chart-section__hint room-pick__intro">{usage.serviceName} will be added to the bill of the guest below.</p>
        <div className="field">
          <label htmlFor="room-pick-guest">Guest</label>
          {fixed ? (
            <input id="room-pick-guest" type="text" value={`Room ${usage.roomNumber} · ${usage.guestName}`} disabled readOnly />
          ) : !guests ? (
            <input id="room-pick-guest" type="text" value="Loading guests…" disabled readOnly />
          ) : guests.length === 0 ? (
            <input id="room-pick-guest" type="text" value="Nobody is checked in." disabled readOnly />
          ) : (
            <select id="room-pick-guest" value={bookingId} onChange={(e) => setBookingId(e.target.value)}>
              <option value="">Choose guest…</option>
              {guests.map((g) => (
                <option key={g.bookingId} value={g.bookingId}>
                  Room {g.roomNumber} · {g.guestName}
                </option>
              ))}
            </select>
          )}
        </div>
        {error && <div className="form-banner form-banner--error">{error}</div>}
        <div className="billing-panel__actions">
          <button type="button" className="btn-secondary" onClick={onClose}>
            Cancel
          </button>
          <button type="button" className="btn-accent" disabled={!bookingId || busy} onClick={add}>
            Add to room bill
          </button>
        </div>
      </div>
    </div>
  );
}
