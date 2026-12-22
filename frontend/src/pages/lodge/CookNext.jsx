import { kitchenPlan } from './kitchenPlan';

// The cook's "what now" list above the kitchen queue. One button per dish: Start
// if any of its orders is still waiting, otherwise Ready.
export default function CookNext({ orders, now, lateMinutes, whereOf, busy, onStart, onReady }) {
  const { cook, later } = kitchenPlan(orders, now, lateMinutes, whereOf);
  if (!cook.length && !later.length) return null;

  return (
    <section className="cooknext" aria-label="Cook next">
      <h3 className="orders-group__title">Cook next</h3>
      <ol className="cooknext__list">
        {cook.map((e) => {
          const waiting = e.lines.filter((l) => l.status === 'QUEUED');
          return (
            <li key={e.key} className={`cooknext__row${e.late ? ' cooknext__row--late' : ''}`}>
              <span className="cooknext__qty">{e.qty}×</span>
              <span className="cooknext__dish">
                <b>{e.name}</b>
                <small>{e.lines.map((l) => `${l.where} (${l.qty})`).join(' · ')}</small>
                {e.note && <small className="cooknext__note">Note: {e.note}</small>}
              </span>
              <span className="cooknext__time">{e.minutes} min{e.late && ' · Late'}</span>
              <button
                type="button"
                className="kds__btn kds__btn--main"
                disabled={busy}
                onClick={() => (waiting.length ? onStart(waiting) : onReady(e.lines))}
              >
                {waiting.length ? 'Start' : 'Ready'}
              </button>
            </li>
          );
        })}
      </ol>
      {later.length > 0 && <p className="cooknext__later">After these: {later.map((e) => `${e.qty}× ${e.name}`).join(', ')}</p>}
    </section>
  );
}
