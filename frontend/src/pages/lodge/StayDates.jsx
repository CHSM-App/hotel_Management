// Check-in and check-out as one field over one calendar: the first day tapped
// is the arrival, the second the departure, and the stay is drawn as the
// pointer moves. Two months side by side, one on a phone.
// Dates are 'YYYY-MM-DD' strings throughout, so they compare as text.
import { useEffect, useRef, useState } from 'react';
import Req from '../../components/RequiredMark';
import './StayDates.css';

const at = (iso) => new Date(`${iso}T00:00:00Z`);
const shift = (iso, days) => new Date(at(iso).getTime() + days * 864e5).toISOString().slice(0, 10);
const shiftMonth = (month, by) => {
  const d = at(`${month}-01`);
  d.setUTCMonth(d.getUTCMonth() + by);
  return d.toISOString().slice(0, 7);
};
const show = (iso) =>
  iso ? at(iso).toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' }) : '';
// 'Tue, 16 Dec' — the year only when it is not this one.
const brief = (iso) => {
  if (!iso) return '';
  const y = at(iso).getUTCFullYear() !== new Date().getFullYear();
  return at(iso).toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short', ...(y && { year: 'numeric' }), timeZone: 'UTC' });
};
const nightsBetween = (a, b) => Math.round((at(b) - at(a)) / 864e5);
const today = () => new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().slice(0, 10);

