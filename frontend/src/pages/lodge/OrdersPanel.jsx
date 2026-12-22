import { Fragment, useCallback, useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import Billing from './Billing';
import { apiGet, apiPost, apiPatch, ApiError, API_BASE } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { readCache, writeCache } from '../../lib/dataCache';
import { formatPrice } from './priceFormat';
import { printKot } from './barFormat';
import Req from '../../components/RequiredMark';
import './forms.css';
import './MenuPanel.css';
import './OrdersPanel.css';
import './KitchenCard.css';
import KdsIcon from './KdsIcon';
import CookNext from './CookNext';
import { HoldTray } from './CancelLog';
import PageLoader from '../../components/PageLoader';

const POLL_MS = 10000;

const capitalizeName = (value) => value.replace(/\b\w/g, (c) => c.toUpperCase());

// Mirrors mobileDigits/isMobile in Bookings.jsx — duplicated rather than
// shared for the same reason FoodTypeMark below is: this panel doesn't
// import from Bookings.jsx, and it's a few lines either way.
function mobileDigits(value) {
  const digits = String(value ?? '').replace(/\D/g, '');
  if (digits.length === 12 && digits.startsWith('91')) return digits.slice(2);
  if (digits.length === 11 && digits.startsWith('0')) return digits.slice(1);
  return digits;
}
const typedMobile = (value) => mobileDigits(value).slice(0, 10);
const isMobile = (value) => /^[6-9]\d{9}$/.test(mobileDigits(value));

// Same mark as the menu editor and the guest's page. Defined here rather than
// shared because it is four lines and MenuPanel.css — already imported above
// for the modal chrome — is where the shape actually lives.
function FoodTypeMark({ type }) {
  return <span className={`food-mark food-mark--${type.toLowerCase().replace('_', '-')}`} />;
}

// A handful of small stroke icons for the take-order page — drawn inline
// rather than pulled from a shared set, the same way Bookings.jsx draws its
// own PhoneIcon/IdIcon: a few lines each, and this panel doesn't otherwise
// import from the icon set OwnerDashboard.jsx keeps (importing it back would
// be a circular dependency — that file is what renders this one).
function UtensilsIcon() {
  return (
    <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M3 2v7a2 2 0 0 0 2 2h0a2 2 0 0 0 2-2V2M5 2v20M19 2c-2 2-3 5-3 8s1 4 3 4v8" />
    </svg>
  );
}

function BackIcon() {
  return (
    <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.25" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M19 12H5M11 18l-6-6 6-6" />
    </svg>
  );
}

function PersonIcon() {
  return (
    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <circle cx="12" cy="8" r="4" />
      <path d="M4 21c0-4.4 3.6-7 8-7s8 2.6 8 7" />
    </svg>
  );
}

function PhoneFieldIcon() {
  return (
    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M4 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L14 13l5 2v4a2 2 0 0 1-2 2C9.6 21 3 14.4 3 6a2 2 0 0 1 1-2Z" />
    </svg>
  );
}

function TargetIcon() {
  return (
    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M12 21s7-6.1 7-12a7 7 0 1 0-14 0c0 5.9 7 12 7 12Z" />
      <circle cx="12" cy="9" r="2.5" />
    </svg>
  );
}

// Stands in for a dish with no photo on file — the same square the photo
// itself would fill, so a menu that's half-photographed doesn't jump
// between two different row heights.
function DishIcon() {
  return (
    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M4 12a8 8 0 0 1 16 0" />
      <path d="M3 12h18M5 12v6a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-6" />
    </svg>
  );
}

const STATUS_LABEL = {
  PENDING: 'Needs accepting',
  QUEUED: 'In the queue',
  PREPARING: 'Preparing',
  READY: 'Ready',
  DELIVERED: 'Delivered',
  CANCELLED: 'Cancelled',
};

// The button that moves an order on. Only ever rendered from the order's own
// nextStatuses, which the server computes — the screen never guesses which
// transitions are legal.
const ACTION_LABEL = {
  QUEUED: 'Accept',
  PREPARING: 'Start cooking',
  READY: 'Ready',
  DELIVERED: 'Delivered',
  CANCELLED: 'Cancel',
};

// Material glyphs, same vocabulary as the Flutter app's action buttons.
const ICON_PATH = {
  view: 'M12 4.5C7 4.5 2.73 7.61 1 12c1.73 4.39 6 7.5 11 7.5s9.27-3.11 11-7.5c-1.73-4.39-6-7.5-11-7.5zM12 17c-2.76 0-5-2.24-5-5s2.24-5 5-5 5 2.24 5 5-2.24 5-5 5zm0-8c-1.66 0-3 1.34-3 3s1.34 3 3 3 3-1.34 3-3-1.34-3-3-3z',
  bill: 'M19.5 3.5 18 2l-1.5 1.5L15 2l-1.5 1.5L12 2l-1.5 1.5L9 2 7.5 3.5 6 2v14H3v3c0 1.66 1.34 3 3 3h12c1.66 0 3-1.34 3-3V2l-1.5 1.5zM19 19c0 .55-.45 1-1 1s-1-.45-1-1v-3H8V5h11v14zM9 7h6v2H9zm7 0h2v2h-2zm-7 3h6v2H9zm7 0h2v2h-2z',
  room: 'M7 13c1.66 0 3-1.34 3-3S8.66 7 7 7s-3 1.34-3 3 1.34 3 3 3zm12-6h-8v7H3V5H1v15h2v-3h18v3h2v-9c0-2.21-1.79-4-4-4z',
  edit: 'M3 17.25V21h3.75L17.81 9.94l-3.75-3.75L3 17.25zM20.71 7.04a.996.996 0 0 0 0-1.41l-2.34-2.34a.996.996 0 0 0-1.41 0l-1.83 1.83 3.75 3.75 1.83-1.83z',
  cancel: 'M12 2C6.47 2 2 6.47 2 12s4.47 10 10 10 10-4.47 10-10S17.53 2 12 2zm5 13.59L15.59 17 12 13.41 8.41 17 7 15.59 10.59 12 7 8.41 8.59 7 12 10.59 15.41 7 17 8.41 13.41 12 17 15.59z',
  done: 'M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm-2 15l-5-5 1.41-1.41L10 14.17l7.59-7.59L19 8l-9 9z',
  accept: 'M9 16.17 4.83 12l-1.42 1.41L9 19 21 7l-1.41-1.41z',
  cook: 'M13.5.67s.74 2.65.74 4.8c0 2.06-1.35 3.73-3.41 3.73-2.07 0-3.63-1.67-3.63-3.73l.03-.36C5.21 7.51 4 10.62 4 14c0 4.42 3.58 8 8 8s8-3.58 8-8C20 8.61 17.41 3.8 13.5.67zM11.71 19c-1.78 0-3.22-1.4-3.22-3.14 0-1.62 1.05-2.76 2.81-3.12 1.77-.36 3.6-1.21 4.62-2.58.39 1.29.59 2.65.59 4.04 0 2.65-2.15 4.8-4.8 4.8z',
};
const STATUS_ICON = { QUEUED: 'accept', PREPARING: 'cook', READY: 'done', DELIVERED: 'done', CANCELLED: 'cancel' };
// Icon-only: the label lives in the tooltip / screen-reader name.
export function BtnIcon({ name, label }) {
  return (
    <svg width="16" height="16" viewBox="0 0 24 24" fill="currentColor" role="img" aria-label={label} style={{ flex: 'none' }}>
      <title>{label}</title>
      <path d={ICON_PATH[name]} />
    </svg>
  );
}

function elapsedLabel(placedAt, now) {
  const minutes = Math.max(0, Math.floor((now - new Date(placedAt).getTime()) / 60000));
  if (minutes < 60) return `${minutes} min`;
  const hours = Math.floor(minutes / 60);
  return `${hours}h ${minutes % 60}m`;
}

// Where the order went, in the words the staff use for it.
// Bar drinks ordered on a restaurant order: read-only lines (the bar serves them, the kitchen
// never sees them), billed on this order's bill.
function drinkLis(order, showPrices) {
  return (order.drinkItems || []).map((d) => (
    <li key={`drink-${d.id}`}>
      <div className="order-card__item">
        <span className="order-card__qty">{d.quantity}×</span>
        <span className="order-card__item-name">{d.name} {d.size} <small>(drink)</small></span>
        {showPrices && <span className="order-card__item-price">{formatPrice(d.lineTotal)}</span>}
      </div>
    </li>
  ));
}

// A ticket read by course: dishes grouped under their menu section (Starters,
// Main Course…), each section a collapsible dropdown. An order from one
// section only is shown as a plain list. `renderLi` returns one <li>.
function renderSections(items, renderLi) {
  const groups = [];
  for (const item of [...items].sort((a, b) => (a.categorySort ?? 0) - (b.categorySort ?? 0))) {
    const name = item.category || 'Other';
    let g = groups.find((x) => x.name === name);
    if (!g) groups.push((g = { name, items: [] }));
    g.items.push(item);
  }
  if (groups.length <= 1) return items.map(renderLi);
  const total = (list) => list.reduce((n, i) => n + i.quantity, 0);
  const ready = (list) => list.filter((i) => i.readyAt).reduce((n, i) => n + i.quantity, 0);
  return groups.map((g) => (
    <li key={g.name} className="order-card__section">
      <details>
        <summary>
          {g.name} <span className="order-card__section-count">{total(g.items)}</span>
          {ready(g.items) > 0 && (
            <span className="order-card__section-ready">
              {ready(g.items) === total(g.items) ? `All ${total(g.items)} ready` : `${ready(g.items)} of ${total(g.items)} ready`}
            </span>
          )}
        </summary>
        <ul className="order-card__sublist">{g.items.map(renderLi)}</ul>
      </details>
    </li>
  ));
}

// Dishes of one order by menu section, in menu order — the same grouping the
// card view uses. Counted in dish lines: "Starters 4/5" is four of five lines ticked.
function sectionsOf(items) {
  const groups = [];
  for (const item of [...items].sort((a, b) => (a.categorySort ?? 0) - (b.categorySort ?? 0))) {
    const name = item.category || 'Other';
    let g = groups.find((x) => x.name === name);
    if (!g) groups.push((g = { name, items: [] }));
    g.items.push(item);
  }
  return groups;
}

function targetLabel(order) {
  if (order.source === 'ROOM') return `Room ${order.roomNumber}`;
  if (order.source === 'TABLE') return order.tableLabel;
  return order.isParcel ? 'Parcel' : 'Counter';
}

function dateTimeLabel(iso) {
  return new Date(iso).toLocaleString([], { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' });
}

// Where the order came from, for the band across the top of a kitchen card.
function orderFrom(order) {
  const type = order.source === 'ROOM' ? 'room' : order.source === 'TABLE' ? 'table' : order.isParcel ? 'parcel' : 'counter';
  const name = String(targetLabel(order) ?? '');
  // A table is often saved as just "1" or "T1", which doesn't say it is a table.
  return { type, label: type === 'table' && !/^table/i.test(name) ? `Table ${name}` : name };
}
// An order still waiting on the kitchen after this many minutes is flagged as late.
const LATE_MINUTES = 20;

// Where an order came from: a guest's own QR scan, or a member of staff typing
// it in. Says where the food is going too (room = charged to a stay).
function SourceTag({ order }) {
  const place = order.source === 'ROOM' ? 'Room' : order.source === 'TABLE' ? 'Table' : order.isParcel ? 'Parcel' : 'Counter';
  // Food on a bar order: the kitchen cooks it, the bar bills it.
  if (order.barOrderId) return <span className="src-tag src-tag--bar">Bar · {place}</span>;
  return order.guestOrder ? (
    <span className="src-tag src-tag--qr">{place} QR</span>
  ) : (
    <span className="src-tag">Staff</span>
  );
}

// What to call an order once a bill carries it: Paid (with how), Part paid,
// or plain Billed when no payment is on record.
const METHOD_LABEL = { CASH: 'Cash', UPI: 'UPI', CARD: 'Card' };
function billedLabel(order) {
  if (order.barOrderId) return 'On bar bill';
  const p = order.payment;
  if (!p) return 'Billed';
  if (p.status === 'PAID') return p.method ? `Paid · ${METHOD_LABEL[p.method] || p.method}` : 'Paid';
  if (p.status === 'PART') return 'Part paid';
  return 'Billed';
}

// The tab key for billing one customer's share of a table.
const customerTabKey = (o) => `table-${o.tableId}~${encodeURIComponent(String(o.customerTag ?? '').replace(/\s+/g, ' ').trim().toLowerCase())}`;

// Who the food is for: the name (and number) typed at the counter, or the guest
// staying in the room. A table order has neither until someone adds one.
function Customer({ order }) {
  // A table order is for one customer among several at the table; it can be moved to another
  // (or renamed) until it is billed. The list refreshes itself shortly after.
  const [moved, setMoved] = useState(undefined);
  const tag = moved !== undefined ? moved : order.customerTag;
  const name = order.guestName || tag;
  const canMove = order.source === 'TABLE' && !order.billed && order.status !== 'CANCELLED';
  const move = async () => {
    const next = window.prompt(`Customer for order #${order.orderNumber} (leave blank for the table's shared bill)`, tag || '');
    if (next === null) return;
    try {
      const res = await apiPatch(`/orders/${order.id}/customer`, { customerTag: next.trim() || null }, { token: getSession()?.token });
      setMoved(res.order?.customerTag ?? null);
    } catch (err) {
      window.alert(err instanceof ApiError ? err.message : 'Could not move the order.');
    }
  };
  if (!name && !order.guestPhone && !canMove) return null;
  return (
    <span className="order-customer">
      {name}
      {name && order.guestPhone ? ' · ' : ''}
      {order.guestPhone}
      {canMove && (
        <button type="button" className="btn-link" style={{ marginLeft: 6 }} onClick={move} title="Move this order to another customer at the table">
          {name ? 'Change' : 'Assign customer'}
        </button>
      )}
    </span>
  );
}

function HandledBy({ order }) {
  if (!order.handledBy) return null;
  return <span className="order-card__handler">{order.guestOrder ? 'Accepted' : 'Taken'} by {order.handledBy}</span>;
}

function timeLabel(iso) {
  return new Date(iso).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
}

// Built from the local clock rather than toISOString(), which is UTC: every
// lodge here runs on IST, so between 6:30pm and midnight the UTC date is still
// yesterday and the history would open on the wrong day mid-service.
function todayIsoLocal() {
  const d = new Date();
  const pad = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

// A short two-tone chime, synthesised rather than loaded from a file so there's
// no asset to 404 and nothing to fetch on a bad connection. Without an audible
// alert the kitchen screen fails silently — nobody watches it — so this is
// load-bearing, not decoration.
function playChime(audioContext) {
  const now = audioContext.currentTime;
  [880, 1320].forEach((frequency, index) => {
    const oscillator = audioContext.createOscillator();
    const gain = audioContext.createGain();
    oscillator.type = 'sine';
    oscillator.frequency.value = frequency;
    const start = now + index * 0.18;
    gain.gain.setValueAtTime(0.0001, start);
    gain.gain.exponentialRampToValueAtTime(0.35, start + 0.02);
    gain.gain.exponentialRampToValueAtTime(0.0001, start + 0.35);
    oscillator.connect(gain).connect(audioContext.destination);
    oscillator.start(start);
    oscillator.stop(start + 0.4);
  });
}

// Spreadsheet (a dense record) or cards — one at a time.
export function ViewToggle({ view, onChange }) {
  return (
    <div className="order-history__filters" role="group" aria-label="View">
      {[
        ['sheet', 'Spreadsheet view', <path key="p" d="M3 5h18v14H3zM3 10h18M3 15h18M9 5v14M15 5v14" />],
        ['cards', 'Card view', <path key="p" d="M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z" />],
      ].map(([key, label, icon]) => (
        <button
          key={key}
          type="button"
          className={`history-chip history-chip--icon${view === key ? ' history-chip--on' : ''}`}
          aria-pressed={view === key}
          aria-label={label}
          title={label}
          onClick={() => onChange(key)}
        >
          <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinejoin="round" aria-hidden="true">
            {icon}
          </svg>
        </button>
      ))}
    </div>
  );
}

// `view` / `onViewChange` / `hideTabs` let a parent (FoodSection) own the tab
// strip so orders and billing share one; on its own the panel keeps its tabs.
const kotWhere = (o) => (o.roomNumber ? `Room ${o.roomNumber}` : o.tableLabel || (o.isParcel ? 'Parcel' : 'Counter'));
const printOrderKot = (lodge, o, title = 'KOT') =>
  printKot({
    lodgeName: lodge?.name || '', title, where: kotWhere(o), orderNo: o.orderNumber, guest: o.guestName,
    note: o.note, time: o.placedAt, items: (o.items || []).map((i) => ({ name: i.name, qty: i.quantity })),
  }) || window.alert('Allow pop-ups to print the KOT.');

export default function OrdersPanel({ lodge, permissions = [], view: viewProp = null, onViewChange = null, hideTabs = false, onPendingChange = null, toolsHost = null, hideTake = false, listView: listViewProp = null }) {
  const session = getSession();
  // Which half of this screen a role actually gets: orders.manage is view,
  // accept and cancel; orders.cook is the kitchen's own job of actually
  // cooking (queued through delivered, and ticking dishes off); orders.take
  // is placing a new order. OWNER and RECEPTION hold orders.manage but not
  // orders.cook — they can watch the queue, take a pending order in and stop
  // one, but not push it through the kitchen themselves.
  const canWorkQueue = permissions.includes('orders.manage');
  const canCook = permissions.includes('orders.cook');
  const canTakeOrders = permissions.includes('orders.take');
  // Item prices are for the people who take and bill orders; a cook-only login
  // (kitchen) sees dishes without money.
  const showPrices = canTakeOrders || permissions.includes('billing.manage');
  // Kitchen only cooks; accepting guest QR orders is front-of-house.
  const canAccept = canWorkQueue && !(canCook && !canTakeOrders);
  // Owner / reception bill straight from a delivered order in the queue.
  const canBillHere = canWorkQueue && canTakeOrders && permissions.includes('billing.manage');
  const [billTab, setBillTab] = useState(null);
  const [roomOrder, setRoomOrder] = useState(null);
  // A table or takeaway can also go on a staying guest's room bill (rooms only).
  const canIssue = (o) => canBillHere && o.status !== 'CANCELLED' && !o.onRoomBill && !o.voided && !o.barOrderId;
  // A room order can go on its own guest's room bill; the room is already known.
  const canRoom = (o) => canIssue(o) && lodge?.hasRooms !== false && (o.source !== 'ROOM' || Boolean(o.bookingId));
  const issueBill = async (o) => {
    setBusyId(o.id);
    try {
      if (!o.readyToBill && o.status !== 'CANCELLED') await apiPost(`/orders/${o.id}/ready-to-bill`, {}, { token: session?.token });
      setBillTab(
        o.source === 'TABLE'
          ? { tab: customerTabKey(o), label: o.customerTag ? `${o.tableLabel} · ${o.customerTag}` : o.tableLabel }
          : o.source === 'COUNTER'
            ? { tab: `counter-${o.id}`, label: `Takeaway #${o.orderNumber}` }
            : o.bookingId
              ? { tab: `room-booking-${o.bookingId}`, label: `Room ${o.roomNumber}` }
              : { tab: `room-${o.roomId}`, label: `Room ${o.roomNumber}` }
      );
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not open the bill.');
    } finally {
      setBusyId(null);
    }
  };
  const [orders, setOrders] = useState(null);
  const [error, setError] = useState('');
  // Lazy initialiser: Date.now() is impure, so it belongs in a callback React
  // runs once rather than being evaluated on every render.
  const [now, setNow] = useState(() => Date.now());
  const [busyId, setBusyId] = useState(null);
  const [busyItemId, setBusyItemId] = useState(null);

  // Browsers refuse to play audio until the user has interacted with the page,
  // so the context is created on an explicit tap and the screen says so until
  // then — a silent alert the kitchen believes is on would be worse than none.
  const audioRef = useRef(null);
  const [soundOn, setSoundOn] = useState(false);
  const knownIdsRef = useRef(null);

  const [showCounterForm, setShowCounterForm] = useState(false);
  // A captain with no queue access lands on the take-order view instead —
  // the queue tab isn't rendered for them at all (see below).
  const [viewState, setViewState] = useState(canWorkQueue ? 'QUEUE' : 'ACTIVE');
  const view = viewProp ?? viewState;
  const setView = (next) => (onViewChange ? onViewChange(next) : setViewState(next));
  // Bumped after placing an order to force History/My orders to re-fetch —
  // its own effect only re-runs on a date change otherwise. Also carries the
  // one-line confirmation a captain has no other way to see.
  const [historyRefresh, setHistoryRefresh] = useState(0);
  const [placedNotice, setPlacedNotice] = useState('');
  const [placedOrder, setPlacedOrder] = useState(null);
  // Guest QR orders waiting for a captain — the badge on their Orders tab.
  const [guestPending, setGuestPending] = useState(0);
  // No queue screen for a captain, so the History list is what tells them a
  // guest just ordered; it chimes when a new guest order shows up.
  const onNewGuestOrders = () => {
    if (audioRef.current) playChime(audioRef.current);
  };
  const [editing, setEditing] = useState(null);
  // Spreadsheet or cards; shared so the captain's queue can keep the toggle in the toolbar.
  const [ownListView, setListView] = useState('sheet');
  // A parent that shows both sides owns one toggle for them (listViewProp); on its own the panel has its own.
  const listView = listViewProp ?? ownListView;

  const load = useCallback(async () => {
    try {
      const data = await apiGet('/orders/queue', { token: session?.token });
      setOrders(data.orders);
      setError('');

      // Chime for orders that weren't on the previous poll. The first load
      // seeds the set silently, otherwise opening the screen mid-service would
      // sound the alarm for every order already cooking.
      const ids = new Set(data.orders.map((o) => o.id));
      if (knownIdsRef.current) {
        const hasNew = data.orders.some((o) => !knownIdsRef.current.has(o.id));
        if (hasNew && audioRef.current) playChime(audioRef.current);
      }
      knownIdsRef.current = ids;
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not load the order queue.');
    }
  }, [session?.token]);

  useEffect(() => {
    // A captain-only login can't reach /orders/queue at all — nothing to
    // poll, and polling it anyway would just 403 every ten seconds.
    if (!canWorkQueue) return undefined;
    // load() is async — every setState inside it runs after an await, not
    // synchronously in the effect body. The lint rule can't see through the
    // promise, so it's silenced here rather than restructured.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    load();
    const poll = setInterval(load, POLL_MS);
    // Separate, faster tick purely for the "waiting 6 min" counters, so they
    // move every second without re-fetching the queue every second.
    const clock = setInterval(() => setNow(Date.now()), 1000);
    return () => {
      clearInterval(poll);
      clearInterval(clock);
    };
  }, [load, canWorkQueue]);

  const enableSound = () => {
    const Ctor = window.AudioContext || window.webkitAudioContext;
    if (!Ctor) return;
    const context = new Ctor();
    context.resume();
    audioRef.current = context;
    setSoundOn(true);
    playChime(context);
  };

  // Closing the AudioContext rather than just flipping soundOn off: a
  // suspended/closed context is what actually stops playChime from being
  // able to make sound again by accident, instead of merely hiding the badge
  // while a stray audioRef.current still works.
  const disableSound = () => {
    audioRef.current?.close();
    audioRef.current = null;
    setSoundOn(false);
  };

  const [cancelOrder, setCancelOrder] = useState(null);

  const move = async (order, status) => {
    if (status === 'CANCELLED') {
      setCancelOrder(order);
      return;
    }

    setBusyId(order.id);
    try {
      await apiPatch(`/orders/${order.id}/status`, { status }, { token: session?.token });
      await load();
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not update the order.');
    } finally {
      setBusyId(null);
    }
  };

  // A cook ticking a dish off as it leaves the pan. The server owns the tick —
  // two tablets work the same ticket — so the answer it sends back replaces
  // this one order in place. Splicing rather than re-fetching the queue keeps
  // every other card still under the cook's finger.
  const toggleItemReady = async (order, item, ready) => {
    setBusyItemId(item.id);
    try {
      const data = await apiPatch(
        `/orders/${order.id}/items/${item.id}/ready`,
        { ready },
        { token: session?.token }
      );
      setOrders((current) => (current ?? []).map((o) => (o.id === data.order.id ? data.order : o)));
      setError('');
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not update that item.');
      // Whatever went wrong, the screen is now out of step with the kitchen —
      // most likely someone else moved the order on. Take the server's word.
      await load();
    } finally {
      setBusyItemId(null);
    }
  };

  // "Cook next" acts on one dish across several orders at once.
  const [cookBusy, setCookBusy] = useState(false);
  const cookAll = async (lines, step) => {
    setCookBusy(true);
    try {
      for (const line of lines) await step(line);
      setError('');
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not update that dish.');
    }
    await load();
    setCookBusy(false);
  };
  const startDish = (lines) =>
    cookAll(lines, (l) => apiPatch(`/orders/${l.orderId}/status`, { status: 'PREPARING' }, { token: session?.token }));
  const readyDish = (lines) =>
    cookAll(lines, async (l) => {
      const data = await apiPatch(`/orders/${l.orderId}/items/${l.itemId}/ready`, { ready: true }, { token: session?.token });
      // Last dish out: call the order ready too, so the captain is alerted.
      if (data.order.status === 'PREPARING' && data.order.items.every((i) => i.readyAt)) {
        await apiPatch(`/orders/${l.orderId}/status`, { status: 'READY' }, { token: session?.token });
      }
    });

  // The queue is sectioned by stage; a kitchen login never sees unaccepted orders.
  const groupBy = 'none';
  // One list, in the order the orders were received: oldest first, so a new order
  // lands at the bottom. The Status column says where each one is.
  const queue = (orders ?? [])
    .filter((o) => canAccept || o.status !== 'PENDING')
    .sort((x, y) => new Date(x.placedAt) - new Date(y.placedAt));
  const groups = queue.length ? [{ key: 'ALL', label: 'Live orders', orders: queue }] : [];

  const renderOrder = (order) => {
    // The checkboxes appear when cooking starts and not before. A ticket
    // waiting to be accepted, or sitting in the queue untouched, has nothing
    // to tick off yet; one already called ready has nothing left. Outside
    // PREPARING the lines render as plain text, so a card at rest isn't a row
    // of boxes nobody may touch. Also gated on orders.cook — Owner and
    // Reception can watch a ticket get ticked, not do the ticking themselves.
    const tickable = order.status === 'PREPARING' && canCook;
    const allReady = order.items.every((item) => item.readyAt);
    // The whole point of the ticks: the order can't be called ready until
    // every dish on it has come out of the kitchen.
    const blockedReady = !allReady && order.nextStatuses.includes('READY');

    // Accept is front-of-house, start cooking / ready is the kitchen,
    // cancel and delivered are the captain's — see STATUS_PERMISSION on the
    // backend, which enforces the same split so this is a view concern, not
    // the only guard.
    const visibleStatuses = order.nextStatuses.filter((status) =>
      status === 'CANCELLED'
        ? canTakeOrders && !allReady
        : status === 'DELIVERED'
        ? canTakeOrders && canHandOver()
        : status === 'QUEUED'
        ? canAccept
        : canCook
    );

    const itemCount = order.items.reduce((sum, item) => sum + item.quantity, 0);
    const readyCount = order.items.filter((i) => i.readyAt).reduce((sum, i) => sum + i.quantity, 0);
    const from = orderFrom(order);
    const waiting = ['PENDING', 'QUEUED', 'PREPARING'].includes(order.status);
    const late = waiting && now - new Date(order.placedAt).getTime() >= LATE_MINUTES * 60000;
    // The next step is the one big button; with no next step for this login, it's the bill.
    const nextStep = visibleStatuses.find((status) => status !== 'CANCELLED');
    // Courses in menu order, headed only when there is more than one; nothing is folded away.
    const courses = sectionsOf(order.items);

    const dish = (item) => {
      const isReady = Boolean(item.readyAt);
      const rowClass = `kds__row${isReady ? ' kds__row--ready' : ''}`;
      const line = (
        <>
          <span className="kds__qty">{item.quantity}×</span>
          <span className="kds__name">{item.name}</span>
          {showPrices && <span className="kds__price">{formatPrice(item.lineTotal)}</span>}
          {isReady && order.status !== 'DELIVERED' && <span className="kds__done">{item.deliveredAt ? 'Delivered' : 'Ready'}</span>}
        </>
      );
      return (
        <li className="kds__item" key={item.id}>
          {tickable ? (
            // The whole row is the tap target, not just the box.
            <label className={rowClass}>
              <input type="checkbox" checked={isReady} disabled={busyItemId === item.id} onChange={(e) => toggleItemReady(order, item, e.target.checked)} />
              {line}
            </label>
          ) : (
            <div className={rowClass}>{line}</div>
          )}
        </li>
      );
    };

    return (
      <article className={`kds kds--${from.type} kds--is-${order.status.toLowerCase()}`} key={order.id} aria-label={`Order ${order.orderNumber}, ${from.label}`}>
        <header className="kds__from">
          <KdsIcon name={from.type} />
          <span className="kds__place">{from.label}</span>
          <span className={`kds__time${late ? ' kds__time--late' : ''}`} title="Time since the order was placed">
            <KdsIcon name="clock" size={14} />
            {elapsedLabel(order.placedAt, now)}
            {late && ' · Late'}
          </span>
        </header>

        <div className="kds__head">
          <span className="kds__no">#{order.orderNumber}</span>
          <span className={`kds__status kds__status--${order.status.toLowerCase()}`}>{STATUS_LABEL[order.status]}</span>
        </div>
        <div className="kds__meta">
          <Customer order={order} />
          <SourceTag order={order} />
          <HandledBy order={order} />
        </div>

        {order.status === 'PREPARING' && (
          <div className="kds__progress">
            <progress max={itemCount} value={readyCount} aria-label="Dishes ready" />
            {readyCount} of {itemCount} ready
          </div>
        )}

        <ul className="kds__items">
          {courses.map((course) => (
            <Fragment key={course.name}>
              {courses.length > 1 && <li className="kds__course">{course.name}</li>}
              {course.items.map(dish)}
            </Fragment>
          ))}
          {(order.drinkItems || []).map((d) => (
            <li className="kds__item" key={`drink-${d.id}`}>
              <div className="kds__row">
                <span className="kds__qty">{d.quantity}×</span>
                <span className="kds__name">{d.name} <small>{d.size} · drink</small></span>
                {showPrices && <span className="kds__price">{formatPrice(d.lineTotal)}</span>}
              </div>
            </li>
          ))}
        </ul>

        {order.note && <div className="kds__note"><strong>Note:</strong> {order.note}</div>}

        <div className="kds__foot">
          <span>{itemCount} item{itemCount === 1 ? '' : 's'}</span>
          {showPrices && <b>{formatPrice(order.subtotal)}</b>}
        </div>

        {blockedReady && canCook && <p className="kds__hint">Tick every dish to call this order ready.</p>}

        <div className="kds__actions">
          {nextStep && (
            <button type="button" className="kds__btn kds__btn--main" disabled={busyId === order.id || (nextStep === 'READY' && !allReady)} onClick={() => move(order, nextStep)} title={ACTION_LABEL[nextStep]}>
              <BtnIcon name={STATUS_ICON[nextStep]} label={ACTION_LABEL[nextStep]} />
            </button>
          )}
          {canIssue(order) && (
            <button type="button" className={`kds__btn${nextStep ? '' : ' kds__btn--main'}`} disabled={busyId === order.id} onClick={() => issueBill(order)} title="Issue bill">
              <BtnIcon name="bill" label="Issue bill" />
            </button>
          )}
          {canRoom(order) && (
            <button type="button" className="kds__btn" disabled={busyId === order.id} onClick={() => setRoomOrder(order)} title="Add to room bill">
              <BtnIcon name="room" label="Add to room bill" />
            </button>
          )}
          {canTakeOrders && !order.billed && order.status !== 'CANCELLED' && (
            <button type="button" className="kds__btn" disabled={busyId === order.id} onClick={() => setEditing(order)} title="Edit order">
              <BtnIcon name="edit" label="Edit order" />
            </button>
          )}
          {visibleStatuses
            .filter((status) => status !== nextStep)
            .map((status) => (
              <button
                key={status}
                type="button"
                className={`kds__btn${status === 'CANCELLED' ? ' kds__btn--danger' : ''}`}
                disabled={busyId === order.id || (status === 'READY' && !allReady)}
                onClick={() => move(order, status)}
                title={status === 'CANCELLED' ? 'Cancel order' : ACTION_LABEL[status]}
              >
                <BtnIcon name={STATUS_ICON[status]} label={status === 'CANCELLED' ? 'Cancel order' : ACTION_LABEL[status]} />
              </button>
            ))}
        </div>
      </article>
    );
  };

  // The same live tickets as one line each — for a desk that wants to scan many
  // at once. Same rules and buttons as the card: dishes are ticked by the cook,
  // and the actions are exactly the ones the card would offer this login.
  // Orders opened in the spreadsheet. Until you click one, a cook's Preparing
  // tickets start open (they have dishes to tick); everything else starts closed.
  const [openRows, setOpenRows] = useState({});
  // Click a header to sort, again to reverse, a third time for arrival order.
  const [qSort, setQSort] = useState({ key: null, dir: 1 });
  const Q_SORT_VALUE = {
    number: (o) => o.orderNumber,
    where: (o) => targetLabel(o).toLowerCase(),
    customer: (o) => (o.guestName || o.guestPhone || '').toLowerCase(),
    status: (o) => STATUS_LABEL[o.status].toLowerCase(),
    takenBy: (o) => (o.handledBy || '').toLowerCase(),
    waiting: (o) => new Date(o.placedAt).getTime(),
    total: (o) => o.subtotal,
  };
  const toggleQSort = (key) =>
    setQSort((prev) => (prev.key !== key ? { key, dir: 1 } : prev.dir === 1 ? { key, dir: -1 } : { key: null, dir: 1 }));
  const renderQueueTable = (unsorted) => {
    const list = qSort.key
      ? [...unsorted].sort((a, b) => {
          const x = Q_SORT_VALUE[qSort.key](a);
          const y = Q_SORT_VALUE[qSort.key](b);
          return (x < y ? -1 : x > y ? 1 : 0) * qSort.dir;
        })
      : unsorted;
    return (
    <section className="history-sheet history-sheet--queue">
    <div className="history-table-wrap">
      <table className="history-table">
        <thead>
          <tr>
            {[
              ['number', '#'],
              ['where', 'Where'],
              ['takenBy', 'Taken by'],
              ['customer', 'Customer'],
              [null, 'Dishes'],
              ['status', 'Status', 'history-table__fit'],
              // Waiting = time since placed, so longest wait is the descending-by-time end.
              ['waiting', 'Waiting'],
              ['total', 'Total', 'history-table__num'],
            ].map(([key, label, cls]) => (
              <th
                key={label}
                className={cls}
                aria-sort={key && qSort.key === key ? (qSort.dir === 1 ? 'ascending' : 'descending') : undefined}
              >
                {key ? (
                  <button
                    type="button"
                    className="history-table__sort"
                    onClick={() => toggleQSort(key)}
                    title={`Sort by ${label}`}
                  >
                    {label}
                    <span className="history-table__sort-icon" aria-hidden="true">
                      {qSort.key === key ? (qSort.dir === 1 ? '▲' : '▼') : '⇅'}
                    </span>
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
          {list.map((order) => {
            const tickable = order.status === 'PREPARING' && canCook;
            const allReady = order.items.every((item) => item.readyAt);
            const visibleStatuses = order.nextStatuses.filter((status) =>
              status === 'CANCELLED'
                ? canTakeOrders && !allReady
                : status === 'DELIVERED'
                ? canTakeOrders && canHandOver()
                : status === 'QUEUED'
                ? canAccept
                : canCook
            );
            const isOpen = openRows[order.id] ?? tickable;
            return [
              <tr key={order.id} className={`history-table__row history-table__row--${order.status.toLowerCase()}`}>
                <td className="history-table__strong">#{order.orderNumber}</td>
                <td>
                  <span className="history-table__where">{targetLabel(order)}</span> <SourceTag order={order} />
                </td>
                <td>{order.handledBy || <span className="history-table__none">—</span>}</td>
<td className="history-table__customer">
                  {order.guestName || order.guestPhone ? (
                    <>
                      <strong>{order.guestName || '—'}</strong>
                      {order.guestPhone && <span>{order.guestPhone}</span>}
                    </>
                  ) : (
                    <span className="history-table__none">—</span>
                  )}
                </td>
                <td className="history-table__items">
                  {(() => {
                    const secs = sectionsOf(order.items);
                    const doneCount = order.items.filter((i) => i.readyAt).length;
                    const isOpen = openRows[order.id] ?? tickable;
                    return (
                      <div className="sumline">
                        <button
                          type="button"
                          className="sumline__toggle"
                          aria-expanded={isOpen}
                          aria-label={`${isOpen ? 'Collapse' : 'Expand'} order ${order.orderNumber}`}
                          onClick={() => setOpenRows((o) => ({ ...o, [order.id]: !isOpen }))}
                        >
                          <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden="true">
                            <path d="M3 1l4 4-4 4" fill="none" stroke="currentColor" strokeWidth="1.8" />
                          </svg>
                        </button>
                        <span className="sumline__frags">
                          {secs.map((g, n) => (
                            <span key={g.name}>
                              {n > 0 && ' · '}
                              {g.name} <i>{g.items.filter((i) => i.readyAt).length}/{g.items.length}</i>
                            </span>
                          ))}
                        </span>
                        <span className={`sumline__all${doneCount === order.items.length ? ' sumline__all--done' : ''}`}>
                          {doneCount === order.items.length ? 'all ready' : `${doneCount} of ${order.items.length} ready`}
                        </span>
                      </div>
                    );
                  })()}
                  {order.note && <span className="history-table__note">“{order.note}”</span>}
                </td>
                <td className="history-table__fit">
                  <span className={`history-table__status history-table__status--${order.status.toLowerCase()}`}>
                    {STATUS_LABEL[order.status]}
                  </span>
                </td>
                <td className={now - new Date(order.placedAt).getTime() > 20 * 60000 && order.status !== 'DELIVERED' ? 'history-table__late' : undefined}>
                  {elapsedLabel(order.placedAt, now)}
                </td>
                <td className="history-table__num">{formatPrice(order.subtotal)}</td>
                <td className="history-table__actions">
                  <div className="history-table__actions-inner">
                    {canIssue(order) && (
                      <button type="button" className="history-table__btn history-table__btn--primary" disabled={busyId === order.id} onClick={() => issueBill(order)}>
                        <BtnIcon name="bill" label="Issue bill" />
                      </button>
                    )}
                    {canRoom(order) && (
                      <button type="button" className="history-table__btn" disabled={busyId === order.id} onClick={() => setRoomOrder(order)}>
                        <BtnIcon name="room" label="Add to room bill" />
                      </button>
                    )}
                    {canTakeOrders && !order.billed && order.status !== 'CANCELLED' && (
                      <button type="button" className="history-table__btn" disabled={busyId === order.id} onClick={() => setEditing(order)}>
                        <BtnIcon name="edit" label="Edit order" />
                      </button>
                    )}
                    {visibleStatuses.map((status) => (
                      <button
                        key={status}
                        type="button"
                        className={`history-table__btn${status === 'CANCELLED' ? ' history-table__btn--danger' : ' history-table__btn--primary'}`}
                        disabled={busyId === order.id || (status === 'READY' && !allReady)}
                        title={status === 'READY' && !allReady ? 'Tick every dish first' : undefined}
                        onClick={() => move(order, status)}
                      >
                        <BtnIcon name={STATUS_ICON[status]} label={ACTION_LABEL[status]} />
                      </button>
                    ))}
                  </div>
                </td>
              </tr>,
              ...(isOpen
                ? sectionsOf(order.items).map((g) => (
                    <tr key={`${order.id}-${g.name}`} className="queue-sub">
                      <td />
                      <td colSpan={8}>
                        <div className="queue-sub__row">
                          <span className="queue-sub__tag">
                            {g.name} <b>{g.items.filter((i) => i.readyAt).length}/{g.items.length}</b>
                          </span>
                          {g.items.map((item) => (
                            <label
                              key={item.id}
                              className={`history-table__item${item.readyAt ? ' history-table__item--ready' : ''}`}
                              style={tickable ? { cursor: 'pointer' } : undefined}
                            >
                              {tickable && (
                                <input
                                  type="checkbox"
                                  checked={Boolean(item.readyAt)}
                                  disabled={busyItemId === item.id}
                                  onChange={(e) => toggleItemReady(order, item, e.target.checked)}
                                />
                              )}
                              {item.quantity}× {item.name}
                              {showPrices && <span className="queue-sub__price">{formatPrice(item.lineTotal)}</span>}
                            </label>
                          ))}
                        </div>
                      </td>
                    </tr>
                  ))
                : []),
              ...(isOpen && (order.drinkItems || []).length > 0
                ? [
                    <tr key={`${order.id}-drinks`} className="queue-sub">
                      <td />
                      <td colSpan={8}>
                        <div className="queue-sub__row">
                          <span className="queue-sub__tag">Drinks (bar)</span>
                          {order.drinkItems.map((d) => (
                            <span key={d.id} className="history-table__item">
                              {d.quantity}× {d.name} {d.size}
                              {showPrices && <span className="queue-sub__price">{formatPrice(d.lineTotal)}</span>}
                            </span>
                          ))}
                        </div>
                      </td>
                    </tr>,
                  ]
                : []),
            ];
          })}
        </tbody>
      </table>
    </div>
    </section>
    );
  };

  // Taking or editing an order used to open over whatever the screen was
  // already showing, as a dialog boxed down to fit the viewport with its own
  // room — the full menu — behind it. It's its own page instead: the queue,
  // history and tabs step aside entirely rather than sitting dimmed behind a
  // backdrop, so the menu gets the whole screen to lay out in.
  if (showCounterForm || editing) {
    return (
      <CounterOrderForm
        lodge={lodge}
        editOrder={editing}
        onClose={() => {
          setShowCounterForm(false);
          setEditing(null);
        }}
        onPlaced={(order) => {
          const wasEdit = Boolean(editing);
          setShowCounterForm(false);
          setEditing(null);
          if (canWorkQueue) load();
          // The only confirmation a captain gets that the order actually went
          // in — the page just leaves otherwise, and silence reads as failure
          // when you can't see the kitchen queue to check.
          setPlacedOrder(wasEdit ? null : order);
          setPlacedNotice(wasEdit ? `Order #${order.orderNumber} updated.` : `Order #${order.orderNumber} sent to the kitchen.`);
          setHistoryRefresh((n) => n + 1);
          // Anyone with the queue stays on it; a captain lands on their live
          // tab (the "Kitchen queue" strip item), not History.
          if (!wasEdit && !canWorkQueue) setView('ACTIVE');
        }}
      />
    );
  }

  return (
    <div className="orders-panel">
      <div className={`orders-panel__toolbar${toolsHost ? ' orders-panel__toolbar--hosted' : ''}`}>
        {/* Kitchen queue is the kitchen's own tab — a captain with no queue
            access never sees it. History (or "My orders" for a captain, who
            only gets their own back from the API) shows for either. */}
        {(canWorkQueue || canTakeOrders) && !hideTabs && (
          <div className="orders-tabs">
            {(canWorkQueue || canTakeOrders) && (
              <button
                type="button"
                className={`orders-tab${view === (canWorkQueue ? 'QUEUE' : 'ACTIVE') ? ' orders-tab--on' : ''}`}
                aria-pressed={view === (canWorkQueue ? 'QUEUE' : 'ACTIVE')}
                onClick={() => setView(canWorkQueue ? 'QUEUE' : 'ACTIVE')}
              >
                Kitchen queue
                {!canWorkQueue && guestPending > 0 && <span className="orders-tab__badge">{guestPending}</span>}
              </button>
            )}
            <button
              type="button"
              className={`orders-tab${view === 'HISTORY' ? ' orders-tab--on' : ''}`}
              aria-pressed={view === 'HISTORY'}
              onClick={() => setView('HISTORY')}
            >
              History
            </button>
          </div>
        )}

        {(toolsHost ? (node) => createPortal(node, toolsHost) : (node) => node)(
        <div className="orders-panel__tools">
          {listViewProp == null && (view === 'ACTIVE' || view === 'QUEUE' || view === 'HISTORY') && (
            <ViewToggle view={listView} onChange={setListView} />
          )}
          {(canWorkQueue || canTakeOrders) && (!soundOn ? (
            <button
              type="button"
              className="btn-secondary orders-panel__sound"
              onClick={enableSound}
            >
              🔔 Turn on new-order sound
            </button>
          ) : (
            <button
              type="button"
              className="btn-secondary orders-panel__sound-on"
              onClick={disableSound}
              title="Turn off new-order sound"
            >
              🔔 Sound on
            </button>
          ))}
          {canTakeOrders && !hideTake && (
            <button
              type="button"
              className="btn-accent"
              onClick={() => {
                setPlacedNotice('');
                setShowCounterForm(true);
              }}
            >
              + Take an order
            </button>
          )}
        </div>
        )}
      </div>

      {placedNotice && (
        <div className="form-banner form-banner--info form-banner--flash">
          {placedNotice}
          {placedOrder && canTakeOrders && (
            <>
              {' '}
              <button type="button" className="order-btn" onClick={() => printOrderKot(lodge, placedOrder)}>Print KOT</button>
            </>
          )}
        </div>
      )}

      {(view === 'HISTORY' || (view === 'ACTIVE' && !canWorkQueue)) && (canWorkQueue || canTakeOrders) && (
        <OrderHistory
          key={view}
          view={listView}
          // A captain's queue is what is still open (in the kitchen, or served
          // but not yet billed); their history is what is settled.
          scope={canWorkQueue ? 'all' : view === 'ACTIVE' ? 'active' : 'done'}
          lodge={lodge}
          canViewBill={permissions.includes('billing.manage')}
          mine={!canWorkQueue}
          refreshKey={historyRefresh}
          canDeliver={canTakeOrders}
          onNewGuestOrders={canWorkQueue ? null : onNewGuestOrders}
          onGuestPending={
            canWorkQueue
              ? null
              : (n) => {
                  setGuestPending(n);
                  onPendingChange?.(n);
                }
          }
          onEdit={canTakeOrders ? setEditing : null}
        />
      )}

      {view === 'QUEUE' && canWorkQueue && (
        <>
          {error && (
            <div className="dash-card">
              <div className="dash-state">{error}</div>
            </div>
          )}

          {!orders && !error && (
            <div className="dash-card">
              <PageLoader inline label="Loading the queue" />
            </div>
          )}

          {orders && orders.length === 0 && (
            <div className="dash-card">
              <div className="dash-state">Nothing cooking right now.</div>
            </div>
          )}

          {queue.some((o) => o.status === 'PENDING') && (
            <div className="form-banner form-banner--info">
              {queue.filter((o) => o.status === 'PENDING').length} guest QR order(s) are waiting to be accepted — nobody has checked them yet.
            </div>
          )}

          <HoldTray refresh={orders} onSettled={load} />

          {canCook && (
            <CookNext orders={queue} now={now} lateMinutes={LATE_MINUTES} whereOf={targetLabel} busy={cookBusy} onStart={startDish} onReady={readyDish} />
          )}

          {groups.map((g) => (
            <div className="orders-group" key={g.key}>
              <h3 className={`orders-group__title${g.key === 'PENDING' && groupBy === 'status' ? ' orders-group__title--pending' : ''}`}>
                {g.label} ({g.orders.length})
              </h3>
              {g.key === 'PENDING' && groupBy === 'status' && (
                <p className="orders-group__hint">
                  These came from a table QR, so nobody has checked them. Accept to send them to the
                  kitchen, or cancel.
                </p>
              )}
              {listView === 'sheet' ? renderQueueTable(g.orders) : <div className="kds-grid">{g.orders.map(renderOrder)}</div>}
            </div>
          ))}
        </>
      )}

      {billTab && (
        <Billing
          lodge={lodge}
          billNowTab={billTab}
          modalOnly
          onClose={() => {
            setBillTab(null);
            load();
          }}
        />
      )}

      {roomOrder && (
        <AddToRoomDialog
          order={roomOrder}
          onClose={() => setRoomOrder(null)}
          onDone={() => {
            setRoomOrder(null);
            load();
            setHistoryRefresh((n) => n + 1);
          }}
        />
      )}

      {cancelOrder && (
        <CancelOrderDialog
          order={cancelOrder}
          onClose={() => setCancelOrder(null)}
          onDone={() => {
            setCancelOrder(null);
            load();
            setHistoryRefresh((n) => n + 1);
          }}
        />
      )}

    </div>
  );
}

// The cancel dialog every role with the right to cancel shares: pick the whole
// order or just some dishes, then a "can't be undone" confirmation. Dishes the
// kitchen has finished can't be cancelled, and any of them rules out cancelling
// the whole order — the server enforces the same.
export function CancelOrderDialog({ order, onClose, onDone }) {
  const session = getSession();
  const [chosen, setChosen] = useState([]);
  const [reason, setReason] = useState('');
  // Returns only, and only for counted items. Unticked: a melted ice cream stays out.
  const [restock, setRestock] = useState(false);
  // 'whole' | 'items' while the "this can't be undone" step is showing.
  const [confirm, setConfirm] = useState(null);
  const returning = Boolean(order.__return);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const confirmCancel = async (whole) => {
    setBusy(true);
    try {
      if (whole) {
        await apiPatch(`/orders/${order.id}/status`, { status: 'CANCELLED', cancelReason: reason }, { token: session?.token });
      } else {
        await apiPost(`/orders/${order.id}/items/${returning ? 'return' : 'cancel'}`, { itemIds: chosen, cancelReason: reason, ...(returning && { restock }) }, { token: session?.token });
      }
      onDone();
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not cancel.');
      setConfirm(null);
      setBusy(false);
    }
  };

  return (
        <div className="glass-backdrop counter-backdrop" onClick={() => !busy && onClose()}>
          {confirm ? (
            <div
              className="glass-panel cancel-modal"
              role="alertdialog"
              aria-modal="true"
              aria-labelledby="cancelConfirmTitle"
              onClick={(e) => e.stopPropagation()}
            >
              <div className="cancel-modal__head">
                <span className="cancel-modal__icon" aria-hidden="true">
                  !
                </span>
                <div>
                  <h3 id="cancelConfirmTitle">
                    {confirm === 'whole'
                      ? `Cancel order #${order.orderNumber}?`
                      : `${returning ? 'Return' : 'Cancel'} ${chosen.length} dish${chosen.length === 1 ? '' : 'es'}?`}
                  </h3>
                </div>
              </div>
              <div className="cancel-modal__body">
                <div className="cancel-modal__notice">This can’t be undone. Once cancelled, it can’t be brought back.</div>
                {confirm === 'items' && (
                  <ul className="cancel-modal__items">
                    {order.items
                      .filter((i) => chosen.includes(i.id))
                      .map((i) => (
                        <li key={i.id} className="cancel-item cancel-item--picked">
                          <span className="cancel-item__qty">{i.quantity}×</span>
                          <span className="cancel-item__name">{i.name}</span>
                        </li>
                      ))}
                  </ul>
                )}
              </div>
              <div className="cancel-modal__foot">
                <button
                  type="button"
                  className="btn-secondary"
                  disabled={busy}
                  onClick={() => setConfirm(null)}
                >
                  Go back
                </button>
                <button
                  type="button"
                  className="cancel-modal__btn cancel-modal__btn--danger"
                  disabled={busy}
                  onClick={() => confirmCancel(confirm === 'whole')}
                >
                  Yes, {returning ? 'return' : 'cancel'} {confirm === 'whole' ? 'order' : 'dishes'}
                </button>
              </div>
            </div>
          ) : (
          <div
            className="glass-panel cancel-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="cancelOrderTitle"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="cancel-modal__head">
              <span className="cancel-modal__icon" aria-hidden="true">
                !
              </span>
              <div>
                <h3 id="cancelOrderTitle">{returning ? 'Return dishes from' : 'Cancel'} order #{order.orderNumber}</h3>
                <p className="cancel-modal__sub">{targetLabel(order)}</p>
              </div>
              <button
                type="button"
                className="menu-modal__close"
                onClick={() => onClose()}
                aria-label="Close"
              >
                ×
              </button>
            </div>

            <div className="cancel-modal__body">
              {error && <div className="cancel-modal__notice" role="alert">{error}</div>}
              {returning ? (
                <p className="cancel-modal__hint">
                  Tick the dishes the guest is sending back. They come off the bill; kitchen ingredients already used are not restored.
                </p>
              ) : order.items.some((i) => i.readyAt) ? (
                <div className="cancel-modal__notice">
                  Some dishes are already ready, so the whole order can’t be cancelled. Tick the dishes
                  you want to cancel.
                </div>
              ) : (
                <p className="cancel-modal__hint">
                  Cancel the whole order, or tick only the dishes to cancel.
                </p>
              )}

              <ul className="cancel-modal__items">
                {order.items.map((item) => {
                  const locked = returning ? !item.readyAt : Boolean(item.readyAt);
                  const picked = chosen.includes(item.id);
                  return (
                    <li key={item.id}>
                      <label
                        className={`cancel-item${picked ? ' cancel-item--picked' : ''}${locked ? ' cancel-item--locked' : ''}`}
                      >
                        <input
                          type="checkbox"
                          disabled={locked}
                          checked={picked}
                          onChange={(e) =>
                            setChosen((p) =>
                              e.target.checked ? [...p, item.id] : p.filter((x) => x !== item.id)
                            )
                          }
                        />
                        <span className="cancel-item__qty">{item.quantity}×</span>
                        <span className="cancel-item__name">{item.name}</span>
                        {locked ? (
                          <span className="cancel-item__tag">{returning ? 'Not served' : 'Ready'}</span>
                        ) : (
                          <span className="cancel-item__price">{formatPrice(item.lineTotal)}</span>
                        )}
                      </label>
                    </li>
                  );
                })}
              </ul>

              {returning && order.items.some((i) => i.fromStock && chosen.includes(i.id)) && (
                <label className="checkbox-inline">
                  <input type="checkbox" checked={restock} onChange={(e) => setRestock(e.target.checked)} />
                  Put back in stock (only if it can be sold again)
                </label>
              )}

              <div className="field">
                <label htmlFor="cancelReason">
                  Reason <span className="field__optional">optional</span>
                </label>
                <input
                  id="cancelReason"
                  value={reason}
                  onChange={(e) => setReason(e.target.value)}
                  placeholder="Guest changed their mind, item unavailable…"
                />
              </div>
            </div>

            <div className="cancel-modal__foot">
              <button type="button" className="btn-secondary" onClick={() => onClose()}>
                Keep order
              </button>
              <div className="cancel-modal__choices">
                <button
                  type="button"
                  className="cancel-modal__btn"
                  disabled={busy || chosen.length === 0}
                  onClick={() => setConfirm('items')}
                >
                  {returning ? 'Return' : 'Cancel'} {chosen.length || ''} selected dish{chosen.length === 1 ? '' : 'es'}
                </button>
                {!returning && !order.items.some((i) => i.readyAt) && (
                  <button
                    type="button"
                    className="cancel-modal__btn cancel-modal__btn--danger"
                    disabled={busy}
                    onClick={() => setConfirm('whole')}
                  >
                    Cancel whole order
                  </button>
                )}
              </div>
            </div>
          </div>
          )}
        </div>
  );
}

// A guest staying in the property asks for a table or takeaway to go on their
// room bill instead of being paid for here. Picks the checked-in guest, marks the
// order ready to bill if it is not yet, and moves it onto that stay's bill.
function AddToRoomDialog({ order, onClose, onDone }) {
  const session = getSession();
  const [guests, setGuests] = useState(null);
  const [bookingId, setBookingId] = useState('');
  const [discount, setDiscount] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    apiGet('/billing/food-tabs/in-house-guests', { token: session?.token })
      .then((data) => setGuests(data.guests))
      .catch(() => {
        setGuests([]);
        setError('Could not load the guests who are staying.');
      });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // An order taken from a room already knows its guest and stay: nothing to pick.
  const ownStay = order.source === 'ROOM' && order.bookingId ? order.bookingId : null;
  const tab = ownStay ? `room-booking-${ownStay}` : order.source === 'TABLE' ? `table-${order.tableId}` : `counter-${order.id}`;
  const label = ownStay ? `Room ${order.roomNumber}` : order.source === 'TABLE' ? order.tableLabel : `Takeaway #${order.orderNumber}`;

  const confirmAdd = async () => {
    setBusy(true);
    setError('');
    try {
      if (!order.readyToBill) await apiPost(`/orders/${order.id}/ready-to-bill`, {}, { token: session?.token });
      await apiPost(`/billing/food-tabs/${tab}/add-to-room`, { bookingId: Number(ownStay || bookingId), discountAmount: Number(discount) || 0 }, { token: session?.token });
      onDone();
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not add this to the room bill.');
      setBusy(false);
    }
  };

  return (
    <div className="glass-backdrop counter-backdrop" onClick={() => !busy && onClose()}>
      <div className="glass-panel cancel-modal" role="dialog" aria-modal="true" aria-labelledby="addRoomTitle" onClick={(e) => e.stopPropagation()}>
        <div className="cancel-modal__head">
          <div>
            <h3 id="addRoomTitle">Add to room bill</h3>
            <p className="cancel-modal__sub">
              {label} · {formatPrice(order.subtotal)}
            </p>
          </div>
          <button type="button" className="menu-modal__close" onClick={onClose} disabled={busy} aria-label="Close">
            ×
          </button>
        </div>
        <div className="cancel-modal__body">
          {error && <div className="cancel-modal__notice" role="alert">{error}</div>}
          {ownStay && (
            <div className="field">
              <label>Guest</label>
              <div className="order-customer" style={{ display: 'block' }}>
                {order.guestName || 'Guest'} · {label}
              </div>
              <p className="cancel-modal__hint">This food was ordered from the room, so it goes on this stay’s bill.</p>
            </div>
          )}
          {!ownStay && !guests && <p className="cancel-modal__hint">Loading guests…</p>}
          {!ownStay && guests && guests.length === 0 && <p className="cancel-modal__hint">Nobody is checked in right now.</p>}
          {!ownStay && guests && guests.length > 0 && (
            <div className="field">
              <label htmlFor="addRoomGuest">Guest</label>
              <select id="addRoomGuest" value={bookingId} onChange={(e) => setBookingId(e.target.value)}>
                <option value="">Choose a guest…</option>
                {guests.map((g) => (
                  <option key={g.bookingId} value={g.bookingId}>
                    Room {g.roomNumber} · {g.guestName}
                  </option>
                ))}
              </select>
            </div>
          )}
          <div className="field">
            <label htmlFor="addRoomDiscount">Discount (optional)</label>
            <input
              id="addRoomDiscount"
              type="number"
              min="0"
              step="1"
              inputMode="decimal"
              placeholder="₹ 0"
              value={discount}
              onChange={(e) => setDiscount(e.target.value)}
            />
          </div>
        </div>
        <div className="cancel-modal__foot">
          <button type="button" className="btn-secondary" onClick={onClose} disabled={busy}>
            Cancel
          </button>
          <button type="button" className="btn-accent" onClick={confirmAdd} disabled={busy || (!ownStay && !bookingId)}>
            {busy ? 'Adding…' : 'Add to room bill'}
          </button>
        </div>
      </div>
    </div>
  );
}

// What happened to the day's food, once it is no longer the kitchen's problem.
// Deliberately a different shape from the queue cards: those are a job to work
// through at arm's length, this is a record to read — so it is a dense list
// with times and money on it rather than a wall of tiles.
//
// The whole day is fetched and filtered here rather than through the endpoint's
// status parameter, because one service is a few dozen orders and switching
// filter shouldn't cost a round trip.
const LIVE_STATUSES = ['PENDING', 'QUEUED', 'PREPARING', 'READY'];

// The owner watches the floor but doesn't hand food over — that is the captain's.
const canHandOver = () => getSession()?.role !== 'OWNER';

function OrderHistory({ scope = 'all', view, lodge = null, canViewBill = false, mine = false, refreshKey = 0, canDeliver = false, onEdit = null, onNewGuestOrders = null, onGuestPending = null }) {
  const session = getSession();
  // Today, this month (1st to today) or a custom from–to.
  const today = todayIsoLocal();
  // The captain's queue is just what is still open, so it drops the stats,
  // period and search controls (History keeps them) and looks back a month.
  const compact = scope === 'active';
  const [period, setPeriod] = useState(compact ? 'month' : 'today');
  const [customFrom, setCustomFrom] = useState(today);
  const [customTo, setCustomTo] = useState(today);
  const [from, to] =
    period === 'today' ? [today, today] : period === 'month' ? [`${today.slice(0, 8)}01`, today] : [customFrom, customTo];
  const validRange = Boolean(from && to && from <= to);
  const multiDay = from !== to;
  const [filter, setFilter] = useState('ALL');
  const [search, setSearch] = useState('');
  const [error, setError] = useState('');
  // Date and orders are held together so "still loading" is derived from them
  // disagreeing, rather than kept as a third flag that can fall out of step.
  const [loaded, setLoaded] = useState({ key: null, orders: [] });
  const rangeKey = `${from}|${to}`;
  const loading = validRange && loaded.key !== rangeKey && !error;
  const [tick, setTick] = useState(0);
  const knownGuestIds = useRef(null);
  const [busyId, setBusyId] = useState(null);

  // Cancel opens CancelOrderDialog (whole order, or just some dishes) rather
  // than cancelling on the spot. `cancelling` is the order being asked about.
  const [cancelling, setCancelling] = useState(null);
  // mode 'return' opens the same dialog to send back dishes that already came out.
  const cancel = (order, mode) => setCancelling(mode === 'return' ? { ...order, __return: true } : order);
  // The issued bill an order was settled on, opened over this screen.
  const [viewInvoiceId, setViewInvoiceId] = useState(null);
  // Prices on each dish are for the people who take and bill orders, not the cook.
  const showPrices = canDeliver || canViewBill;
  const viewBill = canViewBill ? (order) => setViewInvoiceId(order.invoiceId) : null;
  const [billTab, setBillTab] = useState(null);
  const [roomOrder, setRoomOrder] = useState(null);
  // A captain closes a fully delivered order: it leaves their queue, lands in
  // History, and appears in Billing's "Food to bill".
  const markReadyToBill = canDeliver
    ? async (o) => {
        setBusyId(o.id);
        try {
          await apiPost(`/orders/${o.id}/ready-to-bill`, {}, { token: session?.token });
        } catch (err) {
          setError(err instanceof ApiError ? err.message : 'Could not mark the order ready to bill.');
        } finally {
          setBusyId(null);
          setTick((t) => t + 1);
        }
      }
    : null;
  // Anyone who can also bill gets a direct "Issue bill": it marks the order ready
  // if it isn't yet and opens the billing dialog for its table / takeaway — no
  // separate Food to bill screen to hunt through.
  const issueBill =
    canDeliver && canViewBill
      ? Object.assign(
          async (o) => {
            setBusyId(o.id);
            try {
              if (!o.readyToBill && o.status !== 'CANCELLED') await apiPost(`/orders/${o.id}/ready-to-bill`, {}, { token: session?.token });
              setBillTab(
                o.source === 'TABLE'
                  ? { tab: customerTabKey(o), label: o.customerTag ? `${o.tableLabel} · ${o.customerTag}` : o.tableLabel }
                  : o.source === 'COUNTER'
                    ? { tab: `counter-${o.id}`, label: `Takeaway #${o.orderNumber}` }
                    : o.bookingId
                      ? { tab: `room-booking-${o.bookingId}`, label: `Room ${o.roomNumber}` }
                      : { tab: `room-${o.roomId}`, label: `Room ${o.roomNumber}` }
              );
            } catch (err) {
              setError(err instanceof ApiError ? err.message : 'Could not open the bill.');
            } finally {
              setBusyId(null);
              setTick((t) => t + 1);
            }
          },
          { issues: true, addToRoom: lodge?.hasRooms !== false ? (o) => setRoomOrder(o) : null }
        )
      : null;
  const readyToBill = issueBill || markReadyToBill;
  const kot = onEdit ? (o) => printOrderKot(lodge, o, 'KOT (REPRINT)') : null;

  // A captain taking a guest's QR order in — the first to press it owns it;
  // a second captain a moment behind gets the server's "someone else just
  // updated this order".
  const accept = async (order) => {
    setBusyId(order.id);
    try {
      await apiPatch(`/orders/${order.id}/status`, { status: 'QUEUED' }, { token: session?.token });
      setTick((t) => t + 1);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not accept the order.');
      setTick((t) => t + 1);
    } finally {
      setBusyId(null);
    }
  };

  // One dish carried out to the guest.
  const deliverItem = async (order, item) => {
    setBusyId(order.id);
    try {
      await apiPatch(`/orders/${order.id}/items/${item.id}/delivered`, {}, { token: session?.token });
      setTick((t) => t + 1);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not mark that dish delivered.');
    } finally {
      setBusyId(null);
    }
  };

  const deliver = async (order) => {
    setBusyId(order.id);
    try {
      await apiPost(`/orders/${order.id}/deliver-all`, {}, { token: session?.token });
      setTick((t) => t + 1);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not mark the order delivered.');
    } finally {
      setBusyId(null);
    }
  };

  useEffect(() => {
    if (!validRange) return undefined;
    let stale = false;
    apiGet(`/orders?from=${from}&to=${to}`, { token: session?.token })
      .then((data) => {
        // A slow answer for a day the user has already navigated away from
        // must not overwrite the day they are looking at now.
        if (stale) return;
        setLoaded({ key: rangeKey, orders: data.orders });
        onGuestPending?.(data.orders.filter((o) => o.guestOrder && o.status === 'PENDING').length);
        // Chime for guest orders that weren't on the previous poll. The first
        // load seeds the set silently.
        const ids = new Set(data.orders.filter((o) => o.guestOrder).map((o) => o.id));
        if (knownGuestIds.current && [...ids].some((id) => !knownGuestIds.current.has(id))) onNewGuestOrders?.();
        knownGuestIds.current = ids;
        setError('');
      })
      .catch((err) => {
        if (stale) return;
        setError(err instanceof ApiError ? err.message : 'Could not load those orders.');
      });
    return () => {
      stale = true;
    };
    // refreshKey isn't read, only bumped — it exists purely to force this
    // effect to re-run after a captain places an order on the same date,
    // the one case this screen has no other way to notice.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [from, to, session?.token, refreshKey, tick]);

  // Re-fetch while a period that includes today is on screen so a captain sees dishes come out of
  // the kitchen without reloading. Past days can't change.
  useEffect(() => {
    if (to !== todayIsoLocal()) return undefined;
    const poll = setInterval(() => setTick((t) => t + 1), POLL_MS);
    return () => clearInterval(poll);
  }, [to]);

  const inScope = (o) =>
    scope === 'active'
      ? !o.billed && !o.voided && !o.onRoomBill && !o.readyToBill && o.status !== 'CANCELLED'
      : scope === 'done'
      ? o.billed || o.voided || o.onRoomBill || o.readyToBill || o.status === 'CANCELLED'
      : // Today's History is the settled record: what has been billed (or cancelled).
        // Today's open orders stay in the Kitchen queue until they are billed.
        period === 'today'
      ? o.billed || o.voided || o.onRoomBill || o.status === 'CANCELLED'
      : true;
  const orders = validRange ? loaded.orders.filter(inScope) : [];
  // Counts for the tiles and chips come from the whole day; the search only
  // narrows the list underneath them.
  const needle = search.trim().toLowerCase();
  const matchesSearch = (o) =>
    !needle ||
    [`#${o.orderNumber}`, o.invoiceNumber, targetLabel(o), o.guestName, o.guestPhone, o.note, ...o.items.map((i) => i.name)]
      .filter(Boolean)
      .some((text) => String(text).toLowerCase().includes(needle));
  const inFilter = (o) =>
    filter === 'ALL' ||
    (filter === 'ACTIVE'
      ? LIVE_STATUSES.includes(o.status)
      : filter === 'BILLED'
      ? o.billed
      : filter === 'VOIDED'
      ? o.voided
      : o.status === filter);
  const filtered = orders.filter((o) => inFilter(o) && matchesSearch(o));

  // Spreadsheet column sort: click a header to sort, again to reverse, a third
  // time to go back to the server's order (newest first).
  const [sort, setSort] = useState({ key: null, dir: 1 });
  // Spreadsheet rows whose dish list is dropped down (as in the kitchen queue).
  const [openRows, setOpenRows] = useState({});
  const SORT_VALUE = {
    number: (o) => o.orderNumber,
    placed: (o) => new Date(o.placedAt).getTime(),
    where: (o) => targetLabel(o).toLowerCase(),
    customer: (o) => (o.guestName || o.guestPhone || '').toLowerCase(),
    status: (o) => (o.voided ? 'Voided' : o.billed ? billedLabel(o) : o.onRoomBill ? 'On room bill' : o.readyToBill ? 'Ready to bill' : STATUS_LABEL[o.status]).toLowerCase(),
    total: (o) => o.subtotal,
    took: (o) => {
      const end = o.deliveredAt || o.cancelledAt;
      return end ? new Date(end) - new Date(o.placedAt) : Infinity;
    },
  };
  const toggleSort = (key) =>
    setSort((prev) => (prev.key !== key ? { key, dir: 1 } : prev.dir === 1 ? { key, dir: -1 } : { key: null, dir: 1 }));
  const shown =
    view === 'sheet' && sort.key
      ? [...filtered].sort((a, b) => {
          const x = SORT_VALUE[sort.key](a);
          const y = SORT_VALUE[sort.key](b);
          return (x < y ? -1 : x > y ? 1 : 0) * sort.dir;
        })
      : filtered;

  // The spreadsheet's action column only exists when some visible row has a button.
  const sheetHasActions = shown.some(
    (o) =>
      (canHandOver() && canDeliver && o.status === 'PENDING') ||
      (canHandOver() && ['PREPARING', 'READY'].includes(o.status) && o.items.length > 0 && o.items.every((i) => i.readyAt)) ||
      (viewBill && o.invoiceId != null) ||
      (onEdit && !o.billed && o.status !== 'CANCELLED') ||
      (readyToBill && !o.barOrderId && !o.billed && !o.onRoomBill && !o.voided && (readyToBill.issues || !o.readyToBill) && o.status !== 'CANCELLED') ||
      (canDeliver && !o.billed && ['PENDING', 'QUEUED', 'PREPARING'].includes(o.status) && o.items.some((i) => !i.readyAt))
  );

  // Cancelled orders are counted but not banked — nothing was sold.
  // A delivered order whose bill was voided is not a sale: it is counted as voided.
  const delivered = orders.filter((o) => o.status === 'DELIVERED' && !o.voided);
  const cancelled = orders.filter((o) => o.status === 'CANCELLED');
  const active = orders.filter((o) => LIVE_STATUSES.includes(o.status));
  const takings = delivered.reduce((sum, o) => sum + o.subtotal, 0);

  return (
    <div className="order-history">
      {cancelling && (
        <CancelOrderDialog
          order={cancelling}
          onClose={() => setCancelling(null)}
          onDone={() => {
            setCancelling(null);
            setTick((t) => t + 1);
          }}
        />
      )}

      {billTab && (
        <Billing
          lodge={lodge}
          billNowTab={billTab}
          modalOnly
          onClose={() => {
            setBillTab(null);
            setTick((t) => t + 1);
          }}
        />
      )}

      {roomOrder && (
        <AddToRoomDialog
          order={roomOrder}
          onClose={() => setRoomOrder(null)}
          onDone={() => {
            setRoomOrder(null);
            setTick((t) => t + 1);
          }}
        />
      )}

      {viewInvoiceId != null && (
        <Billing
          lodge={lodge}
          viewInvoiceId={viewInvoiceId}
          modalOnly
          onClose={() => {
            setViewInvoiceId(null);
            // The bill may have been voided in there: re-read the list so the order's status follows.
            setTick((t) => t + 1);
          }}
        />
      )}

      {!compact && <div className="order-history__bar">
        <div className="order-history__controls">
        {!compact && (
        <div className="ohf">
        <span className="ohf__label">Orders from</span>
        <div className="order-history__period">
          <div className="order-history__filters" role="group" aria-label="Period">
            {[
              ['today', 'Today'],
              ['month', 'This month'],
              ['custom', 'Custom'],
            ].map(([key, label]) => (
              <button
                key={key}
                type="button"
                className={`history-chip${period === key ? ' history-chip--on' : ''}`}
                aria-pressed={period === key}
                onClick={() => setPeriod(key)}
              >
                {label}
              </button>
            ))}
          </div>
          {period === 'custom' && (
            <div className="order-history__range">
              <input type="date" aria-label="From" value={customFrom} max={today} onChange={(e) => e.target.value && setCustomFrom(e.target.value)} />
              <span>to</span>
              <input type="date" aria-label="To" value={customTo} max={today} onChange={(e) => e.target.value && setCustomTo(e.target.value)} />
            </div>
          )}
        </div>
        </div>
        )}
        </div>

        {!compact && (
        <div className="ohf ohf--search">
        <span className="ohf__label">Search this list</span>
        <input
          type="search"
          className="order-history__search"
          value={search}
          onChange={(e) => setSearch(e.target.value)}
          placeholder="Search order no., bill no., table, guest or dish…"
          aria-label="Search orders"
        />
        </div>
        )}
      </div>}

      {error && (
        <div className="dash-card">
          <div className="dash-state">{error}</div>
        </div>
      )}

      {loading && (
        <div className="dash-card">
          <PageLoader inline label="Loading that day" />
        </div>
      )}

      {!loading && !error && (
        <>
          {!compact && <div className="ohf__label ohf__label--tiles">Filter the list by status</div>}
          {!compact && <div className="order-stats">
            {[
              ['ALL', orders.length, 'Orders', ''],
              ['ACTIVE', active.length, 'In progress', 'live'],
              ['DELIVERED', delivered.length, 'Delivered', 'ok'],
              ['BILLED', orders.filter((o) => o.billed).length, 'Billed', 'billed'],
              ...(orders.some((o) => o.voided) ? [['VOIDED', orders.filter((o) => o.voided).length, 'Voided', 'bad']] : []),
              ['CANCELLED', cancelled.length, 'Cancelled', 'bad'],
            ].map(([key, value, label, tone]) => (
              <button
                key={key}
                type="button"
                className={`order-stat${tone ? ` order-stat--${tone}` : ''}${filter === key ? ' order-stat--on' : ''}`}
                aria-pressed={filter === key}
                onClick={() => setFilter(key)}
              >
                <span className="order-stat__value">{value}</span>
                <span className="order-stat__label">{label}</span>
              </button>
            ))}
            <div className="order-stat order-stat--sales">
              <span className="order-stat__value">{formatPrice(takings)}</span>
              <span className="order-stat__label">Sales (delivered)</span>
            </div>
          </div>}

          {shown.length === 0 ? (
            <div className="dash-card">
              <div className="dash-state">
                {orders.length === 0
                  ? 'No orders in this period.'
                  : 'Nothing on that day matches this filter.'}
              </div>
            </div>
          ) : (
            // A captain gets the same cards the kitchen works from, so an
            // order looks the same on both screens; the day's record stays a
            // dense list for everyone else.
            <>
              {view === 'cards' && (mine ? (
              <div className="orders-grid">
                {shown.map((o) => renderCaptainCard(o, { canDeliver, showPrices, onEdit, deliver, deliverItem, cancel, accept, viewBill, readyToBill, kot, busy: busyId === o.id }))}
              </div>
            ) : (
              <div className="history-list">
                {shown.map((o) => renderHistoryRow(o, { canDeliver, showPrices, onEdit, deliver, cancel, accept, viewBill, readyToBill, kot, busy: busyId === o.id }))}
              </div>
            ))}
              {view === 'sheet' && (
              <section className="history-sheet history-sheet--orders">
              <div className="history-table-wrap">
                <table className="history-table">
                  <thead>
                    <tr>
                      {[
                        ['number', '#'],
                        ['placed', 'Placed'],
                        ['where', 'Where'],
                        ['customer', 'Customer'],
                        [null, 'Dishes'],
                        ['status', 'Status'],
                        ['total', 'Total', 'history-table__num'],
                        ['took', 'Took'],
                      ].map(([key, label, cls]) => (
                        <th
                          key={label}
                          className={cls}
                          aria-sort={key && sort.key === key ? (sort.dir === 1 ? 'ascending' : 'descending') : undefined}
                        >
                          {key ? (
                            <button
                              type="button"
                              onClick={() => toggleSort(key)}
                              style={{ all: 'inherit', cursor: 'pointer', padding: 0 }}
                              title={`Sort by ${label}`}
                            >
                              {label}
                              {sort.key === key ? (sort.dir === 1 ? ' ▲' : ' ▼') : ''}
                            </button>
                          ) : (
                            label
                          )}
                        </th>
                      ))}
                      {sheetHasActions && <th aria-label="Actions" />}
                    </tr>
                  </thead>
                  <tbody>
                    {shown.map((o) => {
                      const settledAt = o.deliveredAt || o.cancelledAt;
                      const cancellable =
                        canDeliver &&
                        !o.billed &&
                        ['PENDING', 'QUEUED', 'PREPARING'].includes(o.status) &&
                        o.items.some((i) => !i.readyAt);
                      const editable = onEdit && !o.billed && o.status !== 'CANCELLED';
                      const rowBusy = busyId === o.id;
                      const canServe = canHandOver() && canDeliver && ['PREPARING', 'READY'].includes(o.status);
                      // Open to start with only where a dish is waiting to be delivered from here.
                      const isOpen = openRows[o.id] ?? (canServe && o.items.some((i) => i.readyAt && !i.deliveredAt));
                      const drinks = o.drinkItems || [];
                      const courses = sectionsOf(o.items);
                      return [
                        <tr key={o.id} className={`history-table__row history-table__row--${o.status.toLowerCase()}`}>
                          <td className="history-table__strong">#{o.orderNumber}</td>
                          <td>{multiDay ? dateTimeLabel(o.placedAt) : timeLabel(o.placedAt)}</td>
                          <td><span className="history-table__where">{targetLabel(o)}</span> <SourceTag order={o} />{o.handledBy && <span className="history-table__note">{o.handledBy}</span>}</td>
                          <td className="history-table__customer">
                            {o.guestName || o.guestPhone ? (
                              <>
                                <strong>{o.guestName || '—'}</strong>
                                {o.guestPhone && <span>{o.guestPhone}</span>}
                              </>
                            ) : (
                              <span className="history-table__none">—</span>
                            )}
                          </td>
                          <td className="history-table__items">
                            <div className="sumline">
                              <button
                                type="button"
                                className="sumline__toggle"
                                aria-expanded={isOpen}
                                aria-label={`${isOpen ? 'Collapse' : 'Expand'} order ${o.orderNumber}`}
                                onClick={() => setOpenRows((r) => ({ ...r, [o.id]: !isOpen }))}
                              >
                                <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden="true"><path d="M3 1l4 4-4 4" fill="none" stroke="currentColor" strokeWidth="1.8" /></svg>
                              </button>
                              <span className="sumline__frags">
                                {courses.map((g, n) => (
                                  <span key={g.name}>
                                    {n > 0 && ' · '}
                                    {g.name} <i>{g.items.reduce((c, i) => c + i.quantity, 0)}</i>
                                  </span>
                                ))}
                                {drinks.length > 0 && <span>{courses.length > 0 && ' · '}Drinks <i>{drinks.reduce((c, d) => c + d.quantity, 0)}</i></span>}
                              </span>
                            </div>
                            {o.note && <span className="history-table__note">“{o.note}”</span>}
                          </td>
                          <td>
                            <span className={`history-table__status history-table__status--${o.voided ? 'voided' : o.billed ? 'billed' : o.onRoomBill ? 'room' : o.status.toLowerCase()}`}>
                              {o.voided ? 'Voided' : o.billed ? billedLabel(o) : o.onRoomBill ? 'On room bill' : o.readyToBill ? 'Ready to bill' : STATUS_LABEL[o.status]}
                            </span>
                            {o.invoiceNumber && <span className="history-table__note">Bill {o.invoiceNumber}</span>}
                          </td>
                          <td className="history-table__num">{formatPrice(o.subtotal)}</td>
                          <td>{settledAt ? elapsedLabel(o.placedAt, new Date(settledAt).getTime()) : '—'}</td>
                          {sheetHasActions && (
                          <td className="history-table__actions">
<div className="history-table__actions-inner">
                            {canHandOver() && canDeliver && o.status === 'PENDING' && (
                              <button type="button" className="history-table__btn" disabled={rowBusy} onClick={() => accept(o)}>
                                <BtnIcon name="accept" label="Accept" />
                              </button>
                            )}
                            {canHandOver() && ['PREPARING', 'READY'].includes(o.status) && o.items.length > 0 && o.items.every((i) => i.readyAt) && (
                              <button type="button" className="history-table__btn" disabled={rowBusy} onClick={() => deliver(o)}>
                                <BtnIcon name="done" label="Deliver all" />
                              </button>
                            )}
                            {viewBill && o.invoiceId != null && (
                              <button type="button" className="history-table__btn" disabled={rowBusy} onClick={() => viewBill(o)}>
                                <BtnIcon name="view" label="View bill" />
                              </button>
                            )}
                            {editable && (
                              <button type="button" className="history-table__btn" disabled={rowBusy} onClick={() => onEdit(o)}>
                                <BtnIcon name="edit" label="Edit order" />
                              </button>
                            )}
                            {readyToBill && !o.barOrderId && !o.billed && !o.onRoomBill && !o.voided && (readyToBill.issues || !o.readyToBill) && o.status !== 'CANCELLED' && (
                              <button type="button" className="history-table__btn" disabled={rowBusy} onClick={() => readyToBill(o)}>
                                <BtnIcon name="bill" label={readyToBill.issues ? 'Issue bill' : 'Ready to bill'} />
                              </button>
                            )}
                            {readyToBill && readyToBill.addToRoom && !o.barOrderId && !o.billed && !o.onRoomBill && !o.voided && o.status !== 'CANCELLED' && (o.source !== 'ROOM' || o.bookingId) && (
                              <button type="button" className="history-table__btn" disabled={rowBusy} onClick={() => readyToBill.addToRoom(o)}>
                                <BtnIcon name="room" label="Add to room bill" />
                              </button>
                            )}
                            {cancellable && (
                              <button type="button" className="history-table__btn history-table__btn--danger" disabled={rowBusy} onClick={() => cancel(o)}>
                                <BtnIcon name="cancel" label="Cancel order" />
                              </button>
                            )}
                          </div>
</td>
                          )}
                        </tr>,
                        ...(isOpen
                          ? courses.map((g) => (
                              <tr key={`${o.id}-${g.name}`} className="queue-sub">
                                <td />
                                <td colSpan={sheetHasActions ? 8 : 7}>
                                  <div className="queue-sub__row">
                                    <span className="queue-sub__tag">{g.name} <b>{g.items.reduce((c, i) => c + i.quantity, 0)}</b></span>
                                    {g.items.map((i) => (
                                      <span
                                        key={i.id}
                                        className={`history-table__item${i.readyAt ? ' history-table__item--ready' : ''}${
                                          canHandOver() && canDeliver && ['PREPARING', 'READY'].includes(o.status) ? ' history-table__item--row' : ''
                                        }`}
                                      >
                                        <span className="history-table__dish">
                                          {i.quantity}× {i.name}
                                        </span>
                                        {showPrices && <span className="history-table__price">{formatPrice(i.lineTotal)}</span>}
                                        {i.deliveredAt ? (
                                          <span className="history-table__served">Delivered</span>
                                        ) : (
                                          canHandOver() &&
                                          canDeliver &&
                                          i.readyAt &&
                                          ['PREPARING', 'READY'].includes(o.status) && (
                                            <button
                                              type="button"
                                              className="history-table__btn history-table__btn--primary history-table__deliver"
                                              disabled={busyId === o.id}
                                              onClick={(e) => {
                                                e.stopPropagation();
                                                deliverItem(o, i);
                                              }}
                                            >
                                              <BtnIcon name="done" label="Deliver" />
                                            </button>
                                          )
                                        )}
                                      </span>
                                    ))}
                                  </div>
                                </td>
                              </tr>
                            ))
                          : []),
                        isOpen && drinks.length > 0 && (
                          <tr key={`${o.id}-drinks`} className="queue-sub">
                            <td />
                            <td colSpan={sheetHasActions ? 8 : 7}>
                              <div className="queue-sub__row">
                                <span className="queue-sub__tag">Drinks (bar)</span>
                                {drinks.map((d) => (
                                  <span key={d.id} className="history-table__item">
                                    {d.quantity}× {d.name} {d.size}
                                    {showPrices && <span className="queue-sub__price">{formatPrice(d.lineTotal)}</span>}
                                  </span>
                                ))}
                              </div>
                            </td>
                          </tr>
                        ),
                      ];
                    })}
                  </tbody>
                </table>
              </div>
              </section>
              )}
            </>
          )}
        </>
      )}
    </div>
  );
}

// The kitchen's order card, read-only: the captain sees which dishes are ready
// to serve, and can deliver or edit — the kitchen's tick boxes are not here.
function renderCaptainCard(order, { canDeliver, showPrices, onEdit, deliver, deliverItem, cancel, accept, viewBill, readyToBill, kot, busy }) {
  const itemCount = order.items.reduce((sum, item) => sum + item.quantity, 0);
  const readyCount = order.items.filter((i) => i.readyAt).length;
  const settledAt = order.deliveredAt || order.cancelledAt;
  const canEdit = onEdit && !order.billed && order.status !== 'CANCELLED';
  const canCancel =
    canDeliver && !order.billed && ['PENDING', 'QUEUED', 'PREPARING'].includes(order.status) &&
    order.items.some((i) => !i.readyAt);
  // Every dish handed over and not yet billed: the captain can send it to billing.
  const canBillNow = Boolean(readyToBill) && !order.barOrderId && !order.billed && !order.onRoomBill && !order.voided && (readyToBill.issues || !order.readyToBill) && order.status !== 'CANCELLED';

  return (
    <div className={`order-card order-card--${order.status.toLowerCase()}${order.items.length > 10 ? ' order-card--full' : order.items.length > 6 ? ' order-card--wide' : ''}`} key={order.id}>
      <div className="order-card__head">
        <span className="order-card__number">#{order.orderNumber}</span>
          <Customer order={order} />
        <span className="order-card__badge">{order.voided ? 'Voided' : order.billed ? billedLabel(order) : order.onRoomBill ? 'On room bill' : order.readyToBill ? 'Ready to bill' : STATUS_LABEL[order.status]}</span>
      </div>

      <div className="order-card__meta">
        <span className="order-card__target">{targetLabel(order)}</span>
        <SourceTag order={order} />
        <HandledBy order={order} />
        {order.invoiceNumber && <span className="order-card__handler">Bill {order.invoiceNumber}</span>}
        <span className="order-card__sep" aria-hidden="true">
          ·
        </span>
        <span className="order-card__elapsed">
          {settledAt
            ? `took ${elapsedLabel(order.placedAt, new Date(settledAt).getTime())}`
            : elapsedLabel(order.placedAt, Date.now())}
        </span>
      </div>

      <ul className="order-card__items">
        {renderSections(order.items, (item) => {
          const isReady = Boolean(item.readyAt);
          return (
            <li key={item.id}>
              <div className={`order-card__item${isReady ? ' order-card__item--ready' : ''}`}>
                <span className="order-card__qty">{item.quantity}×</span>
                <span className="order-card__item-name">{item.name}</span>
                {showPrices && <span className="order-card__item-price">{formatPrice(item.lineTotal)}</span>}
                {item.deliveredAt ? (
                  <span className="order-card__item-badge">Delivered</span>
                ) : isReady ? (
                  <>
                    <span className="order-card__item-badge">Ready</span>
                    {canHandOver() && ['PREPARING', 'READY'].includes(order.status) && (
                      <button
                        type="button"
                        className="order-btn"
                        disabled={busy}
                        onClick={() => deliverItem(order, item)}
                      >
                        Deliver
                      </button>
                    )}
                  </>
                ) : null}
              </div>
            </li>
          );
        })}
      {drinkLis(order, showPrices)}
        </ul>

      {order.note && <div className="order-card__note">“{order.note}”</div>}

      <div className="order-card__foot">
        <span className="order-card__count">
          {itemCount} item{itemCount === 1 ? '' : 's'}
          {order.status === 'PREPARING' && readyCount > 0 && ` · ${readyCount} ready`}
        </span>
        <span className="order-card__total">{formatPrice(order.subtotal)}</span>
      </div>

      {order.cancelReason && <p className="order-card__tick-hint">Cancelled: {order.cancelReason}</p>}

      {((canHandOver() && (order.status === 'READY' || order.status === 'PENDING' || order.status === 'PREPARING')) || (viewBill && order.invoiceId != null) || canEdit || canCancel || canBillNow) && (
        <div className="order-card__actions">
          {canHandOver() && canDeliver && order.status === 'PENDING' && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => accept(order)}>
              Accept
            </button>
          )}
          {canHandOver() && ['PREPARING', 'READY'].includes(order.status) && order.items.length > 0 && order.items.every((i) => i.readyAt) && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => deliver(order)}>
              Deliver all
            </button>
          )}
          {canEdit && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => onEdit(order)}>
              Edit order
            </button>
          )}
          {canEdit && kot && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => kot(order)}>
              Reprint KOT
            </button>
          )}
          {viewBill && order.invoiceId != null && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => viewBill(order)}>
              View bill
            </button>
          )}
          {canBillNow && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => readyToBill(order)}>
              {readyToBill.issues ? 'Issue bill' : 'Ready to bill'}
            </button>
          )}
          {canBillNow && readyToBill.addToRoom && (order.source !== 'ROOM' || order.bookingId) && (
            <button type="button" className="order-btn order-btn--cancel" disabled={busy} onClick={() => readyToBill.addToRoom(order)}>
              Add to room bill
            </button>
          )}
          {canCancel && (
            <button type="button" className="order-btn order-btn--cancel" disabled={busy} onClick={() => cancel(order)}>
              {ACTION_LABEL.CANCELLED}
            </button>
          )}
        </div>
      )}
    </div>
  );
}

