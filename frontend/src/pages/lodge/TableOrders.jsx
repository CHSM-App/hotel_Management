import { useCallback, useEffect, useState } from 'react';
import { apiPost, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatPrice } from './priceFormat';
import Billing from './Billing';
import { custKey, loadOpenOrders } from './floorData';
import './OrdersPanel.css';
import './FloorView.css';

function lineState(i) {
  if (i.deliveredAt) return 'served';
  if (i.readyAt) return 'ready';
  return i.readyAt === null ? 'in kitchen' : 'ordered';
}

// What is already on one table: its dishes, with serve, cancel and bill.
export default function TableOrders({ lodge, permissions = [], isBar, tableId, label, onBarBill, hideBill = false, onOrders = null }) {
  const session = getSession();
  const token = session?.token;
  const can = (p) => permissions.includes(p);
  const manage = can('orders.manage');
  const [orders, setOrders] = useState(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [billTab, setBillTab] = useState(null);
  const [sure, setSure] = useState(null);

  const load = useCallback(async () => {
    try {
      const all = await loadOpenOrders(isBar, manage, token);
      const mine = all.filter((o) => String(o.tableId) === String(tableId));
      setOrders(mine);
      onOrders?.(mine);
      setError('');
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not load this table.');
    }
  }, [isBar, manage, token, tableId, onOrders]);

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect
    load();
    const poll = setInterval(load, 10000);
    return () => clearInterval(poll);
  }, [load]);

  const here = orders ?? [];
  // Each customer at a table is billed separately.
  const customers = [...new Map(here.map((o) => [custKey(o.customerTag), o.customerTag])).entries()];
  const canBill = can(isBar ? 'bar.bill' : 'billing.manage') && (!isBar || onBarBill);

  const bill = (key, tag) => {
    if (isBar) return onBarBill(`T${tableId}~${encodeURIComponent(key)}`);
    return setBillTab({ tab: `table-${tableId}~${encodeURIComponent(key)}`, label: `Table ${label}${tag ? ` · ${tag}` : ''}` });
  };
  const serve = async (order) => {
    setBusy(true);
    try {
      await apiPost(`/orders/${order.id}/deliver-all`, {}, { token });
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not mark it served.');
    }
    await load();
    setBusy(false);
  };

  // How one dish on an order can be taken off, if it can.
  const removal = (o, i) => {
    if (isBar) return can('bar.take') && o.items.includes(i) && !i.deliveredAt ? { path: `/bar/orders/${o.id}/items/${i.id}/cancel`, body: {}, word: 'Cancel?' } : null;
    if (!can('orders.take') || !o.items.includes(i)) return null;
    const back = Boolean(i.readyAt);
    if (!(back ? ['PREPARING', 'READY', 'DELIVERED'] : ['PENDING', 'QUEUED', 'PREPARING']).includes(o.status)) return null;
    return { path: `/orders/${o.id}/items/${back ? 'return' : 'cancel'}`, body: { itemIds: [i.id] }, word: back ? 'Return?' : 'Cancel?' };
  };
  const remove = async (key, how) => {
    if (sure !== key) return setSure(key);
    setSure(null);
    setBusy(true);
    let failed = '';
    try {
      await apiPost(how.path, how.body, { token });
    } catch (err) {
      failed = err instanceof ApiError ? err.message : 'Could not remove it.';
    }
    await load();
    if (failed) setError(failed);
    return setBusy(false);
  };

  return (
    <div className="floorview__sent">
      {error && <p className="floorview__hint" role="alert">{error}</p>}
      {orders && !here.length && !error && <p className="floorview__hint">Nothing on this table yet.</p>}
      {here.map((o) => (
        <div key={o.id} className="floorview__order">
          <div className="floorview__order-head">
            <b>Sent · #{o.orderNumber}{o.customerTag ? ` · ${o.customerTag}` : ''}</b>
            <b>{formatPrice(o.subtotal)}</b>
          </div>
          <ul>
            {o.lines.map((i, n) => (
              <li key={`${i.id}-${n}`}>
                <span>{i.quantity}× {i.name}</span>
                <small className={`floorview__chip floorview__chip--${lineState(i).replace(' ', '-')}`}>{lineState(i)}</small>
                {removal(o, i) && (
                  <button type="button" className={`floorview__minus${sure === `${o.id}-${n}` ? ' floorview__minus--sure' : ''}`} disabled={busy}
                    aria-label={`Remove ${i.name}`} onBlur={() => setSure(null)} onClick={() => remove(`${o.id}-${n}`, removal(o, i))}>
                    {sure === `${o.id}-${n}` ? removal(o, i).word : '−'}
                  </button>
                )}
              </li>
            ))}
          </ul>
          {!isBar && can('orders.take') && (
            <div className="floorview__row">
              {session?.role !== 'OWNER' && o.status !== 'DELIVERED' && o.items.length > 0 && o.cooking === 0 && (
                <button type="button" className="bar-btn" disabled={busy} onClick={() => serve(o)}>Mark served</button>
              )}
            </div>
          )}
        </div>
      ))}
      {!hideBill && canBill && customers.length > 0 && (
        <div className="floorview__actions">
          {customers.map(([key, tag]) => (
            <button key={key} type="button" className="bar-btn" onClick={() => bill(key, tag)}>
              Bill{customers.length > 1 ? ` ${tag || 'table'}` : ' this table'}
            </button>
          ))}
        </div>
      )}

      {billTab && <Billing lodge={lodge} billNowTab={billTab} modalOnly onClose={() => { setBillTab(null); load(); }} />}
    </div>
  );
}
