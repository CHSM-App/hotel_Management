import { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { apiGet, apiPost, apiPatch } from '../../lib/api';
import PageLoader from '../../components/PageLoader';
import Quotations from './Quotations';
import BarBilling from './BarBilling';
import BarTakeOrder from './BarTakeOrder';
import BarHistory from './BarHistory';
import BarAddToRoom from './BarAddToRoom';
import BarOrdersSheet from './BarOrdersSheet';
import { BtnIcon, ViewToggle } from './OrdersPanel';
import { Note } from './BarBits';
import { barToken, errText, stockText, printKot } from './barFormat';
import { formatPrice } from './priceFormat';
import './Events.css';
import './forms.css';
import './Bar.css';
import './KitchenCard.css';
import KdsIcon from './KdsIcon';

// The Bar side of Orders & Billing. OrdersBilling.jsx draws the one tab strip and the
// "+ Take order" button (one take-order form serves both sides) and says which tab is open
// (open | history | bills | quotation); this fills it in. Editing an open order still opens
// the take-order form here. Menu & stock is Bar Setup; the report lives under Reports > Bar.

// The tabs this login has on the bar side.
export function barTabs(permissions = []) {
  const canTake = permissions.includes('bar.take');
  const canBill = permissions.includes('bar.bill');
  const any = canTake || canBill;
  return { canTake, canBill, open: any, history: any, bills: canBill, quotation: any, openLabel: 'Open orders' };
}

export default function BarSection({ lodge, permissions = [], tab = 'open', toolsHost = null, placed = null, onViewReport = null, listView: listViewProp = null, startPick = null }) {
  const { canTake, canBill, open } = barTabs(permissions);
  const [editing, setEditing] = useState(null); // an open order being edited
  const [editPlaced, setEditPlaced] = useState(null); // { id, orderNumber } just edited
  const [pickKey, setPickKey] = useState(startPick); // order group being billed, inline in Open orders
  const [ownListView, setListView] = useState('sheet'); // spreadsheet (like the kitchen queue) or cards
  const listView = listViewProp ?? ownListView;
  if (!open) return null;

  // "Issue bill" on an order card: jump to Bill with that order's tab selected.
  const issueBill = (o) => {
    setPickKey(o.source === 'TABLE' ? `T${o.tableId}~${encodeURIComponent(String(o.customerTag ?? '').replace(/\s+/g, ' ').trim().toLowerCase())}` : o.source === 'ROOM' ? `R${o.roomId}` : `C${o.id}`);
  };

  if (editing) return <BarTakeOrder key={editing.id} lodge={lodge} permissions={permissions} hasFood={Boolean(lodge?.servesFood)} editOrder={editing} onBack={() => setEditing(null)} onPlaced={(o) => { setEditing(null); setEditPlaced(o); }} />;

  const tools = (
    <>
      {listViewProp == null && tab === 'open' &&<ViewToggle view={listView} onChange={setListView} />}
      {onViewReport && (tab === 'bills' || tab === 'history') && <button type="button" className="bar-btn" onClick={onViewReport}>Bar report →</button>}
    </>
  );

  return (
    <div className="bar">
      {tools && (toolsHost ? createPortal(tools, toolsHost) : tools)}
      {tab === 'open' && pickKey && <BarBilling key={pickKey} pickKey={pickKey} onClose={() => setPickKey(null)} />}
      {tab === 'open' && <OpenOrders listView={listView} lodgeName={lodge?.name || ""} placed={editPlaced || placed} canTake={canTake} canRoom={canTake || canBill} onIssueBill={canBill ? issueBill : null} onEdit={canTake ? setEditing : null} />}
      {tab === 'bills' && canBill && <BarHistory key="bills" mode="bills" canBill={canBill} />}
      {tab === 'history' && <BarHistory key="orders" mode="orders" canBill={canBill} listView={listView} />}
      {tab === 'quotation' && <Quotations kind="BAR" />}
    </div>
  );
}

const orderFrom = (o) =>
  o.source === 'TABLE' ? { type: 'table', label: `Table ${o.tableLabel ?? ''}` }
    : o.source === 'ROOM' ? { type: 'room', label: `Room ${o.roomNumber ?? ''}` }
      : o.isParcel ? { type: 'parcel', label: 'Parcel' } : { type: 'counter', label: 'Counter' };

// How long the order has been open.
const elapsedLabel = (placedAt, now) => {
  const m = Math.max(0, Math.floor((now - new Date(placedAt).getTime()) / 60000));
  return m < 60 ? `${m} min` : m < 1440 ? `${Math.floor(m / 60)}h ${m % 60}m` : `${Math.floor(m / 1440)}d ${Math.floor((m % 1440) / 60)}h`;
};

// An order with something still to deliver after this many minutes is flagged as late.
const LATE_MINUTES = 20;

const KITCHEN_LABEL = { QUEUED: 'In kitchen queue', PREPARING: 'Cooking', READY: 'Ready', DELIVERED: 'Delivered' };

function OpenOrders({ listView = 'cards', lodgeName, placed, canTake, canRoom, onIssueBill, onEdit }) {
  const token = barToken();
  const [orders, setOrders] = useState(null);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [lowNotice, setLowNotice] = useState('');
  const [confirm, setConfirm] = useState(null); // path awaiting a second click
  const [busy, setBusy] = useState(null);
  const [roomFor, setRoomFor] = useState(null); // order id whose room picker is open
  const [version, setVersion] = useState(0);
  const [now, setNow] = useState(() => Date.now());
  const [highlight, setHighlight] = useState(placed?.id ?? null);
  const reload = () => setVersion((v) => v + 1);
  // Move an open table order to another customer (or rename them), then refresh.
  const moveCustomer = async (o) => {
    const next = window.prompt(`Customer for order #${o.orderNumber} (leave blank for the table's shared bill)`, o.customerTag || '');
    if (next === null) return;
    try {
      await apiPatch(`/bar/orders/${o.id}/customer`, { customerTag: next.trim() || null }, { token: barToken() });
      reload();
    } catch (e) {
      window.alert(errText(e, 'Could not move the order.'));
    }
  };
  const lowSeen = useRef(null); // ids already low, so only a sale that crosses the limit raises the alert

  // Poll: dishes move through the kitchen while the captain is looking at this page.
  useEffect(() => {
    const t = setInterval(() => {
      setVersion((v) => v + 1);
      setNow(Date.now());
    }, 10000);
    return () => clearInterval(t);
  }, []);

  useEffect(() => {
    let live = true;
    // The bar menu is only for the low-stock alert; reading it needs bar.take or bar.bill.
    Promise.all([apiGet('/bar/orders', { token }), apiGet('/bar/menu', { token }).catch(() => ({ products: [] }))])
      .then(([o, m]) => {
        if (!live) return;
        const low = m.products.filter((p) => p.isLow);
        const crossed = lowSeen.current ? low.filter((p) => !lowSeen.current.has(p.id)) : [];
        lowSeen.current = new Set(low.map((p) => p.id));
        if (crossed.length) setLowNotice(`Low stock: ${crossed.map((p) => `${p.name} (${stockText(p)})`).join(', ')}`);
        setOrders(o.orders);
      })
      .catch((e) => live && setError(errText(e, 'Could not load open orders.')));
    return () => {
      live = false;
    };
  }, [token, version]);

  // The order just placed stays highlighted for a few seconds.
  useEffect(() => {
    if (!highlight) return undefined;
    const t = setTimeout(() => setHighlight(null), 6000);
    return () => clearTimeout(t);
  }, [highlight]);

  // One place for every write: run it, reload, surface the server's message on failure.
  const act = async (path, label, body = {}) => {
    setError('');
    setNotice('');
    setBusy(path);
    try {
      const res = await apiPost(path, body, { token });
      if (res?.foodNotReady) setNotice(`Drinks delivered. ${res.foodNotReady} food order${res.foodNotReady === 1 ? ' is' : 's are'} still in the kitchen.`);
      else if (label) setNotice(label);
      reload();
    } catch (e) {
      setError(errText(e));
    } finally {
      setBusy(null);
    }
  };

  // Destructive: the first click arms the button, the second one does it.
  const cancel = (path) => {
    if (confirm !== path) return setConfirm(path);
    setConfirm(null);
    act(path);
  };

  if (!orders) return error ? <Note kind="error">{error}</Note> : <PageLoader label="Loading open orders" />;
  const armed = (path) => (confirm === path ? ' is-confirm' : '');

  return (
    <>
      {placed && (
        <Note kind="ok">
          ✓ Order #{placed.orderNumber} {placed.updated ? 'updated' : 'placed'}.
          {placed.kot && canTake && (
            <> <button type="button" className="bar-btn bar-btn--sm" onClick={() => printKot({ lodgeName, orderNo: placed.orderNumber, ...placed.kot }) || window.alert('Allow pop-ups to print the KOT.')}>Print KOT</button></>
          )}
        </Note>
      )}
      {lowNotice && <Note kind="warn">⚠ {lowNotice}</Note>}
      {notice && <Note kind="ok">{notice}</Note>}
      {error && <Note kind="error">{error}</Note>}

      {orders.length === 0 ? (
        <div className="bar-card"><div className="bar-empty">No open bar orders.{canTake ? ' Tap “+ Take order” to start one.' : ''}</div></div>
      ) : listView === 'sheet' ? (
        <BarOrdersSheet
          orders={orders}
          highlight={highlight}
          canTake={canTake}
          canRoom={canRoom}
          onIssueBill={onIssueBill}
          onEdit={onEdit}
          act={act}
          cancel={cancel}
          confirm={confirm}
          setConfirm={setConfirm}
          busy={busy}
          roomFor={roomFor}
          setRoomFor={setRoomFor}
          moveCustomer={moveCustomer}
          onRoomDone={(o, msg) => { setRoomFor(null); setNotice(`Order #${o.orderNumber}: ${msg}`); reload(); }}
        />
      ) : (
        <div className="kds-grid">
          {orders.map((o) => {
            const orderPath = `/bar/orders/${o.id}/cancel`;
            const deliverAllPath = `/bar/orders/${o.id}/deliver`;
            // Same cards and tints as the restaurant kitchen queue.
            const state = o.undelivered === 0 ? ['ready', 'All delivered'] : ['queued', `${o.undelivered} to deliver`];
            const from = orderFrom(o);
            const customer = o.customerTag || o.guestName;
            const itemCount = [...o.items, ...o.foodItems].reduce((n, i) => n + i.quantity, 0);
            const late = o.undelivered > 0 && now - new Date(o.createdAt).getTime() >= LATE_MINUTES * 60000;
            // One big button: deliver what is waiting, otherwise bill it.
            const deliverIsNext = canTake && o.undelivered > 0;
            return (
              <article className={`kds kds--is-${state[0]}${highlight === o.id ? ' bar-oc--new' : ''}`} key={o.id} aria-label={`Order ${o.orderNumber}, ${from.label}`}>
                <header className="kds__from">
                  <KdsIcon name={from.type} />
                  <span className="kds__place">{from.label}</span>
                  <span className={`kds__time${late ? ' kds__time--late' : ''}`} title="Time since the order was placed">
                    <KdsIcon name="clock" size={14} />
                    {elapsedLabel(o.createdAt, now)}
                    {late && ' · Late'}
                  </span>
                </header>

                <div className="kds__head">
                  <span className="kds__no">#{o.orderNumber}</span>
                  <span className="kds__status">{state[1]}</span>
                </div>
                <div className="kds__meta">
                  {(customer || o.source === 'TABLE') && (
                    <span className="order-customer">
                      {customer}
                      {o.source === 'TABLE' && (
                        <button type="button" className="bar-link" onClick={() => moveCustomer(o)} title="Move this order to another customer at the table">
                          {o.customerTag ? 'Change' : 'Assign customer'}
                        </button>
                      )}
                    </span>
                  )}
                </div>

                <ul className="kds__items">
                  {o.items.map((i) => {
                    const delPath = `/bar/orders/${o.id}/items/${i.id}/deliver`;
                    const rmPath = `/bar/orders/${o.id}/items/${i.id}/cancel`;
                    return (
                      <li className="kds__item" key={`d${i.id}`}>
                        <div className="kds__row">
                          <span className="kds__qty">{i.quantity}×</span>
                          <span className="kds__name">{i.name} <small>{i.size}</small></span>
                          {i.deliveredAt ? (
                            <span className="kds__done">✓ Delivered</span>
                          ) : canTake ? (
                            <>
                              <button type="button" className="kds__mini" disabled={busy === delPath} onClick={() => act(delPath)} title="Deliver"><BtnIcon name="done" label={`Deliver ${i.name}`} /></button>
                              <button type="button" className={`kds__mini kds__mini--x${armed(rmPath)}`} aria-label={`Remove ${i.name}`} title={confirm === rmPath ? 'Click again to confirm' : 'Remove'} onClick={() => cancel(rmPath)} onBlur={() => setConfirm(null)}>{confirm === rmPath ? 'Sure?' : '×'}</button>
                            </>
                          ) : (
                            <span className="kds__done">Pending</span>
                          )}
                        </div>
                      </li>
                    );
                  })}
                  {o.foodItems.map((f) => {
                    const delPath = `/bar/food-orders/${f.foodOrderId}/items/${f.id}/deliver`;
                    return (
                      <li className="kds__item" key={`f${f.id}`}>
                        <div className="kds__row">
                          <span className="kds__qty">{f.quantity}×</span>
                          <span className="kds__name">{f.name} <small>{f.portion ? `${f.portion} · ` : ''}Kitchen</small></span>
                          {f.kitchenStatus === 'DELIVERED' ? (
                            <span className="kds__done">✓ Delivered</span>
                          ) : (
                            <>
                              <span className="kds__done">{KITCHEN_LABEL[f.kitchenStatus]}</span>
                              {canTake && f.kitchenStatus === 'READY' && (
                                <button type="button" className="kds__mini" disabled={busy === delPath} onClick={() => act(delPath)} title="Deliver"><BtnIcon name="done" label={`Deliver ${f.name}`} /></button>
                              )}
                            </>
                          )}
                        </div>
                      </li>
                    );
                  })}
                </ul>

                <div className="kds__foot">
                  <span>{itemCount} item{itemCount === 1 ? '' : 's'}</span>
                  <b>{formatPrice(o.subtotal)}</b>
                </div>

                {roomFor === o.id && (
                  <div className="bar-oc__room">
                    <BarAddToRoom
                      orderIds={[o.id]}
                      fixedRoom={o.source === 'ROOM' && o.roomId && o.bookingId ? { roomId: o.roomId, bookingId: o.bookingId, roomNumber: o.roomNumber ?? '', guestName: o.guestName } : null}
                      onCancel={() => setRoomFor(null)}
                      onDone={(msg) => { setRoomFor(null); setNotice(`Order #${o.orderNumber}: ${msg}`); reload(); }}
                    />
                  </div>
                )}

                <div className="kds__actions">
                  {deliverIsNext && (
                    <button type="button" className="kds__btn kds__btn--main" disabled={busy === deliverAllPath} onClick={() => act(deliverAllPath)} title="Deliver all"><BtnIcon name="done" label="Deliver all" /></button>
                  )}
                  {onIssueBill && (
                    <button type="button" className={`kds__btn${deliverIsNext ? '' : ' kds__btn--main'}`} onClick={() => onIssueBill(o)} title="Issue bill"><BtnIcon name="bill" label="Issue bill" /></button>
                  )}
                  {canRoom && roomFor !== o.id && (
                    // A room order goes straight onto its own room (no picker), but still
                    // asks for the discount first.
                    <button type="button" className="kds__btn" onClick={() => setRoomFor(o.id)} title="Add to room bill"><BtnIcon name="room" label="Add to room bill" /></button>
                  )}
                  {onEdit && (
                    <button type="button" className="kds__btn" onClick={() => onEdit(o)} title="Edit order"><BtnIcon name="edit" label="Edit order" /></button>
                  )}
                  {canTake && (
                    <button type="button" className={`kds__btn kds__btn--danger${armed(orderPath)}`} onClick={() => cancel(orderPath)} onBlur={() => setConfirm(null)} title={confirm === orderPath ? 'Click again to confirm' : 'Cancel order'}>
                      {confirm === orderPath ? 'Sure?' : <BtnIcon name="cancel" label="Cancel order" />}
                    </button>
                  )}
                </div>
              </article>
            );
          })}
        </div>
      )}
    </>
  );
}
