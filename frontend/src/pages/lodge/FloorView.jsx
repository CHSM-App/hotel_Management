import { useCallback, useEffect, useRef, useState } from 'react';
import { apiGet, apiPatch, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatPrice } from './priceFormat';
import FloorPlan from './FloorPlan';
import AddTables from './AddTables';
import { HoldTray } from './CancelLog';
import TableOrders from './TableOrders';
import { loadOpenOrders } from './floorData';
import './Bar.css';
import './OrdersPanel.css';
import './FloorView.css';

const POLL_MS = 10000;
const minutesSince = (iso, now) => Math.max(0, Math.floor((now - new Date(iso).getTime()) / 60000));
// 45 min, 16h 19m, 7d 11h: an order left open for days shouldn't read as 10796 min.
const age = (min) => (min < 60 ? `${min} min` : min < 1440 ? `${Math.floor(min / 60)}h ${min % 60}m` : `${Math.floor(min / 1440)}d ${Math.floor((min % 1440) / 60)}h`);
// The floor: every table where it stands, coloured by what is happening there, with
// the chosen table, the hold tray and the kitchen beside it, all on one screen.
export default function FloorView({ lodge, permissions = [], side, onTake, onBarBill }) {
  const session = getSession();
  const token = session?.token;
  const isBar = side === 'bar';
  const can = (p) => permissions.includes(p);
  const manage = can('orders.manage');
  const [tables, setTables] = useState(null);
  const [orders, setOrders] = useState([]);
  const [error, setError] = useState('');
  const [picked, setPicked] = useState(null);
  const [adding, setAdding] = useState(false);
  const [now, setNow] = useState(() => Date.now());
  const chosen = useRef(null);
  // On a phone the details sit below the floor; bring them into view.
  useEffect(() => {
    if (picked != null) chosen.current?.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  }, [picked]);

  const load = useCallback(async () => {
    try {
      const [t, open] = await Promise.all([
        apiGet(isBar ? '/bar/targets' : '/tables', { token }),
        loadOpenOrders(isBar, manage, token),
      ]);
      setTables(t.tables.filter((x) => x.isActive !== false));
      setOrders(open);
      setNow(Date.now());
      setError('');
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not load the floor.');
    }
  }, [isBar, token, manage]);

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect
    load();
    const poll = setInterval(load, POLL_MS);
    return () => clearInterval(poll);
  }, [load]);

  const at = (id) => orders.filter((o) => String(o.tableId) === String(id));
  const info = (t) => {
    const list = at(t.id);
    if (!list.length) return { state: 'free', sub: 'Free' };
    const ready = list.reduce((n, o) => n + o.ready, 0);
    const cooking = list.some((o) => o.cooking > 0);
    const total = list.reduce((n, o) => n + o.subtotal, 0);
    const first = list.reduce((a, o) => (new Date(o.placed) < new Date(a) ? o.placed : a), list[0].placed);
    const state = ready ? 'ready' : cooking ? 'cooking' : 'bill';
    const word = { ready: `${ready} ready`, cooking: 'Cooking', bill: 'To bill' }[state];
    return { state, text: formatPrice(total), sub: word, badge: age(minutesSince(first, now)) };
  };

  const addButton = (can('food.manage') || can('bar.manage')) && (
    <button type="button" className="bar-btn" aria-expanded={adding} onClick={() => setAdding((v) => !v)}>+ Add tables</button>
  );
  const table = tables?.find((t) => String(t.id) === String(picked));
  // Tapping a table opens its order screen. A login that only bills sees the table here instead.
  const canTake = can(isBar ? 'bar.take' : 'orders.take');
  const open = (id) => (canTake ? onTake(id) : setPicked(id));

  const move = async (t, pos) => {
    setTables((current) => current.map((x) => (x.id === t.id ? { ...x, ...pos } : x)));
    try {
      await apiPatch(`/tables/${t.id}/position`, pos, { token });
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not save the table position.');
      load();
    }
  };

  // Only what needs eyes now: dishes ready to carry out, and dishes being cooked.
  // The waiting queue has its own tab.
  const live = orders
    .map((o) => ({
      o,
      lines: (isBar ? o.foodItems : o.items)
        .filter((i) => !i.deliveredAt && (i.readyAt || (isBar ? i.kitchenStatus : o.status) === 'PREPARING'))
        .sort((x, y) => Boolean(y.readyAt) - Boolean(x.readyAt)),
    }))
    .filter((x) => x.lines.length)
    .sort((x, y) => Boolean(y.lines[0].readyAt) - Boolean(x.lines[0].readyAt));
  const where = (o) => (o.tableLabel ? `Table ${o.tableLabel}` : o.roomNumber ? `Room ${o.roomNumber}` : o.isParcel ? 'Parcel' : 'Counter');

  const tray = <HoldTray key="tray" refresh={orders} onSettled={load} />;
  const chosenCard = table && (
    <section key="table" className="floorview__card floorview__card--on" aria-label="Chosen table" ref={chosen}>
      <div className="floorview__card-head">
        <h3>Table {table.label}</h3>
        <button type="button" className="floorview__close" onClick={() => setPicked(null)} aria-label="Close table">×</button>
      </div>
      <TableOrders key={table.id} lodge={lodge} permissions={permissions} isBar={isBar} tableId={table.id} label={table.label} onBarBill={onBarBill} />
    </section>
  );

  return (
    <div className="floorview">
      {error && <div className="bar-note bar-note--error" role="alert">{error}</div>}

      <div className="floorview__body">
        <div className="floorview__main">
          {adding && (
            <AddTables
              isBar={isBar}
              onClose={() => setAdding(false)}
              onAdded={async () => {
                await load();
                setAdding(false);
              }}
            />
          )}
          {tables && !tables.length && <p className="floorview__hint">No {isBar ? 'bar ' : ''}tables yet. {addButton || 'Ask the owner to add them.'}</p>}
          {!tables && !error && <div className="floorview__loading">Loading the floor…</div>}
          {tables?.length > 0 && (
            <div className="floorview__room">
              <FloorPlan remember={side} tables={tables} selected={picked} info={info} onPick={(t) => open(t.id)} onMove={can('food.manage') || can('bar.manage') ? move : undefined} />
              <div className="floorview__counter">
                <b>Counter</b>
                <span>
                  {addButton}
                  <button type="button" className="bar-btn" onClick={() => onTake(null)}>+ Takeaway</button>
                </span>
              </div>
            </div>
          )}
        </div>

        <aside className="floorview__side">
          {chosenCard ? [chosenCard, tray] : tray}
          {live.length > 0 && <section className="floorview__card" aria-label="Ready and cooking">
            <h3>Ready & cooking<span className="floorview__count">{live.length}</span></h3>
            {live.map(({ o, lines }) => (
              <div key={o.id} className="floorview__ticket">
                <div className="floorview__ticket-head">
                  <b>{where(o)} <small>#{o.orderNumber}</small></b>
                  <span className={`floorview__age${minutesSince(o.placed, now) >= 30 ? ' floorview__age--late' : ''}`}>{age(minutesSince(o.placed, now))}</span>
                </div>
                <ul>
                  {lines.map((i) => (
                    <li key={i.id}>
                      <b>{i.quantity}×</b>
                      <span>{i.name}</span>
                      <span className={`floorview__chip floorview__chip--${i.readyAt ? 'ready' : 'in-kitchen'}`}>{i.readyAt ? 'Ready' : 'Cooking'}</span>
                    </li>
                  ))}
                </ul>
              </div>
            ))}
          </section>}
        </aside>
      </div>

    </div>
  );
}