function renderHistoryRow(order, { canDeliver, showPrices, onEdit, deliver, cancel, accept, viewBill, readyToBill, kot, busy }) {
  const canCancel = canDeliver && !order.billed && ['PENDING', 'QUEUED', 'PREPARING'].includes(order.status) &&
    order.items.some((i) => !i.readyAt);
  // Every dish handed over and not yet billed: the captain can send it to billing.
  const canBillNow = Boolean(readyToBill) && !order.barOrderId && !order.billed && !order.onRoomBill && !order.voided && (readyToBill.issues || !order.readyToBill) && order.status !== 'CANCELLED';
  // How long the kitchen actually had it. Only honest once the order has
  // landed somewhere — a live one is still running.
  const settledAt = order.deliveredAt || order.cancelledAt;

  return (
    <div className={`history-row history-row--${order.status.toLowerCase()}`} key={order.id}>
      <div className="history-row__head">
        <span className="history-row__number">#{order.orderNumber}</span>
        <span className="history-row__target">{targetLabel(order)}</span>
        <SourceTag order={order} />
        <Customer order={order} />
        <span className="history-row__badge">{order.voided ? 'Voided' : order.billed ? billedLabel(order) : order.onRoomBill ? 'On room bill' : order.readyToBill ? 'Ready to bill' : STATUS_LABEL[order.status]}</span>
        {order.status === 'PREPARING' && order.items.some((i) => i.readyAt) && (
          <span className="history-row__ready">
            {order.items.filter((i) => i.readyAt).length} of {order.items.length} ready
          </span>
        )}
        <span className="history-row__total">{formatPrice(order.subtotal)}</span>
      </div>

      <div className="history-row__times">
        <span>Placed {timeLabel(order.placedAt)}</span>
        {order.invoiceNumber && <span>Bill {order.invoiceNumber}</span>}
        {order.deliveredAt && <span>Delivered {timeLabel(order.deliveredAt)}</span>}
        {order.cancelledAt && <span>Cancelled {timeLabel(order.cancelledAt)}</span>}
        {settledAt && <span>took {elapsedLabel(order.placedAt, new Date(settledAt).getTime())}</span>}
      </div>

      <ul className="history-row__items">
        {renderSections(order.items, (item) => (
          <li key={item.id}>
            <span className="history-row__qty">{item.quantity}×</span>
            <span>{item.name}</span>
            {showPrices && <span className="order-card__item-price">{formatPrice(item.lineTotal)}</span>}
            {item.readyAt && (
              <span
                className={`history-row__ready${item.deliveredAt || order.status === 'DELIVERED' ? ' history-row__ready--done' : ''}`}
              >
                {item.deliveredAt || order.status === 'DELIVERED' ? 'Delivered' : 'Ready – serve'}
              </span>
            )}
          </li>
        ))}
      </ul>

      {order.note && <div className="history-row__note">“{order.note}”</div>}

      {order.cancelReason && (
        <div className="history-row__reason">Cancelled because: {order.cancelReason}</div>
      )}

      {((canHandOver() && (order.status === 'READY' || order.status === 'PENDING' || order.status === 'PREPARING')) ||
        (viewBill && order.invoiceId != null) ||
        canCancel ||
        canBillNow ||
        (onEdit && !order.billed && order.status !== 'CANCELLED')) && (
        <div className="history-row__actions">
          {canHandOver() && canDeliver && order.status === 'PENDING' && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => accept(order)}>
              Accept
            </button>
          )}
          {canHandOver() && ['PREPARING', 'READY'].includes(order.status) && order.items.length > 0 && order.items.every((i) => i.readyAt) && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => deliver(order)}>
              Deliver all
            </button>
          )}
          {onEdit && !order.billed && order.status !== 'CANCELLED' && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => onEdit(order)}>
              Edit order
            </button>
          )}
          {onEdit && kot && !order.billed && order.status !== 'CANCELLED' && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => kot(order)}>
              Reprint KOT
            </button>
          )}
          {viewBill && order.invoiceId != null && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => viewBill(order)}>
              View bill
            </button>
          )}
          {canBillNow && (
            <button type="button" className="order-btn" disabled={busy} onClick={() => readyToBill(order)}>
              {readyToBill.issues ? 'Issue bill' : 'Ready to bill'}
            </button>
          )}
          {canBillNow && readyToBill.addToRoom && (order.source !== 'ROOM' || order.bookingId) && (
            <button type="button" className="order-btn order-btn--cancel" disabled={busy} onClick={() => readyToBill.addToRoom(order)}>
              Add to room bill
            </button>
          )}
          {canCancel && (
            <button type="button" className="order-btn order-btn--cancel" disabled={busy} onClick={() => cancel(order)}>
              {ACTION_LABEL.CANCELLED}
            </button>
          )}
        </div>
      )}
    </div>
  );
}

