import { useEffect, useState } from 'react';
import BarAddToRoom from './BarAddToRoom';
import { BtnIcon } from './OrdersPanel';
import { formatPrice } from './priceFormat';
import './OrdersPanel.css';

// Bar open orders as a spreadsheet, the same record the restaurant's kitchen queue shows:
// one row per order, click the arrow to see its drinks and dishes, sort by any column.
// All the actions come from BarSection's OpenOrders so cards and sheet behave the same.
const KITCHEN_LABEL = { QUEUED: 'In kitchen queue', PREPARING: 'Cooking', READY: 'Ready', DELIVERED: 'Delivered' };

const whereOf = (o) => (o.source === 'TABLE' ? `Table ${o.tableLabel ?? ''}` : o.source === 'ROOM' ? `Room ${o.roomNumber ?? ''}` : o.isParcel ? 'Parcel' : 'Counter');

function waited(createdAt, now) {
  const m = Math.max(0, Math.floor((now - new Date(createdAt).getTime()) / 60000));
  return m < 60 ? `${m} min` : `${Math.floor(m / 60)}h ${m % 60}m`;
}

const SORT = {
  number: (o) => o.orderNumber,
  where: (o) => whereOf(o),
  customer: (o) => (o.customerTag || o.guestName || '').toLowerCase(),
  status: (o) => o.undelivered,
  waiting: (o) => -new Date(o.createdAt).getTime(),
  total: (o) => o.subtotal,
};

