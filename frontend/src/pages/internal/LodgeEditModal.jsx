import { useMemo, useRef, useState } from 'react';
import { apiPatch, ApiError } from '../../lib/api';
import { WA_MESSAGES } from '../lodge/WhatsAppSettingsPanel';
import { getSession } from '../../lib/auth';
import LocationPicker from '../../components/LocationPicker';
import { validateCoordinates } from '../../lib/coordinates';
import { FEATURES, SIDEBAR_GROUP_ORDER, featuresForCapabilities } from '../../lib/propertyProfile';
import '../auth/AuthLayout.css';
import './LodgeRegistration.css';
import './LodgeEditModal.css';

// Same three add-ons and same copy as the registration form's Feature access
// step (LodgeRegistration.jsx) — one property's wording for these, not two.
const ADDONS = [
  { key: 'hasEvents', feature: FEATURES.find((f) => f.key === 'events') },
  { key: 'hasAssets', feature: FEATURES.find((f) => f.key === 'assets') },
  { key: 'hasExpenses', feature: FEATURES.find((f) => f.key === 'expenses') },
  // Sold from the rooms side, so only offered while the property has rooms.
  { key: 'hasOtherServices', feature: FEATURES.find((f) => f.key === 'otherServices'), needsRooms: true },
  // Rooms or event venues: either gives these two something to look after.
  { key: 'hasHousekeeping', feature: FEATURES.find((f) => f.key === 'housekeeping'), needsRooms: true, orEvents: true },
  { key: 'hasLaundry', feature: FEATURES.find((f) => f.key === 'laundry'), needsRooms: true, orEvents: true },
  { key: 'hasBar', feature: FEATURES.find((f) => f.key === 'barMenu') },
  { key: 'hasLedgers', feature: { title: 'Ledgers & accounts', description: 'Double-entry books: sales, customers, advances, OTA, staff, expenses, suppliers, taxes, cash and bank, trial balance and profit & loss.' } },
];

const GSTIN_PATTERN = /^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$/;

const CHECKIN_MODES = [
  { value: 'HOUR_24', label: '24-hour cycle (from check-in time)' },
  { value: 'NIGHT_BASED', label: 'Night-based (fixed checkout time)' },
  { value: 'CYCLE', label: 'Fixed cycle (check-in / checkout times, whole nights)' },
  { value: 'HYBRID', label: 'Hybrid (early arrival gets 24 hours, later arrival fixed checkout)' },
];

// Support correcting a property after onboarding. Everything the registration
// form asked for can be put right here, plus the owner login's own name,
// phone and email — the desk often has those wrong until the owner actually
// signs in and fixes their profile, and until then there was no way to
// correct it without asking the owner to do it themselves. The password
// stays with the owner; that's the login's credential, not its contact
// details.
//
// The row arrives in the API's snake_case and is posted back in the camelCase
// the schema reads, so the mapping is done once on the way in and once on the
// way out rather than leaking either shape into the inputs. `owner` is the
// OWNER-role row from getLodgeDetail's `staff` list — those three fields live
// on dbo.users, not on the lodge row, so they don't come from `lodge` itself.
function formFromLodge(lodge, owner) {
  return {
    lodgeName: lodge.name ?? '',
    slug: lodge.slug ?? '',
    bookingCode: lodge.booking_code ?? '',
    phone: lodge.phone ?? '',
    whatsappNumber: lodge.whatsapp_number ?? '',
    address: lodge.address ?? '',
    lodgeNameMr: lodge.name_mr ?? '',
    addressMr: lodge.address_mr ?? '',
    city: lodge.city ?? '',
    state: lodge.state ?? '',
    latitude: lodge.latitude == null ? '' : String(lodge.latitude),
    longitude: lodge.longitude == null ? '' : String(lodge.longitude),
    checkinMode: lodge.checkin_mode ?? 'HOUR_24',
    isGstRegistered: !!lodge.is_gst_registered,
    gstin: lodge.gstin ?? '',
    isSpecifiedPremises: !!lodge.is_specified_premises,
    hasRooms: !!lodge.has_rooms,
    servesFood: !!lodge.serves_food,
    foodRoomService: !!lodge.food_room_service,
    foodTableService: !!lodge.food_table_service,
    hasEvents: !!lodge.has_events,
    hasAssets: !!lodge.has_assets,
    hasExpenses: !!lodge.has_expenses,
    hasOtherServices: !!lodge.has_other_services,
    hasHousekeeping: !!lodge.has_housekeeping,
    hasLaundry: !!lodge.has_laundry,
    hasBar: !!lodge.has_bar,
    hasLedgers: !!lodge.has_ledgers,
    canEditBilledStays: !!lodge.can_edit_billed_stays,
    canAddPastBookings: !!lodge.can_add_past_bookings,
    // dbo.lodge_settings switches; the defaults match a lodge with no row.
    settings: {
      waAutoBooking: lodge.settings?.waAutoBooking ?? true,
      waAutoWalkin: lodge.settings?.waAutoWalkin ?? true,
      waAutoCancel: lodge.settings?.waAutoCancel ?? true,
      waAutoBill: lodge.settings?.waAutoBill ?? true,
      waAutoReceipt: lodge.settings?.waAutoReceipt ?? false,
      aiIdScan: lodge.settings?.aiIdScan ?? false,
      aiScanBalance: lodge.settings?.aiScanRemaining ?? 0,
      channelManager: lodge.settings?.channelManager ?? false,
    },
    // The property's Aiosell hotel code (online bookings). Only shown while the switch is on.
    aiosellHotelCode: lodge.aiosellHotelCode ?? '',
    isActive: !!lodge.is_active,
    showLogoOnReceipt: !!lodge.show_logo_on_receipt,
    ownerName: owner?.name ?? '',
    ownerPhone: owner?.phone ?? '',
    ownerEmail: owner?.email ?? '',
  };
}

