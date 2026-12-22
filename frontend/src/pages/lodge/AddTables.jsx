import { useState } from 'react';
import { apiPost, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { invalidateCache } from '../../lib/dataCache';

// Add one table by name, or a numbered run (T1 to T10), from the floor itself.
export default function AddTables({ isBar, onAdded, onClose }) {
  const token = getSession()?.token;
  const [many, setMany] = useState(false);
  const [form, setForm] = useState({ label: '', prefix: isBar ? 'B' : 'T', from: '', to: '', seats: '4' });
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const field = (key) => ({ value: form[key], onChange: (e) => setForm((f) => ({ ...f, [key]: e.target.value })) });

  const save = async (e) => {
    e.preventDefault();
    setBusy(true);
    setError('');
    const seats = form.seats ? Number(form.seats) : null;
    try {
      const q = isBar ? '?area=BAR' : '';
      if (many) await apiPost(`/tables/bulk${q}`, { prefix: form.prefix, rangeStart: Number(form.from), rangeEnd: Number(form.to), seats }, { token });
      else await apiPost(`/tables${q}`, { label: form.label, seats }, { token });
      invalidateCache(`/tables${q}`);
      invalidateCache('/tables:active');
      await onAdded();
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not add the table.');
      setBusy(false);
    }
  };

  return (
    <form className="floorview__add" onSubmit={save} aria-label="Add tables">
      <div className="bar-seg" role="group" aria-label="How many">
        <button type="button" aria-pressed={!many} onClick={() => setMany(false)}>One table</button>
        <button type="button" aria-pressed={many} onClick={() => setMany(true)}>Several</button>
      </div>
      {many ? (
        <>
          <label>Starts with<input maxLength={20} {...field('prefix')} /></label>
          <label>From number<input type="number" min="0" required {...field('from')} /></label>
          <label>To number<input type="number" min="0" required {...field('to')} /></label>
        </>
      ) : (
        <label>Table name<input required autoFocus placeholder={isBar ? 'B1' : 'T1'} {...field('label')} /></label>
      )}
      <label>Seats<input type="number" min="1" {...field('seats')} /></label>
      <button type="submit" className="bar-btn bar-btn--primary" disabled={busy}>{busy ? 'Adding…' : 'Add'}</button>
      <button type="button" className="bar-btn" onClick={onClose}>Cancel</button>
      {error && <p role="alert">{error}</p>}
    </form>
  );
}
