import { useState } from 'react';
import { apiGet, ApiError } from '../../lib/api';

const KINDS = {
  EDIT: 'Edited',
  CANCEL: 'Cancelled',
  CHECK_IN: 'Checked in',
  CHECK_OUT: 'Checked out',
  OVERSTAY: 'Stay extended',
  ADVANCE: 'Advance payment',
  BILL: 'Bill issued',
  BILL_VOID: 'Bill voided',
};
const show = (v) => (v == null || v === '' ? '—' : String(v));
const when = (at) => new Date(at).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short' });

// Who changed this booking after it was created. Owner only; fetched when opened.
export default function BookingHistory({ bookingId, token }) {
  const [edits, setEdits] = useState(null);
  const [error, setError] = useState('');

  const load = (e) => {
    if (!e.currentTarget.open) return;
    setError('');
    apiGet(`/bookings/${bookingId}/edits`, { token })
      .then((r) => setEdits(r.edits))
      .catch((err) => setError(err instanceof ApiError ? err.message : 'Could not load the history.'));
  };

  return (
    <details className="booking-history" onToggle={load}>
      <summary>Edit history</summary>
      {error && <p className="bookings-panel__hint">{error}</p>}
      {!error && !edits && <p className="bookings-panel__hint">Loading…</p>}
      {!error && edits?.length === 0 && <p className="bookings-panel__hint">No changes since this booking was made.</p>}
      {!error && (
        <ul>
          {edits?.map((edit) => (
            <li key={edit.id}>
              <strong>{KINDS[edit.kind] ?? 'Edited'}</strong> by {edit.userName ?? 'Unknown user'}
              <small>
                {when(edit.at)}
                {edit.device ? ` · ${edit.device}` : ''}
              </small>
              {edit.changes.map((c, i) => (
                <div key={i}>
                  {c.field}: {c.from == null ? show(c.to) : `${show(c.from)} → ${show(c.to)}`}
                </div>
              ))}
            </li>
          ))}
        </ul>
      )}
    </details>
  );
}
