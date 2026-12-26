import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import './FloorPlan.css';

// Positions are percentages of one fixed "base room", so tables stay put whatever the window
// or side column does; a narrower view scrolls. Past 100 the room grows right and down. MAX
// matches the backend's positionSchema.
const MAX = 400;
const ROOM_W = 960;
const ROOM_H = 560;
const PAD = 30; // room around the edge tables for their chairs and time tags
const clamp = (v) => Math.max(0, Math.min(MAX, v));
const clampZoom = (z) => Math.max(0.4, Math.min(3, z));


// Tables snap to a square grid whose cell is half a table wide. Two tables keep at least
// GAP cells between their corners, across or down, which leaves half a table of clear floor.
const GAP = 3;

// The grid for this room: the cell in pixels, the percentage one cell is each way, and the
// last column and row a saved position can reach.
const gridFor = ({ w, h, tw, th }) => {
  const cell = tw / 2;
  const sx = (100 * cell) / (w - tw);
  const sy = (100 * cell) / (h - th);
  return { sx, sy, cols: Math.floor(MAX / sx), rows: Math.floor(MAX / sy) };
};
const block = (taken, { c, r }) => {
  for (let i = 1 - GAP; i < GAP; i += 1) for (let j = 1 - GAP; j < GAP; j += 1) taken.add(`${c + i},${r + j}`);
};
// The free cell nearest to (c, r).
const freeCell = (c, r, taken, { cols, rows }) => {
  let best = { c: 0, r: 0 };
  let near = Infinity;
  for (let j = 0; j <= rows; j += 1) {
    for (let i = 0; i <= cols; i += 1) {
      const far = Math.hypot(i - c, j - r);
      if (far < near && !taken.has(`${i},${j}`)) {
        best = { c: i, r: j };
        near = far;
      }
    }
  }
  return best;
};

// Which cell each table is drawn in. Saved places snap to the grid without crowding each
// other, and a table never placed stands in rows, in list order.
const layout = (tables, grid) => {
  const taken = new Set();
  const spots = [];
  const put = (i, c, r) => {
    spots[i] = freeCell(c, r, taken, grid);
    block(taken, spots[i]);
  };
  tables.forEach((t, i) => {
    if (t.x != null && t.y != null) put(i, t.x / grid.sx, t.y / grid.sy);
  });
  const perRow = Math.floor(100 / grid.sx / GAP) + 1;
  tables.forEach((t, i) => {
    // By its place in the list, so moving one table never shuffles the others along.
    if (!spots[i]) put(i, (i % perRow) * GAP, Math.floor(i / perRow) * GAP);
  });
  return spots;
};

// How this floor was last looked at: zoom and scroll position.
const lastView = (key) => {
  try {
    return (key && JSON.parse(localStorage.getItem(key))) || {};
  } catch {
    return {};
  }
};

