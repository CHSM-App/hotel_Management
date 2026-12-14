import { useEffect, useRef, useState } from 'react';
import { ApiError, apiGet } from '../../../lib/api';
import { getSession } from '../../../lib/auth';
import { formatDay, formatDayLong } from '../../../lib/accountsApi';
import { formatPrice } from '../priceFormat';
import BarBillModal from '../BarBillModal';
import Billing from '../Billing';
import Bookings from '../Bookings';
import EventDetail from '../EventDetail';
import { Pill } from './AccountsKit';

const shownValue = (f) => (f.format === 'money' ? formatPrice(f.value) : f.format === 'date' ? formatDay(f.value) : f.value);

// Stroke icons for the cards and buttons, 24px grid.
const ICONS = {
  wallet: 'M3 7a2 2 0 012-2h12v4M3 7v10a2 2 0 002 2h15V9H5a2 2 0 01-2-2zm13 7h.01',
  bill: 'M6 3h12v18l-3-2-3 2-3-2-3 2V3zm3 5h6M9 12h6',
  bed: 'M3 19V6m0 8h18v5m0-5v-2a3 3 0 00-3-3h-7v5M7 12a2 2 0 100-4 2 2 0 000 4z',
  event: 'M5 5h14a2 2 0 012 2v12a2 2 0 01-2 2H5a2 2 0 01-2-2V7a2 2 0 012-2zm3-2v4m8-4v4M3 10h18',
  food: 'M7 3v7a2 2 0 004 0V3M9 12v9M17 21V3c-2 1-3 4-3 7h3',
  bar: 'M4 4h16l-8 9-8-9zm8 9v8m-4 0h8',
  close: 'M6 6l12 12M18 6L6 18',
  arrow: 'M5 12h14m-6-6l6 6-6 6',
};

const Icon = ({ name, size = 18 }) => (
  <svg viewBox="0 0 24 24" width={size} height={size} fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d={ICONS[name]} />
  </svg>
);

const iconFor = (title) => {
  const t = title.toLowerCase();
  if (t.includes('cancel') || t.includes('event')) return 'event';
  if (t.includes('booking')) return 'bed';
  if (t.includes('restaurant') || t === 'food') return 'food';
  if (t.includes('bar') || t === 'drinks') return 'bar';
  if (/bill|invoice|receipt|voucher/.test(t)) return 'bill';
  return 'wallet';
};
const LINK_ICON = { BOOKING: 'bed', EVENT: 'event', INVOICE: 'bill', BAR_BILL: 'bill' };

const initials = (name) => {
  const words = String(name || '').trim().split(/\s+/).filter(Boolean);
  return words.length ? (words[0][0] + (words.length > 1 ? words[words.length - 1][0] : '')).toUpperCase() : '?';
};

// One titled card. A stay or a function reads best as from → to, lines of an
// order as a small bill with its total.
function Card({ title, fields = [], items }) {
  const find = (label) => fields.find((f) => f.label === label);
  const [from, to] = find('Check-in') ? [find('Check-in'), find('Check-out')] : [find('From'), find('To')];
  const span = from && to;
  const nights = find('Nights')?.value;
  const rest = span ? fields.filter((f) => f !== from && f !== to && f.label !== 'Nights') : fields;
  return (
    <section className="acc-entry__card">
      <h4>
        <span className="acc-entry__icon"><Icon name={iconFor(title)} /></span>
        {title}
      </h4>
      {span && (
        <div className="acc-entry__span">
          <div>
            <small>{from.label}</small>
            <b>{shownValue(from)}</b>
          </div>
          <span>
            <Icon name="arrow" />
            {nights && `${nights} ${nights === '1' ? 'night' : 'nights'}`}
          </span>
          <div>
            <small>{to.label}</small>
            <b>{shownValue(to)}</b>
          </div>
        </div>
      )}
      {rest.length > 0 && (
        <dl className="acc-entry__grid">
          {rest.map((f) => (
            <div key={f.label}>
              <dt>{f.label}</dt>
              <dd>{shownValue(f)}</dd>
            </div>
          ))}
        </dl>
      )}
      {items && (
        <ul className="acc-entry__items">
          {items.map((it, j) => (
            <li key={j}>
              {it.qty != null && <span className="acc-entry__qty">{it.qty}×</span>}
              <span>{it.name}</span>
              <b>{formatPrice(it.amount)}</b>
            </li>
          ))}
          {items.length > 1 && (
            <li className="acc-entry__total">
              <span>Total</span>
              <b>{formatPrice(items.reduce((sum, it) => sum + it.amount, 0))}</b>
            </li>
          )}
        </ul>
      )}
    </section>
  );
}

// What is behind the entry, from the server: null while loading.
function useEntryDetail(entry) {
  const [detail, setDetail] = useState(null);
  const [error, setError] = useState('');
  const [attempt, setAttempt] = useState(0);
  const { sourceType, sourceId } = entry;

  useEffect(() => {
    if (!sourceType || sourceId == null) return undefined;
    let ignore = false;
    apiGet(`/accounts/entry?type=${sourceType}&id=${sourceId}`, { token: getSession()?.token })
      .then((res) => !ignore && setDetail(res))
      .catch((err) => !ignore && setError(err instanceof ApiError ? err.message : 'Could not load more details.'));
    return () => {
      ignore = true;
    };
  }, [sourceType, sourceId, attempt]);

  const retry = () => {
    setError('');
    setAttempt((n) => n + 1);
  };
  return { detail, error, retry, loading: Boolean(sourceType) && sourceId != null && !detail && !error };
}

