import { useRef, useState } from 'react';
import './FloorPlan.css';

const clamp = (v) => Math.max(0, Math.min(100, Math.round(v)));
// A table never placed yet sits in rows of four (they fit a phone), so the plan is usable from day one.
const spot = (t, i) => (t.x == null || t.y == null ? { x: (i % 4) * 33, y: Math.min(100, Math.floor(i / 4) * 25) } : { x: t.x, y: t.y });

// Tables where they stand in the room. With onMove they can be dragged (or nudged
// with the arrow keys); with onPick a tap chooses one.
export default function FloorPlan({ tables, onMove, onPick, selected, info }) {
  const room = useRef(null);
  const [drag, setDrag] = useState(null);

  const at = (e) => {
    const box = room.current.getBoundingClientRect();
    const el = e.currentTarget;
    return {
      x: clamp((100 * (e.clientX - box.left - el.offsetWidth / 2)) / (box.width - el.offsetWidth)),
      y: clamp((100 * (e.clientY - box.top - el.offsetHeight / 2)) / (box.height - el.offsetHeight)),
    };
  };
  const down = (e) => {
    if (!onMove) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    setDrag({ id: null, startX: e.clientX, startY: e.clientY });
  };
  const move = (table) => (e) => {
    if (!drag) return;
    // A small wobble on a tap is not a move.
    if (drag.id == null && Math.hypot(e.clientX - drag.startX, e.clientY - drag.startY) < 6) return;
    setDrag({ ...drag, id: table.id, ...at(e) });
  };
  const up = (table) => () => {
    if (drag?.id === table.id) onMove(table, { x: drag.x, y: drag.y });
    setDrag(null);
  };
  const key = (table, pos) => (e) => {
    const step = { ArrowLeft: [-2, 0], ArrowRight: [2, 0], ArrowUp: [0, -2], ArrowDown: [0, 2] }[e.key];
    if (!onMove || !step) return;
    e.preventDefault();
    onMove(table, { x: clamp(pos.x + step[0]), y: clamp(pos.y + step[1]) });
  };

  return (
    <div className={`floor${onMove ? ' floor--edit' : ''}`} ref={room} role="group" aria-label="Floor plan">
      {tables.map((t, i) => {
        const pos = drag?.id === t.id ? drag : spot(t, i);
        const state = info?.(t);
        return (
          <button
            key={t.id}
            type="button"
            className={`floor__table${state ? ` floor__table--${state.state}` : ''}${String(selected) === String(t.id) ? ' floor__table--on' : ''}`}
            style={{ left: `${pos.x}%`, top: `${pos.y}%`, transform: `translate(-${pos.x}%, -${pos.y}%)` }}
            aria-pressed={onPick ? String(selected) === String(t.id) : undefined}
            onClick={() => onPick?.(t)}
            onPointerDown={down}
            onPointerMove={move(t)}
            onPointerUp={up(t)}
            onPointerCancel={() => setDrag(null)}
            onKeyDown={key(t, pos)}
          >
            <b>{t.label}</b>
            {state ? <small>{state.text}</small> : t.seats ? <small>{t.seats} seats</small> : null}
            {state?.sub && <small>{state.sub}</small>}
            {state?.badge && <span className="floor__badge">{state.badge}</span>}
          </button>
        );
      })}
    </div>
  );
}