function Check({ id, label, note, checked, onChange, disabled }) {
  return (
    <div className="checkbox-field">
      <input id={id} type="checkbox" checked={checked} onChange={onChange} disabled={disabled} />
      <div>
        <label htmlFor={id}>{label}</label>
        {note && <span className="checkbox-field__note">{note}</span>}
      </div>
    </div>
  );
}

export default function LodgeEditModal({ lodge, owner, stats, onSaved, onClose }) {
  const token = getSession()?.token;
  const [form, setForm] = useState(() => formFromLodge(lodge, owner));
  const [error, setError] = useState('');
  const [fieldError, setFieldError] = useState(null);
  const [saving, setSaving] = useState(false);
  // Four sections deep, so a failure caught on Save has to bring itself into
  // view rather than rely on already being on screen — same pattern the
  // lodge-side forms use (see forms.css's failOn/reportFormError).
  const errorRef = useRef(null);
  const reportError = (message) => {
    setError(message);
    setFieldError(null);
    requestAnimationFrame(() => {
      errorRef.current?.scrollIntoView({ block: 'center', behavior: 'smooth' });
    });
  };
  // Field-only: the message goes under the box that caused it, and must not
  // also land in the banner above — that rendered the same line twice.
  const failOn = (id, message) => {
    setFieldError({ id, message });
    const el = document.getElementById(id);
    if (!el) return;
    el.focus({ preventScroll: true });
    el.scrollIntoView({ block: 'center', behavior: 'smooth' });
  };
  const fieldErr = (id) =>
    id && fieldError?.id === id ? <p className="field__error">{fieldError.message}</p> : null;
  const invalid = (id) => Boolean(id) && fieldError?.id === id;

  const update = (key) => (e) => {
    const value = e.target.type === 'checkbox' ? e.target.checked : e.target.value;
    setForm((f) => ({ ...f, [key]: value }));
  };

  const updateSetting = (key) => (e) => {
    const checked = e.target.checked;
    setForm((f) => ({ ...f, settings: { ...f.settings, [key]: checked } }));
  };

  // Turning rooms off on a property with bookings would strand them behind a
  // hidden section — the same warning the registration form gives, enforced
  // here where it can actually happen.
  const roomsLocked = lodge.has_rooms && (stats?.bookings ?? 0) > 0;

  // Same summary rail as the registration form's aside — reads straight off
  // the live flags instead of a propertyType, since edit exposes those flags
  // directly rather than a locked-in type.
  const includedFeatures = useMemo(() => featuresForCapabilities(form), [form]);
  const includedKeys = new Set(includedFeatures.map((f) => f.key));
  const excludedFeatures = FEATURES.filter((f) => !includedKeys.has(f.key));
  const includedGroups = SIDEBAR_GROUP_ORDER.map((group) => ({
    group,
    features: includedFeatures.filter((f) => f.group === group),
  })).filter((g) => g.features.length > 0);

  const handleSubmit = async (e) => {
    e.preventDefault();
    setError('');
    setFieldError(null);
    if (!form.lodgeName.trim()) {
      failOn('edit-name', 'Enter the property name.');
      return;
    }
    if (!form.slug.trim()) {
      failOn('edit-slug', 'Enter a slug.');
      return;
    }
    if (!/^[A-Z]{3,4}$/.test(form.bookingCode.trim().toUpperCase())) {
      failOn('edit-bookingCode', 'Enter a booking code of 3 or 4 letters.');
      return;
    }
    if (form.isGstRegistered && !form.gstin.trim()) {
      failOn('edit-gstin', 'Enter the GSTIN, or turn off GST registration.');
      return;
    }
    if (form.gstin.trim() && !GSTIN_PATTERN.test(form.gstin.trim().toUpperCase())) {
      failOn('edit-gstin', 'Enter a valid 15-character GSTIN.');
      return;
    }
    if (owner && !form.ownerName.trim()) {
      failOn('edit-owner-name', 'Enter the owner\'s name.');
      return;
    }
    if (owner && !form.ownerPhone.trim()) {
      failOn('edit-owner-phone', "Enter the owner's phone number.");
      return;
    }
    const coords = validateCoordinates(form);
    if (!coords.ok) {
      failOn('edit-location-lat', coords.message);
      return;
    }
    setSaving(true);
    try {
      const payload = {
        ...form,
        // null clears a pin that was there before.
        latitude: coords.latitude,
        longitude: coords.longitude,
        // Hidden controls are cleared rather than left stale, as on registration.
        foodRoomService: form.servesFood && form.hasRooms ? form.foodRoomService : false,
        foodTableService: form.servesFood ? form.foodTableService : false,
        isSpecifiedPremises: form.hasRooms && form.servesFood ? form.isSpecifiedPremises : false,
        hasOtherServices: form.hasRooms ? form.hasOtherServices : false,
        hasHousekeeping: form.hasRooms || form.hasEvents ? form.hasHousekeeping : false,
        hasLaundry: form.hasRooms || form.hasEvents ? form.hasLaundry : false,
        gstin: form.isGstRegistered ? form.gstin : '',
        settings: { ...form.settings, aiScanBalance: Math.max(0, Math.floor(Number(form.settings.aiScanBalance) || 0)) },
      };
      // No OWNER login exists on this property yet (possible right after a
      // registration that skipped it) — omit rather than send blanks the
      // schema would reject, since there's no login here to update anyway.
      if (!owner) {
        delete payload.ownerName;
        delete payload.ownerPhone;
        delete payload.ownerEmail;
      }
      const detail = await apiPatch(`/internal/lodges/${lodge.id}`, payload, { token });
      onSaved(detail);
    } catch (err) {
      if (err instanceof ApiError && err.field && document.getElementById(err.field)) {
        failOn(err.field, err.message);
      } else {
        reportError(err instanceof ApiError ? err.message : 'Could not save these changes.');
      }
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="lodge-edit__backdrop" onClick={saving ? undefined : onClose}>
      <form
        className="lodge-edit reg-shell"
        onClick={(e) => e.stopPropagation()}
        onSubmit={handleSubmit}
        noValidate
      >
        <div className="lodge-edit__head">
          <h2>Edit {lodge.name}</h2>
          <button type="button" className="lodge-edit__close" onClick={onClose} disabled={saving} aria-label="Close">
            ×
          </button>
        </div>

        <div className="lodge-edit__body">
        {error && (
          <div ref={errorRef} className="form-banner form-banner--error form-banner--flash">
            {error}
          </div>
        )}

        {/* Same summary as the registration form's sticky aside, run as a
            card at the top instead of a side rail — this modal isn't wide
            enough for two columns without cramping the fields next to it. */}
        <div className="reg-summary">
          <div className="reg-summary__head">
            <span className="reg-summary__eyebrow">This property has</span>
            <span className="reg-summary__count">{includedFeatures.length} sections</span>
          </div>
          {includedGroups.map(({ group, features }) => (
            <div className="reg-summary__group" key={group}>
              <div className="reg-summary__group-name">{group}</div>
              <ul className="reg-summary__list">
                {features.map((f) => (
                  <li key={f.key}>
                    <strong>{f.title}</strong>
                    <span>{f.description}</span>
                  </li>
                ))}
              </ul>
            </div>
          ))}
          {excludedFeatures.length > 0 && (
            <div className="reg-summary__excluded">
              <div className="reg-summary__group-name">Hidden for this property</div>
              {excludedFeatures.map((f) => f.title).join(' · ')}
            </div>
          )}
        </div>

        <section className="reg-card">
          <div className="reg-card__head">
            <span className="reg-step">1</span>
            <div>
              <h2 className="reg-card__title">Property &amp; contact</h2>
              <p className="reg-card__hint">The name and slug appear on their public page and on every bill.</p>
            </div>
          </div>
          <div className="field-row">
            <div className="field">
              <label htmlFor="edit-name">Name</label>
              <input
                id="edit-name"
                aria-invalid={invalid('edit-name')}
                value={form.lodgeName}
                onChange={update('lodgeName')}
              />
              {fieldErr('edit-name')}
            </div>
            <div className="field">
              <label htmlFor="edit-slug">Slug</label>
              <input
                id="edit-slug"
                aria-invalid={invalid('edit-slug')}
                value={form.slug}
                onChange={update('slug')}
              />
              {fieldErr('edit-slug')}
            </div>
            <div className="field">
              <label htmlFor="edit-bookingCode">Booking code</label>
              <input
                id="edit-bookingCode"
                aria-invalid={invalid('edit-bookingCode')}
                value={form.bookingCode}
                maxLength={4}
                onChange={(e) =>
                  setForm((f) => ({ ...f, bookingCode: e.target.value.toUpperCase().replace(/[^A-Z]/g, '') }))
                }
              />
              <p className="reg-card__hint">Starts every booking number. Locked once the first booking is taken.</p>
              {fieldErr('edit-bookingCode')}
            </div>
          </div>
          <div className="field-row">
            <div className="field">
              <label htmlFor="edit-phone">Phone</label>
              <input id="edit-phone" value={form.phone} onChange={update('phone')} />
            </div>
            <div className="field">
              <label htmlFor="edit-wa">WhatsApp number</label>
              <input id="edit-wa" value={form.whatsappNumber} onChange={update('whatsappNumber')} />
            </div>
          </div>
          <div className="field">
            <label htmlFor="edit-address">Address</label>
            <input id="edit-address" value={form.address} onChange={update('address')} />
          </div>
          <div className="field-row">
            <div className="field">
              <label htmlFor="edit-city">City</label>
              <input id="edit-city" value={form.city} onChange={update('city')} />
            </div>
            <div className="field">
              <label htmlFor="edit-state">State</label>
              <input id="edit-state" value={form.state} onChange={update('state')} />
            </div>
          </div>
          <div className="field">
            <label htmlFor="edit-location-lat">Map location</label>
            <LocationPicker
              idPrefix="edit-location"
              latitude={form.latitude}
              longitude={form.longitude}
              onChange={(pos) => setForm((f) => ({ ...f, ...pos }))}
              disabled={saving}
            />
          </div>
          <div className="field-row">
            <div className="field">
              <label htmlFor="edit-name-mr">Name in Marathi (bill masthead)</label>
              <input id="edit-name-mr" value={form.lodgeNameMr} onChange={update('lodgeNameMr')} />
            </div>
            <div className="field">
              <label htmlFor="edit-address-mr">Address in Marathi</label>
              <input id="edit-address-mr" value={form.addressMr} onChange={update('addressMr')} />
            </div>
          </div>
        </section>

        <section className="reg-card">
          <div className="reg-card__head">
            <span className="reg-step">2</span>
            <div>
              <h2 className="reg-card__title">What the property is</h2>
              <p className="reg-card__hint">Turning a section off hides it from the owner's dashboard; it doesn't delete anything already there.</p>
            </div>
          </div>
          <Check
            id="edit-hasRooms"
            label="Lets rooms"
            note={roomsLocked ? 'Fixed: this property already has bookings.' : 'Bookings, tape chart, rates and the guest register.'}
            checked={form.hasRooms}
            onChange={update('hasRooms')}
            disabled={roomsLocked}
          />
          <Check
            id="edit-servesFood"
            label="Serves food"
            note="Menu, QR ordering and the kitchen queue."
            checked={form.servesFood}
            onChange={update('servesFood')}
          />
          {form.servesFood && (
            <div className="lodge-edit__indent">
              {form.hasRooms && (
                <Check
                  id="edit-foodRoomService"
                  label="Guests can order to their rooms"
                  checked={form.foodRoomService}
                  onChange={update('foodRoomService')}
                />
              )}
              <Check
                id="edit-foodTableService"
                label="Diners can order at tables"
                checked={form.foodTableService}
                onChange={update('foodTableService')}
              />
            </div>
          )}
        </section>

        {/* Feature access — same three add-on switches and copy as the
            registration form's step 3, restyled here rather than rebuilt. */}
        <section className="reg-card">
          <div className="reg-card__head">
            <span className="reg-step">3</span>
            <div>
              <h2 className="reg-card__title">Feature access</h2>
              <p className="reg-card__hint">Every tab the owner's dashboard can show, and who controls it.</p>
            </div>
          </div>
          <div className="reg-access-group">
            <div className="reg-access-list">
              {ADDONS.map(({ key, feature, needsRooms, orEvents }) => {
                const blocked = needsRooms && !form.hasRooms && !(orEvents && form.hasEvents);
                return (
                <label key={key} className="reg-access-row reg-access-row--toggle">
                  <div className="reg-access-row__text">
                    <span className="reg-access-row__title">{feature.title}</span>
                    <span className="reg-access-row__desc">
                      {feature.description}
                      {blocked && (orEvents ? ' Needs rooms or events.' : ' Needs rooms.')}
                    </span>
                  </div>
                  <span className="reg-switch">
                    <input
                      type="checkbox"
                      checked={form[key] && !blocked}
                      disabled={blocked}
                      onChange={update(key)}
                    />
                    <span className="reg-switch__track"><span className="reg-switch__thumb" /></span>
                  </span>
                </label>
                );
              })}
            </div>
          </div>
        </section>

        <section className="reg-card">
          <div className="reg-card__head">
            <span className="reg-step">4</span>
            <div>
              <h2 className="reg-card__title">Billing &amp; GST</h2>
              <p className="reg-card__hint">These set the tax defaults every document this account issues is built from.</p>
            </div>
          </div>
          {form.hasRooms && (
            <div className="field">
              <label htmlFor="edit-checkin">Check-in cycle</label>
              <select id="edit-checkin" value={form.checkinMode} onChange={update('checkinMode')}>
                {CHECKIN_MODES.map((m) => (
                  <option key={m.value} value={m.value}>
                    {m.label}
                  </option>
                ))}
              </select>
            </div>
          )}
          <Check
            id="edit-gst"
            label="GST registered"
            note="Decides whether tax invoices and bills of supply exist at all. Bills already issued keep their document type."
            checked={form.isGstRegistered}
            onChange={update('isGstRegistered')}
          />
          {form.isGstRegistered && (
            <div className="field">
              <label htmlFor="edit-gstin">GSTIN</label>
              <input
                id="edit-gstin"
                aria-invalid={invalid('edit-gstin')}
                value={form.gstin}
                onChange={update('gstin')}
                placeholder="27ABCDE1234F1Z5"
              />
              {fieldErr('edit-gstin')}
            </div>
          )}
          {form.hasRooms && form.servesFood && (
            <Check
              id="edit-specified"
              label="Specified premises"
              note="Taxes food at 18% with ITC instead of 5% without. Confirm with their CA."
              checked={form.isSpecifiedPremises}
              onChange={update('isSpecifiedPremises')}
            />
          )}
        </section>

        <section className="reg-card">
          <div className="reg-card__head">
            <span className="reg-step">5</span>
            <div>
              <h2 className="reg-card__title">Account</h2>
            </div>
          </div>
          <Check
            id="edit-active"
            label="Active"
            note="An inactive property keeps its data but its logins are turned away."
            checked={form.isActive}
            onChange={update('isActive')}
          />
          <Check
            id="edit-billed-edit"
            label="Allow editing checked-out bookings"
            note="Lets this property correct the dates of a stay after it is billed. The invoice keeps its number and is updated to match, with a reason recorded."
            checked={form.canEditBilledStays}
            onChange={update('canEditBilledStays')}
          />
          <Check
            id="edit-past-bookings"
            label="Allow adding past bookings"
            note="Lets this property record a stay it missed, with the real check-in and check-out times and payments. The invoice takes the next invoice number and is dated the check-out day."
            checked={form.canAddPastBookings}
            onChange={update('canAddPastBookings')}
          />
          <Check
            id="edit-ai-id-scan"
            label="AI ID scan on the booking form"
            note="Lets staff photograph guest ID cards and fill the guest details automatically. Each photo read is a paid Claude API call (capped per month), so switch it on only for properties that should have it."
            checked={form.settings.aiIdScan}
            onChange={updateSetting('aiIdScan')}
          />
          {form.settings.aiIdScan && (
            <div className="field">
              <label htmlFor="edit-ai-scan-credits">AI scan credit balance (Claude tokens)</label>
              <input
                id="edit-ai-scan-credits"
                type="number"
                min="0"
                step="1000"
                value={form.settings.aiScanBalance}
                onChange={(e) => setForm((f) => ({ ...f, settings: { ...f.settings, aiScanBalance: e.target.value } }))}
              />
              <small>
                Enter the balance the hotel should have left. Used so far:{' '}
                {(lodge.settings?.aiScanUsed ?? 0).toLocaleString()} tokens. Scans stop at 0.
              </small>
            </div>
          )}
          <Check
            id="edit-channel-manager"
            label="Online bookings (Aiosell)"
            note="Bookings from Booking.com, MakeMyTrip, Agoda and other sites arrive in the property automatically, and its free rooms and prices are sent back. Switch it on only for properties that have signed up with Aiosell; the tab stays hidden from the owner until then."
            checked={form.settings.channelManager}
            onChange={updateSetting('channelManager')}
          />
          {form.settings.channelManager && (
            <div className="field">
              <label htmlFor="edit-aiosell-hotel-code">Aiosell hotel code</label>
              <input
                id="edit-aiosell-hotel-code"
                value={form.aiosellHotelCode}
                onChange={(e) => setForm((f) => ({ ...f, aiosellHotelCode: e.target.value }))}
              />
              <small>The code Aiosell gave this property. Every booking they send carries it. Only you can change it.</small>
            </div>
          )}
          {WA_MESSAGES.map(({ key, title, note }) => (
            <Check
              key={key}
              id={`edit-${key}`}
              label={`WhatsApp auto-send: ${title}`}
              note={note}
              checked={form.settings[key]}
              onChange={updateSetting(key)}
            />
          ))}
          {lodge.logo_path && (
            <Check
              id="edit-show-logo"
              label="Show the logo on printed bills"
              note="Prints in the masthead above the hotel name. Upload or change the logo itself from the property page."
              checked={form.showLogoOnReceipt}
              onChange={update('showLogoOnReceipt')}
            />
          )}
          {owner ? (
            <div className="field-row">
              <div className="field">
                <label htmlFor="edit-owner-name">Owner name</label>
                <input
                  id="edit-owner-name"
                  aria-invalid={invalid('edit-owner-name')}
                  value={form.ownerName}
                  onChange={update('ownerName')}
                />
                {fieldErr('edit-owner-name')}
              </div>
              <div className="field">
                <label htmlFor="edit-owner-phone">Owner phone</label>
                <input
                  id="edit-owner-phone"
                  aria-invalid={invalid('edit-owner-phone')}
                  value={form.ownerPhone}
                  onChange={update('ownerPhone')}
                />
                {fieldErr('edit-owner-phone')}
              </div>
              <div className="field">
                <label htmlFor="edit-owner-email">Owner email</label>
                <input
                  id="edit-owner-email"
                  type="email"
                  aria-invalid={invalid('edit-owner-email')}
                  value={form.ownerEmail}
                  onChange={update('ownerEmail')}
                  placeholder="owner@lodge.com"
                />
                <p className="reg-card__hint">These three are the owner's own login details. Their password stays theirs to change.</p>
                {fieldErr('edit-owner-email')}
              </div>
            </div>
          ) : (
            <p className="reg-card__hint">This property has no owner login yet.</p>
          )}
        </section>
        </div>

        <div className="lodge-edit__actions">
          <button type="button" className="btn-view" onClick={onClose} disabled={saving}>
            Cancel
          </button>
          <button type="submit" className="btn-accent" disabled={saving}>
            {saving ? 'Saving…' : 'Save changes'}
          </button>
        </div>
      </form>
    </div>
  );
}
