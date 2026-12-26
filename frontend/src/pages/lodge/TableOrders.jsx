import { useCallback, useEffect, useState } from 'react';
import { apiPatch, apiPost, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatPrice } from './priceFormat';
import Billing from './Billing';
import { custKey, loadOpenOrders } from './floorData';
import { SideTag } from './BarBits';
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
  // A table runs one order, billed as one. (An older order under a customer's name keeps its key.)
  const canBill = can(isBar ? 'bar.bill' : 'billing.manage') && (!isBar || onBarBill);

  const bill = () => {
    const key = encodeURIComponent(custKey(here[0].customerTag));
    if (isBar) return onBarBill(`T${tableId}~${key}`);
    return setBillTab({ tab: `table-${tableId}~${key}`, label: `Table ${label}` });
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

  // A sent dish or drink can be counted up or down until it is served. Cooked dishes are
  // kept as they are, so one more of those goes to the kitchen as a new line.
  const canStep = (o, i) => can(isBar ? 'bar.take' : 'orders.take') && o.items.includes(i) && !i.deliveredAt;
  const step = async (o, i, by) => {
    setSure(null);
    setBusy(true);
    let failed = '';
    try {
      if (isBar) await apiPatch(`/bar/orders/${o.id}/items/${i.id}`, { quantity: i.quantity + by }, { token });
      else {
        // The edit replaces everything not yet cooked, so it is sent whole.
        const items = o.items
          .filter((x) => !x.readyAt)
          .map((x) => ({ itemId: x.menuItemId, portionId: x.portionId, quantity: x.id === i.id ? x.quantity + by : x.quantity }));
        if (i.readyAt) items.push({ itemId: i.menuItemId, portionId: i.portionId, quantity: by });
        await apiPatch(`/orders/${o.id}/items`, { items }, { token });
      }
    } catch (err) {
      failed = err instanceof ApiError ? err.message : 'Could not change the quantity.';
    }
    await load();
    if (failed) setError(failed);
    setBusy(false);
  };
  // A typed quantity is saved on Enter or on leaving the box. The box goes back to what is
  // on the order, and shows the new number once it has been saved.
  const typed = (o, i, box) => {
    const want = Math.min(100, Number(box.value));
    box.value = i.quantity;
    if (!want || want === i.quantity) return;
    if (i.readyAt && want < i.quantity) return setError(`${i.name} is already cooked. Use − to return it.`);
    step(o, i, want - i.quantity);
  };
  // − takes one off; the last one (or a cooked line) goes through cancel or return.
  const minus = (o, i, n) => {
    const key = `${o.id}-${n}`;
    const how = removal(o, i);
    const whole = i.quantity === 1 || Boolean(i.readyAt) || !canStep(o, i);
    return (
      <button type="button" className={`floorview__minus${sure === key ? ' floorview__minus--sure' : ''}`} disabled={busy || (whole && !how)}
        aria-label={`${whole ? 'Remove' : 'One less'} ${i.name}`} onBlur={() => setSure(null)} onClick={() => (whole ? remove(key, how) : step(o, i, -1))}>
        {sure === key && how ? how.word : '−'}
      </button>
    );
  };

  return (
    <div className="floorview__sent">
      {error && <p className="floorview__hint" role="alert">{error}</p>}
      {orders && !here.length && !error && !hideBill && <p className="floorview__hint">Nothing on this table yet.</p>}
      {here.map((o) => (
        <div key={o.id} className="floorview__order">
          <div className="floorview__order-head">
            <b>Sent · #{o.orderNumber}</b>
            <b>{formatPrice(o.subtotal)}</b>
          </div>
          <ul>
            {o.lines.map((i, n) => (
              <li key={`${i.id}-${n}`}>
                <span>{canStep(o, i) ? '' : `${i.quantity}× `}{i.name} {!hideBill && lodge?.hasBar && lodge?.servesFood && <SideTag bar={isBar ? !o.foodItems.includes(i) : !o.items.includes(i)} />}</span>
                <small className={`floorview__chip floorview__chip--${lineState(i).replace(' ', '-')}`}>{lineState(i)}</small>
                {canStep(o, i) ? (
                  <span className="floorview__qty">
                    {minus(o, i, n)}
                    <input key={i.quantity} defaultValue={i.quantity} inputMode="numeric" maxLength={3} disabled={busy} aria-label={`Quantity of ${i.name}`}
                      onFocus={(e) => e.target.select()} onBlur={(e) => typed(o, i, e.target)}
                      onInput={(e) => { e.target.value = e.target.value.replace(/\D/g, ''); }}
                      onKeyDown={(e) => e.key === 'Enter' && e.target.blur()} />
                    <button type="button" className="floorview__minus floorview__plus" disabled={busy} aria-label={`One more ${i.name}`} onClick={() => step(o, i, 1)}>+</button>
                  </span>
                ) : (
                  removal(o, i) && minus(o, i, n)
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
      {!hideBill && canBill && here.length > 0 && (
        <div className="floorview__actions">
          <button type="button" className="bar-btn" onClick={bill}>Bill this table</button>
        </div>
      )}

      {billTab && <Billing lodge={lodge} billNowTab={billTab} modalOnly onClose={() => { setBillTab(null); load(); }} />}
    </div>
  );
}
