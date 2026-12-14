import { useState } from 'react';
import { ApiError, apiPost } from '../../../lib/api';
import { getSession } from '../../../lib/auth';
import { todayIso } from '../../../lib/accountsApi';
import { formatPrice } from '../priceFormat';
import { channelInfo } from '../otaChannels';
import { PAYMENT_METHOD_LABEL } from '../paymentMethods';

// Records what a platform paid: one transfer (date, method, reference) over the
// bookings ticked. `pending` are stays paid online and not yet paid out.
export default function OtaPayoutModal({ pending, onClose, onSaved }) {
  const [amounts, setAmounts] = useState(() =>
    Object.fromEntries(pending.map((b) => [b.id, String(Math.max(0, Number(b.otaPrepaidAmount) - Number(b.otaCommission || 0)))]))
  );
  const [picked, setPicked] = useState([]);
  const [date, setDate] = useState(todayIso());
  const [method, setMethod] = useState('BANK_TRANSFER');
  const [reference, setReference] = useState('');
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const total = picked.reduce((sum, id) => sum + (Number(amounts[id]) || 0), 0);

  const save = async (e) => {
    e.preventDefault();
    if (!picked.length) return setError('Tick the bookings this payment covers.');
    if (picked.some((id) => !(Number(amounts[id]) > 0))) return setError('Enter an amount for each ticked booking.');
    setSaving(true);
    setError('');
    try {
      await apiPost(
        '/accounts/ota-payouts',
        { date, paymentMethod: method, referenceNumber: reference.trim(), items: picked.map((id) => ({ bookingId: id, amount: Number(amounts[id]) })) },
        { token: getSession()?.token }
      );
      onSaved();
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not record the payout.');
      setSaving(false);
    }
  };

  return (
    <div className="glass-backdrop acc-entry__backdrop" onClick={saving ? undefined : onClose}>
      <form role="dialog" aria-modal="true" aria-labelledby="ota-payout-title" className="glass-panel acc-entry" onClick={(e) => e.stopPropagation()} onSubmit={save}>
        <header className="acc-entry__head">
          <div className="acc-entry__who">
            <h3 id="ota-payout-title">Mark payout received</h3>
          </div>
        </header>
        <div className="acc-entry__body">
          <label>
            <input
              type="checkbox"
              checked={picked.length === pending.length}
              onChange={(e) => setPicked(e.target.checked ? pending.map((b) => b.id) : [])}
            />{' '}
            Select all
          </label>
          {pending.map((b) => (
            <div key={b.id} style={{ display: 'flex', gap: 10, alignItems: 'center' }}>
              <label style={{ flex: 1, display: 'flex', gap: 8, alignItems: 'center' }}>
                <input
                  type="checkbox"
                  checked={picked.includes(b.id)}
                  onChange={(e) => setPicked((p) => (e.target.checked ? [...p, b.id] : p.filter((id) => id !== b.id)))}
                />
                <span>
                  <strong>{b.guestName}</strong>
                  <br />
                  <small>{channelInfo(b.channel).name} · {b.externalBookingId}</small>
                </span>
              </label>
              <input
                type="number"
                min="0"
                step="0.01"
                inputMode="decimal"
                aria-label={`Amount received for ${b.guestName}`}
                style={{ width: 120, textAlign: 'right' }}
                value={amounts[b.id]}
                onChange={(e) => setAmounts((a) => ({ ...a, [b.id]: e.target.value }))}
              />
            </div>
          ))}
          <strong>Total received: {formatPrice(total)}</strong>
          <div className="field-row">
            <div className="field">
              <label htmlFor="otaPayoutDate">Received on</label>
              <input id="otaPayoutDate" type="date" required max={todayIso()} value={date} onChange={(e) => setDate(e.target.value)} />
            </div>
            <div className="field">
              <label htmlFor="otaPayoutMethod">Received by</label>
              <select id="otaPayoutMethod" value={method} onChange={(e) => setMethod(e.target.value)}>
                {Object.entries(PAYMENT_METHOD_LABEL).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
              </select>
            </div>
          </div>
          <div className="field">
            <label htmlFor="otaPayoutRef">Reference number (optional)</label>
            <input id="otaPayoutRef" maxLength={80} value={reference} onChange={(e) => setReference(e.target.value)} />
          </div>
          {error && <p className="field__error" role="alert">{error}</p>}
          <div style={{ display: 'flex', gap: 8, justifyContent: 'flex-end' }}>
            <button type="button" className="btn-secondary" onClick={onClose} disabled={saving}>Cancel</button>
            <button type="submit" className="btn-accent" disabled={saving}>{saving ? 'Saving…' : 'Save'}</button>
          </div>
        </div>
      </form>
    </div>
  );
}