// Tables where they stand in the room. The room scrolls both ways and zooms. With onMove the
// tables can be dragged (or nudged with the arrow keys); with onPick a tap chooses one.
// Both can be given: a tap picks, a drag moves. With `remember` the zoom and scroll position
// are kept for the next visit, under that name.
export default function FloorPlan({ tables, onMove, onPick, selected, info, remember }) {
  const storeKey = remember ? `floor.view.${remember}` : null;
  const [saved] = useState(() => lastView(storeKey));
  const restored = useRef(false);
  const view = useRef(null);
  const room = useRef(null);
  const [drag, setDrag] = useState(null);
  const [base, setBase] = useState({ w: ROOM_W, h: ROOM_H, tw: 84, th: 66 });
  const [zoom, setZoom] = useState(() => clampZoom(Number(saved.z) || 1));
  const zoomNow = useRef(zoom);
  const anchor = useRef(null); // the room point to keep under the cursor after a zoom
  const pan = useRef(null);
  const hold = useRef(null); // the table under the pointer: where it was grabbed, and where the pointer is now
  const dragged = useRef(false); // the click that ends a drag is not a pick

  useEffect(() => {
    const el = view.current;
    // The table size is CSS's to say (--tw, --th); the grid is worked out from it.
    const size = (name) => parseFloat(getComputedStyle(el).getPropertyValue(name));
    setBase({ w: ROOM_W, h: ROOM_H, tw: size('--tw'), th: size('--th'), measured: true });
  }, []);

  // Zoom, keeping whatever is at (clientX, clientY), or the middle of the view, where it is.
  const zoomTo = useCallback((next, clientX, clientY) => {
    const el = view.current;
    const box = el.getBoundingClientRect();
    const cx = clientX == null ? el.clientWidth / 2 : clientX - box.left;
    const cy = clientY == null ? el.clientHeight / 2 : clientY - box.top;
    const from = zoomNow.current;
    const to = clampZoom(next);
    if (to === from) return;
    anchor.current = { x: (el.scrollLeft + cx) / from, y: (el.scrollTop + cy) / from, cx, cy };
    zoomNow.current = to;
    setZoom(to);
  }, []);

  useLayoutEffect(() => {
    const a = anchor.current;
    if (!a) return;
    view.current.scrollLeft = a.x * zoom - a.cx;
    view.current.scrollTop = a.y * zoom - a.cy;
    anchor.current = null;
  }, [zoom]);

  const save = useCallback(() => {
    // Not before the old position is back, or the fresh floor would overwrite it.
    if (!storeKey || !restored.current) return;
    try {
      localStorage.setItem(storeKey, JSON.stringify({ z: zoomNow.current, x: view.current.scrollLeft, y: view.current.scrollTop }));
    } catch {
      /* private mode: the view just isn't kept */
    }
  }, [storeKey]);

  // Back to where it was left, once the room has its real size.
  useLayoutEffect(() => {
    if (restored.current || !base.measured) return;
    view.current.scrollLeft = saved.x || 0;
    view.current.scrollTop = saved.y || 0;
    restored.current = true;
  }, [base, saved]);
  useEffect(save, [zoom, save]);

  // Trackpad pinch (Ctrl+wheel) and two fingers. Added by hand: React's own listeners are
  // passive, so they could not stop the browser zooming the whole page instead.
  useEffect(() => {
    const el = view.current;
    let pinch = null;
    const spread = ([a, b]) => Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY);
    const wheel = (e) => {
      if (!e.ctrlKey) return;
      e.preventDefault();
      zoomTo(zoomNow.current * Math.exp(-e.deltaY * 0.004), e.clientX, e.clientY);
    };
    const start = (e) => {
      if (e.touches.length !== 2) return;
      pinch = { spread: spread(e.touches), zoom: zoomNow.current };
      setDrag(null);
    };
    const move = (e) => {
      if (!pinch || e.touches.length !== 2) return;
      e.preventDefault();
      const [a, b] = e.touches;
      zoomTo((pinch.zoom * spread(e.touches)) / pinch.spread, (a.clientX + b.clientX) / 2, (a.clientY + b.clientY) / 2);
    };
    const end = () => {
      pinch = null;
    };
    el.addEventListener('wheel', wheel, { passive: false });
    el.addEventListener('touchstart', start, { passive: true });
    el.addEventListener('touchmove', move, { passive: false });
    el.addEventListener('touchend', end);
    el.addEventListener('touchcancel', end);
    return () => {
      el.removeEventListener('wheel', wheel);
      el.removeEventListener('touchstart', start);
      el.removeEventListener('touchmove', move);
      el.removeEventListener('touchend', end);
      el.removeEventListener('touchcancel', end);
    };
  }, [zoomTo]);

  const fit = () => {
    const el = view.current;
    const box = room.current.getBoundingClientRect();
    zoomNow.current = clampZoom(Math.min(1, (el.clientWidth * zoom) / box.width, (el.clientHeight * zoom) / box.height));
    setZoom(zoomNow.current);
    el.scrollTo(0, 0);
  };

  // A mouse drags the empty floor around; touch already scrolls it natively.
  const panStart = (e) => {
    if (e.target !== room.current || e.pointerType !== 'mouse' || e.button !== 0) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    pan.current = { x: e.clientX + view.current.scrollLeft, y: e.clientY + view.current.scrollTop };
  };
  const panMove = (e) => {
    if (!pan.current) return;
    view.current.scrollLeft = pan.current.x - e.clientX;
    view.current.scrollTop = pan.current.y - e.clientY;
  };
  const panEnd = () => {
    pan.current = null;
  };

  // Screen pixels back to a percentage. Everything measured here is already zoomed, and the
  // table stays under the pointer by the same spot it was picked up at.
  const at = () => {
    const h = hold.current;
    const box = room.current.getBoundingClientRect();
    return {
      x: clamp((100 * (h.x - h.dx - box.left - PAD * zoomNow.current)) / (base.w * zoomNow.current - h.w)),
      y: clamp((100 * (h.y - h.dy - box.top - PAD * zoomNow.current)) / (base.h * zoomNow.current - h.h)),
    };
  };
  const grid = gridFor(base);
  const cells = layout(tables, grid);
  const percent = ({ c, r }) => ({ x: c * grid.sx, y: r * grid.sy });
  const spots = cells.map(percent);
  // Where a table let go at (x, y) lands: the nearest cell clear of every other table.
  const snap = (table, { x, y }) => {
    const taken = new Set();
    cells.forEach((cell, i) => tables[i].id !== table.id && block(taken, cell));
    const p = percent(freeCell(x / grid.sx, y / grid.sy, taken, grid));
    return { x: Math.round(p.x), y: Math.round(p.y) }; // the server keeps whole numbers
  };
  // Tables never placed (or crowded out of their place) are drawn wherever there is room, so
  // they would shift when another one moves. Their spots are saved first.
  const drop = (table, to) => {
    tables.forEach((t, i) => {
      const p = { x: Math.round(spots[i].x), y: Math.round(spots[i].y) };
      if (t.id !== table.id && (t.x !== p.x || t.y !== p.y)) onMove(t, p);
    });
    onMove(table, to);
  };
  const down = (e) => {
    dragged.current = false;
    if (!onMove) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    const el = e.currentTarget.getBoundingClientRect();
    hold.current = { dx: e.clientX - el.left, dy: e.clientY - el.top, w: el.width, h: el.height, x: e.clientX, y: e.clientY };
    setDrag({ id: null, startX: e.clientX, startY: e.clientY });
  };
  const move = (table) => (e) => {
    if (!drag) return;
    // A small wobble on a tap is not a move.
    if (drag.id == null && Math.hypot(e.clientX - drag.startX, e.clientY - drag.startY) < 6) return;
    Object.assign(hold.current, { x: e.clientX, y: e.clientY });
    setDrag({ ...drag, id: table.id, ...at() });
  };
  const up = (table) => () => {
    if (drag?.id === table.id) {
      dragged.current = true;
      drop(table, snap(table, drag)); // let go: into the nearest free cell
    }
    setDrag(null);
  };
  const key = (table, pos) => (e) => {
    const step = { ArrowLeft: [-grid.sx, 0], ArrowRight: [grid.sx, 0], ArrowUp: [0, -grid.sy], ArrowDown: [0, grid.sy] }[e.key];
    if (!onMove || !step) return;
    e.preventDefault();
    drop(table, snap(table, { x: clamp(pos.x + step[0]), y: clamp(pos.y + step[1]) }));
  };

  // Holding a table near an edge scrolls the floor under it, faster the closer to the edge.
  const dragging = drag?.id != null;
  const follow = useRef(null);
  useEffect(() => {
    follow.current = at;
  });
  useEffect(() => {
    if (!dragging) return undefined;
    const EDGE = 48;
    const push = (p, from, to) => (p < from + EDGE ? -Math.min(EDGE, from + EDGE - p) : p > to - EDGE ? Math.min(EDGE, p - to + EDGE) : 0) / 6;
    let frame = requestAnimationFrame(function step() {
      const el = view.current;
      const box = el.getBoundingClientRect();
      const left = el.scrollLeft;
      const top = el.scrollTop;
      el.scrollBy(push(hold.current.x, box.left, box.right), push(hold.current.y, box.top, box.bottom));
      if (el.scrollLeft !== left || el.scrollTop !== top) setDrag((d) => d && { ...d, ...follow.current() });
      frame = requestAnimationFrame(step);
    });
    return () => cancelAnimationFrame(frame);
  }, [dragging]);

  const placed = tables.map((t, i) => (drag?.id === t.id ? drag : spots[i]));
  // The room reaches the furthest table; while one is being dragged there is half a room spare to drop it in.
  const reach = (axis) => Math.min(MAX, Math.max(100, ...placed.map((p) => p[axis])) + (drag?.id != null ? 50 : 0)) / 100;
  const span = (ratio, size, table) => `calc(${ratio} * (${size}px - var(${table})) + var(${table}) + ${2 * PAD}px)`;

  return (
    <div className="floor-wrap">
      <div
        className={`floor${onMove ? ' floor--edit' : ''}`}
        ref={view}
        role="group"
        aria-label="Floor plan"
        onScroll={save}
        onPointerDown={panStart}
        onPointerMove={panMove}
        onPointerUp={panEnd}
        onPointerCancel={panEnd}
      >
        <div className="floor__room" ref={room} style={{ width: span(reach('x'), base.w, '--tw'), height: span(reach('y'), base.h, '--th'), zoom }}>
          {tables.map((t, i) => {
            const pos = placed[i];
            const state = info?.(t);
            return (
              <button
                key={t.id}
                type="button"
                className={`floor__table${state ? ` floor__table--${state.state}` : ''}${String(selected) === String(t.id) ? ' floor__table--on' : ''}${dragging && drag.id === t.id ? ' floor__table--drag' : ''}`}
                style={{ left: `calc(${PAD}px + ${pos.x / 100} * (${base.w}px - var(--tw)))`, top: `calc(${PAD}px + ${pos.y / 100} * (${base.h}px - var(--th)))` }}
                aria-pressed={onPick ? String(selected) === String(t.id) : undefined}
                onClick={() => {
                  if (!dragged.current) onPick?.(t);
                  dragged.current = false;
                }}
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
      </div>
      <div className="floor__zoom" role="group" aria-label="Zoom">
        <button type="button" onClick={() => zoomTo(zoom / 1.25)} aria-label="Zoom out">−</button>
        <output>{Math.round(zoom * 100)}%</output>
        <button type="button" onClick={() => zoomTo(zoom * 1.25)} aria-label="Zoom in">+</button>
        <button type="button" onClick={fit}>Fit</button>
      </div>
    </div>
  );
}
