import { useEffect, useMemo, useState } from 'react';
import { apiGet, apiPost } from '../../lib/api';
import PageLoader from '../../components/PageLoader';
import { useToast } from '../../components/Toast';
import { Seg } from './BarBits';
import { barToken, errText } from './barFormat';
import { formatPrice } from './priceFormat';
import TableOrders from './TableOrders';
import QuickAdd from './QuickAdd';
import PayScreen from './PayScreen';
import { custKey } from './floorData';
import { matches, parseSearch } from './orderSearch';
import './Bar.css';
import './OrderScreen.css';

const FAV_KEY = 'orderFavourites';
const readFavs = () => {
  try {
    return JSON.parse(localStorage.getItem(FAV_KEY)) || {};
  } catch {
    return {};
  }
};

// The order screen, built for speed: type or tap on the left, the table's sent and new
// dishes on the right, Send or Bill at the bottom. Enter adds the first match; Enter on
// an empty box sends.
export default function OrderScreen({ lodge, permissions = [], initialSide = 'restaurant', initialTable = null, onBack, onPlaced, onBarBill }) {
  const token = barToken();
  const toast = useToast();
  const can = (p) => permissions.includes(p);
  const canBar = Boolean(lodge?.hasBar) && can('bar.take');
  const canRest = Boolean(lodge?.servesFood) && can('orders.take');
  const [side, setSide] = useState((initialSide === 'restaurant' && canRest) || !canBar ? 'restaurant' : 'bar');
  const restaurant = side === 'restaurant';

  const [food, setFood] = useState(null);
  const [drinks, setDrinks] = useState(null);
  const [targets, setTargets] = useState({ tables: [], guests: [] });
  const [openCustomers, setOpenCustomers] = useState({});
  const [source, setSource] = useState(initialTable ? 'TABLE' : 'COUNTER');
  const [targetId, setTargetId] = useState(initialTable ? String(initialTable) : '');
  const [customer, setCustomer] = useState('');
  const [phone, setPhone] = useState('');
  const [note, setNote] = useState('');
  const [cart, setCart] = useState([]);
  const [sent, setSent] = useState([]);
  const [tab, setTab] = useState('fav');
  const [search, setSearch] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [pay, setPay] = useState(null);
  const [menuRead, setMenuRead] = useState(0);
  const [favs] = useState(readFavs);

  useEffect(() => {
    let live = true;
    if (canBar) apiGet('/bar/menu', { token }).then((m) => live && setDrinks(m)).catch((e) => live && setError(errText(e, 'Could not load the drinks.')));
    if (lodge?.servesFood) apiGet(canBar ? '/bar/food-menu' : '/menu', { token }).then((f) => live && setFood(f.sections || [])).catch((e) => live && setError(errText(e, 'Could not load the menu.')));
    return () => {
      live = false;
    };
  }, [token, canBar, lodge?.servesFood, menuRead]);

  useEffect(() => {
    let live = true;
    apiGet('/tables/customers', { token }).then((d) => live && setOpenCustomers(d.customers || {})).catch(() => {});
    const load = restaurant
      ? Promise.all([
          lodge?.foodTableService ? apiGet('/tables', { token }) : { tables: [] },
          lodge?.foodRoomService ? apiGet('/orders/room-guests', { token }) : { guests: [] },
        ]).then(([t, g]) => ({ tables: t.tables.filter((x) => x.isActive !== false), guests: g.guests }))
      : apiGet('/bar/targets', { token });
    load.then((t) => live && setTargets(t)).catch(() => {});
    return () => {
      live = false;
    };
  }, [token, restaurant, lodge?.foodTableService, lodge?.foodRoomService]);

  // Dishes and drinks as one list of things to tap, each with its sizes.
  const catalogue = useMemo(() => {
    const dishes = (food || [])
      .filter((s) => s.isActive)
      .flatMap((s) =>
        s.items
          .filter((i) => i.isActive && i.isAvailable)
          .map((i) => ({
            key: `f${i.id}`,
            name: i.name,
            group: `f${s.id}`,
            groupName: s.name,
            veg: i.foodType !== 'NON_VEG',
            sizes: (i.portions.length ? i.portions.filter((p) => p.isAvailable) : [{ id: null, label: '', price: i.price, stockQty: i.stockQty }]).map((p) => ({
              label: p.label,
              price: p.price,
              left: p.stockQty ?? null,
              line: { key: `f${i.id}:${p.id ?? ''}`, kind: 'FOOD', itemId: i.id, portionId: p.id, name: i.name, size: p.label, price: p.price, max: p.stockQty },
            })),
          }))
          .filter((i) => i.sizes.length)
      );
    const names = new Map((drinks?.categories || []).map((c) => [c.id, c.name]));
    const bottles = (drinks?.products || [])
      .filter((p) => p.isActive && p.sizes.some((s) => s.isActive))
      .map((p) => ({
        key: `d${p.id}`,
        name: p.name,
        extra: p.brand || '',
        group: `d${p.categoryId ?? 0}`,
        groupName: names.get(p.categoryId) || 'Drinks',
        stock: p.stockMl <= 0 ? 'Out of stock' : p.isLow ? 'Low stock' : '',
        sizes: p.sizes
          .filter((s) => s.isActive)
          .map((s) => ({
            label: s.label,
            price: s.price,
            left: s.isAvailable && p.stockMl >= s.ml ? null : 0,
            line: { key: `d${s.id}`, kind: 'DRINK', menuItemId: s.id, name: p.name, size: s.label, price: s.price, productId: p.id, ml: s.ml, stockMl: p.stockMl },
          })),
      }));
    return restaurant ? [...dishes, ...bottles] : [...bottles, ...dishes];
  }, [food, drinks, restaurant]);

  const groups = useMemo(() => [['fav', 'Favourites'], ...new Map(catalogue.map((i) => [i.group, i.groupName]))], [catalogue]);

  const { words, qty: qtyTyped } = parseSearch(search);
  const typed = words.join(' ');
  const shown = useMemo(() => {
    const want = typed.split(' ').filter(Boolean);
    if (want.length) {
      return catalogue
        .map((i) => ({ ...i, sizes: i.sizes.filter((s) => matches(want, `${i.name} ${i.extra || ''} ${s.label}`)) }))
        .filter((i) => i.sizes.length)
        .sort((a, b) => Number(!a.name.toLowerCase().startsWith(want[0])) - Number(!b.name.toLowerCase().startsWith(want[0])));
    }
    if (tab !== 'fav') return catalogue.filter((i) => i.group === tab);
    // Favourites: what this device orders most, topped up from the start of the menu.
    return [...catalogue].sort((a, b) => (favs[b.key] || 0) - (favs[a.key] || 0)).slice(0, 12);
  }, [catalogue, typed, tab, favs]);

  // Drinks of every size pour from the same bottles.
  const most = (line) => {
    if (line.kind !== 'DRINK') return Math.min(line.max ?? 100, 100);
    const used = cart.reduce((a, l) => (l.productId === line.productId && l.key !== line.key ? a + l.ml * l.qty : a), 0);
    return Math.max(0, Math.min(100, Math.floor((line.stockMl - used) / line.ml)));
  };
  const setQty = (line, want) => {
    const qty = Math.min(want, most(line));
    if (qty < want && qty < 100) toast.show(`Not enough stock of ${line.name}${line.size ? ` ${line.size}` : ''}.`, 'error');
    setCart((c) => {
      if (qty < 1) return c.filter((l) => l.key !== line.key);
      return c.some((l) => l.key === line.key) ? c.map((l) => (l.key === line.key ? { ...l, qty } : l)) : [...c, { ...line, qty }];
    });
  };
  const qtyOf = (key) => cart.find((l) => l.key === key)?.qty || 0;
  const add = (line, n = 1) => setQty(line, qtyOf(line.key) + n);

  // The last round again, as far as it is still on the menu.
  const repeat = () => {
    const last = [...sent].sort((a, b) => new Date(b.placed) - new Date(a.placed))[0];
    const all = catalogue.flatMap((i) => i.sizes);
    const found = (last?.lines || [])
      .map((l) => ({
        qty: l.quantity,
        size: all.find((s) =>
          l.menuItemId != null
            ? s.line.itemId === l.menuItemId && (s.line.portionId ?? null) === (l.portionId ?? null)
            : s.line.name === l.name && s.line.size === (l.size || '')
        ),
      }))
      .filter((r) => r.size && r.size.left !== 0);
    if (!found.length) return toast.show('Nothing from the last round is on the menu now.', 'error');
    for (const r of found) add(r.size.line, r.qty);
    return undefined;
  };

  const table = targets.tables.find((t) => String(t.id) === String(targetId));
  const guest = source === 'ROOM' ? targets.guests.find((g) => String(g.bookingId) === String(targetId)) : null;
  const where =
    source === 'TABLE' ? (table ? `Table ${table.label}` : 'Choose a table') : source === 'ROOM' ? (guest ? `Room ${guest.roomNumber}` : 'Choose a room') : source === 'PARCEL' ? 'Parcel' : 'Counter';
  const count = cart.reduce((s, l) => s + l.qty, 0);
  const newTotal = cart.reduce((s, l) => s + l.price * l.qty, 0);
  const sentTotal = source === 'TABLE' ? sent.reduce((s, o) => s + o.subtotal, 0) : 0;
  const canBill = can(restaurant ? 'billing.manage' : 'bar.bill');
  // Each customer at a table pays separately.
  const customers = source === 'TABLE' ? [...new Map(sent.map((o) => [custKey(o.customerTag), o.customerTag])).entries()] : [];

  const send = async (billNow = false) => {
    if (busy || !cart.length) return;
    setError('');
    if (source === 'TABLE' && !targetId) return void setError('Choose a table.');
    if (source === 'ROOM' && !guest) return void setError('Choose a room.');
    const mobile = phone.replace(/\D/g, '').replace(/^(91|0)(?=\d{10}$)/, '');
    if (source !== 'ROOM' && phone.trim() && mobile.length !== 10) return void setError('Enter a 10-digit mobile number, or leave it blank.');
    setBusy(true);
    const walkIn = source === 'COUNTER' || source === 'PARCEL';
    const foodLines = cart.filter((l) => l.kind === 'FOOD').map((l) => ({ itemId: l.itemId, portionId: l.portionId, quantity: l.qty }));
    const drinkLines = cart.filter((l) => l.kind === 'DRINK').map((l) => ({ menuItemId: l.menuItemId, quantity: l.qty }));
    const base = {
      tableId: source === 'TABLE' ? Number(targetId) : null,
      roomId: guest?.roomId ?? null,
      bookingId: guest?.bookingId ?? null,
      customerTag: source === 'TABLE' ? customer.trim() || null : null,
      isParcel: source === 'PARCEL',
    };
    let res;
    try {
      res = restaurant
        ? await apiPost('/orders', { ...base, guestName: walkIn ? customer : '', guestPhone: walkIn ? mobile : '', note: note.trim(), items: foodLines, drinkItems: drinkLines }, { token })
        : await apiPost(
            '/bar/orders',
            { ...base, source: source === 'PARCEL' ? 'COUNTER' : source, guestName: guest ? guest.guestName : customer || null, guestPhone: guest ? guest.guestPhone : mobile || null, items: drinkLines, foodItems: foodLines },
            { token }
          );
    } catch (e) {
      setError(errText(e, 'Could not send the order.'));
      // Most often something sold out meanwhile.
      setMenuRead((v) => v + 1);
      setBusy(false);
      return;
    }

    const used = readFavs();
    for (const l of cart) {
      const key = l.kind === 'FOOD' ? `f${l.itemId}` : `d${l.productId}`;
      used[key] = (used[key] || 0) + l.qty;
    }
    localStorage.setItem(FAV_KEY, JSON.stringify(used));

    const kot = {
      title: 'KOT',
      where: `${restaurant ? 'Restaurant' : 'Bar'} - ${where}`,
      guest: customer || null,
      note: restaurant ? note.trim() || null : null,
      items: cart.map((l) => ({ name: `${l.name}${l.size ? ` ${l.size}` : ''}`, qty: l.qty })),
    };
    const placed = { id: res.id, orderNumber: res.orderNumber, side, kot, billNow: null };
    const tag = custKey(customer);
    if (!billNow) return void onPlaced(placed);
    if (!restaurant) {
      const pickKey = source === 'TABLE' ? `T${targetId}~${encodeURIComponent(tag)}` : source === 'ROOM' ? `R${guest.roomId}` : `C${res.id}`;
      return void onPlaced({ ...res, ...placed, billNow: { side: 'bar', pickKey } });
    }
    // The order is in. If it cannot be marked for billing, it is still billed from Bills.
    try {
      await apiPost(`/orders/${res.id}/ready-to-bill`, {}, { token });
    } catch (e) {
      toast.show(errText(e, 'Order sent, but it could not be opened for billing.'), 'error');
      return void onPlaced(placed);
    }
    setCart([]);
    setBusy(false);
    setPay({
      tab: source === 'TABLE' ? `table-${targetId}~${encodeURIComponent(tag)}` : source === 'ROOM' ? `room-booking-${guest.bookingId}` : `counter-${res.id}`,
      label: source === 'TABLE' && customer.trim() ? `${where} · ${customer.trim()}` : walkIn ? `${where} · #${res.orderNumber}` : where,
      placed,
    });
  };

  const onSearchKey = (e) => {
    if (e.key === 'Escape') return void setSearch('');
    if (e.key !== 'Enter') return;
    e.preventDefault();
    if (!words.length) return void send();
    const first = shown[0]?.sizes.find((s) => s.left !== 0);
    if (!first) return;
    add(first.line, qtyTyped);
    setSearch('');
  };

  // Bill what has already been sent.
  const billSent = (key, tag) => {
    if (!restaurant) return onBarBill(`T${targetId}~${encodeURIComponent(key)}`);
    return setPay({ tab: `table-${targetId}~${encodeURIComponent(key)}`, label: tag ? `${where} · ${tag}` : where });
  };

  if ((lodge?.servesFood && !food) || (canBar && !drinks)) return error ? <p className="bar-note bar-note--error" role="alert">{error}</p> : <PageLoader label="Loading the menu" />;

  const sources = [
    ['COUNTER', 'Counter'],
    ['PARCEL', 'Parcel'],
    ...(!restaurant || lodge?.foodTableService ? [['TABLE', 'Table']] : []),
    ...(!restaurant || lodge?.foodRoomService ? [['ROOM', 'Room']] : []),
  ];

  return (
    <div className="pos">
      <header className="pos__top">
        <button type="button" className="bar-btn pos__back" onClick={onBack}>← {initialTable ? 'Tables' : 'Orders'}</button>
        <h2>{where}</h2>
        {!initialTable && (
          <>
            {canBar && canRest && <Seg value={side} onChange={(v) => { setSide(v); setSource('COUNTER'); setTargetId(''); setSent([]); setTab('fav'); }} options={[['restaurant', 'Restaurant'], ['bar', 'Bar']]} />}
            <Seg value={source} onChange={(v) => { setSource(v); setTargetId(''); setSent([]); }} options={sources} />
            {(source === 'TABLE' || source === 'ROOM') && (
              <select value={targetId} onChange={(e) => { setTargetId(e.target.value); setSent([]); }} aria-label={source === 'TABLE' ? 'Table' : 'Room'}>
                <option value="">Choose…</option>
                {source === 'TABLE'
                  ? targets.tables.map((t) => <option key={t.id} value={t.id}>{t.label}</option>)
                  : targets.guests.map((g) => <option key={g.bookingId} value={g.bookingId}>{g.roomNumber}{g.guestName ? ` · ${g.guestName}` : ''}</option>)}
              </select>
            )}
          </>
        )}
        {source === 'TABLE' && sent.length > 0 && <button type="button" className="bar-btn pos__repeat" onClick={repeat}>↻ Repeat last round</button>}
      </header>
      {error && <p className="bar-note bar-note--error" role="alert">{error}</p>}

      <div className="pos__body">
        <section className="pos__menu" aria-label="Menu">
          <input className="pos__search" value={search} onChange={(e) => setSearch(e.target.value)} onKeyDown={onSearchKey}
            placeholder="Type a name: paneer*2, pt, whisky 60, then Enter" aria-label="Search and add" />
          {!words.length && (
            <div className="pos__tabs" role="group" aria-label="Sections">
              {groups.map(([key, label]) => (
                <button key={key} type="button" aria-pressed={tab === key} onClick={() => setTab(key)}>{label}</button>
              ))}
            </div>
          )}
          {!shown.length && <p className="pos__none">Nothing matches.</p>}
          <div className="pos__grid">
            {shown.map((item, n) => {
              const inCart = item.sizes.reduce((a, s) => a + qtyOf(s.line.key), 0);
              const single = item.sizes.length === 1 ? item.sizes[0] : null;
              const head = (
                <>
                  <span className="pos__name">
                    {item.veg != null && <i className={`bar-veg bar-veg--${item.veg ? 'veg' : 'non'}`} role="img" aria-label={item.veg ? 'Veg' : 'Non-veg'} />}
                    {item.name}
                  </span>
                  {item.stock && <small className="pos__stock">{item.stock}</small>}
                </>
              );
              return (
                <div key={item.key} className={`pos__tile${words.length && n === 0 ? ' pos__tile--first' : ''}${inCart ? ' pos__tile--on' : ''}`}>
                  {inCart > 0 && <em className="pos__count">{inCart}</em>}
                  {single ? (
                    <button type="button" className="pos__tap" disabled={single.left === 0} onClick={() => add(single.line)}>
                      {head}
                      <span className="pos__price">
                        {formatPrice(single.price)}{single.label ? ` · ${single.label}` : ''}
                        {single.left != null && <small>{single.left ? `${single.left} left` : 'Sold out'}</small>}
                      </span>
                    </button>
                  ) : (
                    <>
                      <div className="pos__head">{head}</div>
                      <div className="pos__sizes">
                        {item.sizes.map((s) => (
                          <button key={s.line.key} type="button" disabled={s.left === 0} onClick={() => add(s.line)} aria-label={`Add ${item.name} ${s.label}`}>
                            <b>{s.label}</b>
                            <span>{formatPrice(s.price)}</span>
                          </button>
                        ))}
                      </div>
                    </>
                  )}
                </div>
              );
            })}
          </div>
        </section>

        <aside className="pos__order" id="pos-order" aria-label="Order">
          <div className="pos__scroll">
            {source === 'TABLE' && targetId && (
              <TableOrders key={`${side}-${targetId}`} lodge={lodge} permissions={permissions} isBar={!restaurant} tableId={targetId} label={table?.label ?? ''} hideBill onOrders={setSent} />
            )}
            <h3 className="pos__label">New{count > 0 ? ` · ${count}` : ''}</h3>
            {!cart.length && <p className="pos__none">Tap a dish, or type its name below.</p>}
            {cart.map((l) => (
              <div className="pos__line" key={l.key}>
                <span className="pos__line-name">
                  <b>{l.name}</b>
                  <small>{l.size ? `${l.size} · ` : ''}{formatPrice(l.price)}</small>
                </span>
                <span className="pos__step">
                  <button type="button" onClick={() => setQty(l, l.qty - 1)} aria-label={`Fewer ${l.name}`}>−</button>
                  <b>{l.qty}</b>
                  <button type="button" onClick={() => setQty(l, l.qty + 1)} aria-label={`More ${l.name}`}>+</button>
                </span>
                <b className="pos__amount">{formatPrice(l.price * l.qty)}</b>
              </div>
            ))}
            <QuickAdd
              options={catalogue.flatMap((i) =>
                i.sizes.filter((s) => s.left !== 0).map((s) => ({ line: s.line, price: s.price, label: `${i.name}${s.label ? ` ${s.label}` : ''}`, search: `${i.name} ${i.extra || ''} ${s.label}` }))
              )}
              onAdd={add}
              lines={cart.length + sent.reduce((n, o) => n + o.lines.length, 0)}
              onEmptyEnter={() => send()}
            />
            <details className="pos__more">
              <summary>Customer{restaurant ? ' and kitchen note' : ''}</summary>
              <label>{source === 'TABLE' ? 'Who at the table (billed separately)' : 'Name'}
                <input value={customer} maxLength={60} list="pos-customers" onChange={(e) => setCustomer(e.target.value)} />
              </label>
              <datalist id="pos-customers">{(openCustomers[targetId] || []).map((c) => <option key={c} value={c} />)}</datalist>
              {(source === 'COUNTER' || source === 'PARCEL') && (
                <label>Mobile<input type="tel" inputMode="numeric" maxLength={14} value={phone} onChange={(e) => setPhone(e.target.value)} /></label>
              )}
              {restaurant && <label>Kitchen note<input value={note} maxLength={300} placeholder="e.g. less spicy" onChange={(e) => setNote(e.target.value)} /></label>}
            </details>
          </div>

          <footer className="pos__foot">
            <div className="pos__total">
              <span>Total<small>{sentTotal > 0 && newTotal > 0 ? `${formatPrice(sentTotal)} sent + ${formatPrice(newTotal)} new` : 'Tax is added on the bill'}</small></span>
              <b>{formatPrice(sentTotal + newTotal)}</b>
            </div>
            <div className="pos__actions">
              <button type="button" className="pos__send" disabled={!cart.length || busy} onClick={() => send()}>{busy ? 'Sending…' : `Send${count ? ` · ${count}` : ''}`}</button>
              {canBill && cart.length > 0 && <button type="button" className="pos__bill" disabled={busy} onClick={() => send(true)}>Send &amp; bill</button>}
              {canBill && !cart.length &&
                (customers.length ? (
                  customers.map(([key, tag]) => (
                    <button key={key} type="button" className="pos__bill" onClick={() => billSent(key, tag)}>Bill{customers.length > 1 ? ` ${tag || 'table'}` : ''}</button>
                  ))
                ) : (
                  <button type="button" className="pos__bill" disabled>Bill</button>
                ))}
            </div>
          </footer>
        </aside>
      </div>

      {/* Phones: the order is below the menu, so keep it in reach. */}
      {cart.length > 0 && (
        <button type="button" className="pos__fab" onClick={() => document.getElementById('pos-order')?.scrollIntoView({ behavior: 'smooth' })}>
          <span>{count} new</span><b>{formatPrice(sentTotal + newTotal)}</b><span>Review ↓</span>
        </button>
      )}

      {pay && (
        <PayScreen
          lodge={lodge}
          tab={pay.tab}
          label={pay.label}
          onClose={() => {
            setPay(null);
            // Sent from here just before billing: tell the host, which goes back to the tables.
            if (pay.placed) onPlaced(pay.placed);
            else onBack();
          }}
        />
      )}
    </div>
  );
}