export default function StayDates({
  checkIn,
  checkOut,
  // Earliest arrival, latest departure and earliest departure; all optional.
  min,
  max,
  outMin,
  // The guest has arrived: only the departure can move.
  lockIn = false,
  // Moving the arrival past the departure keeps the number of nights; without
  // it the departure lands one night after the new arrival.
  keepLength = false,
  disabled = false,
  required = false,
  ids,
  invalidIn,
  invalidOut,
  // Shown beside each box (past-booking times) and under it (errors).
  inAfter,
  outAfter,
  inError,
  outError,
  // Another field sharing the row (the room), in the column beside the dates.
  aside,
  onChange,
}) {
  const [open, setOpen] = useState(null); // 'in' | 'out'
  const [month, setMonth] = useState('');
  const [hover, setHover] = useState('');
  // An arrival was just tapped and its departure not yet chosen.
  const [fresh, setFresh] = useState(false);
  const root = useRef(null);
  const pop = useRef(null);
  const boxRef = useRef(null);

  useEffect(() => {
    if (!open) return undefined;
    pop.current?.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    const away = (e) => !root.current?.contains(e.target) && setOpen(null);
    document.addEventListener('pointerdown', away);
    return () => document.removeEventListener('pointerdown', away);
  }, [open]);

  // With the arrival fixed (the guest is in), only the departure is asked for.
  const openAt = () => {
    setHover('');
    setFresh(false);
    setMonth((checkIn || today()).slice(0, 7));
    setOpen(lockIn ? 'out' : 'in');
  };

  const earliestOut = outMin || (checkIn ? shift(checkIn, 1) : '');
  const blocked = (day) => {
    if (max && day > max) return true;
    if (lockIn) return day < earliestOut;
    if (open === 'out' && checkIn && day > checkIn) return day < earliestOut;
    return Boolean((min && day < min) || (max && day >= max));
  };

  // What tapping `day` as an arrival would give as a departure.
  const departureFor = (day) => {
    const nights = keepLength && checkIn && checkOut > checkIn ? nightsBetween(checkIn, checkOut) : 1;
    const out = checkOut > day ? checkOut : shift(day, nights);
    return max && out > max ? max : out;
  };

  // Nothing follows the pointer until an arrival has been tapped: then, with
  // the departure being chosen, hovering a later day shows the stay ending
  // there. Before that the calendar only shows the stay on file. After a fresh
  // arrival nothing is drawn past it until a departure is hovered.
  const start = checkIn;
  const end = open !== 'out' ? checkOut : checkIn && hover > checkIn ? hover : fresh ? '' : checkOut;

  const pick = (day) => {
    setHover('');
    if (!lockIn && (open === 'in' || !checkIn || day <= checkIn)) {
      onChange(day, departureFor(day));
      setFresh(true);
      setOpen('out');
    } else {
      onChange(checkIn, day);
      setOpen(null);
    }
  };

  const summary = checkIn
    ? `${brief(checkIn)} → ${checkOut > checkIn ? `${brief(checkOut)} · ${nightsBetween(checkIn, checkOut)} night${nightsBetween(checkIn, checkOut) === 1 ? '' : 's'}` : 'Check-out'}`
    : '';

  const grid = (m) => {
    const first = at(`${m}-01`);
    const count = new Date(Date.UTC(first.getUTCFullYear(), first.getUTCMonth() + 1, 0)).getUTCDate();
    const lead = (first.getUTCDay() + 6) % 7; // weeks start on Monday
    return (
      <div className="stay-dates__month" key={m}>
        <strong>{first.toLocaleDateString('en-IN', { month: 'long', year: 'numeric', timeZone: 'UTC' })}</strong>
        <div className="stay-dates__grid">
          {['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].map((d) => (
            <small key={d}>{d}</small>
          ))}
          {Array.from({ length: lead }, (_, i) => <span key={`blank${i}`} />)}
          {Array.from({ length: count }, (_, i) => {
            const day = `${m}-${String(i + 1).padStart(2, '0')}`;
            const cls = [
              day === start && 'is-start',
              day === start && !(end > start) && 'is-alone',
              day === end && 'is-end',
              start && day > start && day < end && 'is-between',
              day === today() && 'is-today',
            ].filter(Boolean).join(' ');
            return (
              <span key={day} className={cls}>
                <button
                  type="button"
                  disabled={blocked(day)}
                  aria-label={show(day)}
                  onClick={() => pick(day)}
                  onMouseEnter={() => setHover(day)}
                  onFocus={() => setHover(day)}
                >
                  {i + 1}
                </button>
              </span>
            );
          })}
        </div>
      </div>
    );
  };

  return (
    <div
      ref={root}
      className="field-row stay-dates"
      onKeyDown={(e) => {
        if (e.key !== 'Escape' || !open) return;
        e.stopPropagation();
        setOpen(null);
      }}
    >
      <div className="field">
        <div className="booking-form__date-time">
          <div className="field stay-dates__col">
            <label htmlFor={ids[0]}>
              <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                <path d="M8 3v4M16 3v4M4 9h16M5 5h14a1 1 0 0 1 1 1v13a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z" />
              </svg>{' '}
              Check-in &ndash; Check-out
              {required && <Req />}
            </label>
            <input
              id={ids[0]}
              ref={boxRef}
              className={`stay-dates__box${open ? ' is-open' : ''}`}
              readOnly
              value={summary}
              placeholder="Choose check-in and check-out"
              disabled={disabled}
              aria-invalid={invalidIn || invalidOut}
              aria-haspopup="dialog"
              aria-expanded={Boolean(open)}
              onClick={openAt}
              onKeyDown={(e) => {
                if (e.key !== 'Enter' && e.key !== ' ') return;
                e.preventDefault();
                e.stopPropagation();
                openAt();
              }}
            />
          </div>
          {inAfter && (
            <div className="field stay-dates__col stay-dates__col--time">
              <label htmlFor={inAfter.props.id}>Check-in time</label>
              {inAfter}
            </div>
          )}
          {outAfter && (
            <div className="field stay-dates__col stay-dates__col--time">
              <label htmlFor={outAfter.props.id}>Check-out time</label>
              {outAfter}
            </div>
          )}
        </div>
        {/* The check-out id still resolves, so a message about it focuses the field. */}
        <span id={ids[1]} tabIndex={-1} className="stay-dates__sentinel" onFocus={() => boxRef.current?.focus()} />
        {inError}
        {outError}
      </div>
      {aside}
      {open && (
        <div
          className="stay-dates__pop"
          ref={pop}
          role="dialog"
          aria-label="Choose check-in and check-out"
          onMouseLeave={() => setHover('')}
        >
          <button
            type="button"
            className="stay-dates__nav"
            aria-label="Previous month"
            disabled={Boolean(min) && month <= min.slice(0, 7)}
            onClick={() => setMonth((m) => shiftMonth(m, -1))}
          >
            ‹
          </button>
          <button
            type="button"
            className="stay-dates__nav stay-dates__nav--next"
            aria-label="Next month"
            disabled={Boolean(max) && month >= max.slice(0, 7)}
            onClick={() => setMonth((m) => shiftMonth(m, 1))}
          >
            ›
          </button>
          {grid(month)}
          {grid(shiftMonth(month, 1))}
          <p className="stay-dates__hint">{open === 'in' && !lockIn ? 'Choose the check-in date' : 'Choose the check-out date'}
            {start && end > start && ` · ${nightsBetween(start, end)} night${nightsBetween(start, end) === 1 ? '' : 's'}`}</p>
        </div>
      )}
    </div>
  );
}
