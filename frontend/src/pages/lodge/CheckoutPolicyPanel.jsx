import { useEffect, useState } from 'react';
import { apiGet, apiPatch, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { readCache, writeCache } from '../../lib/dataCache';
import './forms.css';
import './RoomsAndRates.css';
import './CheckoutPolicyPanel.css';
import PageLoader from '../../components/PageLoader';

const MODE_LABEL = {
  HOUR_24: '24-hour stays',
  NIGHT_BASED: 'Night-based stays',
  CYCLE: 'Fixed check-in / checkout cycle',
  HYBRID: 'Hybrid: early arrival 24 hours',
};

const MODE_NOTE = {
  HOUR_24:
    'This property sells a 24-hour cycle, so a stay is due to end 24 hours per night after the guest actually checked in — arrive at 8pm for two nights and you are due out at 8pm two days later. Every guest gets their own deadline, so there is no property-wide checkout time to set.',
  NIGHT_BASED:
    'This property is night-based, so every stay is due to end at the checkout time below on the departure date, whatever time the guest arrived.',
  CYCLE:
    'This property sells a fixed cycle: rooms are ready from the check-in time and every stay is due out by the checkout time. Each time a stay runs past the checkout time it has started another night — a guest arriving at 2pm and leaving at noon the next day has stayed two nights, not one night plus a late fee.',
  HYBRID:
    'A guest who arrives before the check-in time gets a full 24 hours from the moment they arrive — in at 10am, out by 10am the next day. A guest who arrives at or after the check-in time is due out at the fixed checkout time the next day.',
};

export default function CheckoutPolicyPanel() {
  const session = getSession();
  const [policy, setPolicy] = useState(() => readCache('/rooms/checkout-policy'));
  const [error, setError] = useState('');
  const [saving, setSaving] = useState(false);
  const [saved, setSaved] = useState(false);

  useEffect(() => {
    apiGet('/rooms/checkout-policy', { token: session?.token })
      .then((data) => {
        setPolicy(writeCache('/rooms/checkout-policy', data.policy));
        setError('');
      })
      .catch((err) =>
        setError(err instanceof ApiError ? err.message : 'Could not load the checkout policy.')
      );
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const update = (patch) => {
    setSaved(false);
    setPolicy((p) => ({ ...p, ...patch }));
  };

  const handleSave = async () => {
    setError('');
    setSaving(true);
    try {
      const data = await apiPatch(
        '/rooms/checkout-policy',
        {
          checkOutTime: policy.checkOutTime,
          checkInTime: policy.checkInTime || undefined,
          earlyArrivalFrom: policy.earlyArrivalFrom || null,
          // No longer edited here (it only fed the late-checkout fee); the
          // stored value is sent back unchanged because the API requires it.
          lateGraceMinutes: Number(policy.lateGraceMinutes) || 0,
        },
        { token: session?.token }
      );
      setPolicy(writeCache('/rooms/checkout-policy', data.policy));
      setSaved(true);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not save the checkout policy.');
    } finally {
      setSaving(false);
    }
  };

  if (error && !policy) {
    return (
      <div className="dash-card">
        <div className="dash-state">{error}</div>
      </div>
    );
  }

  if (!policy) {
    return (
      <div className="dash-card">
        <PageLoader inline label="Loading the checkout policy" />
      </div>
    );
  }

  return (
    <div className="dash-card checkout-policy">
      <header className="checkout-policy__head">
        <div>
          <h2 className="checkout-policy__title">Checkout policy</h2>
          <p className="checkout-policy__subtitle">
            When a stay is due to end here.
          </p>
        </div>
        <span className="checkout-policy__mode">{MODE_LABEL[policy.checkinMode]}</span>
      </header>

      <section className="checkout-policy__section">
        <div>
          <h3 className="checkout-policy__section-title">When a stay ends</h3>
          <p className="checkout-policy__note">{MODE_NOTE[policy.checkinMode]}</p>
        </div>

        <div className="checkout-policy__body">
          {policy.checkinMode === 'HOUR_24' ? (
            // No field here on purpose. The stored checkout time only decides
            // stays with no arrival on record, and a booking cannot be checked
            // out until it has been checked in — so on a 24-hour property it is
            // a control over nothing. The stored value still rides along on
            // save, untouched, because the API requires it.
            <div className="checkout-policy__rule">
              <span className="checkout-policy__rule-label">Due out</span>
              <strong className="checkout-policy__rule-value">
                Arrival time + 24 hours per night booked
              </strong>
            </div>
          ) : policy.checkinMode === 'CYCLE' || policy.checkinMode === 'HYBRID' ? (
            <div className="field-row">
              <div className="field checkout-policy__field--narrow">
                <label htmlFor="checkInTime">Check-in from</label>
                <input
                  id="checkInTime"
                  type="time"
                  value={policy.checkInTime || '11:00'}
                  onChange={(e) => update({ checkInTime: e.target.value })}
                />
                <p className="checkout-policy__hint">
                  {policy.checkinMode === 'HYBRID'
                    ? 'Arrive before this and you get 24 hours from arrival; arrive at or after it and checkout is the fixed time.'
                    : 'When rooms are ready. Quoted to the guest; it does not change the night count.'}
                </p>
              </div>
              <div className="field checkout-policy__field--narrow">
                <label htmlFor="checkOutTime">Checkout by</label>
                <input
                  id="checkOutTime"
                  type="time"
                  value={policy.checkOutTime}
                  onChange={(e) => update({ checkOutTime: e.target.value })}
                />
                <p className="checkout-policy__hint">
                  {policy.checkinMode === 'HYBRID'
                    ? 'The fixed checkout for guests who arrive at or after the check-in time.'
                    : 'Every time a stay runs past this it has started another night.'}
                </p>
              </div>
              {policy.checkinMode === 'HYBRID' && (
                <div className="field checkout-policy__field--narrow">
                  <label htmlFor="earlyArrivalFrom">Early arrival counts from</label>
                  <input
                    id="earlyArrivalFrom"
                    type="time"
                    value={policy.earlyArrivalFrom || ''}
                    onChange={(e) => update({ earlyArrivalFrom: e.target.value })}
                  />
                  <p className="checkout-policy__hint">
                    Optional. Blank means any time before check-in; set 06:00 and a 3am arrival keeps
                    the fixed checkout instead.
                  </p>
                </div>
              )}
            </div>
          ) : (
            <div className="field checkout-policy__field--narrow">
              <label htmlFor="checkOutTime">Checkout time</label>
              <input
                id="checkOutTime"
                type="time"
                value={policy.checkOutTime}
                onChange={(e) => update({ checkOutTime: e.target.value })}
              />
              <p className="checkout-policy__hint">
                Every stay is due to end at this time on the departure date.
              </p>
            </div>
          )}
        </div>
      </section>

      {error && (
        <div className="form-banner form-banner--error checkout-policy__banner">{error}</div>
      )}

      <footer className="checkout-policy__footer">
        {saved && <span className="checkout-policy__saved">✓ Saved</span>}
        <button type="button" className="btn-accent" onClick={handleSave} disabled={saving}>
          {saving ? 'Saving…' : 'Save policy'}
        </button>
      </footer>
    </div>
  );
}