export default function BarOrdersSheet({ orders, highlight, canTake, canRoom, onIssueBill, onEdit, act, cancel, confirm, busy, roomFor, setRoomFor, moveCustomer, onRoomDone, setConfirm }) {
  const [sort, setSort] = useState({ key: null, dir: 1 });
  const [open, setOpen] = useState({});
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 30000);
    return () => clearInterval(t);
  }, []);

  const toggleSort = (key) => setSort((s) => (s.key !== key ? { key, dir: 1 } : s.dir === 1 ? { key, dir: -1 } : { key: null, dir: 1 }));
  const list = sort.key
    ? [...orders].sort((a, b) => {
        const x = SORT[sort.key](a);
        const y = SORT[sort.key](b);
        return (x < y ? -1 : x > y ? 1 : 0) * sort.dir;
      })
    : orders;

  const cols = [['number', '#'], ['where', 'Where'], ['customer', 'Customer'], [null, 'Items'], ['status', 'Status', 'history-table__fit'], ['waiting', 'Waiting'], ['total', 'Total', 'history-table__num']];

  return (
    <section className="history-sheet history-sheet--queue">
      <div className="history-table-wrap">
        <table className="history-table">
          <thead>
            <tr>
              {cols.map(([key, label, cls]) => (
                <th key={label} className={cls} aria-sort={key && sort.key === key ? (sort.dir === 1 ? 'ascending' : 'descending') : undefined}>
                  {key ? (
                    <button type="button" className="history-table__sort" onClick={() => toggleSort(key)} title={`Sort by ${label}`}>
                      {label}
                      <span className="history-table__sort-icon" aria-hidden="true">{sort.key === key ? (sort.dir === 1 ? '▲' : '▼') : '⇅'}</span>
                    </button>
                  ) : (
                    label
                  )}
                </th>
              ))}
              <th aria-label="Actions" />
            </tr>
          </thead>
          <tbody>
            {list.map((o) => {
              const isOpen = open[o.id] ?? false;
              const orderPath = `/bar/orders/${o.id}/cancel`;
              const deliverAllPath = `/bar/orders/${o.id}/deliver`;
              const drinksDone = o.items.filter((i) => i.deliveredAt).length;
              const dishesDone = o.foodItems.filter((f) => f.kitchenStatus === 'DELIVERED').length;
              const late = o.undelivered > 0 && now - new Date(o.createdAt).getTime() > 20 * 60000;
              const rows = [
                <tr key={o.id} className={`history-table__row history-table__row--${o.undelivered === 0 ? 'delivered' : 'queued'}${highlight === o.id ? ' history-table__row--new' : ''}`}>
                  <td className="history-table__strong">#{o.orderNumber}</td>
                  <td><span className="history-table__where">{whereOf(o)}</span></td>
                  <td className="history-table__customer">
                    {o.customerTag || o.guestName ? <strong>{o.customerTag || o.guestName}</strong> : <span className="history-table__none">—</span>}
                    {o.guestPhone && <span>{o.guestPhone}</span>}
                    {o.source === 'TABLE' && canTake && (
                      <button type="button" className="bar-link" onClick={() => moveCustomer(o)} title="Move this order to another customer at the table">
                        {o.customerTag ? 'Change' : 'Assign'}
                      </button>
                    )}
                  </td>
                  <td className="history-table__items">
                    <div className="sumline">
                      <button type="button" className="sumline__toggle" aria-expanded={isOpen} aria-label={`${isOpen ? 'Collapse' : 'Expand'} order ${o.orderNumber}`} onClick={() => setOpen((s) => ({ ...s, [o.id]: !isOpen }))}>
                        <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden="true"><path d="M3 1l4 4-4 4" fill="none" stroke="currentColor" strokeWidth="1.8" /></svg>
                      </button>
                      <span className="sumline__frags">
                        {o.items.length > 0 && <span>Drinks <i>{drinksDone}/{o.items.length}</i></span>}
                        {o.items.length > 0 && o.foodItems.length > 0 && ' · '}
                        {o.foodItems.length > 0 && <span>Dishes <i>{dishesDone}/{o.foodItems.length}</i></span>}
                      </span>
                    </div>
                  </td>
                  <td className="history-table__fit">
                    <span className={`history-table__status history-table__status--${o.undelivered === 0 ? 'delivered' : 'queued'}`}>
                      {o.undelivered === 0 ? 'All delivered' : `${o.undelivered} to deliver`}
                    </span>
                  </td>
                  <td className={late ? 'history-table__late' : undefined}>{waited(o.createdAt, now)}</td>
                  <td className="history-table__num">{formatPrice(o.subtotal)}</td>
                  <td className="history-table__actions">
                    <div className="history-table__actions-inner">
                      {canTake && o.undelivered > 0 && (
                        <button type="button" className="history-table__btn" disabled={busy === deliverAllPath} onClick={() => act(deliverAllPath)}><BtnIcon name="done" label="Deliver all" /></button>
                      )}
                      {onIssueBill && (
                        <button type="button" className="history-table__btn history-table__btn--primary" onClick={() => onIssueBill(o)}><BtnIcon name="bill" label="Issue bill" /></button>
                      )}
                      {canRoom && roomFor !== o.id && (
                        <button type="button" className="history-table__btn" onClick={() => setRoomFor(o.id)}><BtnIcon name="room" label="Add to room bill" /></button>
                      )}
                      {onEdit && (
                        <button type="button" className="history-table__btn" onClick={() => onEdit(o)}><BtnIcon name="edit" label="Edit order" /></button>
                      )}
                      {canTake && (
                        <button type="button" className="history-table__btn history-table__btn--danger" onClick={() => cancel(orderPath)} onBlur={() => setConfirm(null)}>
                          {confirm === orderPath ? 'Sure?' : <BtnIcon name="cancel" label="Cancel order" />}
                        </button>
                      )}
                    </div>
                  </td>
                </tr>,
              ];
              if (isOpen) {
                rows.push(
                  <tr key={`${o.id}-items`} className="queue-sub">
                    <td />
                    <td colSpan={8}>
                      {o.items.length > 0 && (
                        <div className="queue-sub__row">
                          <span className="queue-sub__tag">Drinks <b>{drinksDone}/{o.items.length}</b></span>
                          {o.items.map((i) => {
                            const delPath = `/bar/orders/${o.id}/items/${i.id}/deliver`;
                            const rmPath = `/bar/orders/${o.id}/items/${i.id}/cancel`;
                            return (
                              <span key={i.id} className={`history-table__item${i.deliveredAt ? ' history-table__item--ready' : ''}`}>
                                {i.quantity}× {i.name} {i.size}
                                <span className="queue-sub__price">{formatPrice(i.lineTotal)}</span>
                                {i.deliveredAt ? (
                                  <span className="bar-oc__ok"> ✓ Delivered</span>
                                ) : canTake ? (
                                  <>
                                    {' '}
                                    <button type="button" className="history-table__btn" disabled={busy === delPath} onClick={() => act(delPath)}><BtnIcon name="done" label="Deliver" /></button>
                                    <button type="button" className="history-table__btn history-table__btn--danger" aria-label={`Remove ${i.name}`} title={confirm === rmPath ? 'Click again to confirm' : 'Remove'} onClick={() => cancel(rmPath)} onBlur={() => setConfirm(null)}>{confirm === rmPath ? 'Sure?' : <BtnIcon name="cancel" label="Remove" />}</button>
                                  </>
                                ) : null}
                              </span>
                            );
                          })}
                        </div>
                      )}
                      {o.foodItems.length > 0 && (
                        <div className="queue-sub__row">
                          <span className="queue-sub__tag">Dishes <b>{dishesDone}/{o.foodItems.length}</b></span>
                          {o.foodItems.map((f) => {
                            const delPath = `/bar/food-orders/${f.foodOrderId}/items/${f.id}/deliver`;
                            return (
                              <span key={f.id} className={`history-table__item${f.kitchenStatus === 'DELIVERED' ? ' history-table__item--ready' : ''}`}>
                                {f.quantity}× {f.name}{f.portion ? ` (${f.portion})` : ''}
                                <span className="queue-sub__price">{formatPrice(f.lineTotal)}</span>
                                {' '}
                                {f.kitchenStatus === 'DELIVERED' ? (
                                  <span className="bar-oc__ok">✓ Delivered</span>
                                ) : (
                                  <>
                                    <span className={`bar-oc__k bar-oc__k--${f.kitchenStatus.toLowerCase()}`}>{KITCHEN_LABEL[f.kitchenStatus]}</span>
                                    {canTake && f.kitchenStatus === 'READY' && (
                                      <button type="button" className="history-table__btn" disabled={busy === delPath} onClick={() => act(delPath)}><BtnIcon name="done" label="Deliver" /></button>
                                    )}
                                  </>
                                )}
                              </span>
                            );
                          })}
                        </div>
                      )}
                    </td>
                  </tr>
                );
              }
              if (roomFor === o.id) {
                rows.push(
                  <tr key={`${o.id}-room`} className="queue-sub">
                    <td />
                    <td colSpan={8}>
                      <BarAddToRoom
                        orderIds={[o.id]}
                        fixedRoom={o.source === 'ROOM' && o.roomId && o.bookingId ? { roomId: o.roomId, bookingId: o.bookingId, roomNumber: o.roomNumber ?? '', guestName: o.guestName } : null}
                        onCancel={() => setRoomFor(null)}
                        onDone={(msg) => onRoomDone(o, msg)}
                      />
                    </td>
                  </tr>
                );
              }
              return rows;
            })}
          </tbody>
        </table>
      </div>
    </section>
  );
}