// The pop-up of one ledger row: its figures at once, then the stay, order or
// bill behind it. `head` is what the ledger already knows; `onView` opens a full
// record over the ledger.
export default function EntryDetailModal({ entry, head, action, onView, onClose }) {
  const { detail, error, retry, loading } = useEntryDetail(entry);
  const panel = useRef(null);

  useEffect(() => {
    panel.current?.focus();
    const onKey = (e) => e.key === 'Escape' && onClose();
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onClose]);

  // A bill can be opened from the row itself, so the link survives a failed load.
  const billRow = (entry.sourceType === 'INVOICE' || entry.sourceType === 'BAR_BILL') && entry.sourceId != null;
  const links = detail ? detail.links : error && billRow ? [{ type: entry.sourceType, id: entry.sourceId, label: 'View bill' }] : [];

  return (
    <div className="glass-backdrop acc-entry__backdrop" onClick={onClose}>
      <div ref={panel} tabIndex={-1} role="dialog" aria-modal="true" aria-labelledby="acc-entry-title" className="glass-panel acc-entry" onClick={(e) => e.stopPropagation()}>
        <header className="acc-entry__head">
          <span className="acc-entry__avatar" aria-hidden="true">{initials(head.title)}</span>
          <div className="acc-entry__who">
            <h3 id="acc-entry-title">{head.title}</h3>
            <p>{[entry.docNo, formatDayLong(entry.date)].filter(Boolean).join(' · ')}</p>
          </div>
          <button type="button" className="acc-entry__close" aria-label="Close" onClick={onClose}>
            <Icon name="close" size={20} />
          </button>
          <div className="acc-entry__figure">
            <span className="acc-entry__amount">{head.amount}</span>
            <span className="acc-entry__tags">
              {head.pills.map(([tone, label]) => (
                <Pill key={label} tone={tone}>{label}</Pill>
              ))}
            </span>
          </div>
        </header>

        <div className="acc-entry__body">
          {head.rows.length > 0 && <Card title="Payment" fields={head.rows.map(([label, value]) => ({ label, value }))} />}
          {detail?.sections.map((s, i) => (
            <Card key={`${s.title}-${i}`} {...s} />
          ))}
          {loading && <p className="acc-entry__state">Loading details…</p>}
          {error && (
            <p className="acc-entry__state">
              {error}{' '}
              <button type="button" className="acc-entry__retry" onClick={retry}>Try again</button>
            </p>
          )}
        </div>

        {(links.length > 0 || action) && (
          <footer className="acc-entry__foot">
            {links.map((l, i) => (
              <button
                type="button"
                key={`${l.type}-${l.id}`}
                // The most specific record (last) is the solid one.
                className={`acc-entry__btn${i === links.length - 1 ? ' acc-entry__btn--solid' : ''}`}
                onClick={() => onView({ type: l.type, id: l.id })}
              >
                <Icon name={LINK_ICON[l.type]} />
                {l.label}
              </button>
            ))}
            {action && (
              <button type="button" className="acc-entry__btn acc-entry__btn--cta" onClick={() => { onClose(); action.run(); }}>
                {action.label}
              </button>
            )}
          </footer>
        )}
      </div>
    </div>
  );
}

// A full record, opened over the ledger with the screens the app already has.
export function FullView({ view, lodge, onClose, onBillStay, onBillEvent, onView }) {
  if (view.type === 'BOOKING') return <Bookings key={view.id} modalOnly openBookingId={view.id} onBillStay={onBillStay} onModalClose={onClose} />;
  if (view.type === 'INVOICE') return <Billing lodge={lodge} viewInvoiceId={view.id} modalOnly readOnly onClose={onClose} />;
  if (view.type === 'BAR_BILL') return <BarView key={view.id} id={view.id} onClose={onClose} />;
  return <EventView key={view.id} id={view.id} lodge={lodge} onClose={onClose} onBillEvent={onBillEvent} onView={onView} />;
}

function BarView({ id, onClose }) {
  const [bill, setBill] = useState(null);
  const [error, setError] = useState('');
  useEffect(() => {
    apiGet(`/bar/bills/${id}`, { token: getSession()?.token })
      .then(setBill)
      .catch((err) => setError(err instanceof ApiError ? err.message : 'Could not open the bill.'));
  }, [id]);
  if (bill) return <BarBillModal bill={bill} onClose={onClose} />;
  if (!error) return null;
  return (
    <div className="glass-backdrop acc-entry__backdrop" onClick={onClose}>
      <div className="glass-panel acc-entry acc-entry--note">
        {error} <button type="button" className="btn-secondary" onClick={onClose}>Close</button>
      </div>
    </div>
  );
}

function EventView({ id, lodge, onClose, onBillEvent, onView }) {
  const [setup, setSetup] = useState({ venues: [], addons: [] });
  useEffect(() => {
    const token = getSession()?.token;
    Promise.all([apiGet('/events/venues?includeInactive=true', { token }), apiGet('/events/addons?includeInactive=true', { token })])
      .then(([v, a]) => setSetup({ venues: v.venues || [], addons: a.addons || [] }))
      // The function still opens; only editing it needs these.
      .catch(() => {});
  }, []);
  return (
    <EventDetail
      eventId={id}
      lodge={lodge}
      venues={setup.venues}
      addons={setup.addons}
      onClose={onClose}
      onBillEvent={onBillEvent}
      onViewInvoice={(invoiceId) => onView({ type: 'INVOICE', id: invoiceId })}
    />
  );
}
