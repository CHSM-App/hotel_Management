import { useEffect, useState } from 'react';
import { apiGet, apiPatch, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { readCache, writeCache } from '../../lib/dataCache';
import './forms.css';
import './MenuPanel.css';
import './FoodSettingsPanel.css';
import PageLoader from '../../components/PageLoader';

// One option row: title and description on the left, a switch on the right.
function Row({ id, title, desc, checked, disabled, onChange }) {
  return (
    <label htmlFor={id} className={`food-prefs__row${disabled ? ' food-prefs__row--disabled' : ''}`}>
      <span>
        <span className="food-prefs__title">{title}</span>
        <span className="food-prefs__desc">{desc}</span>
      </span>
      <input
        id={id}
        type="checkbox"
        role="switch"
        className="food-prefs__switch"
        checked={checked}
        disabled={disabled}
        onChange={(e) => onChange(e.target.checked)}
      />
    </label>
  );
}

export default function FoodSettingsPanel({ onSaved }) {
  const session = getSession();
  const [settings, setSettings] = useState(() => readCache('/menu/settings'));
  const [error, setError] = useState('');
  const [saving, setSaving] = useState(false);
  const [saved, setSaved] = useState(false);

  useEffect(() => {
    apiGet('/menu/settings', { token: session?.token })
      .then((data) => {
        setSettings(writeCache('/menu/settings', data.settings));
        setError('');
      })
      .catch((err) => setError(err instanceof ApiError ? err.message : 'Could not load these settings.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const update = (patch) => {
    setSaved(false);
    setSettings((s) => ({ ...s, ...patch }));
  };

  const handleSave = async () => {
    setError('');
    setSaving(true);
    try {
      const data = await apiPatch(
        '/menu/settings',
        {
          servesFood: settings.servesFood,
          foodRoomService: settings.foodRoomService,
          foodTableService: settings.foodTableService,
        },
        { token: session?.token }
      );
      setSettings(data.settings);
      setSaved(true);
      onSaved?.(data.settings);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not save these settings.');
    } finally {
      setSaving(false);
    }
  };

  if (error && !settings) {
    return (
      <div className="dash-card">
        <div className="dash-state">{error}</div>
      </div>
    );
  }

  if (!settings) {
    return (
      <div className="dash-card">
        <PageLoader inline label="Loading settings" />
      </div>
    );
  }

  return (
    <div className="dash-card food-prefs">
      <div className="food-prefs__head">
        <h3>Food ordering</h3>
        <p>Choose whether guests can order food, and from where.</p>
      </div>

      <div className="food-prefs__body">
        {error && <div className="form-banner form-banner--error">{error}</div>}

        <Row
          id="servesFood"
          title="This property serves food"
          desc="Turns on the menu, kitchen orders and food on bills."
          checked={settings.servesFood}
          onChange={(v) => update({ servesFood: v })}
        />

        <div className="food-prefs__group">
          <Row
            id="foodRoomService"
            title="Take orders from rooms"
            desc={
              settings.hasRooms
                ? 'Guests order from their room with the PIN given at check-in.'
                : 'This property has no rooms.'
            }
            checked={settings.foodRoomService}
            disabled={!settings.servesFood || !settings.hasRooms}
            onChange={(v) => update({ foodRoomService: v })}
          />
          <Row
            id="foodTableService"
            title="Take orders from dining tables"
            desc="Guests at a table order by scanning the QR code."
            checked={settings.foodTableService}
            disabled={!settings.servesFood}
            onChange={(v) => update({ foodTableService: v })}
          />
        </div>

        <div className="food-prefs__note">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true">
            <circle cx="12" cy="12" r="9" />
            <path d="M12 11v5M12 8h.01" />
          </svg>
          <ul>
            <li>
              <strong>Room orders:</strong> one QR code covers the property. Guests enter their room
              number and check-in PIN, which stops working at check-out. Five wrong PINs lock that room
              for 15 minutes; reception can unlock it from the booking.
            </li>
            <li>
              <strong>Table orders:</strong> no PIN. They wait in the queue until the kitchen accepts
              them, so a prank order costs a tap, not a dish.
            </li>
          </ul>
        </div>
      </div>

      <div className="food-prefs__foot">
        {saved && <span className="food-prefs__saved">Saved</span>}
        <button type="button" className="btn-accent" onClick={handleSave} disabled={saving}>
          {saving ? 'Saving…' : 'Save settings'}
        </button>
      </div>
    </div>
  );
}
