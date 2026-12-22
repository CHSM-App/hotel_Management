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
const todayIST = () => new Date(Date.now() + 5.5 * 3600000).toISOString().slice(0, 10);
const minutesSince = (iso, now) => Math.max(0, Math.floor((now - new Date(iso).getTime()) / 60000));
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
  const [entries, setEntries] = useState([]);
  const [error, setError] = useState('');
  const [picked, setPicked] = useState(null);
  const [arrange, setArrange] = useState(false);
  const [adding, setAdding] = useState(false);
  const [jump, setJump] = useState('');
  const [now, setNow] = useState(() => Date.now());
  const chosen = useRef(null);
  // On a phone the details sit below the floor; bring them into view.
  useEffect(() => {
    if (picked != null) chosen.current?.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  }, [picked]);

  const load = useCallback(async () => {
    try {
      const [t, open, log] = await Promise.all([
        apiGet(isBar ? '/bar/targets' : '/tables', { token }),
        loadOpenOrders(isBar, manage, token),
        isBar ? { entries: [] } : apiGet(`/orders/cancels?from=${todayIST()}&to=${todayIST()}`, { token }).catch(() => ({ entries: [] })),
      ]);
      setTables(t.tables.filter((x) => x.isActive !== false));
      setOrders(open);
      setEntries(log.entries);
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
    return { state, text: formatPrice(total), sub: word, badge: `${minutesSince(first, now)}m` };
  };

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

  const goTo = (e) => {
    e.preventDefault();
    const wanted = jump.trim().toLowerCase();
    const found = tables?.find((t) => [t.label.toLowerCase(), t.label.toLowerCase().replace(/^t/, '')].includes(wanted));
    if (!found) return;
    setJump('');
    open(found.id);
  };

  const counts = { free: 0, cooking: 0, ready: 0, bill: 0 };
  for (const t of tables ?? []) counts[info(t).state] += 1;
  const cancelled = entries.filter((e) => new Date(new Date(e.cancelledAt).getTime() + 5.5 * 3600000).toISOString().slice(0, 10) === todayIST());
  const inKitchen = orders.filter((o) => o.cooking > 0);
  const where = (o) => (o.tableLabel ? `Table ${o.tableLabel}` : o.roomNumber ? `Room ${o.roomNumber}` : o.isParcel ? 'Parcel' : 'Counter');

  const stats = [
    ['Busy tables', `${(tables?.length ?? 0) - counts.free} / ${tables?.length ?? 0}`],
    ['Ready to serve', orders.reduce((n, o) => n + o.ready, 0), orders.some((o) => o.ready) ? 'ready' : null],
    ['Still unpaid', formatPrice(orders.reduce((n, o) => n + o.subtotal, 0))],
    ...(!isBar ? [['On hold', entries.filter((e) => !e.outcome).length, entries.some((e) => !e.outcome) ? 'hold' : null]] : []),
    ...(!isBar && manage ? [['Cancelled today', `${cancelled.reduce((n, e) => n + e.quantity, 0)} · ${formatPrice(cancelled.reduce((n, e) => n + e.amount, 0))}`]] : []),
  ];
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
      <dl className="floorview__stats">
        {stats.map(([label, value, tone]) => (
          <div key={label} className={tone ? `floorview__stat--${tone}` : undefined}>
            <dt>{label}</dt>
            <dd>{value}</dd>
          </div>
        ))}
      </dl>
      {error && <div className="bar-note bar-note--error" role="alert">{error}</div>}

      <div className="floorview__body">
        <div className="floorview__main">
          <div className="floorview__tools">
            <form onSubmit={goTo}>
              <input value={jump} onChange={(e) => setJump(e.target.value)} placeholder="Table no. + Enter" aria-label="Go to table" />
            </form>
            <ul className="floorview__key" aria-label="Table colours">
              {[['free', 'Free'], ['cooking', 'Cooking'], ['ready', 'Ready'], ['bill', 'To bill']].map(([state, label]) => (
                <li key={state}><i className={`floorview__dot floorview__dot--${state}`} />{label} <b>{counts[state]}</b></li>
              ))}
            </ul>
            {(can('food.manage') || can('bar.manage')) && (
              <div className="floorview__manage">
                <button type="button" className="bar-btn" aria-expanded={adding} onClick={() => setAdding((v) => !v)}>
                  + Add tables
                </button>
                <button type="button" className="bar-btn" aria-pressed={arrange} disabled={!tables?.length} onClick={() => setArrange((v) => !v)}>
                  {arrange ? 'Done arranging' : 'Arrange tables'}
                </button>
              </div>
            )}
          </div>
          {adding && (
            <AddTables
              isBar={isBar}
              onClose={() => setAdding(false)}
              onAdded={async () => {
                await load();
                setAdding(false);
                setArrange(true);
              }}
            />
          )}
          {tables && !tables.length && <p className="floorview__hint">No {isBar ? 'bar ' : ''}tables yet. {can('food.manage') || can('bar.manage') ? 'Use “+ Add tables” above.' : 'Ask the owner to add them.'}</p>}
          {!tables && !error && <div className="floorview__loading">Loading the floor…</div>}
          {tables?.length > 0 && (
            <div className={`floorview__room${arrange ? ' floorview__room--arrange' : ''}`}>
              {arrange && <p className="floorview__banner" role="status">Drag each table to where it stands. It saves as you go.</p>}
              <FloorPlan tables={tables} selected={picked} info={info} onPick={arrange ? undefined : (t) => open(t.id)} onMove={arrange ? move : undefined} />
              <div className="floorview__counter">
                <b>Counter</b>
                <button type="button" className="bar-btn" onClick={() => onTake(null)}>+ Takeaway</button>
              </div>
            </div>
          )}
        </div>

        <aside className="floorview__side">
          {chosenCard ? [chosenCard, tray] : tray}
          <section className="floorview__card" aria-label="In the kitchen">
            <h3>In the kitchen</h3>
            {!inKitchen.length && <p className="floorview__hint">Nothing waiting.</p>}
            {inKitchen.map((o) => (
              <div key={o.id} className="floorview__order">
                <div className="floorview__order-head">
                  <b>{where(o)} · #{o.orderNumber}</b>
                  <span>{minutesSince(o.placed, now)} min</span>
                </div>
                <ul>
                  {(isBar ? o.foodItems : o.items).filter((i) => !i.readyAt).map((i) => (
                    <li key={i.id}><span>{i.quantity}× {i.name}</span></li>
                  ))}
                </ul>
              </div>
            ))}
          </section>
        </aside>
      </div>

    </div>
  );
}