// One stepper, wherever it sits — on a dish with no sizes it's the dish's own
// row, on a dish with sizes it's one per size.
// `max` is set only for counted items.
function Stepper({ qty, onChange, label, max = Infinity }) {
  return (
    <div className="counter-line__qty">
      {max !== Infinity && <small>{max > 0 ? `${max} left` : 'Sold out'}</small>}
      <button
        type="button"
        onClick={() => onChange(qty - 1)}
        disabled={qty === 0}
        aria-label={`One less ${label}`}
      >
        −
      </button>
      <span>{qty}</span>
      <button type="button" onClick={() => onChange(qty + 1)} disabled={qty >= max} aria-label={`One more ${label}`}>
        +
      </button>
    </div>
  );
}

// Reception typing an order in — the phone rings, or someone orders at the
// counter. Same queue, same kitchen screen; it just skips the accept step
// because a member of staff already took it.
//
// The menu here runs past a hundred dishes, so it is browsed a section at a
// time with a search across all of them rather than dumped into one scroll.
// The running order stays pinned below it: a phone order is read out in one
// pass, and whoever is typing needs to see what they have so far without
// scrolling away from the dish they are on.
function CounterOrderForm({ lodge, onClose, onPlaced, editOrder = null }) {
  const session = getSession();
  // Dishes the kitchen has already ticked off can't be changed; the cart holds
  // only the rest (see replaceOrderItems on the backend).
  const cookedLines = editOrder?.items.filter((i) => i.readyAt) ?? [];
  const [sections, setSections] = useState(null);
  const [tables, setTables] = useState(() => readCache('/tables:active') ?? []);
  // Not seeded from cache: who is checked in changes by the hour, and a room
  // that checked out must never be offered.
  const [rooms, setRooms] = useState([]);
  const [cart, setCart] = useState(() =>
    Object.fromEntries(
      (editOrder?.items ?? [])
        .filter((i) => !i.readyAt)
        .map((i) => [i.portionId ? `${i.menuItemId}:${i.portionId}` : String(i.menuItemId), i.quantity])
    )
  );
  const [target, setTarget] = useState({ kind: 'COUNTER', id: '', bookingId: '' });
  // Everyone checked in, per room, so each guest is a choice of their own.
  const [roomGuests, setRoomGuests] = useState([]);
  const [note, setNote] = useState(editOrder?.note ?? '');
  const [guestName, setGuestName] = useState('');
  const [guestPhone, setGuestPhone] = useState('');
  // Who at the table the order is for, and who already has an open order there.
  const [customerTag, setCustomerTag] = useState('');
  const [openCustomers, setOpenCustomers] = useState({});
  useEffect(() => {
    apiGet('/tables/customers', { token: session?.token }).then((d) => setOpenCustomers(d.customers || {})).catch(() => {});
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);
  const [query, setQuery] = useState('');
  const [activeSectionId, setActiveSectionId] = useState(null);
  // Every section's own heading, so the jump dropdown can scroll straight to
  // one instead of filtering the list down to it.
  const sectionRefs = useRef(new Map());
  const scrollToSection = (id) => {
    sectionRefs.current.get(String(id))?.scrollIntoView({ block: 'start', behavior: 'smooth' });
  };
  const menuScrollRef = useRef(null);
  // The dish whose photo was tapped, shown enlarged; Esc or a click closes it.
  const [photoView, setPhotoView] = useState(null);
  useEffect(() => {
    if (!photoView) return undefined;
    const onKey = (e) => e.key === 'Escape' && setPhotoView(null);
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [photoView]);
  const sectionTrackRef = useRef(null);
  // Slides the pill row so this section's pill sits in the first slot.
  const bringPillFirst = (id) => {
    const track = sectionTrackRef.current;
    const pill = track?.querySelector(`[data-section-id="${id}"]`);
    if (!pill) return;
    track.scrollTo({ left: pill.offsetLeft - parseFloat(getComputedStyle(track).paddingLeft), behavior: 'smooth' });
  };
  // The pill row's own scrollbar. The browser's native one is hidden (it is
  // invisible on overlay-scrollbar systems and ignores styling elsewhere), so
  // this thumb mirrors the row's scroll position and can be dragged. Written
  // straight to the DOM — it changes on every scroll frame, not worth a
  // re-render each time.
  const sectionRailRef = useRef(null);
  const sectionThumbRef = useRef(null);
  const syncSectionThumb = () => {
    const track = sectionTrackRef.current;
    const rail = sectionRailRef.current;
    const thumb = sectionThumbRef.current;
    if (!track || !rail || !thumb) return;
    const { scrollWidth, clientWidth, scrollLeft } = track;
    const railWidth = rail.clientWidth;
    if (scrollWidth <= clientWidth) {
      thumb.style.display = 'none';
      return;
    }
    const thumbWidth = Math.max(40, (clientWidth / scrollWidth) * railWidth);
    const maxLeft = railWidth - thumbWidth;
    const maxScroll = scrollWidth - clientWidth;
    thumb.style.display = 'block';
    thumb.style.width = `${thumbWidth}px`;
    thumb.style.transform = `translateX(${(scrollLeft / maxScroll) * maxLeft}px)`;
  };
  const dragSectionThumb = (e) => {
    const track = sectionTrackRef.current;
    const rail = sectionRailRef.current;
    const thumb = sectionThumbRef.current;
    if (!track || !rail || !thumb) return;
    e.preventDefault();
    thumb.setPointerCapture(e.pointerId);
    // The row's smooth scrolling would lag behind the pointer while dragging.
    track.style.scrollBehavior = 'auto';
    const startX = e.clientX;
    const startScroll = track.scrollLeft;
    const ratio = (track.scrollWidth - track.clientWidth) / Math.max(1, rail.clientWidth - thumb.offsetWidth);
    const move = (ev) => {
      track.scrollLeft = startScroll + (ev.clientX - startX) * ratio;
    };
    const up = () => {
      track.style.scrollBehavior = '';
      thumb.removeEventListener('pointermove', move);
      thumb.removeEventListener('pointerup', up);
      thumb.removeEventListener('pointercancel', up);
    };
    thumb.addEventListener('pointermove', move);
    thumb.addEventListener('pointerup', up);
    thumb.addEventListener('pointercancel', up);
  };
  // Click on the bar outside the thumb: jump the row there.
  const clickSectionRail = (e) => {
    if (e.target === sectionThumbRef.current) return;
    const track = sectionTrackRef.current;
    const rail = sectionRailRef.current;
    if (!track || !rail) return;
    const frac = (e.clientX - rail.getBoundingClientRect().left) / rail.clientWidth;
    track.scrollTo({ left: frac * (track.scrollWidth - track.clientWidth), behavior: 'smooth' });
  };
  // Cheap, so every render: the menu loading in, a search clearing, or a
  // pill count changing can all change how wide the row is.
  useEffect(() => {
    syncSectionThumb();
  });
  useEffect(() => {
    window.addEventListener('resize', syncSectionThumb);
    return () => window.removeEventListener('resize', syncSectionThumb);
  }, []);

  // Follows the menu as it scrolls: the pill for the section at the top lights
  // up and the row slides to it.
  //
  // Two things keep that smooth. While a pill click is scrolling the list, the
  // follow is paused — otherwise every section the list passes on the way
  // lights its own pill and re-slides the row, so the highlight flickers
  // through the in-between pills and fights the click. And the check runs at
  // most once a frame rather than on every scroll event, since it measures
  // every section.
  const spyPausedRef = useRef(false);
  const spyResumeTimer = useRef(null);
  const spyFrame = useRef(0);
  const pauseSectionFollow = () => {
    spyPausedRef.current = true;
    clearTimeout(spyResumeTimer.current);
    // Fallback in case the list is already in place and no scroll event comes.
    spyResumeTimer.current = setTimeout(() => {
      spyPausedRef.current = false;
    }, 900);
  };
  const followMenuScroll = () => {
    spyFrame.current = 0;
    const box = menuScrollRef.current;
    if (!box) return;
    const top = box.getBoundingClientRect().top + 90;
    let current = null;
    sectionRefs.current.forEach((el, id) => {
      if (el.getBoundingClientRect().top <= top) current = id;
    });
    if (current != null && current !== activeSectionId) {
      setActiveSectionId(current);
      bringPillFirst(current);
    }
  };
  const handleMenuScroll = () => {
    if (spyPausedRef.current) {
      // Still moving from the click: resume a moment after it stops.
      clearTimeout(spyResumeTimer.current);
      spyResumeTimer.current = setTimeout(() => {
        spyPausedRef.current = false;
      }, 150);
      return;
    }
    if (!spyFrame.current) spyFrame.current = requestAnimationFrame(followMenuScroll);
  };
  useEffect(
    () => () => {
      clearTimeout(spyResumeTimer.current);
      cancelAnimationFrame(spyFrame.current);
    },
    []
  );
  const [error, setError] = useState('');
  const [fieldError, setFieldError] = useState(null);
  const [submitting, setSubmitting] = useState(false);
  // The banner sits above a menu that can run to a hundred dishes, so a
  // failure caught on submit — a missing guest name, the server refusing —
  // has to bring itself back into view rather than rely on already being in
  // it. Same shape as the booking form's failOn/reportFormError.
  const errorRef = useRef(null);
  const reportError = (message) => {
    setError(message);
    requestAnimationFrame(() => {
      errorRef.current?.scrollIntoView({ block: 'center', behavior: 'smooth' });
    });
  };
  const failOn = (id, message) => {
    setFieldError({ id, message });
    const el = document.getElementById(id);
    if (!el) return;
    el.focus({ preventScroll: true });
    el.scrollIntoView({ block: 'center', behavior: 'smooth' });
  };
  const fieldErr = (id) =>
    id && fieldError?.id === id ? <p className="field__error">{fieldError.message}</p> : null;
  const invalid = (id) => Boolean(id) && fieldError?.id === id;
  // Who is checked into the selected room, so staff can eyeball the register
  // before charging food to somebody's stay. null while nothing is selected.
  const [occupancy, setOccupancy] = useState(null);
  const [occupancyLoading, setOccupancyLoading] = useState(false);

  useEffect(() => {
    Promise.all([
      apiGet('/menu', { token: session?.token }),
      lodge?.foodTableService ? apiGet('/tables', { token: session?.token }) : Promise.resolve({ tables: [] }),
      lodge?.foodRoomService ? apiGet('/rooms', { token: session?.token }) : Promise.resolve({ rooms: [] }),
      lodge?.foodRoomService ? apiGet('/orders/room-guests', { token: session?.token }) : Promise.resolve({ guests: [] }),
    ])
      .then(([menuData, tablesData, roomsData, guestsData]) => {
        setRoomGuests(guestsData.guests);
        setSections(menuData.sections);
        setTables(writeCache('/tables:active', tablesData.tables.filter((t) => t.isActive)));
        setRooms(roomsData.rooms.filter((r) => r.isActive && r.isOccupied));
      })
      .catch((err) => setError(err instanceof ApiError ? err.message : 'Could not load the menu.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // Selecting a room asks the server who is in it. Resolved server-side against
  // the live booking rather than read off the room list, so what staff verify
  // against is the register itself and not a stale cached payload.
  //
  // The room id is captured per-run and checked before the result is applied:
  // a quick change of selection can land two responses out of order, and the
  // wrong guest shown next to the wrong room is exactly the error this is here
  // to prevent.
  useEffect(() => {
    // Cleared by the destination handler rather than here, so this effect only
    // ever runs for a room it is actually going to look up.
    if (target.kind !== 'ROOM' || !target.id) return undefined;

    let cancelled = false;
    const roomId = target.id;

    apiGet(`/orders/room-occupancy/${roomId}${target.bookingId ? `?bookingId=${target.bookingId}` : ''}`, { token: session?.token })
      .then((data) => {
        if (cancelled) return;
        setOccupancy(data.occupancy);
      })
      .catch(() => {
        // A lookup failure must not block the order — the desk can still take
        // it. The panel just says it couldn't check rather than asserting the
        // room is empty, which would be a worse lie than saying nothing.
        if (!cancelled) setOccupancy({ failed: true });
      })
      .finally(() => {
        if (!cancelled) setOccupancyLoading(false);
      });

    return () => {
      cancelled = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [target.kind, target.id, target.bookingId]);

  // A half plate and a full plate of the same dish are two lines, so the key is
  // the pair — the same shape the guest's own page uses.
  const cartKey = (itemId, portionId) => (portionId ? `${itemId}:${portionId}` : String(itemId));

  // How many of a counted dish or size this order may hold: what is on the shelf
  // plus what its uncooked lines already took (saving puts those back first).
  const maxFor = (item, portion = null) => {
    const left = (portion ?? item).stockQty;
    if (left == null) return Infinity;
    const key = cartKey(item.id, portion?.id);
    return (editOrder?.items ?? [])
      .filter((i) => !i.readyAt && i.fromStock && cartKey(i.menuItemId, i.portionId) === key)
      .reduce((sum, i) => sum + i.quantity, left);
  };

  const setQty = (itemId, portionId, quantity) => {
    setCart((c) => {
      const next = { ...c };
      const key = cartKey(itemId, portionId);
      if (quantity <= 0) delete next[key];
      else next[key] = quantity;
      return next;
    });
  };

  // Only what the kitchen could actually cook right now: the owner's retired
  // dishes and whatever ran out this evening are both off the list. A dish
  // sold by size whose every size has run out goes too, exactly as it does on
  // the guest's menu — there is nothing left to order.
  const sellable = (sections ?? [])
    .filter((section) => section.isActive)
    .map((section) => ({
      ...section,
      items: section.items
        .filter((item) => item.isAvailable && item.isActive)
        .map((item) => ({
          ...item,
          hadSizes: item.portions.length > 0,
          portions: item.portions.filter((p) => p.isAvailable),
        }))
        .filter((item) => !item.hadSizes || item.portions.length > 0),
    }))
    .filter((section) => section.items.length > 0);

  const needle = query.trim().toLowerCase();
  const searching = needle !== '';

  // Every section, one below the next — the same single scrollable list the
  // guest's own QR menu uses, rather than one section at a time behind a
  // dropdown. The dropdown stays, but only to jump the scroll position; it
  // no longer decides what's rendered.
  const shownSections = searching
    ? sellable
        .map((section) => ({
          ...section,
          items: section.items.filter((item) => item.name.toLowerCase().includes(needle)),
        }))
        .filter((section) => section.items.length > 0)
    : sellable;

  const allItems = sellable.flatMap((s) => s.items);
  const lines = Object.entries(cart)
    .map(([key, quantity]) => {
      const [itemId, portionId] = key.split(':');
      const item = allItems.find((i) => String(i.id) === String(itemId));
      if (!item) return null;
      const portion = portionId ? item.portions.find((p) => String(p.id) === String(portionId)) : null;
      if (portionId && !portion) return null;
      return {
        key,
        itemId: item.id,
        portionId: portion?.id ?? null,
        name: portion ? `${item.name} (${portion.label})` : item.name,
        price: portion ? portion.price : item.price,
        quantity,
      };
    })
    .filter(Boolean);

  const total = lines.reduce((sum, l) => sum + l.price * l.quantity, 0);
  const count = lines.reduce((sum, l) => sum + l.quantity, 0);

  const handleSubmit = async (e) => {
    e.preventDefault();
    setError('');
    setFieldError(null);

    // Checked in the order the fields sit on the form — guest details before
    // the menu — the same order every other form here checks in, so the
    // first thing reported is the first thing the eye would reach scrolling
    // down from the top rather than whichever check happens to run first.
    if (!editOrder && target.kind === 'COUNTER') {
      if (!guestName.trim()) {
        failOn('orderGuest', 'Add the guest’s name for a counter order.');
        return;
      }
      if (!guestPhone.trim()) {
        failOn('orderPhone', 'Add a phone number for a counter order.');
        return;
      }
      if (!isMobile(guestPhone)) {
        failOn('orderPhone', 'Enter a valid 10-digit mobile number.');
        return;
      }
    }

    // No banner here: the note beside the room picker already says this, and
    // the button reaching this point at all means it was bypassed rather than
    // clicked — nothing new to tell the user that isn't on screen already.
    if (target.kind === 'ROOM' && occupancy && !occupancy.failed && !occupancy.occupied) {
      return;
    }

    if (lines.length === 0 && cookedLines.length === 0) {
      reportError('Add at least one item.');
      return;
    }

    setSubmitting(true);
    try {
      if (editOrder) {
        const data = await apiPatch(
          `/orders/${editOrder.id}/items`,
          {
            note,
            items: lines.map((l) => ({ itemId: l.itemId, portionId: l.portionId, quantity: l.quantity })),
          },
          { token: session?.token }
        );
        onPlaced(data.order);
        return;
      }
      const placed = await apiPost(
        '/orders',
        {
          roomId: target.kind === 'ROOM' ? target.id : null,
          bookingId: target.kind === 'ROOM' && target.bookingId ? target.bookingId : null,
          tableId: target.kind === 'TABLE' ? target.id : null,
          // Typed at the counter and then switched to a room, these would
          // otherwise ride along on an order whose payer is the booking.
          guestName: target.kind === 'COUNTER' ? guestName : '',
          guestPhone: target.kind === 'COUNTER' ? guestPhone : '',
          customerTag: target.kind === 'TABLE' ? customerTag.trim() || null : null,
          isParcel: target.kind === 'COUNTER' && target.id === 'parcel',
          note,
          items: lines.map((l) => ({
            itemId: l.itemId,
            portionId: l.portionId,
            quantity: l.quantity,
          })),
        },
        { token: session?.token }
      );
      onPlaced(placed);
    } catch (err) {
      reportError(err instanceof ApiError ? err.message : 'Could not place the order.');
      // Most often something sold out in the meantime: show the current counts.
      if (err instanceof ApiError && err.status === 409) {
        apiGet('/menu', { token: session?.token }).then((d) => setSections(d.sections)).catch(() => {});
      }
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div className="order-take-page">
      <div className="order-take-page__head">
        <div className="order-take-page__heading">
          <UtensilsIcon />
          <div>
            <h3 id="counterOrderTitle">{editOrder ? `Edit order #${editOrder.orderNumber}` : 'Take an order'}</h3>
            <p className="menu-modal__sub">
              {editOrder
                ? 'Change what is still to be cooked. Dishes already ready stay as they are.'
                : 'Goes straight into the kitchen queue — staff took it, so it skips the accept step.'}
            </p>
          </div>
        </div>
        <button
          type="button"
          className="order-take-page__back"
          onClick={onClose}
          disabled={submitting}
        >
          <BackIcon />
          Back
        </button>
      </div>

      <form className="counter-form" onSubmit={handleSubmit} noValidate>
        <div className="counter-form__scroll" ref={menuScrollRef} onScroll={handleMenuScroll}>
          {error && (
            <div ref={errorRef} className="form-banner form-banner--error form-banner--flash">
              {error}
            </div>
          )}

          {cookedLines.length > 0 && (
            <p className="menu-panel__hint">
              Already ready: {cookedLines.map((l) => `${l.quantity}× ${l.name}`).join(', ')}
            </p>
          )}

          {!editOrder && (
          <div className="field">
            <label htmlFor="orderTarget">Where&apos;s it going?</label>
            <div className="counter-field-icon">
              <TargetIcon />
              <select
              id="orderTarget"
              value={`${target.kind}:${target.id}${target.bookingId ? `:${target.bookingId}` : ''}`}
              onChange={(e) => {
                const [kind, id, bookingId = ''] = e.target.value.split(':');
                setTarget({ kind, id, bookingId });
                // Reset here, where the choice is made, so the previous
                // room's guest never lingers beside a new selection.
                setOccupancy(null);
                setOccupancyLoading(kind === 'ROOM' && !!id);
              }}
            >
              <option value="COUNTER:">Counter</option>
              <option value="COUNTER:parcel">Parcel</option>
              {rooms.flatMap((r) => {
                // One entry per guest in the room, named, so a guest holding two
                // rooms is listed twice (once per room) and a dormitory lists
                // each of its guests — the food is charged to that stay.
                const guests = roomGuests.filter((g) => String(g.roomId) === String(r.id));
                return guests.length > 0
                  ? guests.map((g) => (
                      <option key={`room-${r.id}-${g.bookingId}`} value={`ROOM:${r.id}:${g.bookingId}`}>
                        Room {r.roomNumber} · {g.guestName || 'Guest'}
                      </option>
                    ))
                  : [];
              })}
              {tables.map((t) => (
                <option key={`table-${t.id}`} value={`TABLE:${t.id}`}>
                  {t.label}
                </option>
              ))}
              </select>
            </div>
          </div>
          )}

          {!editOrder && target.kind === 'ROOM' && (
            <div className="occupancy" aria-live="polite">
              {occupancyLoading && <p className="occupancy__muted">Checking who&apos;s in this room…</p>}

              {!occupancyLoading && occupancy?.failed && (
                <p className="occupancy__muted">
                  Couldn&apos;t check the register just now — confirm the guest at the desk.
                </p>
              )}

              {!occupancyLoading && occupancy && !occupancy.failed && occupancy.occupied && (
                <>
                  <p className="occupancy__label">Checked in to this room</p>
                  <p className="occupancy__name">{occupancy.guestName || 'Name not on the booking'}</p>
                  {occupancy.guestPhone && <p className="occupancy__phone">{occupancy.guestPhone}</p>}
                  <p className="occupancy__hint">
                    Check this matches the guest ordering before you charge it to the room.
                  </p>
                </>
              )}

              {!occupancyLoading && occupancy && !occupancy.failed && !occupancy.occupied && (
                <p className="occupancy__vacant occupancy__vacant--error" role="alert">
                  Nobody is checked in to this room. Select a different room, or the counter, to place
                  this order.
                </p>
              )}
            </div>
          )}

          {/* Only the counter asks for these. A room or a table already
              identifies the payer — the booking above, or the table the
              party is sitting at — so re-typing a name there would be a
              second, weaker record of something the register already knows.
              A takeaway has neither: this is the only trace of who the food
              is for, so it is required rather than optional. */}
          {!editOrder && target.kind === 'TABLE' && (
            <div className="field">
              <label htmlFor="orderCustomer">Customer</label>
              <div className="counter-field-icon">
                <PersonIcon />
                <input
                  id="orderCustomer"
                  value={customerTag}
                  list="order-open-customers"
                  onChange={(e) => setCustomerTag(capitalizeName(e.target.value))}
                  placeholder="Who at the table? Billed separately"
                />
                <datalist id="order-open-customers">
                  {(openCustomers[target.id] || []).map((c) => <option key={c} value={c} />)}
                </datalist>
              </div>
            </div>
          )}
          {!editOrder && target.kind === 'COUNTER' && (
            <div className="field-row">
              <div className="field">
                <label htmlFor="orderGuest">
                  Guest name
                  <Req />
                </label>
                <div className="counter-field-icon">
                  <PersonIcon />
                  <input
                    id="orderGuest"
                    aria-invalid={invalid('orderGuest')}
                    value={guestName}
                    onChange={(e) => setGuestName(capitalizeName(e.target.value))}
                    placeholder="Who's collecting"
                  />
                </div>
                {fieldErr('orderGuest')}
              </div>
              <div className="field">
                <label htmlFor="orderPhone">
                  Phone
                  <Req />
                </label>
                <div className="counter-field-icon">
                  <PhoneFieldIcon />
                  <input
                    id="orderPhone"
                    inputMode="tel"
                    aria-invalid={invalid('orderPhone')}
                    value={guestPhone}
                    onChange={(e) => setGuestPhone(typedMobile(e.target.value))}
                    placeholder="To call when it's ready"
                  />
                </div>
                {fieldErr('orderPhone')}
              </div>
            </div>
          )}

          {!sections && <PageLoader inline label="Loading the menu" />}

          {sections && sellable.length === 0 && (
            <p className="menu-panel__hint">Nothing on the menu is available right now.</p>
          )}

          {sellable.length > 0 && (
            <>
              <div className="menu-search">
                <span className="menu-search__icon" aria-hidden="true" />
                <input
                  type="search"
                  value={query}
                  onChange={(e) => setQuery(e.target.value)}
                  placeholder="Search every section…"
                  aria-label="Search the menu"
                />
              </div>

              {/* A shortcut, not a filter — same as the guest's own QR menu:
                  tapping a section scrolls the one long list to it rather
                  than hiding the rest, and the dish steppers underneath keep
                  working on whatever is already on screen. */}
              {!searching && sellable.length > 1 && (
                <div className="counter-sections">
                  <nav
                    className="counter-sections__track"
                    ref={sectionTrackRef}
                    onScroll={syncSectionThumb}
                    aria-label="Menu sections"
                  >
                    {sellable.map((s) => (
                      <button
                        type="button"
                        key={s.id}
                        data-section-id={s.id}
                        className="counter-sections__tab"
                        aria-current={activeSectionId === String(s.id) ? 'true' : undefined}
                        onClick={() => {
                          pauseSectionFollow();
                          setActiveSectionId(String(s.id));
                          scrollToSection(s.id);
                          bringPillFirst(s.id);
                        }}
                      >
                        {s.name}
                        <small className="counter-sections__count">{s.items.length}</small>
                      </button>
                    ))}
                  </nav>
                  <div className="counter-sections__rail" ref={sectionRailRef} onClick={clickSectionRail}>
                    <i ref={sectionThumbRef} onPointerDown={dragSectionThumb} />
                  </div>
                </div>
              )}

              {shownSections.length === 0 && (
                <p className="menu-panel__hint">Nothing matches that.</p>
              )}

              {shownSections.map((section) => (
                <div
                  className="counter-section"
                  key={section.id}
                  ref={(el) => {
                    if (el) sectionRefs.current.set(String(section.id), el);
                    else sectionRefs.current.delete(String(section.id));
                  }}
                >
                  <div className="form-section__title">{section.name}</div>
                  {section.items.map((item) => (
                    <div className="counter-line" key={item.id}>
                      <div className="counter-line__main">
                        {item.image ? (
                          <img
                            className="counter-line__photo counter-line__photo--zoom"
                            src={`${API_BASE}/menu-images/${item.image}`}
                            alt={`${item.name} - tap to enlarge`}
                            loading="lazy"
                            decoding="async"
                            onClick={() => setPhotoView({ src: `${API_BASE}/menu-images/${item.image}`, name: item.name })}
                          />
                        ) : (
                          <span className="counter-line__photo counter-line__photo--placeholder" aria-hidden="true">
                            <DishIcon />
                          </span>
                        )}
                        <FoodTypeMark type={item.foodType} />
                        <span className="counter-line__name">{item.name}</span>
                        {item.portions.length === 0 && (
                          <>
                            <span className="counter-line__price">{formatPrice(item.price)}</span>
                            <Stepper
                              qty={cart[cartKey(item.id, null)] || 0}
                              max={maxFor(item)}
                              onChange={(q) => setQty(item.id, null, q)}
                              label={item.name}
                            />
                          </>
                        )}
                      </div>

                      {item.portions.length > 0 && (
                        <div className="counter-line__sizes">
                          {item.portions.map((portion) => (
                            <div className="counter-line__size" key={portion.id}>
                              <span className="counter-line__size-label">{portion.label}</span>
                              <span className="counter-line__price">
                                {formatPrice(portion.price)}
                              </span>
                              <Stepper
                                qty={cart[cartKey(item.id, portion.id)] || 0}
                                max={maxFor(item, portion)}
                                onChange={(q) => setQty(item.id, portion.id, q)}
                                label={`${item.name}, ${portion.label}`}
                              />
                            </div>
                          ))}
                        </div>
                      )}
                    </div>
                  ))}
                </div>
              ))}
            </>
          )}

        </div>

        {/* The cart, as its own column rather than a bar pinned under the
            menu — on a wide screen there's room to keep what's been picked
            in view the whole time the menu is being read, instead of only
            at the bottom of it. */}
        <div className="counter-cart">
          <div className="counter-summary">
            <h4 className="counter-cart__title">Your order</h4>

            <div className="field counter-cart__note">
              <label htmlFor="orderNote">
                Note for the kitchen <span className="field__optional">optional</span>
              </label>
              <textarea
                id="orderNote"
                rows={2}
                value={note}
                onChange={(e) => setNote(e.target.value)}
                placeholder="Less spicy, no onion"
              />
            </div>

            {lines.length === 0 ? (
              <p className="counter-summary__empty">Nothing added yet.</p>
            ) : (
              <ul className="counter-summary__lines">
                {lines.map((line) => (
                  <li key={line.key}>
                    <span className="counter-summary__qty">{line.quantity}×</span>
                    <span className="counter-summary__name">{line.name}</span>
                    <span className="counter-summary__amount">
                      {formatPrice(line.price * line.quantity)}
                    </span>
                    <button
                      type="button"
                      className="counter-summary__remove"
                      onClick={() => setQty(line.itemId, line.portionId, 0)}
                      aria-label={`Remove ${line.name}`}
                    >
                      ×
                    </button>
                  </li>
                ))}
              </ul>
            )}
          </div>

          <div className="counter-foot">
            <span className="counter-total">
              {count > 0 && (
                <span className="counter-total__count">
                  {count} item{count === 1 ? '' : 's'}
                </span>
              )}
              {formatPrice(total)}
            </span>
            <div className="counter-foot__actions">
              <button type="button" className="btn-secondary" onClick={onClose} disabled={submitting}>
                Cancel
              </button>
              {/* Not disabled on an empty cart: a disabled button gives no
                  feedback at all when pressed, which is why "Add at least one
                  item" was never seen. Left enabled, the click reaches
                  handleSubmit and its own check reports the problem instead.
                  An unoccupied room is different — there is no way to fix that
                  from this form, so the button is blocked outright rather than
                  handing back an error the guest-name field can't fix. */}
              <button
                type="submit"
                className="btn-accent"
                disabled={
                  submitting ||
                  (target.kind === 'ROOM' && occupancy && !occupancy.failed && !occupancy.occupied)
                }
              >
                {editOrder ? (submitting ? 'Saving…' : 'Save changes') : submitting ? 'Placing…' : 'Place order'}
              </button>
            </div>
          </div>
        </div>
      </form>

      {photoView && (
        <div className="dish-zoom" role="dialog" aria-label={photoView.name} onClick={() => setPhotoView(null)}>
          <figure className="dish-zoom__card" onClick={(e) => e.stopPropagation()}>
            <img src={photoView.src} alt={photoView.name} />
            <figcaption>{photoView.name}</figcaption>
            <button type="button" className="dish-zoom__close" aria-label="Close photo" onClick={() => setPhotoView(null)}>
              ×
            </button>
          </figure>
        </div>
      )}
    </div>
  );
}

