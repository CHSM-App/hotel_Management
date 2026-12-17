// A booking made on an online platform and typed in at the desk: the form's
// "Booked through" block and what stands in for the rate quote. A null `ota` is
// a direct booking.
import { channelInfo, OTA_PLATFORMS } from './otaChannels';
import { emptyOta } from './otaForm';
import { formatPrice } from './priceFormat';

const MEAL_PLANS = [['EP', 'Room only (EP)'], ['CP', 'With breakfast (CP)'], ['MAP', 'Breakfast and one meal (MAP)'], ['AP', 'All meals (AP)']];

export function OtaCard({ ota, required, editing, onChange, fieldErr }) {
  const other = ota && (ota.other || (ota.channel && !OTA_PLATFORMS.includes(ota.channel)));
  const set = (patch) => onChange({ ...ota, ...patch });
  const pick = (value) => {
    if (!value) return onChange(required ? emptyOta() : null);
    onChange({ ...(ota ?? emptyOta()), other: value === 'other', channel: value === 'other' ? '' : value });
  };
  const input = (id, label, key, props) => (
    <div className="field">
      <label htmlFor={id}>{label}</label>
      <input id={id} value={ota[key] ?? ''} onChange={(e) => set({ [key]: e.target.value })} {...props} />
      {fieldErr(id)}
    </div>
  );

  return (
    <>
      <div className="field-row">
        <div className="field">
          <label htmlFor="otaPlatform">Booked through</label>
          <select id="otaPlatform" value={!ota ? '' : other ? 'other' : ota.channel} onChange={(e) => pick(e.target.value)}>
            <option value="">{required ? 'Choose the platform' : 'Direct (Front desk)'}</option>
            {OTA_PLATFORMS.map((key) => <option key={key} value={key}>{channelInfo(key).name}</option>)}
            <option value="other">Other platform</option>
          </select>
          {fieldErr('otaPlatform')}
        </div>
        {other && input('otaOther', 'Platform name', 'channel', { maxLength: 50 })}
      </div>
      {ota && (
        <>
          <div className="field-row">
            {input('otaBookingId', 'Platform booking ID', 'externalBookingId', { maxLength: 100 })}
            {input('otaAmount', 'Amount the guest pays, GST included', 'amount', { type: 'number', min: 0, step: '0.01', inputMode: 'decimal' })}
          </div>
          <div className="toggle-group" role="group" aria-label="How the guest pays">
            <button type="button" aria-pressed={!ota.pah} onClick={() => set({ pah: false })}>Paid online</button>
            <button type="button" aria-pressed={ota.pah} onClick={() => set({ pah: true })}>Pay at hotel</button>
          </div>
          <div className="field-row">
            {input('otaCommission', 'Platform commission (optional)', 'commission', { type: 'number', min: 0, step: '0.01', inputMode: 'decimal' })}
            <div className="field">
              <label htmlFor="otaMeals">Meals (optional)</label>
              <select id="otaMeals" value={ota.mealPlan ?? ''} onChange={(e) => set({ mealPlan: e.target.value || undefined })}>
                <option value="">Not stated</option>
                {MEAL_PLANS.map(([value, label]) => <option key={value} value={value}>{label}</option>)}
              </select>
            </div>
          </div>
          {editing && (
            <p className="bookings-panel__hint">Changing the dates keeps each night’s price; change the amount to set a new total.</p>
          )}
        </>
      )}
    </>
  );
}

export function OtaSummary({ ota, advance }) {
  const total = Number(ota.amount) || 0;
  const rows = ota.pah
    ? [['Advance taken', advance], ['Balance due at hotel', Math.max(0, total - advance)]]
    : [['Paid online to the platform', total], ['Balance due at hotel', 0]];
  return (
    <div className="sim-result">
      {rows.map(([label, amount]) => (
        <div className="sim-result__line" key={label}>
          <span>{label}</span>
          <span>{formatPrice(amount)}</span>
        </div>
      ))}
      <div className="sim-result__total">
        <span>Platform amount</span>
        <span>{formatPrice(total)}</span>
      </div>
    </div>
  );
}
