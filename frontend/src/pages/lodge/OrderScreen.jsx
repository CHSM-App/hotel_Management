import { useEffect, useMemo, useState } from 'react';
import { apiGet, apiPost } from '../../lib/api';
import PageLoader from '../../components/PageLoader';
import { useToast } from '../../components/Toast';
import { Seg, SideTag } from './BarBits';
import { barToken, errText } from './barFormat';
import { formatPrice } from './priceFormat';
import TableOrders from './TableOrders';
import QuickAdd from './QuickAdd';
import Billing from './Billing';
import { custKey } from './floorData';
import { matches, parseSearch } from './orderSearch';
import './Bar.css';
import './OrderScreen.css';

const FAV_KEY = 'orderFavourites';
// Chrome and Edge can style a select's list; elsewhere it stays plain text.
const STYLED_SELECT = Boolean(window.CSS?.supports?.('appearance', 'base-select'));
const WIDTH_KEY = 'orderPanelWidth';
const WIDTH = { min: 300, usual: 370, max: 640 };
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
  const restaurant = side === 'restaurant'; // whose order this is: its tables and its bill
  // The menu being looked at is a separate choice: one order can take from both.
  const [menuSide, setMenuSide] = useState(side);

  const [food, setFood] = useState(null);
  const [drinks, setDrinks] = useState(null);
  const [targets, setTargets] = useState({ tables: [], guests: [] });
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
  // How wide this device likes the order panel.
  const [width, setWidth] = useState(() => Number(localStorage.getItem(WIDTH_KEY)) || WIDTH.usual);
  const resize = (px) => {
    const next = Math.round(Math.min(WIDTH.max, Math.max(WIDTH.min, px)));
    setWidth(next);
    localStorage.setItem(WIDTH_KEY, next);
  };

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
    // Each menu shows its own things only.
    return menuSide === 'restaurant' ? dishes : bottles;
  }, [food, drinks, menuSide]);

  const groups = useMemo(() => [['fav', 'Favourites'], ...new Map(catalogue.map((i) => [i.group, i.groupName]))], [catalogue]);

  const { words, qty: qtyTyped } = parseSearch(search);
  const typed = words.join(' ');
  const shown = useMemo(() => {
    const want = typed.split(' ').filter(Boolean);
    if (!want.length) return [];
    return catalogue
      .map((i) => ({ ...i, sizes: i.sizes.filter((s) => matches(want, `${i.name} ${i.extra || ''} ${s.label}`)) }))
      .filter((i) => i.sizes.length)
      .sort((a, b) => Number(!a.name.toLowerCase().startsWith(want[0])) - Number(!b.name.toLowerCase().startsWith(want[0])));
  }, [catalogue, typed]);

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

  const table = targets.tables.find((t) => String(t.id) === String(targetId));
  const guest = source === 'ROOM' ? targets.guests.find((g) => String(g.bookingId) === String(targetId)) : null;
  const where =
    source === 'TABLE' ? (table ? `Table ${table.label}` : 'Choose a table') : source === 'ROOM' ? (guest ? `Room ${guest.roomNumber}` : 'Choose a room') : source === 'PARCEL' ? 'Parcel' : 'Counter';
  const count = cart.reduce((s, l) => s + l.qty, 0);
  const newTotal = cart.reduce((s, l) => s + l.price * l.qty, 0);
  const sentTotal = source === 'TABLE' ? sent.reduce((s, o) => s + o.subtotal, 0) : 0;
  const canBill = can(restaurant ? 'billing.manage' : 'bar.bill');
  // A table runs one order: more dishes join the same bill. (An older order under a
  // customer's name keeps its key until it is billed.)
  const onTable = source === 'TABLE' && sent.length > 0;
  const tableKey = onTable ? custKey(sent[0].customerTag) : '';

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
      customerTag: null,
      isParcel: source === 'PARCEL',
    };
    let res;
    try {
      res = restaurant
        ? await apiPost('/orders', { ...base, guestName: source === 'ROOM' ? '' : customer, guestPhone: source === 'ROOM' ? '' : mobile, note: note.trim(), items: foodLines, drinkItems: drinkLines }, { token })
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
      guest: customer || guest?.guestName || null,
      note: restaurant ? note.trim() || null : null,
      items: cart.map((l) => ({ name: `${l.name}${l.size ? ` ${l.size}` : ''}`, qty: l.qty })),
    };
    const placed = { id: res.id, orderNumber: res.orderNumber, side, kot, billNow: null };
    if (!billNow) return void onPlaced(placed);
    if (!restaurant) {
      const pickKey = source === 'TABLE' ? `T${targetId}~` : source === 'ROOM' ? `R${guest.roomId}` : `C${res.id}`;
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
      tab: source === 'TABLE' ? `table-${targetId}~` : source === 'ROOM' ? `room-booking-${guest.bookingId}` : `counter-${res.id}`,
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

  const pickTarget = (id) => {
    setTargetId(id);
    setSent([]);
    setCustomer('');
    setError('');
  };

  // Guests change tables: their order goes with them. Dishes not yet sent stay in the
  // order being typed.
  const moveTo = async (to) => {
    setBusy(true);
    setError('');
    const body = { toTableId: Number(to.id) };
    const moved = `Order moved to table ${to.label}.`;
    try {
      await apiPost(`/tables/${targetId}/move-orders`, body, { token });
      pickTarget(to.id);
      toast.show(moved, 'success');
    } catch (e) {
      setError(errText(e, 'Could not move the order.'));
    }
    setBusy(false);
  };
  const choices =
    source === 'TABLE'
      ? targets.tables.map((t) => ({ id: String(t.id), label: t.label, note: t.seats ? `${t.seats} seats` : '' }))
      : (targets.guests ?? []).map((g) => ({ id: String(g.bookingId), label: g.roomNumber, note: g.guestName || '' }));

  // Restaurant and bar have their own tables, so the table is picked again; a room is the
  // same guest either way. What is already typed stays.
  const changeSide = (next) => {
    const room = source === 'ROOM' && (next === 'bar' || lodge?.foodRoomService);
    const table = source === 'TABLE' && (next === 'bar' || lodge?.foodTableService);
    setSide(next);
    if (room) return;
    if (!table) setSource(source === 'PARCEL' ? 'PARCEL' : 'COUNTER');
    setTargets({ tables: [], guests: [] });
    pickTarget('');
  };

  // Picking another table while this one has an order asks whether the customer is moving
  // there. Cancel just opens the other table, to take its order.
  const chooseTable = (id) => {
    const to = choices.find((o) => o.id === id);
    const ask = source === 'TABLE' && to && sent.length > 0;
    if (ask && window.confirm(`Move the customer and their order from table ${table?.label} to table ${to.label}?\n\nOK: move them.\nCancel: only open table ${to.label}.`)) moveTo(to);
    else pickTarget(id);
  };

  // Bill what has already been sent.
  const billSent = () => {
    if (!restaurant) return onBarBill(`T${targetId}~${encodeURIComponent(tableKey)}`);
    return setPay({ tab: `table-${targetId}~${encodeURIComponent(tableKey)}`, label: where });
  };

  // The whole menu as one list, section after section. Favourites (what this device
  // orders most) lead it once there are any.
  const sections = words.length
    ? [{ key: 'found', items: shown }]
    : groups
        .map(([key, label]) => ({
          key,
          label,
          items: key === 'fav' ? catalogue.filter((i) => favs[i.key]).sort((a, b) => favs[b.key] - favs[a.key]).slice(0, 8) : catalogue.filter((i) => i.group === key),
        }))
        .filter((s) => s.items.length);
  const at = sections.some((s) => s.key === tab) ? tab : sections[0]?.key;
  const jump = (key) => {
    const card = document.getElementById(`pos-sec-${key}`);
    card.open = true;
    document.getElementById('pos-list').scrollTop = card.offsetTop;
    setTab(key);
  };

  const veg = (item) => item.veg != null && <i className={`bar-veg bar-veg--${item.veg ? 'veg' : 'non'}`} role="img" aria-label={item.veg ? 'Veg' : 'Non-veg'} />;

  // One size, with its own stepper.
  const sizeRow = (item, s, title) => {
    const n = qtyOf(s.line.key);
    const name = `${item.name}${s.label ? ` · ${s.label}` : ''}`;
    const full = s.left === 0 || n >= most(s.line);
    return (
      <div key={s.line.key} className={`pos__row${n ? ' pos__row--on' : ''}`}>
        <button type="button" className="pos__row-name" disabled={full} onClick={() => add(s.line)}>
          {title == null && veg(item)}
          <span>
            {title ?? name}
            {(item.stock || s.left != null) && <small>{s.left === 0 ? 'Sold out' : s.left != null ? `${s.left} left` : item.stock}</small>}
          </span>
        </button>
        <b className="pos__row-price">{formatPrice(s.price)}</b>
        <span className="pos__qty">
          <button type="button" disabled={!n} onClick={() => setQty(s.line, n - 1)} aria-label={`Fewer ${name}`}>−</button>
          <b>{n || '–'}</b>
          <button type="button" disabled={full} onClick={() => add(s.line)} aria-label={`Add ${name}`}>+</button>
        </span>
      </div>
    );
  };

  // An item with several sizes is one row; the size is picked in a dropdown under it. It is a
  // native popover, so Escape and a tap outside close it. `at` keeps ids apart between lists.
  const row = (item, at) => {
    if (item.sizes.length === 1) return sizeRow(item, item.sizes[0]);
    const n = item.sizes.reduce((a, s) => a + qtyOf(s.line.key), 0);
    const drop = `sizes-${at}-${item.key}`;
    return (
      <div key={item.key} className={`pos__row${n ? ' pos__row--on' : ''}`}>
        <button type="button" className="pos__row-name" popoverTarget={drop}>
          {veg(item)}
          <span>{item.name}<small>{item.sizes.length} sizes</small></span>
        </button>
        <b className="pos__row-price">{formatPrice(Math.min(...item.sizes.map((s) => s.price)))}+</b>
        <button type="button" className="pos__pick" popoverTarget={drop} aria-label={`Choose size of ${item.name}`}>
          {n ? `${n} added` : 'Select'} ▾
        </button>
        <div id={drop} popover="auto" className="pos__drop" aria-label={`Sizes of ${item.name}`}>
          <div className="pos__rows">{item.sizes.map((s) => sizeRow(item, s, s.label))}</div>
        </div>
      </div>
    );
  };
  const card = ({ key, label, items }) => {
    const added = items.reduce((a, i) => a + i.sizes.reduce((b, s) => b + qtyOf(s.line.key), 0), 0);
    return (
      <details key={key} id={`pos-sec-${key}`} className="pos__cat" open={key === sections[0].key} onToggle={(e) => e.currentTarget.open && setTab(key)}>
        <summary>
          {label}
          <small>{items.length} {items.length === 1 ? 'item' : 'items'}</small>
          {added > 0 && <em>{added} added</em>}
        </summary>
        <div className="pos__rows">{items.map((i) => row(i, key))}</div>
      </details>
    );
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
      {error && <p className="bar-note bar-note--error" role="alert">{error}</p>}

      <div className="pos__body" style={{ '--order-w': `${width}px` }}>
        <section className="pos__menu" aria-label="Menu">
          <header className="pos__bar">
            <button type="button" className="pos__back" onClick={onBack} aria-label={`Back to ${initialTable ? 'tables' : 'orders'}`}>←</button>
            {canBar && canRest && (
              <Seg value={menuSide} onChange={(v) => { setMenuSide(v); setTab('fav'); setSearch(''); }} options={[['restaurant', 'Restaurant'], ['bar', 'Bar']]} />
            )}
            <input className="pos__search" value={search} onChange={(e) => setSearch(e.target.value)} onKeyDown={onSearchKey}
              placeholder="Search dish, e.g. paneer*2" aria-label="Search and add" />
          </header>
          {!words.length && (
            <div className="pos__tabs" role="group" aria-label="Sections" onWheel={(e) => { e.currentTarget.scrollLeft += e.deltaY; }}>
              {sections.map(({ key, label }) => (
                <button key={key} type="button" aria-pressed={at === key} onClick={() => jump(key)}>{label}</button>
              ))}
            </div>
          )}
          {words.length > 0 && !shown.length && <p className="pos__none">Nothing matches.</p>}
          <div className="pos__list" id="pos-list">
            {words.length > 0 && <div className="pos__rows">{shown.map((i) => row(i, 'found'))}</div>}
            {!words.length && sections.map(card)}
          </div>
        </section>

        <aside className="pos__order" id="pos-order" aria-label="Order">
          <div
            className="pos__grip"
            role="separator"
            tabIndex={0}
            aria-orientation="vertical"
            aria-label="Order panel width"
            aria-valuenow={width}
            aria-valuemin={WIDTH.min}
            aria-valuemax={WIDTH.max}
            title="Drag to resize. Double-click to reset."
            onPointerDown={(e) => {
              e.preventDefault();
              e.currentTarget.setPointerCapture(e.pointerId);
            }}
            onPointerMove={(e) => {
              if (e.currentTarget.hasPointerCapture(e.pointerId)) resize(e.currentTarget.parentElement.getBoundingClientRect().right - e.clientX);
            }}
            onDoubleClick={() => resize(WIDTH.usual)}
            onKeyDown={(e) => {
              const step = { ArrowLeft: 20, ArrowRight: -20 }[e.key];
              if (!step) return;
              e.preventDefault();
              resize(width + step);
            }}
          />
          <header className="pos__for">
            {canBar && canRest ? (
              <select className="pos__tag" aria-label="Order is for" value={side} onChange={(e) => changeSide(e.target.value)}>
                <option value="restaurant">Restaurant</option>
                <option value="bar">Bar</option>
              </select>
            ) : (
              <SideTag bar={!restaurant} />
            )}
            <h2>{where}</h2>
            {guest?.guestName && <span>{guest.guestName}</span>}
          </header>
          <div className="pos__dest">
            <label className="pos__field">
              <span>Order type</span>
              <select value={source} onChange={(e) => { setSource(e.target.value); pickTarget(''); }}>
                {sources.map(([value, label]) => <option key={value} value={value}>{label}</option>)}
              </select>
            </label>
            {(source === 'TABLE' || source === 'ROOM') && (
              <label className={`pos__field${targetId ? '' : ' pos__field--ask'}`}>
                <span>{source === 'TABLE' ? 'Table' : 'Room'}</span>
                <select value={targetId} onChange={(e) => chooseTable(e.target.value)}>
                  <option value="">{choices.length ? 'Choose…' : source === 'TABLE' ? 'No tables yet' : 'No guests'}</option>
                  {choices.map((o) => {
                    const name = source === 'ROOM' ? o.note : '';
                    // Styled, the name is a second column drawn from data-note, and the
                    // closed box shows just the number.
                    return (
                      <option key={o.id} value={o.id} data-num={o.label} data-note={(STYLED_SELECT && name) || undefined}>
                        {name && !STYLED_SELECT ? `${o.label}\u2003\u2003${name}` : o.label}
                      </option>
                    );
                  })}
                </select>
              </label>
            )}
          </div>
          <div className="pos__scroll">
            {/* A room's guest is on the booking already, so their details are filled in. */}
            <details className="pos__more" open>
              <summary>Customer{restaurant ? ' and kitchen note' : ''}</summary>
              <div>
                <label>Name<input value={source === 'ROOM' ? guest?.guestName ?? '' : customer} readOnly={source === 'ROOM'} maxLength={60} onChange={(e) => setCustomer(e.target.value)} /></label>
                <label>Mobile<input type="tel" inputMode="numeric" maxLength={14} value={source === 'ROOM' ? guest?.guestPhone ?? '' : phone} readOnly={source === 'ROOM'} onChange={(e) => setPhone(e.target.value)} /></label>
                {restaurant && <label className="pos__more-note">Kitchen note<input value={note} maxLength={300} placeholder="e.g. less spicy" onChange={(e) => setNote(e.target.value)} /></label>}
              </div>
            </details>
            {source === 'TABLE' && targetId && (
              <TableOrders key={`${side}-${targetId}`} lodge={lodge} permissions={permissions} isBar={!restaurant} tableId={targetId} label={table?.label ?? ''} hideBill onOrders={setSent} />
            )}
            {cart.length > 0 && <h3 className="pos__label">New · {count}</h3>}
            {cart.map((l) => (
              <div className="pos__line" key={l.key}>
                <span className="pos__line-name">
                  <b>{l.name}{l.size ? ` · ${l.size}` : ''}</b>
                </span>
                <span className="pos__step">
                  <button type="button" onClick={() => setQty(l, l.qty - 1)} aria-label={`Fewer ${l.name}`}>−</button>
                  <input
                    key={l.qty}
                    defaultValue={l.qty}
                    inputMode="numeric"
                    maxLength={3}
                    aria-label={`Quantity of ${l.name}${l.size ? ` ${l.size}` : ''}`}
                    onFocus={(e) => e.target.select()}
                    onKeyDown={(e) => e.key === 'Enter' && e.currentTarget.blur()}
                    onBlur={(e) => {
                      // Empty or 0 is left as it was: − removes a line.
                      const n = parseInt(e.target.value, 10);
                      e.target.value = l.qty;
                      if (n >= 1) setQty(l, n);
                    }}
                  />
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
                (onTable ? (
                  <button type="button" className="pos__bill" onClick={billSent}>Bill</button>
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

      {/* The same Issue Bill window as everywhere else. */}
      {pay && (
        <Billing
          lodge={lodge}
          billNowTab={pay}
          modalOnly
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
