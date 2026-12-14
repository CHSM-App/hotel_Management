// Check-in and check-out as two fields sharing one calendar: the first day
// tapped is the arrival, the second the departure. Two months side by side, one on a phone.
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
  onChange,
}) {
  const [open, setOpen] = useState(null); // 'in' | 'out'
  const [month, setMonth] = useState('');
  const [hover, setHover] = useState('');
  // An arrival was just tapped and its departure not yet chosen.
  const [fresh, setFresh] = useState(false);
  const root = useRef(null);
  const pop = useRef(null);

  useEffect(() => {
    if (!open) return undefined;
    pop.current?.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    const away = (e) => !root.current?.contains(e.target) && setOpen(null);
    document.addEventListener('pointerdown', away);
    return () => document.removeEventListener('pointerdown', away);
  }, [open]);

  const openAt = (which) => {
    setHover('');
    setFresh(false);
    setMonth((checkIn || today()).slice(0, 7));
    setOpen(which);
  };

  const earliestOut = outMin || (checkIn ? shift(checkIn, 1) : '');
  const blocked = (day) => {
    if (max && day > max) return true;
    if (lockIn) return day < earliestOut;
    if (open === 'out' && checkIn && day > checkIn) return day < earliestOut;
    return Boolean((min && day < min) || (max && day >= max));
  };

  // While the departure is being chosen, the stay follows the pointer. After a
  // fresh arrival nothing is drawn until then; otherwise the departure on file.
  const end = open !== 'out' ? checkOut : checkIn && hover > checkIn ? hover : fresh ? '' : checkOut;

  const pick = (day) => {
    setHover('');
    if (!lockIn && (open === 'in' || !checkIn || day <= checkIn)) {
      const nights = keepLength && checkIn && checkOut > checkIn ? Math.round((at(checkOut) - at(checkIn)) / 864e5) : 1;
      let out = checkOut > day ? checkOut : shift(day, nights);
      if (max && out > max) out = max;
      onChange(day, out);
      setFresh(true);
      setOpen('out');
    } else {
      onChange(checkIn, day);
      setOpen(null);
    }
  };

  const box = (which, id, label, value, off, invalid, after, error) => (
    <div className="field">
      <label htmlFor={id}>
        {label}
        {required && <Req />}
      </label>
      <div className="booking-form__date-time">
        <input
          id={id}
          className={`stay-dates__box${open === which ? ' is-open' : ''}`}
          readOnly
          value={show(value)}
          placeholder="Choose a date"
          disabled={off}
          aria-invalid={invalid}
          aria-haspopup="dialog"
          aria-expanded={open === which}
          onClick={() => openAt(which)}
          onKeyDown={(e) => {
            if (e.key !== 'Enter' && e.key !== ' ') return;
            e.preventDefault();
            e.stopPropagation();
            openAt(which);
          }}
        />
        {after}
      </div>
      {error}
    </div>
  );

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
              day === checkIn && 'is-start',
              day === checkIn && !(end > checkIn) && 'is-alone',
              day === end && 'is-end',
              checkIn && day > checkIn && day < end && 'is-between',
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
      {box('in', ids[0], 'Check-in', checkIn, disabled || lockIn, invalidIn, inAfter, inError)}
      {box('out', ids[1], 'Check-out', checkOut, disabled, invalidOut, outAfter, outError)}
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
          <p className="stay-dates__hint">{open === 'in' && !lockIn ? 'Choose the check-in date' : 'Choose the check-out date'}</p>
        </div>
      )}
    </div>
  );
}
