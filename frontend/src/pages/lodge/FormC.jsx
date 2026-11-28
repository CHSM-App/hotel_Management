import { useEffect, useState } from 'react';
import { apiGet, apiPut, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import PageLoader from '../../components/PageLoader';
import { downloadFormCExcel, downloadFormCPdf } from './formCFile';
import './forms.css';
import './Billing.css';
import './chartSections.css';
import './stayDetails.css';
import './Bookings.css';

// Form C — particulars of foreign guests, reported to FRRO (indianfrro.gov.in) within 24h
// of check-in. Opened from the stay modal: tick "Foreign national" against each guest, fill
// the passport/visa/arrival details, save, then download the sheet to key into the portal.
// [field, label, type, required]. Grouped the way the portal's Form C reads: who, passport,
// visa, then the trip.
const GROUPS = [
  ['Identity', [
    ['nationality', 'Nationality', 'text', true],
    ['gender', 'Gender', 'select'],
    ['dateOfBirth', 'Date of birth', 'date'],
    ['homeAddress', 'Permanent address (home country)', 'text', false, true],
  ]],
  ['Passport', [
    ['passportNo', 'Passport no.', 'text', true],
    ['passportIssuePlace', 'Issued at', 'text'],
    ['passportIssueDate', 'Issue date', 'date'],
    ['passportExpiry', 'Expiry date', 'date'],
  ]],
  ['Visa', [
    ['visaNo', 'Visa no.', 'text'],
    ['visaType', 'Visa type', 'text', false, false, 'formc-visa-types'],
    ['visaIssuePlace', 'Issued at', 'text'],
    ['visaIssueDate', 'Issue date', 'date'],
    ['visaExpiry', 'Expiry date', 'date'],
  ]],
  ['Arrival in India', [
    ['arrivalDateIndia', 'Date of arrival', 'date'],
    ['arrivalPort', 'Port of arrival', 'text'],
    ['arrivedFrom', 'Arrived from', 'text'],
    ['nextDestination', 'Next destination', 'text'],
    ['purposeOfVisit', 'Purpose of visit', 'text', false, true, 'formc-purposes'],
  ]],
];

const VISA_TYPES = ['Tourist', 'e-Tourist', 'Business', 'Employment', 'Student', 'Medical', 'Conference', 'Transit'];
const PURPOSES = ['Tourism', 'Business', 'Employment', 'Study', 'Medical treatment', 'Visiting family or friends', 'Pilgrimage'];

// The passport / visa / arrival inputs for one foreign guest, shared by this window and the
// booking form so both capture exactly the same fields.
export function ForeignFields({ value, onChange }) {
  return (
    <div className="formc-fields">
      <datalist id="formc-visa-types">{VISA_TYPES.map((v) => <option key={v} value={v} />)}</datalist>
      <datalist id="formc-purposes">{PURPOSES.map((v) => <option key={v} value={v} />)}</datalist>
      {GROUPS.map(([title, fields]) => (
        <div key={title} className="formc-group">
          <div className="formc-group__title">{title}</div>
          <div className="field-row">
            {fields.map(([field, label, type, required, wide, list]) => (
              <div className="field" key={field} style={wide ? { gridColumn: '1 / -1' } : undefined}>
                <label>
                  {label}
                  {required && <span aria-hidden="true"> *</span>}
                  {type === 'select' ? (
                    <select value={value[field] ?? ''} onChange={(e) => onChange(field, e.target.value)}>
                      <option value="">Select</option>
                      <option value="Male">Male</option>
                      <option value="Female">Female</option>
                      <option value="Other">Other</option>
                    </select>
                  ) : (
                    <input
                      type={type}
                      list={list}
                      value={value[field] ?? ''}
                      onChange={(e) => onChange(field, type === 'text' && field === 'passportNo' ? e.target.value.toUpperCase() : e.target.value)}
                    />
                  )}
                </label>
              </div>
            ))}
          </div>
        </div>
      ))}
    </div>
  );
}

// One guest's tick-box and, once ticked, their fields. Used by this window and the booking form.
export function ForeignGuestCard({ name, value, hint, onToggle, onChange }) {
  return (
    <div className="booking-form__extra-room">
      <label className="formc-toggle">
        <input type="checkbox" checked={!!value} onChange={(e) => onToggle(e.target.checked)} />
        <span>
          <strong>{name}</strong> is a foreign national
          {hint && !value && <em className="formc-hint"> · {hint}</em>}
        </span>
      </label>
      {value && <ForeignFields value={value} onChange={onChange} />}
    </div>
  );
}

// key: 'primary' or the booking_guests id.
export default function FormC({ booking, onClose }) {
  const token = getSession()?.token;
  const people = [
    { key: 'primary', bookingGuestId: null, name: booking.guestName },
    ...(booking.guests ?? []).map((g) => ({ key: String(g.id), bookingGuestId: g.id, name: g.name })),
  ];
  const [data, setData] = useState(null); // { [key]: fields } for the guests ticked as foreign
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    apiGet(`/formc/bookings/${booking.id}`, { token })
      .then(({ guests }) =>
        setData(Object.fromEntries(guests.map((g) => [g.bookingGuestId == null ? 'primary' : String(g.bookingGuestId), g])))
      )
      .catch((err) => setError(err instanceof ApiError ? err.message : 'Could not load Form C.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [booking.id]);

  const set = (key, field, value) => setData((d) => ({ ...d, [key]: { ...d[key], [field]: value } }));
  const toggle = (key, on) =>
    setData((d) => {
      const next = { ...d };
      if (on) next[key] = next[key] ?? {};
      else delete next[key];
      return next;
    });

  const save = async () => {
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const guests = people
        .filter((p) => data[p.key])
        .map((p) => ({ ...data[p.key], bookingGuestId: p.bookingGuestId }));
      const res = await apiPut(`/formc/bookings/${booking.id}`, { guests }, { token });
      setData(Object.fromEntries(res.guests.map((g) => [g.bookingGuestId == null ? 'primary' : String(g.bookingGuestId), g])));
      setNotice('Saved.');
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not save Form C.');
    } finally {
      setBusy(false);
    }
  };

  const download = async (kind) => {
    setError('');
    try {
      const to = booking.checkOutDate || new Date().toISOString().slice(0, 10);
      const report = await apiGet(`/formc/report?fromDate=${booking.checkInDate}&toDate=${to >= booking.checkInDate ? to : booking.checkInDate}`, { token });
      const rows = report.rows.filter((r) => r.bookingNumber === booking.bookingNumber);
      await (kind === 'pdf' ? downloadFormCPdf : downloadFormCExcel)(rows, report.lodge);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not build the Form C sheet.');
    }
  };

  const savedCount = data ? Object.values(data).filter((g) => g.id).length : 0;

  return (
    <div className="glass-backdrop billing-panel__backdrop" onClick={onClose}>
      <div className="glass-panel billing-panel__modal stay-view" onClick={(e) => e.stopPropagation()}>
        <div className="billing-panel__detail-header">
          <h3>Form C · {booking.bookingNumber ?? `#${booking.id}`}</h3>
          <button type="button" className="bill-close" onClick={onClose} aria-label="Close">×</button>
        </div>
        <p className="bookings-panel__hint">Report foreign guests to FRRO within 24 hours of check-in.</p>
        {error && <div className="form-banner form-banner--error">{error}</div>}
        {notice && <div className="form-banner">{notice}</div>}
        {!data && !error && <PageLoader inline label="Loading" />}
        {data &&
          people.map((p) => (
            <ForeignGuestCard key={p.key} name={p.name} value={data[p.key]} onToggle={(on) => toggle(p.key, on)} onChange={(field, v) => set(p.key, field, v)} />
          ))}
        <div className="billing-panel__actions">
          <span className="stay-view__actions-spacer" />
          <button type="button" className="btn-secondary btn-close-red" onClick={onClose}>Close</button>
          <button type="button" className="btn-secondary" onClick={() => download('pdf')} disabled={!savedCount}>Download PDF</button>
          <button type="button" className="btn-secondary" onClick={() => download('xlsx')} disabled={!savedCount}>Download Excel</button>
          <button type="button" className="btn-accent" onClick={save} disabled={busy || !data}>{busy ? 'Saving…' : 'Save'}</button>
        </div>
      </div>
    </div>
  );
}
