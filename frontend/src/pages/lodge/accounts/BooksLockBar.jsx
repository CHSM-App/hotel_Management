import { useEffect, useState } from 'react';
import ActionModal from '../../../components/ActionModal';
import { ApiError, apiGet, apiPut } from '../../../lib/api';
import { getSession } from '../../../lib/auth';
import { formatDay, isoDate, todayIso } from '../../../lib/accountsApi';

// "Books closed up to …", with the buttons to close a month or reopen them.
// Anyone who can open Accounts sees the date; only a login that can also see
// Profit & Loss may change it (the server enforces the same rule).
export default function BooksLockBar({ canSet, onChange }) {
  const token = getSession()?.token;
  const [until, setUntil] = useState(undefined); // undefined = not loaded; null = nothing closed
  const [dialog, setDialog] = useState(null); // 'close' | 'reopen'
  const [date, setDate] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    let ignore = false;
    apiGet('/accounts/lock', { token })
      .then((data) => !ignore && setUntil(data.lockedUntil ?? null))
      .catch(() => {});
    return () => {
      ignore = true;
    };
  }, [token]);

  const openClose = () => {
    const now = new Date();
    // The end of last month is what is normally closed.
    setDate(isoDate(new Date(now.getFullYear(), now.getMonth(), 0)));
    setError('');
    setDialog('close');
  };

  const save = async (next) => {
    setBusy(true);
    setError('');
    try {
      await apiPut('/accounts/lock', { lockedUntil: next }, { token });
      setUntil(next);
      setDialog(null);
      onChange?.();
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not change the books lock.');
    } finally {
      setBusy(false);
    }
  };

  if (until === undefined) return null;

  return (
    <>
      <div className="acc-lock">
        <span aria-hidden="true">{until ? '🔒' : '🔓'}</span>
        <span>{until ? `Books closed up to ${formatDay(until)}.` : 'No month is closed.'}</span>
        {canSet && (
          <>
            <button type="button" className="inv-linkbtn" onClick={openClose}>
              Close up to a date
            </button>
            {until && (
              <button
                type="button"
                className="inv-linkbtn"
                onClick={() => {
                  setError('');
                  setDialog('reopen');
                }}
              >
                Reopen
              </button>
            )}
          </>
        )}
      </div>

      <ActionModal
        open={dialog === 'close'}
        tone="warning"
        title="Close the books"
        message="Entries on or before this date can no longer be added, changed or cancelled."
        confirmLabel="Close books"
        busy={busy}
        error={error}
        onConfirm={() => (date ? save(date) : setError('Choose a date.'))}
        onCancel={() => setDialog(null)}
      >
        <div className="acc-form">
          <div className="field">
            <label htmlFor="lock-date">Close up to</label>
            <input id="lock-date" type="date" value={date} max={todayIso()} onChange={(e) => setDate(e.target.value)} />
          </div>
        </div>
      </ActionModal>

      <ActionModal
        open={dialog === 'reopen'}
        tone="warning"
        title="Reopen all closed months?"
        message="Entries in months already reported could then be changed."
        confirmLabel="Reopen"
        cancelLabel="Keep closed"
        busy={busy}
        error={error}
        onConfirm={() => save(null)}
        onCancel={() => setDialog(null)}
      />
    </>
  );
}
