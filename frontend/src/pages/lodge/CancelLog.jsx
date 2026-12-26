import { useCallback, useEffect, useState } from 'react';
import { apiGet, apiPost, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatPrice } from './priceFormat';
import './forms.css';
import './Bar.css';
import './CancelLog.css';

const OUTCOME = { REUSED: 'Given to another order', WASTED: 'Wasted', STAFF_MEAL: 'Staff meal', COMPLIMENTARY: 'Served free', NOT_MADE: 'Not made' };
const STAGE = { WAITING: 'not started', COOKING: 'being cooked', READY: 'cooked' };
const KIND = { CANCEL: 'Cancelled', RETURN: 'Returned', EDIT: 'Removed in edit' };

const todayIST = () => new Date(Date.now() + 5.5 * 3600000).toISOString().slice(0, 10);
const when = (iso) => new Date(iso).toLocaleString('en-IN', { day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' });

// Loads the record; `refresh` changing (the queue poll) loads it again.
function useCancels(from, to, refresh) {
  const token = getSession()?.token;
  const [entries, setEntries] = useState(null);
  const [error, setError] = useState('');
  const load = useCallback(async () => {
    try {
      const data = await apiGet(`/orders/cancels?from=${from}&to=${to}`, { token });
      setEntries(data.entries);
      setError('');
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not load cancelled dishes.');
    }
  }, [from, to, token]);
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect
    load();
  }, [load, refresh]);
  return { entries, error, setError, load };
}

// Dishes off an order whose food still exists. Each stays here until someone says
// what happened to it.
function Hold({ entries, error, load, setError, onSettled, hideEmpty = false }) {
  const token = getSession()?.token;
  const [busy, setBusy] = useState(null);
  const held = (entries ?? []).filter((e) => !e.outcome);
  const settle = async (entry, body) => {
    setBusy(entry.id);
    let failed = '';
    try {
      await apiPost(`/orders/cancels/${entry.id}/settle`, body, { token });
    } catch (err) {
      failed = err instanceof ApiError ? err.message : 'Could not save that.';
    }
    await load();
    if (failed) setError(failed);
    onSettled?.();
    setBusy(null);
  };

  if (hideEmpty && !error && !held.length) return null;

  return (
    <section className={`cancel-hold${held.length ? ' cancel-hold--waiting' : ''}`} aria-label="Hold tray">
      <h3 className="cancel-hold__title">
        Hold tray <span className="cancel-hold__count">{held.length}</span>
      </h3>
      {error && <p className="cancel-hold__empty cancel-hold__empty--error" role="alert">{error}</p>}
      {!error && !held.length && (
        <p className="cancel-hold__empty">
          {entries ? 'Nothing on hold. Cancelled dishes already cooking or ready wait here.' : 'Loading…'}
        </p>
      )}
      <ul className="cancel-hold__list">
        {held.map((e) => (
          <li key={e.id} className="cancel-hold__card">
            <b className="cancel-hold__dish">{e.quantity}× {e.name}</b>
            <small>
              {KIND[e.kind]} from {e.where} (#{e.orderNumber}) while {STAGE[e.stage]} · {e.cancelledBy} · {when(e.cancelledAt)}
              {e.reason && ` · ${e.reason}`}
            </small>
            <div className="cancel-hold__actions">
              {e.targets.map((t) => (
                <button key={t.itemId} type="button" className="bar-btn bar-btn--primary" disabled={busy === e.id} onClick={() => settle(e, { outcome: 'REUSED', orderId: t.orderId, itemId: t.itemId })}>
                  Give {t.quantity} to {t.where} (#{t.orderNumber})
                </button>
              ))}
              {['WASTED', 'STAFF_MEAL', 'COMPLIMENTARY'].map((outcome) => (
                <button key={outcome} type="button" className="bar-btn" disabled={busy === e.id} onClick={() => settle(e, { outcome })}>
                  {OUTCOME[outcome]}
                </button>
              ))}
            </div>
          </li>
        ))}
      </ul>
    </section>
  );
}

// The hold tray on its own, beside the floor: only there when something is waiting.
export function HoldTray({ refresh, onSettled }) {
  const today = todayIST();
  const { entries, error, setError, load } = useCancels(today, today, refresh);
  return <Hold entries={entries} error={error} load={load} setError={setError} onSettled={onSettled} hideEmpty />;
}

// The Cancelled tab: the hold tray, then for the owner who took what off and what
// became of it.
export default function CancelLog({ showHistory }) {
  const [from, setFrom] = useState(todayIST);
  const [to, setTo] = useState(todayIST);
  const { entries, error, setError, load } = useCancels(from, to, 0);

  const day = (iso) => new Date(new Date(iso).getTime() + 5.5 * 3600000).toISOString().slice(0, 10);
  const rows = (entries ?? []).filter((e) => day(e.cancelledAt) >= from && day(e.cancelledAt) <= to);
  const byPerson = new Map();
  for (const e of rows) {
    const p = byPerson.get(e.cancelledBy) || { qty: 0, amount: 0, wasted: 0 };
    p.qty += e.quantity;
    p.amount += e.amount;
    if (e.outcome === 'WASTED') p.wasted += e.amount;
    byPerson.set(e.cancelledBy, p);
  }

  return (
    <div>
      <Hold entries={entries} error={error} load={load} setError={setError} />
      {showHistory && (
        <>
          <div className="cancel-log__range">
            <label>From <input type="date" value={from} max={to} onChange={(e) => e.target.value && setFrom(e.target.value)} /></label>
            <label>To <input type="date" value={to} min={from} onChange={(e) => e.target.value && setTo(e.target.value)} /></label>
          </div>
          {entries && !rows.length && <p>No dishes were taken off orders in these dates.</p>}
          {rows.length > 0 && (
            <>
              <div className="cancel-log__scroll">
                <table className="cancel-log__table">
                  <thead>
                    <tr><th>Employee</th><th>Dishes</th><th>Value</th><th>Of which wasted</th></tr>
                  </thead>
                  <tbody>
                    {[...byPerson].map(([name, p]) => (
                      <tr key={name}><td>{name}</td><td>{p.qty}</td><td>{formatPrice(p.amount)}</td><td>{formatPrice(p.wasted)}</td></tr>
                    ))}
                  </tbody>
                </table>
              </div>
              <div className="cancel-log__scroll">
                <table className="cancel-log__table">
                  <thead>
                    <tr><th>When</th><th>Order</th><th>Dish</th><th>Value</th><th>Taken off by</th><th>How far</th><th>Reason</th><th>What happened</th></tr>
                  </thead>
                  <tbody>
                    {rows.map((e) => (
                      <tr key={e.id}>
                        <td>{when(e.cancelledAt)}</td>
                        <td>#{e.orderNumber} · {e.where}</td>
                        <td>{e.quantity}× {e.name}</td>
                        <td>{formatPrice(e.amount)}</td>
                        <td>{e.cancelledBy} <small>({KIND[e.kind]})</small></td>
                        <td>{STAGE[e.stage]}</td>
                        <td>{e.reason || '—'}</td>
                        <td>
                          {e.outcome ? OUTCOME[e.outcome] : <b>On hold</b>}
                          {e.outcomeOrder && ` #${e.outcomeOrder}`}
                          {e.settledBy && <small> by {e.settledBy}</small>}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </>
          )}
        </>
      )}
    </div>
  );
}
