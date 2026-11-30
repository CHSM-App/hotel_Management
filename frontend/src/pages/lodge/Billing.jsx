import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { apiGet, apiGetBlob, apiPost, apiPostForm, ApiError } from '../../lib/api';
import { useUrlState } from '../../lib/urlState';
import { getSession } from '../../lib/auth';
import { readCache, writeCache } from '../../lib/dataCache';
import { formatPrice } from './priceFormat';
import BillDocument from './BillDocument';
import DownloadIcon from '../../components/DownloadIcon';
import ShareMenu from '../../components/ShareMenu';
import Req from '../../components/RequiredMark';
import { buildMailLink, openComposer } from '../../lib/shareLinks';
import { useToast } from '../../components/Toast';
import PaymentLines from './PaymentLines';
import ExtraSuggestions from './ExtraSuggestions';
import CreditSection from './CreditSection';
import { creditAmountOf, creditError, creditPartyName, emptyCredit, toCreditPayload } from './creditShared';
import PageLoader from '../../components/PageLoader';
import {
  needsPaymentReference,
  paymentFieldId,
  paymentLinesError,
  sumLines,
  toPaymentLines,
} from './paymentSplit';
import AdvanceReceiptModal from './AdvanceReceiptModal';
import StaySummary from './StaySummary';
import { BedIcon } from '../../components/StaySummaryIcons';
import './forms.css';
import './chartSections.css';
import './stayDetails.css';
import './Billing.css';

// The paper, the fit maths and the print/PDF plumbing — shared with the advance
// receipt, which prints on the same stock out of the same tray. See billPaper.js
// for why they cannot be two implementations.
import {
  BILL_PDF_WIDTH,
  PAPER_SIZES,
  PAPER_PREVIEW_WIDTH,
  WIDEST_PAPER_PT,
  ROLL_MARGIN,
  fitBillToSheet,
  DEFAULT_PAPER,
  paperById,
  buildDocumentPdfBlob,
  printPdfBlob,
  downloadPdf,
  sharePdf,
} from './billPaper';

// What the bill says beside a discount given because a cycle-property guest
// left before their booked nights ran out.
const EARLY_DISCOUNT_REASON = 'Leaving early';

// How overdue the guest was, in words. Duplicated from the server's own
// lateLabel rather than shipped down with the preview, because it is four
// lines and the bill needs it for a number it already has.
function lateLabel(minutes) {
  if (minutes <= 0) return 'on time';
  if (minutes < 60) return `${minutes} min late`;
  const hours = Math.floor(minutes / 60);
  const mins = minutes % 60;
  return mins === 0 ? `${hours}h late` : `${hours}h ${mins}m late`;
}



const DOCUMENT_LABEL = {
  TAX_INVOICE: 'Tax invoice',
  BILL_OF_SUPPLY: 'Bill of supply',
  CASH_RECEIPT: 'Cash receipt',
  // The two an advance receipt can be. Rule 50 names the taxable one; the other
  // is a plain acknowledgement, issued where there is no tax to state.
  RECEIPT_VOUCHER: 'Receipt voucher',
  ADVANCE_RECEIPT: 'Advance receipt',
};

// Colour suffix per document type, so the tag styling stays in the stylesheet
// instead of being derived from the enum name.
const DOCUMENT_TAG = {
  TAX_INVOICE: 'tax',
  BILL_OF_SUPPLY: 'supply',
  CASH_RECEIPT: 'cash',
  RECEIPT_VOUCHER: 'advance',
  ADVANCE_RECEIPT: 'advance',
};

// A bill differs on two axes and the list has to show both: what was sold, and
// which document GST law makes of it. A room tax invoice and a table cash
// receipt are the same wall of digits otherwise.
const SOURCE_LABEL = {
  ROOM: 'Room',
  ROOM_FOOD: 'Room + food',
  TABLE: 'Table',
  EVENT: 'Function',
  ADVANCE: 'Advance',
  SERVICE: 'Services',
};

// A guest-laundry invoice is a SERVICE bill whose lines all trace back to a
// laundry order. It already has its own history under Housekeeping ->
// Guest laundry, so the Bills tab here would just be showing it twice.
function isLaundryInvoice(inv) {
  return inv.kind === 'SERVICE' && (inv.serviceItems || []).some((item) => item.laundryOrderId != null);
}

function billSource(inv) {
  if (inv.kind === 'ADVANCE') return 'ADVANCE';
  if (inv.kind === 'EVENT') return 'EVENT';
  // Laundry, pool, gaming ... billed on their own, with no stay behind them.
  if (inv.kind === 'SERVICE') return 'SERVICE';
  // A food bill is one of three tabs (see tabIdentity on the backend): a
  // dining table, room service with nobody checked in to carry it on a stay
  // bill, or the counter. Only the first of those is actually a table — a
  // room-service order billed on its own still names a room, which is exactly
  // what tableLabel already says for that case ("Room 007", stamped by
  // mapInvoice off the food bill's own room join — roomNumber is a stay's
  // room and is never set on a food-only bill). Tagging every FOOD invoice
  // TABLE told the kitchen and front desk it was food eaten at a table that
  // was never occupied.
  if (inv.kind === 'FOOD') return /^Room\b/.test(inv.tableLabel || '') ? 'ROOM' : 'TABLE';
  // A stay whose guest ordered to the room is neither a plain stay bill nor a
  // food bill — it carries two taxed blocks, and staff reconciling the kitchen
  // against the front desk need to spot it without opening it.
  return inv.foodSubtotal > 0 ? 'ROOM_FOOD' : 'ROOM';
}

// What a cancelled subject's advance receipt settled to — one wording so a
// kept charge and a refund read the same whether shown in the Bills list or
// the receipt modal.
function advanceSettlementLabel(receipt) {
  if (receipt.cancellationCharge > 0) return `${formatPrice(receipt.cancellationCharge)} kept`;
  if (receipt.refundAmount > 0) return `${formatPrice(receipt.refundAmount)} refunded`;
  // Genuinely NULL (a cancellation from before settlement columns existed),
  // not zero — don't claim a figure nobody entered.
  return 'not settled';
}

// The "Room" tag alone reads as an exclusive-use room, same as any other
// stay — nothing about it says the guest holds one bed in a shared
// dormitory, not the room outright. Folded into the word itself ("Room" ->
// "Dormitory") rather than appended as " · Dormitory": that used to make a
// two-part tag like "Room + food · Dormitory", which is long enough to wrap
// or overflow its pill in the compact card badge and overlap the guest name
// beside it. One word says the same thing without the extra width.
function sourceLabel(inv) {
  const base = SOURCE_LABEL[billSource(inv)];
  return inv.isDormitory ? base.replace('Room', 'Dormitory') : base;
}

// An advance receipt, restated in the shape the bills list reads.
//
// The list, its search, its date range and its filters all speak one document
// shape. Rather than teach each of them that some rows are receipts — four
// places to get wrong, and a fifth the next time something is added — a receipt
// is mapped onto that shape once, here.
//
// `kind: 'ADVANCE'` is what everything downstream keys off, and the id is
// prefixed because an invoice and a receipt can both be row 7: React keys and
// the open-detail lookup would otherwise collide and show the wrong document.
//
// totalAmount is the money actually taken, which is what the list column means
// on every other row — for a receipt that is the advance, not the stay total.
function asDocument(receipt) {
  return {
    ...receipt,
    kind: 'ADVANCE',
    rowKey: `adv-${receipt.id}`,
    // The number the list shows and reception searches by.
    invoiceNumber: receipt.receiptNumber,
    totalAmount: receipt.amountReceived,
    // Read by billSource above and by the row's own markup; a receipt carries
    // no food, and saying so explicitly keeps the shared helpers honest.
    foodSubtotal: 0,
  };
}

// Which department a bill or receipt belongs to.
function streamOf(doc) {
  if (doc.kind === 'FOOD') return 'restaurant';
  if (doc.kind === 'EVENT' || (doc.kind === 'ADVANCE' && doc.eventBookingId != null)) return 'event';
  return 'room';
}

function tagClass(key) {
  return key.toLowerCase().replace(/_/g, '-');
}

// What the list can be narrowed down to. What was sold stays visible as a tag
// on every row, but it is not something the list needs to be filtered by.
//
// "Advance receipts" and "Final bills" lead, because they answer different
// questions: what has been collected against stays not yet finished, versus
// what has been billed.
//
// Tax invoices have no chip of their own. On a GST-registered property they are
// very nearly the whole of "Final bills", so the two chips would pick out the
// same rows and the pair would read as a distinction where there isn't one —
// the document type is still tagged on every row for the cases that differ.
const BILL_FILTERS = [
  { key: 'ADVANCE', label: 'Advance receipts', match: (i) => i.kind === 'ADVANCE' },
  { key: 'FINAL', label: 'Final bills', match: (i) => i.kind !== 'ADVANCE' },
  { key: 'CASH_RECEIPT', label: 'Cash receipt', match: (i) => i.documentType === 'CASH_RECEIPT' },
];

// Bills are filed by the month they were issued in, and the timestamp arrives
// in UTC. Every property on this system is in India, so a bill raised at half
// past midnight on the 1st has to count as the new month, not as the old one it
// still is in UTC — hence the shift before the date is read off.
const IST_OFFSET_MS = 5.5 * 60 * 60 * 1000;

function istOf(value) {
  return new Date(new Date(value).getTime() + IST_OFFSET_MS);
}

// Clock time on an open food tab row — when it opened, or when a takeaway was
// placed. Only ever shown beside a tab that is still waiting to be billed, so
// the date is today's and would be noise.
function timeOf(value) {
  return new Date(value).toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit' });
}

// The calendar day a bill was issued on, which is what every date control here
// compares against. Taken from when the bill was raised rather than when the
// guest stayed: a bill raised in April for a March stay is April's business,
// which is the month an accountant asks for it in.
function billDateOf(inv) {
  return inv.createdAt ? istOf(inv.createdAt).toISOString().slice(0, 10) : '';
}

function istTodayIso() {
  return new Date(Date.now() + IST_OFFSET_MS).toISOString().slice(0, 10);
}

function addDaysIso(dateStr, days) {
  const d = new Date(`${dateStr}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

function firstOfMonth(monthKey) {
  return `${monthKey}-01`;
}

// Day 0 of the next month is the last day of this one, which saves knowing
// which months are 30, 31 or 28 days long.
function lastOfMonth(monthKey) {
  const d = new Date(`${monthKey}-01T00:00:00Z`);
  return new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).toISOString().slice(0, 10);
}

function addMonthsToKey(monthKey, n) {
  const d = new Date(`${monthKey}-01T00:00:00Z`);
  d.setUTCMonth(d.getUTCMonth() + n, 1);
  return d.toISOString().slice(0, 7);
}

// The ranges a desk actually asks for, so the common questions cost one click
// instead of typing two dates. Same four the guest register offers, in the same
// order — the two screens are read by the same people on the same day.
const BILL_DATE_PRESETS = [
  { key: 'today', label: 'Today', range: () => [istTodayIso(), istTodayIso()] },
  { key: 'week', label: 'Last 7 days', range: () => [addDaysIso(istTodayIso(), -6), istTodayIso()] },
  {
    key: 'month',
    label: 'This month',
    range: () => [firstOfMonth(istTodayIso().slice(0, 7)), istTodayIso()],
  },
  {
    key: 'prev',
    label: 'Last month',
    range: () => {
      const key = addMonthsToKey(istTodayIso().slice(0, 7), -1);
      return [firstOfMonth(key), lastOfMonth(key)];
    },
  },
];

// Short, because it rides at the end of a row that already carries a name and a
// room — it is there to show why a bill fell into the month on screen.
function formatBillDate(value) {
  if (!value) return '';
  return istOf(value).toLocaleDateString('en-IN', {
    day: 'numeric',
    month: 'short',
    year: 'numeric',
    timeZone: 'UTC',
  });
}

// What reception actually has in hand when they go looking for a bill: the
// number off the printed copy, the guest's name, the room, the table, or the
// phone number the guest is quoting down the line.
function billMatchesSearch(inv, query) {
  if (!query) return true;
  return [inv.invoiceNumber, inv.bookingNumber, inv.guestName, inv.roomNumber, inv.tableLabel, inv.guestPhone].some(
    (field) => field && String(field).toLowerCase().includes(query)
  );
}

// The bill drawn on the sheet it will print on.
//
// Not a styled box around the document: the paper is drawn at its real aspect
// ratio and the bill is scaled into it by the same fit the PDF uses, so what
// the desk sees is the proportion of ink to paper they will actually get. A
// bill that overflows its sheet on screen is a bill that would have overflowed
// on paper.
//
// The document itself is never re-laid-out — it renders at its natural width
// and is shrunk with a transform. Restyling it per paper would mean the
// preview and the printed sheet disagreed about line breaks, which is the one
// thing a preview exists to rule out.
// The rendered height of a document node, kept current for as long as the
// node exists.
//
// Watched rather than measured once. The thumbnails stretch the memo's open
// stay block by exactly the slack between the bill's natural height and the
// sheet, so the figure has to be right *and* current: read a moment too early
// (before the webfonts settle, on the first paint) or left stale (the language
// toggle re-wraps every line; the draft re-prices as the form changes) and the
// stretched bill overshoots the sheet by the difference — which the sheet then
// clips, taking the signature row and the thank-you off the bottom. An
// observer reports every one of those changes; a one-shot effect keyed on the
// props it happened to know about missed all of them.
//
// Returns a callback ref, because the node it watches is mounted and unmounted
// with the fold it lives in — and the node itself, for the caller that needs
// to hand the same copy to the PDF capture.
//
// The observer fires its first report on observe(), so nothing is read
// synchronously here; a browser without it reads once, a frame after mount.
function useMeasuredHeight() {
  const [node, setNode] = useState(null);
  const [height, setHeight] = useState(0);
  const attach = useCallback((el) => setNode(el), []);

  useEffect(() => {
    if (!node) return undefined;
    if (typeof ResizeObserver === 'undefined') {
      const frame = requestAnimationFrame(() => setHeight(node.offsetHeight));
      return () => cancelAnimationFrame(frame);
    }
    const observer = new ResizeObserver(() => setHeight(node.offsetHeight));
    observer.observe(node);
    return () => observer.disconnect();
  }, [node]);

  return [attach, height, node];
}

function PaperPreview({ paper, invoice, width, billHeight, lang }) {
  const [pw, ph] = paper.pt;
  // Every sheet is drawn at one scale, not each fitted to the same box. Drawn
  // to a common width they all come out the same size, and A4, A5 and A6 —
  // whose proportions are nearly identical by design — became three
  // indistinguishable thumbnails. Sizing them against the widest stock is what
  // makes an A6 look like the slip it is, and shows the thing the desk is
  // actually choosing between: how much paper the same bill covers.
  const pxPerPt = width / WIDEST_PAPER_PT;
  const sheetWidth = pw * pxPerPt;
  const sheetHeight = ph * pxPerPt;

  // Same margin rule as the PDF: proportional on the small stocks, capped at
  // 24pt on the large ones, so the preview's white border is the real one.
  const marginPt = paper.continuous ? ROLL_MARGIN : Math.min(24, pw * 0.04);
  const inset = marginPt * pxPerPt;

  // The bill renders at its natural CSS width and is scaled to the space inside
  // the margins — down only, never up, and fitted on both dimensions exactly as
  // buildBillPdfBlob does. Fitting on width alone would have shown the bill
  // clipped at the foot of a landscape sheet when the PDF in fact shrinks it to
  // fit: a preview that disagrees with the file it is previewing is worse than
  // no preview.
  //
  // A roll is the one exception — its height is cut to the bill, so there is no
  // height for the fit to be constrained by.
  const availableWidth = sheetWidth - inset * 2;
  const availableHeight = sheetHeight - inset * 2;
  const naturalWidth = BILL_PDF_WIDTH;
  // Zero until the offscreen copy has been measured. fitBillToSheet treats an
  // unknown height as unconstrained — width-fit only, no stretch — so the
  // first paint shows the bill at its resting size rather than stretched
  // against a guess. The guess it replaced (an A4-ish ratio) was shorter than
  // a memo with its declaration and signature rows, and stretching against a
  // too-short figure overshot the sheet by the difference: the foot of the
  // bill was clipped off every thumbnail until something happened to
  // re-measure it.
  const naturalHeight = billHeight;
  // The same fit and fill as the print dialog and the PDF, so the thumbnail is
  // a picture of the sheet that will actually come out.
  const { scale, stayHeight } = fitBillToSheet(
    availableWidth,
    availableHeight,
    naturalWidth,
    naturalHeight,
    paper.continuous
  );

  return (
    <div className="paper-preview">
      <div
        className={`paper-preview__sheet${paper.continuous ? ' paper-preview__sheet--roll' : ''}`}
        style={{ width: sheetWidth, height: sheetHeight }}
      >
        <div
          className="paper-preview__ink"
          style={{
            top: inset,
            left: inset,
            width: naturalWidth,
            '--memo-stay-h': `${Math.round(stayHeight)}px`,
            transform: `scale(${scale})`,
            // Scaled from its own top-left so the bill sits against the
            // margin, not floating from the middle of the sheet.
            transformOrigin: 'top left',
            // The scale above already fits the bill inside the sheet, so this
            // only guards the case where the natural height was still being
            // measured on the first paint.
            maxHeight: paper.continuous ? 'none' : availableHeight / scale,
          }}
        >
          <BillDocument invoice={invoice} lang={lang} />
        </div>
      </div>
      <div className="paper-preview__caption">
        {paper.label} · {paper.hint}
      </div>
    </div>
  );
}

// The six stocks side by side, each a clickable sheet. One component because
// it now hangs in two places — the issued bill's detail modal, and the issue
// form while the bill is still being put together — and the two must offer
// the same choice the same way.
// The compact dropdown form of the same choice. One component for the same
// reason as the grid below: it appears beside the Print button and inside the
// issue form's paper fold, and the two must always list the same stocks.
function PaperSelect({ value, onChange }) {
  return (
    <label className="billing-panel__paper">
      <span className="billing-panel__paper-label">Paper</span>
      <select
        value={value}
        onChange={(e) => onChange(e.target.value)}
        aria-label="Paper size for printing and PDF"
      >
        {PAPER_SIZES.map((p) => (
          <option key={p.id} value={p.id}>
            {p.label} · {p.hint}
          </option>
        ))}
      </select>
    </label>
  );
}

// English or Marathi masthead. A dropdown rather than a flag toggle so the
// control names both states — a lone "मराठी" button reads as decoration to
// staff who don't know it is a switch.
function BillLangSelect({ value, onChange }) {
  return (
    <label className="billing-panel__paper">
      <span className="billing-panel__paper-label">Language</span>
      <select value={value} onChange={(e) => onChange(e.target.value)} aria-label="Bill masthead language">
        <option value="en">English</option>
        <option value="mr">मराठी</option>
      </select>
    </label>
  );
}

function PaperSizeGrid({ invoice, billHeight, value, onChange, lang }) {
  return (
    <div className="paper-preview__grid">
      {PAPER_SIZES.map((p) => (
        <button
          type="button"
          key={p.id}
          className={`paper-preview__choice${p.id === value ? ' paper-preview__choice--on' : ''}`}
          onClick={() => onChange(p.id)}
          aria-pressed={p.id === value}
        >
          <PaperPreview paper={p} invoice={invoice} width={PAPER_PREVIEW_WIDTH} billHeight={billHeight} lang={lang} />
        </button>
      ))}
    </div>
  );
}

// modalOnly renders the bill modal and nothing else — no sub-tabs, no queue,
// no bills list. It is how another screen (the bookings tab, after a checkout)
// opens a bill without navigating here and without wrapping this page in an
// overlay of its own: the modal is already a self-contained full-viewport
// dialog that closes itself, so it needs no chrome around it.
//
// onClose lets the owner of that decision unmount this again. Without it,
// closing the modal would leave an invisible Billing mounted forever and a
// second attempt at the same booking would be a no-op — the parent's state
// would already hold that id, so nothing would re-render.
// billNowEventId is the same hand-over from the events diary: a function
// whose organiser is settling up opens its bill straight away.
// viewInvoiceId opens an already-issued bill's document straight away — a
// settled function's "View bill" — rather than asking for a new preview the
// server would rightly refuse.
// A table with several customers lists them together, the first row carrying "Bill whole table".
function foodTabsByTable(tabs) {
  const counts = {};
  for (const t of tabs) if (t.tab.startsWith('table-')) counts[t.tableId] = (counts[t.tableId] ?? 0) + 1;
  const order = [];
  const seen = new Set();
  for (const t of tabs) {
    const key = t.tab.startsWith('table-') ? `t${t.tableId}` : t.tab;
    if (seen.has(key)) continue;
    seen.add(key);
    order.push(...tabs.filter((x) => (x.tab.startsWith('table-') ? `t${x.tableId}` : x.tab) === key));
  }
  const firsts = new Set();
  return order.map((t) => {
    const first = t.tab.startsWith('table-') && !firsts.has(t.tableId);
    if (first) firsts.add(t.tableId);
    return { t, firstOfTable: first, tableTabs: counts[t.tableId] ?? 1 };
  });
}

export default function Billing({ lodge, billNowBookingId = null, billNowEventId = null, billNowTab = null, viewInvoiceId = null, modalOnly = false, stream = 'room', hideTabs = false, forceTab = null, readOnly = false, settle = null, onClose }) {
  const session = getSession();
  const token = session?.token;

  // What this property can bill decides which tabs exist. A lodge bills stays,
  // a restaurant bills closed tables, and a lodge with meals does both — the
  // food a room-service guest ate rides on their stay bill rather than
  // appearing as a separate tab.
  // `stream` is which department's billing this is — 'room', 'restaurant' or
  // 'event' — each its own sidebar section with its own bills list. Room-service
  // food rides on the stay bill, and a room guest's table food can be moved onto
  // it (see "Add to room bill" below).
  const restaurant = stream === 'restaurant';
  const billsStays = stream === 'room' && lodge?.hasRooms !== false;
  const billsTables = restaurant && Boolean(lodge?.servesFood);
  const canAddToRoom = restaurant && lodge?.hasRooms !== false;
  // Other services is a per-property add-on, shown with the room billing.
  const billsServices = billsStays && Boolean(lodge?.hasOtherServices);
  // Event billing has the same first tab room billing has: what is waiting.
  const billsEvents = stream === 'event';

  const [queue, setQueue] = useState(() => readCache('/billing/queue'));
  // Check-out and payment happen together now, so this only ever holds voided
  // stays waiting to be reissued — hidden while empty (shown while loading).
  const showReady = billsStays && !(queue && queue.length === 0);

  const tabs = [
    ...(showReady ? [{ key: 'ready', label: 'Ready to bill' }] : []),
    ...(billsEvents ? [{ key: 'functions', label: 'Ready to bill' }] : []),
    ...(billsServices ? [{ key: 'services', label: 'Services to bill' }] : []),
    ...(billsTables ? [{ key: 'tables', label: 'Food to bill' }] : []),
    { key: 'bills', label: 'Bills' },
  ];

  // The landing tab depends on what this login can bill, so it is worked out
  // first and handed to the hook as the fallback — a URL with no tab lands
  // exactly where it did before.
  const defaultTab = billsTables ? 'tables' : showReady ? 'ready' : billsServices ? 'services' : billsEvents ? 'functions' : 'bills';
  const [tab, setTab] = useUrlState('tab', defaultTab);
  // A ?tab= this screen doesn't own falls back to the landing tab rather than
  // matching nothing and rendering an empty page under an unselected strip.
  // Checked against `tabs`, not a fixed list: a property that bills no stays
  // has no "ready" tab, so a link to one has to land somewhere real too.
  const activeTab = forceTab && tabs.some((t) => t.key === forceTab) ? forceTab : tabs.some((t) => t.key === tab) ? tab : defaultTab;
  // Lists open as a spreadsheet; the cards are one click away.
  const [listView, setListView] = useState('sheet');
  const [billSort, setBillSort] = useState({ key: null, dir: 1 });
  const toggleBillSort = (key) => setBillSort((cur) => (cur.key === key ? { key, dir: -cur.dir } : { key, dir: 1 }));
  // A column only earns its place when some stay has something in it.
  const hasLate = Boolean(queue?.some((b) => b.lateCheckoutCharge > 0));
  const [queueError, setQueueError] = useState('');
  const [readySort, setReadySort] = useState({ key: null, dir: 1 });
  const toggleReadySort = (key) => setReadySort((cur) => (cur.key === key ? { key, dir: -cur.dir } : { key, dir: 1 }));
  const readyColumn = READY_COLUMNS.find((c) => c.key === readySort.key);
  const [readySearch, setReadySearch] = useState('');
  const [readyFilter, setReadyFilter] = useState('ALL');
  const readyTerm = readySearch.trim().toLowerCase();
  const readyMatchesSearch = (b) =>
    !readyTerm || [b.guestName, b.bookingNumber, b.roomNumber, b.categoryName, b.guestPhone].some((v) => String(v ?? '').toLowerCase().includes(readyTerm));
  const readyFilters = [
    { key: 'food', label: 'Has food', test: (b) => (b.foodTotal || 0) > 0 },
    { key: 'advance', label: 'Advance paid', test: (b) => (b.advanceAmount || 0) > 0 },
    ...(hasLate ? [{ key: 'late', label: 'Late checkout', test: (b) => (b.lateCheckoutCharge || 0) > 0 }] : []),
  ];
  const activeReadyFilter = readyFilters.find((f) => f.key === readyFilter);
  const filteredQueue = queue?.filter((b) => readyMatchesSearch(b) && (!activeReadyFilter || activeReadyFilter.test(b)));
  const sortedQueue =
    filteredQueue && readyColumn
      ? [...filteredQueue].sort((a, b) => {
          const x = readyColumn.value(a);
          const y = readyColumn.value(b);
          const order = typeof x === 'number' && typeof y === 'number' ? x - y : String(x).localeCompare(String(y), undefined, { numeric: true });
          return order * readySort.dir;
        })
      : filteredQueue;
  const [foodTabs, setFoodTabs] = useState(() => readCache('/billing/food-tabs'));
  const [foodTabsError, setFoodTabsError] = useState('');
  // The restaurant's Bills list asks the server for restaurant bills only, so the
  // 200-row cap is not spent on room and event invoices (and caches under its own key).
  const invoicesPath = stream === 'restaurant' ? '/billing/invoices?stream=restaurant' : '/billing/invoices';
  const [invoices, setInvoices] = useState(() => readCache(invoicesPath));
  const [invoicesError, setInvoicesError] = useState('');
  // Advance receipts share the bills list with invoices — both are money taken,
  // and a month's takings that showed only invoices would understate what the
  // property actually collected. Held apart in state and merged for display, so
  // a failure to load one kind still shows the other.
  const [receipts, setReceipts] = useState(() => readCache('/billing/advance-receipts'));
  const [billFilter, setBillFilter] = useState('ALL');
  const [billSearch, setBillSearch] = useState('');
  // One range is the whole date filter. The month picker, the presets and the
  // two date boxes are three ways of setting these two values rather than three
  // filters that could disagree with each other — which is what a month
  // dropdown sitting next to its own from/to inputs would otherwise be.
  // Empty means unbounded on that end, so '' / '' is "every bill".
  const [billFrom, setBillFrom] = useState('');
  const [billTo, setBillTo] = useState('');

  const loadQueue = () => {
    if (!billsStays) return;
    apiGet('/billing/queue', { token })
      .then((data) => {
        setQueue(writeCache('/billing/queue', data.bookings));
        setQueueError('');
      })
      .catch((err) => setQueueError(err instanceof ApiError ? err.message : 'Could not load bookings ready to bill.'));
  };

  // Functions that are over and have not been billed yet.
  const [eventQueue, setEventQueue] = useState(() => readCache('/billing/event-queue'));
  const [eventQueueError, setEventQueueError] = useState('');
  const loadEventQueue = () => {
    if (!billsEvents) return;
    apiGet('/billing/event-queue', { token })
      .then((data) => {
        setEventQueue(writeCache('/billing/event-queue', data.events));
        setEventQueueError('');
      })
      .catch((err) => setEventQueueError(err instanceof ApiError ? err.message : 'Could not load functions ready to bill.'));
  };

  const loadFoodTabs = () => {
    if (!billsTables) return;
    apiGet('/billing/food-tabs', { token })
      .then((data) => {
        setFoodTabs(writeCache('/billing/food-tabs', data.tabs));
        setFoodTabsError('');
      })
      .catch((err) => setFoodTabsError(err instanceof ApiError ? err.message : 'Could not load open tables.'));
  };

  // "Add to room bill" on a table/takeaway row: which row is picking a guest,
  // the in-house guests to pick from, and who is picked.
  const [roomPick, setRoomPick] = useState(null);
  const openRoomPick = (tabKey) => {
    // A room-QR tab already belongs to one stay, so there is no guest to pick.
    const stay = /^room-booking-(\d+)$/.exec(tabKey);
    if (stay) {
      apiPost(`/billing/food-tabs/${encodeURIComponent(tabKey)}/add-to-room`, { bookingId: Number(stay[1]) }, { token })
        .then(loadFoodTabs)
        .catch((err) => setFoodTabsError(err instanceof ApiError ? err.message : 'Could not add to the room bill.'));
      return;
    }
    setRoomPick({ tab: tabKey, guests: null, bookingId: '', discount: '', error: '' });
    apiGet('/billing/food-tabs/in-house-guests', { token })
      .then((data) => setRoomPick((p) => p && { ...p, guests: data.guests }))
      .catch(() => setRoomPick((p) => p && { ...p, guests: [], error: 'Could not load guests.' }));
  };
  const addTabToRoom = async () => {
    try {
      await apiPost(`/billing/food-tabs/${encodeURIComponent(roomPick.tab)}/add-to-room`, { bookingId: Number(roomPick.bookingId), discountAmount: Number(roomPick.discount) || 0 }, { token });
      setRoomPick(null);
      loadFoodTabs();
    } catch (err) {
      setRoomPick((p) => ({ ...p, error: err instanceof ApiError ? err.message : 'Could not add to the room bill.' }));
    }
  };

  // Other services (laundry, pool, gaming ...) completed and waiting to be
  // billed — on their own document, or added to a guest's room bill.
  const [serviceUsages, setServiceUsages] = useState(() => readCache('/lodge-services/usages?status=tobill'));
  const [serviceError, setServiceError] = useState('');
  // Which row's "Add to room bill" is open, and the guests to pick from.
  const [servicePick, setServicePick] = useState(null);

  const loadServices = () => {
    if (!billsServices) return;
    apiGet('/lodge-services/usages?status=tobill', { token })
      .then((data) => {
        setServiceUsages(writeCache('/lodge-services/usages?status=tobill', data.usages));
        setServiceError('');
      })
      .catch((err) => setServiceError(err instanceof ApiError ? err.message : 'Could not load services to bill.'));
  };

  // A laundry order makes one row per garment (each can have its own price),
  // but it's one order the guest handed over and should be one bill — so
  // rows sharing a laundryOrderId are collapsed into a single billable line
  // carrying every usage id that belongs to it.
  const groupedServiceUsages = useMemo(() => {
    if (!serviceUsages) return serviceUsages;
    const groups = [];
    const byOrder = new Map();
    for (const u of serviceUsages) {
      if (!u.laundryOrderId) {
        groups.push({ ...u, usageIds: [u.id], lines: [u] });
        continue;
      }
      const existing = byOrder.get(u.laundryOrderId);
      if (existing) {
        existing.usageIds.push(u.id);
        existing.lines.push(u);
        existing.quantity += u.quantity;
        existing.lineTotal += u.lineTotal;
      } else {
        const group = { ...u, serviceName: 'Laundry', usageIds: [u.id], lines: [u] };
        byOrder.set(u.laundryOrderId, group);
        groups.push(group);
      }
    }
    return groups;
  }, [serviceUsages]);

  const [serviceSearch, setServiceSearch] = useState('');
  const [serviceFilter, setServiceFilter] = useState('ALL');
  const [serviceType, setServiceType] = useState('ALL');
  const serviceTerm = serviceSearch.trim().toLowerCase();
  const serviceMatchesSearch = (u) =>
    !serviceTerm || [u.serviceName, u.roomNumber, u.guestName, u.note].some((v) => String(v ?? '').toLowerCase().includes(serviceTerm));
  const serviceFilters = [
    { key: 'room', label: 'Room guests', test: (u) => Boolean(u.roomNumber) },
    { key: 'walkin', label: 'Walk-in', test: (u) => !u.roomNumber },
  ];
  const activeServiceFilter = serviceFilters.find((f) => f.key === serviceFilter);
  // Laundry first, then every other service the desk has waiting, by name.
  const serviceTypes = [...new Set((groupedServiceUsages ?? []).map((u) => u.serviceName))].sort((a, b) =>
    a === 'Laundry' ? -1 : b === 'Laundry' ? 1 : a.localeCompare(b),
  );
  const activeServiceType = serviceTypes.includes(serviceType) ? serviceType : 'ALL';
  const matchesServiceType = (u) => activeServiceType === 'ALL' || u.serviceName === activeServiceType;
  const [serviceSort, setServiceSort] = useState({ key: null, dir: 1 });
  const toggleServiceSort = (key) => setServiceSort((cur) => (cur.key === key ? { key, dir: -cur.dir } : { key, dir: 1 }));
  const serviceColumn = SERVICE_COLUMNS.find((c) => c.key === serviceSort.key);
  const filteredServiceUsages = groupedServiceUsages?.filter(
    (u) => serviceMatchesSearch(u) && matchesServiceType(u) && (!activeServiceFilter || activeServiceFilter.test(u)),
  );
  const shownServiceUsages =
    filteredServiceUsages && serviceColumn
      ? [...filteredServiceUsages].sort((a, b) => {
          const x = serviceColumn.value(a);
          const y = serviceColumn.value(b);
          const order = typeof x === 'number' && typeof y === 'number' ? x - y : String(x).localeCompare(String(y), undefined, { numeric: true });
          return order * serviceSort.dir;
        })
      : filteredServiceUsages;

  // "Add to room bill" on a service row: a use already tied to a stay shows
  // that guest so the desk can confirm who it's going on, same as the room
  // billing on a food order; a walk-in use with no stay offers the same
  // in-house guest picker the restaurant tables use.
  const openServicePick = (usage) => {
    const usageIds = usage.usageIds ?? [usage.id];
    if (usage.bookingId) {
      setServicePick({
        usageIds,
        serviceName: usage.serviceName,
        bookingId: usage.bookingId,
        fixed: true,
        guestName: usage.guestName,
        roomNumber: usage.roomNumber,
        error: '',
      });
      return;
    }
    setServicePick({ usageIds, serviceName: usage.serviceName, guests: null, bookingId: '', fixed: false, error: '' });
    apiGet('/billing/food-tabs/in-house-guests', { token })
      .then((data) => setServicePick((p) => p && { ...p, guests: data.guests }))
      .catch(() => setServicePick((p) => p && { ...p, guests: [], error: 'Could not load guests.' }));
  };
  const addServicesToRoom = async (usageIds, bookingId) => {
    try {
      await apiPost('/billing/services/add-to-room', { usageIds, bookingId: Number(bookingId) }, { token });
      setServicePick(null);
      loadServices();
    } catch (err) {
      const message = err instanceof ApiError ? err.message : 'Could not add to the room bill.';
      if (servicePick) setServicePick((p) => ({ ...p, error: message }));
      else setServiceError(message);
    }
  };

  const loadInvoices = () => {
    apiGet(invoicesPath, { token })
      .then((data) => {
        setInvoices(writeCache(invoicesPath, data.invoices));
        setInvoicesError('');
      })
      .catch((err) => setInvoicesError(err instanceof ApiError ? err.message : 'Could not load bills.'));
  };

  // Swallowed rather than banner-ed: receipts are one part of the list, and a
  // property that has never issued one still wants its bills. The list simply
  // shows what loaded.
  const loadReceipts = () => {
    if (restaurant) return;
    apiGet('/billing/advance-receipts', { token })
      .then((data) => setReceipts(writeCache('/billing/advance-receipts', data.receipts)))
      .catch(() => {});
  };

  useEffect(() => {
    loadQueue();
    loadEventQueue();
    loadFoodTabs();
    loadServices();
    loadInvoices();
    loadReceipts();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // Food the kitchen finishes while this tab is open should appear on its own.
  useEffect(() => {
    if (tab !== 'tables') return undefined;
    const timer = setInterval(loadFoodTabs, 20000);
    return () => clearInterval(timer);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [tab]);

  const refreshAll = () => {
    loadQueue();
    loadEventQueue();
    loadFoodTabs();
    loadServices();
    loadInvoices();
    loadReceipts();
  };

  // The three ways the bills list narrows: what kind of document it is, when it
  // was issued, and a search over the things staff have in hand when they come
  // looking. Each counts over the set the *other two* leave, so a chip never
  // advertises a number that turns into an empty list when it is clicked, and
  // the month picker never offers a month that has been searched out of
  // existence.
  const billQuery = billSearch.trim().toLowerCase();
  const matchesDate = (inv) => {
    const day = billDateOf(inv);
    if (!day) return !billFrom && !billTo;
    return (!billFrom || day >= billFrom) && (!billTo || day <= billTo);
  };
  const matchesSearch = (inv) => billMatchesSearch(inv, billQuery);

  // Which of the three date controls is showing the range that is actually set.
  // Derived from the range rather than remembered alongside it, so typing a
  // date un-highlights the preset it no longer matches instead of leaving two
  // controls both claiming to be in charge.
  const activePreset = BILL_DATE_PRESETS.find((p) => {
    const [from, to] = p.range();
    return from === billFrom && to === billTo;
  });
  // A range nobody can satisfy. Left to filter to nothing rather than silently
  // ignored — the note beside the boxes says why the list emptied.
  const invalidRange = Boolean(billFrom && billTo && billTo < billFrom);

  const applyPreset = (preset) => {
    const [from, to] = preset.range();
    setBillFrom(from);
    setBillTo(to);
  };

  const clearBillDates = () => {
    setBillFrom('');
    setBillTo('');
  };

  // Everything the bills list shows: invoices and advance receipts as one set of
  // documents, newest first. Sorted after merging rather than concatenated —
  // each list arrives sorted on its own, and appending one to the other would
  // put every receipt below every bill regardless of date.
  //
  // Null only while nothing has loaded at all; once either kind is in hand the
  // list renders what it has, so a receipts fetch that failed doesn't hide the
  // bills.
  const documents =
    invoices || receipts
      ? [
          ...[...(invoices ?? []), ...(restaurant || stream === 'room' ? [] : (receipts ?? []).map(asDocument))].filter(
            (d) => streamOf(d) === stream && !isLaundryInvoice(d)
          ),
        ].sort((a, b) =>
          String(b.createdAt ?? '').localeCompare(String(a.createdAt ?? ''))
        )
      : null;

  // Only the types this property actually issues get a chip — a property that
  // isn't GST registered only ever writes cash receipts, and should not be
  // offered a "Tax invoice" filter that matches nothing. Same rule retires the
  // advance/final split on a property that has only ever issued one of them.
  //
  // Which chips exist is decided from every document, not the ones the dates and
  // search currently leave — otherwise narrowing to a week that happens to hold
  // one type made the chips vanish and the toolbar jump. The counts still follow
  // the dates and search, so a chip can read 0.
  const billFilters = documents
    ? BILL_FILTERS.filter((f) => documents.some((i) => f.match(i))).map((f) => ({
        ...f,
        count: documents.filter((i) => f.match(i) && matchesDate(i) && matchesSearch(i)).length,
      }))
    : [];
  // Looked up rather than trusted: a type that is no longer issued at all drops
  // its chip, and the list falls back to everything instead of going blank.
  const activeFilter = billFilters.find((f) => f.key === billFilter) ?? null;

  const visibleInvoices =
    documents &&
    documents.filter((i) => (!activeFilter || activeFilter.match(i)) && matchesDate(i) && matchesSearch(i));
  const billsFiltered = Boolean(billQuery) || Boolean(billFrom) || Boolean(billTo) || activeFilter != null;
  // The spreadsheet view in the order of the heading clicked; until one is, the
  // list's own order. Bills that tie keep that order too.
  const billSortColumn = REPORT_COLUMNS.find((c) => c.key === billSort.key);
  const sheetInvoices =
    visibleInvoices && billSortColumn
      ? [...visibleInvoices].sort((a, b) => {
          const x = billSortColumn.value(a);
          const y = billSortColumn.value(b);
          const order = typeof x === 'number' ? x - y : String(x).localeCompare(String(y), undefined, { numeric: true, sensitivity: 'base' });
          return order * billSort.dir;
        })
      : visibleInvoices;

  const clearBillFilters = () => {
    setBillFilter('ALL');
    setBillSearch('');
    setBillFrom('');
    setBillTo('');
  };

  // Bill modal. One modal serves both kinds — the amounts and the payment
  // capture are identical; only the endpoints and the header differ, so
  // `billTarget` carries which is being billed.
  //   { kind: 'STAY', bookingId }  |  { kind: 'FOOD', tab, label }
  //
  // A stay handed straight over by a checkout opens its bill on mount: the
  // guest is at the desk about to pay, so reception shouldn't have to find them
  // again in the queue they were just added to. Every other value openBilling()
  // resets is already at that same initial state here, so seeding the target is
  // the whole of it. Closing the bill leaves them on the queue as usual.
  const [billTarget, setBillTarget] = useState(
    billNowBookingId != null
      // `settle` = the guest is still checked in: this bill is also their
      // checkout, written only when it is paid in full (see settleCheckout).
      ? { kind: 'STAY', bookingId: billNowBookingId, ...(settle ? { settle } : {}) }
      : billNowEventId != null
        ? { kind: 'EVENT', eventBookingId: billNowEventId }
        : billNowTab
          ? { kind: 'FOOD', tab: billNowTab.tab, label: billNowTab.label }
          : null
  );
  const [preview, setPreview] = useState(null);
  const [previewError, setPreviewError] = useState('');

  // The "View" button on a ready-to-bill row — the same read-only stay record
  // as above, but reachable without first opening the bill modal. A desk
  // checking what a figure is made of shouldn't have to start writing a bill
  // to look.
  const [viewStay, setViewStay] = useState(null);
  const [viewStayError, setViewStayError] = useState('');
  const openStayView = (bookingId) => {
    setViewStay({ bookingId, booking: null });
    setViewStayError('');
    apiGet(`/bookings/${bookingId}`, { token })
      .then((data) => setViewStay({ bookingId, booking: data.booking }))
      .catch((err) =>
        setViewStayError(err instanceof ApiError ? err.message : 'Could not load this stay.')
      );
  };
  const closeStayView = () => {
    setViewStay(null);
    setViewStayError('');
    setViewIdProofUrl((prev) => {
      if (prev) URL.revokeObjectURL(prev);
      return '';
    });
  };

  // The guest's uploaded ID document — same two endpoints and the same
  // revoke-on-close handling as the booking detail modal's own ID-proof
  // viewer (Bookings.jsx), since it is the identical document underneath.
  const [viewIdProofUrl, setViewIdProofUrl] = useState('');
  const [viewIdProofError, setViewIdProofError] = useState('');
  const closeIdProofView = () => {
    setViewIdProofUrl((prev) => {
      if (prev) URL.revokeObjectURL(prev);
      return '';
    });
  };
  const openIdProofView = async (guestId) => {
    setViewIdProofError('');
    try {
      const path = guestId
        ? `/bookings/${viewStay.bookingId}/guests/${guestId}/id-proof`
        : `/bookings/${viewStay.bookingId}/id-proof`;
      const blob = await apiGetBlob(path, { token });
      setViewIdProofUrl((prev) => {
        if (prev) URL.revokeObjectURL(prev);
        return URL.createObjectURL(blob);
      });
    } catch (err) {
      setViewIdProofError(err instanceof ApiError ? err.message : 'Could not open the ID proof.');
    }
  };

  const [previewOpen, setPreviewOpen] = useState(false);
  const previewDetailsRef = useRef(null);
  // How the guest is paying, as a list — one row per way the money came in.
  // null until the desk touches it, which is what lets an untouched bill show
  // the balance due; see payLines below.
  const [payLinesInput, setPayLinesInput] = useState(null);
  // Part or all of the balance left to be paid later; see CreditSection.
  const [credit, setCredit] = useState(emptyCredit);

  const [issueError, setIssueError] = useState('');
  // Which input the message belongs under, when it belongs under one. A bill
  // has three things that can be missing and they are in three different boxes;
  // one banner for all of them says something is wrong but not where.
  const [issueField, setIssueField] = useState(null);

  // Named to read like an assignment at the call site: fail the amount, fail
  // the method. Anything with no field behind it — a refusal from the server —
  // passes null and falls back to the banner above the buttons.
  //
  // The issue form scrolls (the stay/function summary, the discount fold, the
  // bill preview all sit above the payment rows), so a failure caught on
  // submit has to bring itself into view rather than rely on already being on
  // screen — same idea as failOn/reportFormError elsewhere in the app. A
  // field error scrolls to the DOM node it names; a fieldless one scrolls the
  // banner into view instead, once it exists on the next paint.
  const issueErrorRef = useRef(null);
  const failIssue = (message, field = null) => {
    setIssueError(message);
    setIssueField(field);
    if (field) {
      // The payment rows mint their own ids (see paymentFieldId); "collectedAmount"
      // and "paymentLines" are the names this form uses for them, so translate
      // before looking the node up - otherwise nothing is found and nothing scrolls.
      const rowId = (kind) => paymentFieldId('bill', kind, 0);
      const realId =
        field === 'collectedAmount'
          ? rowId('Amount')
          : field === 'paymentLines'
            ? rowId('Method')
            : field === 'credit'
              ? 'billCreditAmount'
              : field;
      const el = document.getElementById(realId) || document.getElementById(rowId('Amount'));
      if (el) {
        el.focus({ preventScroll: true });
        el.scrollIntoView({ block: 'center', behavior: 'smooth' });
      }
    } else if (message) {
      requestAnimationFrame(() => {
        issueErrorRef.current?.scrollIntoView({ block: 'center', behavior: 'smooth' });
      });
    }
  };

  const issueFieldError = (field) =>
    issueError && issueField === field ? <p className="field__error">{issueError}</p> : null;
  const [submitting, setSubmitting] = useState(false);
  // Whether the overstay charge reception agreed at the desk lands on this
  // bill. Starts as "yes" — it was already agreed with the guest — and the
  // person writing the bill is the one who can still take it back off.
  const [includeLateCheckout, setIncludeLateCheckout] = useState(true);
  // Free-text extras the desk adds to a stay bill ("Extra 1 hour", 500). Kept as
  // typed strings; only rows with a name and an amount are priced and sent, and
  // the server taxes them as part of the room.
  const [extraRows, setExtraRows] = useState([]);
  const extraCharges = extraRows
    .map((r) => ({ label: r.label.trim(), amount: Number(r.amount) }))
    .filter((r) => r.label && r.amount > 0);
  const extraChargesParam = extraCharges.length
    ? `&extraCharges=${encodeURIComponent(JSON.stringify(extraCharges))}`
    : '';
  // A discount the desk gives on a CYCLE stay, in rupees, with the reason that
  // prints beside it. Kept as the typed strings; the server caps the amount
  // and solves the document. An early departure pre-fills both; anything else
  // ("regular guest", "AC not working") is typed. Empty amount means nothing
  // off — the bill prices every night that was booked.
  const [discountInput, setDiscountInput] = useState('');
  const [discountReason, setDiscountReason] = useState('');
  const cycleDiscount = Number(discountInput) || 0;
  const earlyReducing = discountReason === EARLY_DISCOUNT_REASON;
  // A discount is agreed as a percentage or as a round figure depending on who
  // is asking, so both boxes exist and each fills in the other. Only the amount
  // is ever sent — a percentage and an amount that disagree have no right
  // answer, and money is the half that gets collected.

  const openBilling = (target) => {
    setBillTarget(target);
    setPreview(null);
    setPreviewError('');
    setPayLinesInput(null);
    setCredit(emptyCredit());
    setIssueError('');
    setIncludeLateCheckout(true);
    setExtraRows([]);
    setDiscountInput('');
    setDiscountReason('');
    setPreviewOpen(false);
    setIssuePaperOpen(false);
  };

  const closeBilling = () => {
    if (submitting) return;
    setBillTarget(null);
    // In modalOnly there is nothing left to look at once the modal is gone.
    onClose?.();
  };

  // The late charge is in the path rather than subtracted here on the client:
  // adding it can move the stay into a higher GST band and change the round
  // off, so the server re-derives the whole document instead.
  //
  // What the desk collects is deliberately NOT in here. The balance due is what
  // the stay costs, and a figure typed into "Balance collected" must not change
  // it — a total that moved while money was being counted is a total nobody can
  // check the till against.
  const previewPath = billTarget
    ? billTarget.kind === 'STAY'
      ? `/billing/bookings/${billTarget.bookingId}/preview?includeLateCheckout=${includeLateCheckout}${extraChargesParam}${
          billTarget.settle
            ? `&settle=1&lateCharge=${billTarget.settle.lateCharge || 0}${
                billTarget.settle.roomId ? `&roomId=${billTarget.settle.roomId}` : ''
              }`
            : ''
        }${
          cycleDiscount > 0
            ? `&discountAmount=${cycleDiscount}&discountReason=${encodeURIComponent(discountReason.trim())}`
            : ''
        }`
      : billTarget.kind === 'EVENT'
        ? `/billing/events/${billTarget.eventBookingId}/preview?x=1${
            cycleDiscount > 0
              ? `&discountAmount=${cycleDiscount}&discountReason=${encodeURIComponent(discountReason.trim())}`
              : ''
          }${extraChargesParam}`
        : billTarget.kind === 'SERVICE'
          ? `/billing/services/preview?ids=${billTarget.usageIds.join(',')}`
          : `/billing/food-tabs/${encodeURIComponent(billTarget.tab)}/preview?x=1${cycleDiscount > 0 ? `&discountAmount=${cycleDiscount}` : ''}${extraChargesParam}`
    : null;

  useEffect(() => {
    if (!previewPath) return;
    apiGet(previewPath, { token })
      .then((data) => setPreview(data))
      .catch((err) => setPreviewError(err instanceof ApiError ? err.message : 'Could not load the bill preview.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [previewPath]);

  // Decided by the property, not by the desk. A registered lodge always issues
  // on the GST side; an unregistered one has no other document to issue, which
  // is why the non-GST path stays and only the choice goes.
  const billingSide = preview?.isGstRegistered ? 'GST' : 'NON_GST';
  const activeAmounts = preview ? (billingSide === 'GST' ? preview.gst : preview.nonGst) : null;
  // A table bill has no advance — nobody pays a deposit to sit down.
  const advancePaid = preview?.advancePaid ?? 0;
  // Settling a checked-in guest: 'ROOM' = one room of several leaving on its
  // own (no invoice yet, no discount), 'FINAL' = the whole stay's bill.
  const settleMode = billTarget?.settle ? preview?.settleMode ?? null : null;
  const roomMode = settleMode === 'ROOM';
  const balanceDue = activeAmounts ? round2(activeAmounts.totalAmount - advancePaid) : 0;
  // A stay paid in full up front. The bill still has to be issued — it is the
  // tax document — but there is no money changing hands at the desk, so
  // nothing about a payment is asked for: no amount, no method, no rows. The
  // server draws the same line (a zero collection needs no payment lines).
  // Compared in paise, like every other settlement figure on this form.
  const nothingDue = Math.round(balanceDue * 100) <= 0;

  // What goes on credit, and so what the payment rows must add up to. With no credit the rows target the
  // whole balance exactly as before; with all of it on credit there is nothing to collect now.
  const creditAmt = creditAmountOf(credit, Math.max(0, balanceDue));
  const payDue = round2(balanceDue - creditAmt);
  const nothingToPay = Math.round(payDue * 100) <= 0;
  const changeCredit = (next) => {
    setCredit(next);
    // A single row follows the new target; a split is left for the desk, and the message under it says what is off.
    if (payLinesInput && payLinesInput.length === 1) {
      const due = round2(balanceDue - creditAmountOf(next, Math.max(0, balanceDue)));
      setPayLinesInput([{ ...payLinesInput[0], amount: due > 0 ? String(due) : '' }]);
    }
  };

  // The desk collects exactly what is due on almost every bill, so the first
  // row starts there rather than empty and only the method is left to pick.
  //
  // Derived rather than seeded from an effect: the balance is only known once
  // the preview lands, and writing it into state from an effect would re-render
  // the modal an extra time on every open for a value that can just be
  // computed. Once anything is typed, payLinesInput takes over for good —
  // clearing a row still means "collect nothing" there.
  const payLines =
    payLinesInput ?? [{ method: '', amount: payDue > 0 ? String(payDue) : '', reference: '' }];

  // There is no Amount box any more: what the guest handed over is however much
  // the rows add up to. Kept as a string because everything downstream — the
  // "was anything collected" test, the preview overlay, the POST — was written
  // against the box's own value and reads exactly as it did.
  const collectedTotal = sumLines(payLines);
  const collectedAmount = collectedTotal > 0 ? String(collectedTotal) : '';

  // The first tender, which is what the invoice's own scalar columns record and
  // what the printed bill decorates its Net Payment line with.
  const paymentMethod = payLines[0].method;
  const paymentReference = payLines[0].reference;

  function round2(n) {
    return Math.round(n * 100) / 100;
  }

  // The server builds the document from everything it knows; the payment being
  // typed into the modal right now is the one thing it doesn't, so it is laid
  // over the top. Without this the preview would show "Balance due" in full on
  // a bill about to be marked paid.
  // And never while nothing is due: a row typed before a discount settled the
  // balance must not paint a collection onto a bill that has none.
  const collecting = !nothingToPay && collectedAmount.trim() !== '';
  // Memoised so its identity only moves when its inputs do: the paper fold's
  // measuring effect keys off this object, and a fresh one per render would
  // re-measure the offscreen copy — a forced reflow — on every keystroke in
  // the modal.
  const documentPreview = useMemo(
    () =>
      preview?.document && {
        ...preview.document,
        balanceCollected: collecting ? Number(collectedAmount) || 0 : 0,
        balancePaymentMethod: collecting ? paymentMethod || null : null,
        balanceReference: collecting && needsPaymentReference(paymentMethod) ? paymentReference.trim() : null,
        paymentLines: collecting && payLines.length > 1 ? toPaymentLines(payLines) : [],
        creditAmount: creditAmt,
        creditPartyName: creditAmt > 0 ? creditPartyName(credit) : null,
      },
    [preview, collecting, collectedAmount, payLines, paymentMethod, paymentReference, creditAmt, credit]
  );

  // What the desk has actually recorded, against what the stay costs.
  //
  // Compared in paise rather than as floats: 600 + 900.10 is 1500.0999999999999
  // in binary floating point, and a settlement refused for a rounding artefact
  // is worse than one that adds up.
  const paise = (n) => Math.round(Number(n) * 100);
  const collectedShort = round2(payDue - (Number(collectedAmount) || 0));
  const collectedMatches = paise(collectedAmount || 0) === paise(payDue);

  // The bill cannot be issued until the two agree. Said in the direction the
  // desk has to act in — how much is still missing, or how much too much has
  // been entered — rather than restating both figures and leaving the
  // subtraction to whoever is standing at the counter.
  //
  // Never a problem when nothing is due. A row typed before a discount brought
  // the balance to zero would otherwise read as an over-collection — with the
  // message inside an editor that is no longer on screen, and the button dead
  // for a reason nobody could see.
  const collectedProblem = nothingToPay || collectedMatches
    ? null
    : collectedShort > 0
      ? `${formatPrice(collectedShort)} of the balance is still unaccounted for.`
      : `That is ${formatPrice(-collectedShort)} more than is due now.`;

  // The wording of the main button follows what the bill will actually do: nothing to collect, all of it
  // on credit, part collected and part credit, or a plain collection. Same wording as the app.
  const checkingOut = Boolean(billTarget?.settle);
  const actionLabel = nothingDue
    ? checkingOut
      ? roomMode ? 'Check out room' : 'Check out'
      : 'Issue bill'
    : creditAmt > 0 && nothingToPay
      ? checkingOut ? 'Add to credit & check out' : 'Add to credit & issue bill'
      : creditAmt > 0
        ? checkingOut ? 'Collect, credit & check out' : 'Collect & add to credit'
        : checkingOut
          ? roomMode ? 'Collect & check out room' : 'Collect & check out'
          : 'Issue bill';

  const handleIssue = async (e) => {
    e.preventDefault();
    failIssue('');

    // A bill is written when the guest settles — the property extends no
    // credit, so there is no such thing as an issued bill with nothing
    // collected against it. Enforced on the server too; this is only so the
    // desk is told before the request goes out.
    //
    // Unless nothing is due: an advance that already covered the stay leaves a
    // bill to issue and no collection to record, and asking for one here was
    // a form that could not be submitted without inventing a payment.
    const creditProblem = creditError(credit, Math.max(0, balanceDue));
    if (creditProblem) {
      failIssue(creditProblem, 'credit');
      return;
    }
    if (!nothingToPay && collectedAmount.trim() === '') {
      failIssue('Enter the amount collected from the guest.', 'collectedAmount');
      return;
    }
    const collected = nothingToPay ? 0 : Number(collectedAmount);
    if (!Number.isFinite(collected) || collected < 0) {
      failIssue('Enter a valid amount collected.', 'collectedAmount');
      return;
    }
    // Zero has no payment type because no payment happened — the only way to
    // get here is an advance that already covered the whole stay.
    if (collected > 0) {
      // Covers the single-payment case unchanged — one row with no method is
      // still "choose a payment type" — and every row of a split besides.
      const lineProblem = paymentLinesError(payLines);
      if (lineProblem) {
        failIssue(
          payLines.length === 1 && !paymentMethod
            ? 'Choose a payment type for the amount collected.'
            : lineProblem,
          'paymentLines'
        );
        return;
      }
    }
    // Checked here as well as on screen: the message below the rows is what the
    // desk reads, this is what actually stops the bill.
    if (collectedProblem) {
      failIssue(collectedProblem, 'paymentLines');
      return;
    }

    const settleReq = billTarget.kind === 'STAY' ? billTarget.settle : null;
    const path =
      billTarget.kind === 'STAY'
        ? settleReq
          ? settleReq.roomId
            ? `/billing/bookings/${billTarget.bookingId}/rooms/${settleReq.roomId}/settle-checkout`
            : `/billing/bookings/${billTarget.bookingId}/settle-checkout`
          : `/billing/bookings/${billTarget.bookingId}/invoice`
        : billTarget.kind === 'EVENT'
          ? `/billing/events/${billTarget.eventBookingId}/invoice`
          : billTarget.kind === 'SERVICE'
            ? '/billing/services/invoice'
            : `/billing/food-tabs/${encodeURIComponent(billTarget.tab)}/invoice`;

    setSubmitting(true);
    try {
      const data = await apiPost(
        path,
        {
          billingSide,
          // What the server actually applied, read back off the preview —
          // never what was typed. With a target in force the typed discount is
          // blank and this solved figure is the only one that reproduces the
          // bill on screen. Still an amount and never a percentage: the server
          // re-derives that, so the two can't disagree on the document.
          discountAmount: preview.discountAmount ?? 0,
          // Printed beside the discount so the bill says why it was given.
          ...(cycleDiscount > 0 && discountReason.trim() ? { discountReason: discountReason.trim() } : {}),
          // Sent only for a stay — a table has no checkout to be late for.
          ...(billTarget.kind === 'STAY' ? { includeLateCheckout } : {}),
          ...(billTarget.kind !== 'SERVICE' && extraCharges.length ? { extraCharges } : {}),
          // What the screen showed, so the server can refuse a bill that moved
          // (an order added) rather than settle it for the wrong amount.
          ...(settleReq ? { lateCharge: settleReq.lateCharge || 0, expectedDue: Math.max(0, balanceDue) } : {}),
          ...(billTarget.kind === 'SERVICE' ? { usageIds: billTarget.usageIds } : {}),
          collectedAmount: collected,
          ...(collected > 0 ? { paymentMethod } : {}),
          // Dropped on cash: switching UPI → Cash after typing a reference
          // would file a transaction number against a payment that never had
          // one.
          ...(collected > 0 && needsPaymentReference(paymentMethod)
            ? { paymentReference: paymentReference.trim() }
            : {}),
          ...(collected > 0 && payLines.length > 1 ? { paymentLines: toPaymentLines(payLines) } : {}),
          ...(creditAmt > 0 ? { credit: toCreditPayload(credit, creditAmt) } : {}),
        },
        { token }
      );
      // One room left, the rest stay: it is paid and gone, and there is no
      // document yet — the booking's bill comes when the last room leaves.
      if (data.mode === 'ROOM') {
        setBillTarget(null);
        settleReq?.onDone?.(data);
        refreshAll();
        onClose?.();
        return;
      }
      settleReq?.onDone?.(data);
      // Straight to the document. The bill exists, the guest is at the desk,
      // and the next thing anyone does with it is print it — closing back to a
      // queue and making them find it again is a step with one answer.
      setJustIssued(data.invoice);
      setDetailInvoiceId(data.invoice.id);
      // Off when the property chose to send bills by hand (Setup > WhatsApp Messages).
      if (lodge?.settings?.waAutoBill !== false) autoShareId.current = data.invoice.id;
      setBillTarget(null);
      refreshAll();
    } catch (err) {
      failIssue(err instanceof ApiError ? err.message : 'Could not issue this bill.');
    } finally {
      setSubmitting(false);
    }
  };

  // Invoice detail / void modal
  const [detailInvoiceId, setDetailInvoiceId] = useState(null);
  // Issuing a bill swaps the long "Issue bill" form for the finished document
  // inside the same scrolling box, which kept the form's scroll position and
  // opened the bill at its foot. Every time the document appears, or the form
  // opens, the box goes back to the top. Before paint, so there is no flash.
  const modalScrollRef = useRef(null);
  useLayoutEffect(() => {
    if (modalScrollRef.current) modalScrollRef.current.scrollTop = 0;
  }, [detailInvoiceId, billTarget]);
  // The bill just written, held so it can be shown the instant it exists.
  // refreshAll() re-fetches the lists in the background, and the detail modal
  // reads from those — so without this the document would blink in a moment
  // later, or not at all on the screen that has no lists to refresh.
  const [justIssued, setJustIssued] = useState(null);
  // Id of a bill just issued here that still owes its automatic WhatsApp send.
  const autoShareId = useRef(null);

  // The bill asked for by id, fetched on its own: on a modal-only screen the
  // lists above are not what the detail reads from in time, and the copy
  // held as "just issued" is the one source the detail modal falls back to.
  const [viewError, setViewError] = useState('');
  useEffect(() => {
    if (viewInvoiceId == null) return;
    apiGet(`/billing/invoices/${viewInvoiceId}`, { token })
      .then((data) => {
        setJustIssued(data.invoice);
        // Keyed on the id as the API returns it, not as it was asked for: a
        // BIGINT comes back from the driver as a string, while the function's
        // own record carries it as a number, and the detail lookup above is a
        // strict comparison. Asked for as 66, it has to be found as '66'.
        setDetailInvoiceId(data.invoice.id);
        setViewError('');
      })
      .catch((err) => setViewError(err instanceof ApiError ? err.message : 'Could not open this bill.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [viewInvoiceId]);
  const [showVoidForm, setShowVoidForm] = useState(false);
  const [voidReason, setVoidReason] = useState('');
  const [voidError, setVoidError] = useState('');
  const [voidSubmitting, setVoidSubmitting] = useState(false);
  const voidErrorRef = useRef(null);
  const reportVoidError = (message) => {
    setVoidError(message);
    requestAnimationFrame(() => {
      voidErrorRef.current?.scrollIntoView({ block: 'center', behavior: 'smooth' });
    });
  };

  // The list first — it carries whatever a void has since done to the bill —
  // falling back to the copy returned by the issue itself, which is the only
  // source on a screen with no lists behind it.
  const detailInvoice =
    invoices?.find((i) => i.id === detailInvoiceId) ??
    (justIssued?.id === detailInvoiceId ? justIssued : null);
  // An advance receipt opened from the list. It gets the receipt modal rather
  // than the bill modal below: the two documents are voided differently, print
  // from different components, and a receipt has no food tab or balance to
  // collect. One modal serving both would be a pile of conditionals over two
  // documents that only share a shape by coincidence.
  const [detailReceipt, setDetailReceipt] = useState(null);

  // The list holds both kinds, so the row hands over the document itself rather
  // than an id — ids collide across the two tables.
  const openDetail = (doc) => {
    if (doc.kind === 'ADVANCE') {
      setDetailReceipt(doc);
      return;
    }
    setDetailInvoiceId(doc.id);
    setShowVoidForm(false);
    setVoidReason('');
    setVoidError('');
    setPdfError('');
  };

  const closeDetail = () => {
    if (voidSubmitting) return;
    setDetailInvoiceId(null);
    setJustIssued(null);
    // Opened over another tab there is nothing behind this to fall back to —
    // the queue and the bills list are not rendered — so closing the document
    // is closing the screen.
    if (modalOnly) onClose?.();
  };

  // Bill PDF share/download
  // The bill the user is actually looking at, measured at capture time so the
  // offscreen copy can be laid out at exactly the same width.
  // The visible bill, measured. Its height sizes the scaled preview box (see
  // .billing-panel__modal .bill-print-target); its width is what the PDF copy
  // is laid out at, so the file wraps its text exactly as the screen does.
  const [attachPreview, previewHeight, previewNode] = useMeasuredHeight();
  // Its twin on the issue form, for the draft's preview.
  const [attachIssuePreview, issuePreviewHeight] = useMeasuredHeight();
  // Which PDF action is in flight - 'download', 'share', or null. Not a plain
  // boolean: there are two buttons now and only the pressed one should say it
  // is working.
  const [pdfBusy, setPdfBusy] = useState(null);
  const [pdfError, setPdfError] = useState('');
  const toast = useToast();
  // The stock this bill goes out on. Held per-session rather than saved: a
  // desk prints on what is in the tray today, and the tray is what changes.
  const [paperSize, setPaperSize] = useState(DEFAULT_PAPER);
  // Which language the masthead prints in. Session state like the paper —
  // the house that bills in Marathi bills in Marathi all day.
  const [billLang, setBillLang] = useState('en');
  // Rendering six full bills is six full documents in the DOM. Kept shut until
  // asked for, the way the issue-form preview is.
  const [paperPreviewsOpen, setPaperPreviewsOpen] = useState(false);
  // The same fold on the issue form, so the sheet is chosen while the bill is
  // being put together rather than after it exists. Its thumbnails need the
  // draft bill's natural height, measured off an offscreen copy of the
  // preview document — the issued bill's copy doesn't exist yet.
  const [issuePaperOpen, setIssuePaperOpen] = useState(false);
  const [attachIssueMeasure, issueBillHeight] = useMeasuredHeight();
  // The bill's natural height at BILL_PDF_WIDTH, read off the offscreen capture
  // copy — which is already laid out at exactly that width for the PDF. The
  // previews need it to fit the document to a sheet the way the PDF does. The
  // PDF capture reads the same node.
  const [attachBill, billHeight, billNode] = useMeasuredHeight();



  const buildBillPdfBlob = () =>
    buildDocumentPdfBlob(billNode, {
      paperSize,
      // The width the user is actually looking at, so the offscreen copy wraps
      // its text identically and the file matches the preview line for line.
      shownWidth: previewNode?.offsetWidth,
    });

  // Both controls build the same file the same way and differ only in what
  // they do with it, so the building - and the busy state, and the one error
  // message - lives here once. Which of the two is running is tracked so only
  // the button that was pressed shows the wait; greying out both would suggest
  // the other one had also been asked for.
  const runPdfAction = async (kind, deliver) => {
    setPdfError('');
    setPdfBusy(kind);
    try {
      const blob = await buildBillPdfBlob();
      await deliver(blob, `${detailInvoice.invoiceNumber.replace(/[\\/]/g, '-')}.pdf`);
    } catch (err) {
      // An aborted share sheet is the user changing their mind, not a failure.
      if (err?.name !== 'AbortError') {
        // A server refusal carries a reason worth reading — "number not on
        // WhatsApp" and "template not approved" call for completely different
        // fixes, and flattening both to "could not generate the PDF" would be
        // wrong twice over: the PDF generated fine, and the desk is left with
        // nothing to act on. Only a genuine local failure keeps that wording.
        const message = err instanceof ApiError ? err.message : 'Could not generate the bill PDF.';
        setPdfError(message);
        // Sending is the one action here with no visible trace on the bill, so
        // its failure is raised the same way its success is. Print and Download
        // announce themselves by producing a file, and need no toast.
        if (kind === 'share') toast.show(message, 'error');
      }
    } finally {
      setPdfBusy(null);
    }
  };

  const handleDownloadPdf = () => runPdfAction('download', downloadPdf);

  // Print is the download, sent to the printer instead of to disk. Building
  // the same file the same way is what makes the printed bill match the
  // downloaded one line for line — see printPdfBlob for why the page's own
  // print stylesheet stopped being trusted with this.
  const handlePrint = () => runPdfAction('print', printPdfBlob);


  // What the desk is sending, in the words they would use saying it aloud.
  // The guest is named because a bill arriving from an unknown number with no
  // greeting reads as a scam, which is exactly the message a property does not
  // want to send along with its bill.
  // Greeting first where the bill has a guest behind it. A restaurant bill has
  // no booking and so no name — addressing that one to "null" is worse than
  // opening without a greeting at all.
  //
  // Says nothing about an attachment. The desk attaches the PDF by hand after
  // this opens, and a message promising a file that is not there yet is a
  // promise the desk has to remember to keep.
  const shareMessage = () =>
    `${detailInvoice.guestName ? `${detailInvoice.guestName}, here` : 'Here'} is your bill ` +
    `${detailInvoice.invoiceNumber}` +
    `${detailInvoice.lodgeName ? ` from ${detailInvoice.lodgeName}` : ''}` +
    ` for ${formatPrice(detailInvoice.totalAmount)}. ${detailInvoice.kind === 'EVENT' ? 'Thank you for celebrating with us.' : 'Thank you for staying with us.'}`;

  // The subject a bill arrives under in the guest's inbox. Bare enough to be
  // recognised at a glance in a list of unread mail, which is the only place
  // it is ever read.
  const shareSubject = () =>
    `Bill ${detailInvoice.invoiceNumber}` +
    `${detailInvoice.lodgeName ? ` from ${detailInvoice.lodgeName}` : ''}`;

  // Share, by channel. WhatsApp now goes straight from the server: the PDF
  // is uploaded, the server stores it behind a link and sends that link to
  // the guest's number through the approved SMSala template, and what comes
  // back is the provider's own verdict — sent or failed, in its own words —
  // which is what the toast reports. Nothing here opens the desk's own
  // WhatsApp or asks them to attach anything by hand.
  //
  // 'device' and 'email' are unreachable from this screen — the button goes
  // straight to WhatsApp rather than opening a list of channels. They are kept
  // because neither is dead in any meaningful sense: 'device' is the browser's
  // own share sheet, the one route that attaches the file itself, and 'email'
  // saves the PDF and opens a mail draft. Restoring either is a menu item
  // rather than a rewrite.
  const handleShare = (channel, options = {}) =>
    runPdfAction('share', async (blob, filename) => {
      if (channel === 'device') {
        await sharePdf(blob, filename);
        return;
      }

      if (channel === 'email') {
        downloadPdf(blob, filename);
        openComposer(buildMailLink(options.email || '', shareSubject(), shareMessage()));
        toast.show(
          `Bill PDF saved. Attach it in the mail draft${options.email ? ` to ${options.email}` : ''}.`,
          'info'
        );
        return;
      }

      // channel === 'whatsapp': the server sends the link, no download and no
      // wa.me tab — the desk stays on this screen for the whole action.
      const formData = new FormData();
      formData.append('bill', blob, filename);
      if (options.phone) formData.append('phone', options.phone);

      const result = await apiPostForm(
        `/billing/invoices/${detailInvoiceId}/share/whatsapp`,
        formData,
        { token }
      );
      toast.show(`Bill sent on WhatsApp to ${result.phone}.`, 'success');
    });

  // Issuing sends the bill on WhatsApp without a button press, once the
  // document has rendered (the PDF is captured from it). Fires once per issue;
  // a failure shows as the usual error toast and the Share menu stays as retry.
  useEffect(() => {
    if (autoShareId.current == null || detailInvoice?.id !== autoShareId.current) return;
    if (!billNode || !billHeight) return;
    autoShareId.current = null;
    handleShare('whatsapp');
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [detailInvoice?.id, billNode, billHeight]);

  const handleVoid = async (e) => {
    e.preventDefault();
    setVoidError('');
    if (!voidReason.trim()) {
      reportVoidError('Enter a reason for voiding this bill.');
      return;
    }
    setVoidSubmitting(true);
    try {
      await apiPost(`/billing/invoices/${detailInvoiceId}/void`, { reason: voidReason.trim() }, { token });
      setVoidReason('');
      setDetailInvoiceId(null);
      refreshAll();
    } catch (err) {
      reportVoidError(err instanceof ApiError ? err.message : 'Could not void this bill.');
    } finally {
      setVoidSubmitting(false);
    }
  };

  return (
    <div className={modalOnly ? 'billing-panel billing-panel--modal-only' : 'billing-panel'}>
      {/* Everything that makes this a page. In modalOnly none of it is
          wanted — see the note on the props. A fragment because the page is a
          run of siblings, not one element. */}
      {!modalOnly && (
        <>
      {!hideTabs && (
      <div className="billing-panel__subtabs-row">
        <div className="billing-panel__subtabs">
          {tabs.map((t) => (
            <button
              key={t.key}
              type="button"
              className="billing-panel__subtabs-item"
              aria-current={activeTab === t.key ? 'page' : undefined}
              onClick={() => setTab(t.key)}
            >
              {t.label}
              {t.key === 'ready' && queue && queue.length > 0 && (
                <span className="billing-panel__subtabs-count">{queue.length}</span>
              )}
              {t.key === 'functions' && eventQueue && eventQueue.length > 0 && (
                <span className="billing-panel__subtabs-count">{eventQueue.length}</span>
              )}
              {t.key === 'services' && serviceUsages && serviceUsages.length > 0 && (
                <span className="billing-panel__subtabs-count">{serviceUsages.length}</span>
              )}
              {t.key === 'tables' && foodTabs && foodTabs.length > 0 && (
                <span className="billing-panel__subtabs-count">{foodTabs.length}</span>
              )}
            </button>
          ))}
        </div>
        {/* Same spot the list/card toggle sits in the kitchen queue's own
            tab strip (.orders-panel__toolbar) — one row, tabs on the left,
            the view switch on the right, rather than its own header line
            under each tab that needs it. */}
        {activeTab === 'functions' && (
          <ListViewToggle view={listView} onChange={setListView} />
        )}
      </div>
      )}

      {activeTab === 'tables' && (
        <div className="chart-section">
          <div className="chart-section__header">
            <h3>Food to bill</h3>
            <span className="chart-section__hint">
              Delivered food nobody has paid for. A table keeps one running tab per customer (the name
              given when ordering); each takeaway is listed on its own, since the next one is a
              different customer. Every row bills on
              its own document, sweeping in only what it names.
              {canAddToRoom && ' A room order, table or takeaway can be added to the guest’s room bill instead of being billed here.'}
            </span>
          </div>

          {foodTabsError && <div className="form-banner form-banner--error">{foodTabsError}</div>}
          {!foodTabsError && !foodTabs && <PageLoader inline label="Loading" />}
          {!foodTabsError && foodTabs && foodTabs.length === 0 && (
            <div className="dash-state">Nothing waiting — everything served has been billed.</div>
          )}
          {!foodTabsError && foodTabs && foodTabs.length > 0 && (
            <div className="chart-list">
              {foodTabsByTable(foodTabs).map(({ t, firstOfTable, tableTabs }) => (
                <div className="chart-row billing-panel__queue-row" key={t.tab}>
                  <span className="chart-row__name">
                    {/* A room or counter tab is running for whoever is actually
                        behind it — named alongside the table label rather than
                        replacing it, so the row still says which tab it is. */}
                    {t.guestName ? `${t.tableLabel} · ${t.guestName}` : t.tableLabel}
                    <span className="chart-row__dates">
                      {/* "since" belongs to a tab that is still filling up. A
                          takeaway is one finished order, so it reads as the
                          time it was placed, not the start of a running total. */}
                      {t.tab.startsWith('counter-')
                        ? [t.customerPhone, `Placed ${timeOf(t.openedAt)}`].filter(Boolean).join(' · ')
                        : `${t.orderCount} order${t.orderCount === 1 ? '' : 's'} · since ${timeOf(t.openedAt)}`}
                    </span>
                  </span>
                  <span className="billing-panel__queue-actions">
                    <span className="chart-row__value">{formatPrice(t.subtotal)}</span>
                    {canAddToRoom && /^(table|counter|room-booking)-/.test(t.tab) && (
                      <button type="button" className="btn-secondary" onClick={() => openRoomPick(t.tab)}>
                        Add to room bill
                      </button>
                    )}
                    {firstOfTable && tableTabs > 1 && (
                      <button
                        type="button"
                        className="btn-secondary"
                        title={`Bill every customer on ${t.tableLabel} on one document`}
                        onClick={() => openBilling({ kind: 'FOOD', tab: `table-${t.tableId}`, label: t.tableLabel })}
                      >
                        Bill whole table
                      </button>
                    )}
                    <button
                      type="button"
                      className="btn-accent"
                      onClick={() => openBilling({ kind: 'FOOD', tab: t.tab, label: t.guestName && t.tab.startsWith('table-') ? `${t.tableLabel} · ${t.guestName}` : t.tableLabel })}
                    >
                      Bill
                    </button>
                  </span>
                  {roomPick?.tab === t.tab && (
                    <div className="room-pick">
                      <div className="room-pick__label">Add {t.tableLabel} to a guest’s room bill</div>
                      <div className="room-pick__controls">
                        {!roomPick.guests ? (
                          <span className="room-pick__note">Loading guests…</span>
                        ) : roomPick.guests.length === 0 ? (
                          <span className="room-pick__note">Nobody is checked in.</span>
                        ) : (
                          <select
                            className="room-pick__select"
                            aria-label="Guest"
                            value={roomPick.bookingId}
                            onChange={(e) => setRoomPick({ ...roomPick, bookingId: e.target.value })}
                          >
                            <option value="">Choose guest…</option>
                            {roomPick.guests.map((g) => (
                              <option key={g.bookingId} value={g.bookingId}>
                                Room {g.roomNumber} · {g.guestName}
                              </option>
                            ))}
                          </select>
                        )}
                        <input
                          className="room-pick__select"
                          type="number"
                          min="0"
                          step="1"
                          inputMode="decimal"
                          placeholder="Discount ₹ (optional)"
                          aria-label="Discount"
                          value={roomPick.discount}
                          onChange={(e) => setRoomPick({ ...roomPick, discount: e.target.value })}
                        />
                        <button type="button" className="btn-secondary" onClick={() => setRoomPick(null)}>
                          Cancel
                        </button>
                        <button type="button" className="btn-accent" disabled={!roomPick.bookingId} onClick={addTabToRoom}>
                          Add to room bill
                        </button>
                      </div>
                      {roomPick.error && <div className="form-banner form-banner--error">{roomPick.error}</div>}
                    </div>
                  )}
                </div>
              ))}
            </div>
          )}
        </div>
      )}

      {activeTab === 'services' && (
        <div className="chart-section chart-section--snug">
          {serviceError && <div className="form-banner form-banner--error">{serviceError}</div>}
          {!serviceError && !serviceUsages && <PageLoader inline label="Loading" />}
          {!serviceError && serviceUsages && serviceUsages.length === 0 && (
            <div className="dash-state">Nothing waiting — every completed service has been billed.</div>
          )}
          {!serviceError && serviceUsages && serviceUsages.length > 0 && (
            <div className="billing-panel__bill-search-row billing-panel__bill-search-row--compact">
              <div className="field billing-panel__bill-search">
                <svg className="billing-panel__bill-search-icon" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true">
                  <circle cx="11" cy="11" r="7" />
                  <path d="m20 20-3.5-3.5" />
                </svg>
                <input
                  aria-label="Search services to bill"
                  value={serviceSearch}
                  onChange={(e) => setServiceSearch(e.target.value)}
                  placeholder="Service, room or guest"
                />
                {serviceSearch && (
                  <button type="button" className="billing-panel__bill-search-clear" onClick={() => setServiceSearch('')} aria-label="Clear search">
                    ×
                  </button>
                )}
              </div>
              <div className="billing-panel__filters">
                <button type="button" className="billing-panel__filter" aria-pressed={!activeServiceFilter} onClick={() => setServiceFilter('ALL')}>
                  All
                  <span className="billing-panel__filter-count">{groupedServiceUsages.filter((u) => serviceMatchesSearch(u) && matchesServiceType(u)).length}</span>
                </button>
                {serviceFilters.map((f) => (
                  <button type="button" key={f.key} className="billing-panel__filter" aria-pressed={activeServiceFilter?.key === f.key} onClick={() => setServiceFilter(f.key)}>
                    {f.label}
                    <span className="billing-panel__filter-count">{groupedServiceUsages.filter((u) => serviceMatchesSearch(u) && matchesServiceType(u) && f.test(u)).length}</span>
                  </button>
                ))}
              </div>
              {serviceTypes.length > 1 && (
                <select
                  className="billing-panel__type-select"
                  aria-label="Filter by service"
                  value={activeServiceType}
                  onChange={(e) => setServiceType(e.target.value)}
                >
                  <option value="ALL">All services</option>
                  {serviceTypes.map((name) => (
                    <option key={name} value={name}>
                      {name}
                    </option>
                  ))}
                </select>
              )}
              <span className="billing-panel__ready-view">
                <ListViewToggle view={listView} onChange={setListView} />
              </span>
            </div>
          )}
          {!serviceError && serviceUsages && serviceUsages.length > 0 && shownServiceUsages.length === 0 && (
            <div className="dash-state">No services match your search or filter.</div>
          )}
          {!serviceError && serviceUsages && shownServiceUsages.length > 0 && listView === 'cards' && (
            <div className="orders-grid">
              {shownServiceUsages.map((u) => (
                <div className="order-card order-card--ready billing-card" key={u.usageIds.join('-')}>
                  <div className="order-card__head">
                    <span className="order-card__number billing-card__guest">{u.serviceName}</span>
                    {u.laundryOrderId && <span className="order-card__badge">Laundry</span>}
                  </div>
                  <div className="order-card__meta">
                    <span className="order-card__target">{u.roomNumber ? `Room ${u.roomNumber}` : 'Walk-in'}{u.guestName ? ` · ${u.guestName}` : ''}</span>
                  </div>
                  <ul className="order-card__items">
                    {u.laundryOrderId ? (
                      u.lines.map((l) => (
                        <li className="order-card__item" key={l.id}>
                          <span className="order-card__item-name">
                            {l.quantity} × {l.serviceName === 'Laundry' ? 'Item' : l.serviceName} @ {formatPrice(l.unitPrice)}
                          </span>
                          <span className="order-card__item-price">{formatPrice(l.lineTotal)}</span>
                        </li>
                      ))
                    ) : (
                      <>
                        <li className="order-card__item">
                          <span className="order-card__item-name">Rate</span>
                          <span className="order-card__item-price">
                            {formatPrice(u.unitPrice)} / {u.unitLabel}
                          </span>
                        </li>
                        <li className="order-card__item">
                          <span className="order-card__item-name">Quantity</span>
                          <span className="order-card__item-price">
                            {u.quantity} {u.unitLabel}{u.quantity === 1 ? '' : 's'}
                          </span>
                        </li>
                        {u.headcount > 1 && (
                          <li className="order-card__item">
                            <span className="order-card__item-name">People</span>
                            <span className="order-card__item-price">× {u.headcount}</span>
                          </li>
                        )}
                      </>
                    )}
                    {u.laundryOrderId && u.note && (
                      <li className="order-card__item"><span className="order-card__item-name">{u.note}</span></li>
                    )}
                    {u.onRoomBill && (
                      <li className="order-card__item"><span className="order-card__item-name">its stay bill was already issued</span></li>
                    )}
                  </ul>
                  <div className="order-card__foot">
                    <span className="order-card__count">Amount (before GST)</span>
                    <span className="order-card__total billing-card__due">{formatPrice(u.lineTotal)}</span>
                  </div>
                  <div className="order-card__actions">
                    <button type="button" className="order-btn billing-card__view" onClick={() => openServicePick(u)}>
                      Add to room bill
                    </button>
                    <button type="button" className="order-btn" onClick={() => openBilling({ kind: 'SERVICE', usageIds: u.usageIds })}>
                      Bill
                    </button>
                  </div>
                </div>
              ))}
            </div>
          )}
          {!serviceError && serviceUsages && shownServiceUsages.length > 0 && listView === 'sheet' && (
            <section className="history-sheet billing-sheet billing-sheet__page-scroll">
              <div className="history-table-wrap">
                <table className="history-table billing-sheet__services">
                  <thead>
                    <tr>
                      {SERVICE_COLUMNS.map((column) => (
                        <th
                          key={column.key}
                          className={column.className}
                          aria-sort={serviceSort.key === column.key ? (serviceSort.dir === 1 ? 'ascending' : 'descending') : undefined}
                        >
                          <button
                            type="button"
                            className="billing-sheet__sort"
                            onClick={() => toggleServiceSort(column.key)}
                            title={`Sort by ${column.label}`}
                          >
                            {column.label}
                            <span className="billing-sheet__sort-icon" aria-hidden="true">
                              {serviceSort.key === column.key ? (serviceSort.dir === 1 ? '▲' : '▼') : '⇅'}
                            </span>
                          </button>
                        </th>
                      ))}
                      <th aria-label="Actions" />
                    </tr>
                  </thead>
                  <tbody>
                    {shownServiceUsages.map((u) => (
                      <tr key={u.usageIds.join('-')} className="history-table__row">
                        <td className="history-table__strong">
                          {u.serviceName}
                          {u.laundryOrderId && u.note && <span className="history-table__note">{u.note}</span>}
                          {u.onRoomBill && (
                            <span className="history-table__note">its stay bill was already issued</span>
                          )}
                        </td>
                        <td>
                          <span className="history-table__where">{u.roomNumber ? `Room ${u.roomNumber}` : '—'}</span>
                          {u.guestName && <span className="history-table__note">{u.guestName}</span>}
                        </td>
                        <td className="history-table__num">
                          {u.laundryOrderId
                            ? `${u.usageIds.length} item${u.usageIds.length === 1 ? '' : 's'}`
                            : /* The service's own unit ("use", "hour", "session" ...),
                                 not a bare second number next to the quantity — the
                                 old "1 × 2 × ₹100" read as three unlabelled figures
                                 with no way to tell which was people and which was
                                 uses. Headcount only appears when more than one
                                 person shared the use, same as the stay-side total
                                 this mirrors (StayDetails.jsx). */
                              `${u.quantity} ${u.unitLabel}${u.quantity === 1 ? '' : 's'}${
                                u.headcount > 1 ? ` × ${u.headcount} people` : ''
                              } × ${formatPrice(u.unitPrice)}`}
                        </td>
                        <td className="history-table__num history-table__strong">{formatPrice(u.lineTotal)}</td>
                        <td className="history-table__actions">
                          <div className="history-table__actions-inner">
                            <button type="button" className="history-table__btn" onClick={() => openServicePick(u)}>
                              Add to room bill
                            </button>
                            <button
                              type="button"
                              className="history-table__btn history-table__btn--primary"
                              onClick={() => openBilling({ kind: 'SERVICE', usageIds: u.usageIds })}
                            >
                              Bill
                            </button>
                          </div>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          )}
          {servicePick && (
            <div className="glass-backdrop billing-panel__backdrop" onClick={() => setServicePick(null)}>
              <div
                className="glass-panel billing-panel__modal billing-panel__modal--room-pick"
                onClick={(e) => e.stopPropagation()}
              >
                <div className="billing-panel__detail-header">
                  <h3>Add to room bill</h3>
                  <button type="button" className="bill-close" onClick={() => setServicePick(null)} aria-label="Close">
                    ×
                  </button>
                </div>
                <p className="chart-section__hint room-pick__intro">
                  {servicePick.serviceName} will be added to the bill of the guest below.
                </p>
                <div className="field">
                  <label htmlFor="room-pick-guest">Guest</label>
                  {servicePick.fixed ? (
                    <input
                      id="room-pick-guest"
                      type="text"
                      value={`Room ${servicePick.roomNumber} · ${servicePick.guestName}`}
                      disabled
                      readOnly
                    />
                  ) : !servicePick.guests ? (
                    <input id="room-pick-guest" type="text" value="Loading guests…" disabled readOnly />
                  ) : servicePick.guests.length === 0 ? (
                    <input id="room-pick-guest" type="text" value="Nobody is checked in." disabled readOnly />
                  ) : (
                    <select
                      id="room-pick-guest"
                      value={servicePick.bookingId}
                      onChange={(e) => setServicePick({ ...servicePick, bookingId: e.target.value })}
                    >
                      <option value="">Choose guest…</option>
                      {servicePick.guests.map((g) => (
                        <option key={g.bookingId} value={g.bookingId}>
                          Room {g.roomNumber} · {g.guestName}
                        </option>
                      ))}
                    </select>
                  )}
                </div>
                {servicePick.error && <div className="form-banner form-banner--error">{servicePick.error}</div>}
                <div className="billing-panel__actions">
                  <button type="button" className="btn-secondary" onClick={() => setServicePick(null)}>
                    Cancel
                  </button>
                  <button
                    type="button"
                    className="btn-accent"
                    disabled={!servicePick.bookingId}
                    onClick={() => addServicesToRoom(servicePick.usageIds, servicePick.bookingId)}
                  >
                    Add to room bill
                  </button>
                </div>
              </div>
            </div>
          )}
        </div>
      )}

      {activeTab === 'ready' && (
        <div className="chart-section chart-section--snug">
          {queueError && <div className="form-banner form-banner--error">{queueError}</div>}
          {!queueError && !queue && <PageLoader inline label="Loading" />}
          {!queueError && queue && queue.length === 0 && (
            <div className="dash-state">Nothing waiting — every checked-out stay has a bill.</div>
          )}
          {!queueError && queue && queue.length > 0 && (
            <div className="billing-panel__bill-search-row billing-panel__bill-search-row--compact">
              <div className="field billing-panel__bill-search">
                <svg className="billing-panel__bill-search-icon" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true">
                  <circle cx="11" cy="11" r="7" />
                  <path d="m20 20-3.5-3.5" />
                </svg>
                <input
                  aria-label="Search stays ready to bill"
                  value={readySearch}
                  onChange={(e) => setReadySearch(e.target.value)}
                  placeholder="Guest, booking ID, room or category"
                />
                {readySearch && (
                  <button type="button" className="billing-panel__bill-search-clear" onClick={() => setReadySearch('')} aria-label="Clear search">
                    ×
                  </button>
                )}
              </div>
              <div className="billing-panel__filters">
                <button type="button" className="billing-panel__filter" aria-pressed={!activeReadyFilter} onClick={() => setReadyFilter('ALL')}>
                  All
                  <span className="billing-panel__filter-count">{queue.filter(readyMatchesSearch).length}</span>
                </button>
                {readyFilters.map((f) => (
                  <button type="button" key={f.key} className="billing-panel__filter" aria-pressed={activeReadyFilter?.key === f.key} onClick={() => setReadyFilter(f.key)}>
                    {f.label}
                    <span className="billing-panel__filter-count">{queue.filter((b) => readyMatchesSearch(b) && f.test(b)).length}</span>
                  </button>
                ))}
              </div>
              <span className="billing-panel__ready-view">
                <ListViewToggle view={listView} onChange={setListView} />
              </span>
            </div>
          )}
          {!queueError && queue && queue.length > 0 && filteredQueue.length === 0 && (
            <div className="dash-state">No stays match your search or filter.</div>
          )}
          {!queueError && queue && filteredQueue.length > 0 && listView === 'sheet' && (
            <section className="history-sheet billing-sheet">
              <div className="history-table-wrap">
                <table className="history-table billing-sheet__ready">
                  <thead>
                    <tr>
                      {READY_COLUMNS.filter((column) => hasLate || column.key !== 'late').map((column) => (
                        <th
                          key={column.key}
                          className={column.className}
                          aria-sort={readySort.key === column.key ? (readySort.dir === 1 ? 'ascending' : 'descending') : undefined}
                        >
                          <button
                            type="button"
                            className="billing-sheet__sort"
                            onClick={() => toggleReadySort(column.key)}
                            title={`Sort by ${column.label}`}
                          >
                            {column.label}
                            <span className="billing-sheet__sort-icon" aria-hidden="true">
                              {readySort.key === column.key ? (readySort.dir === 1 ? '▲' : '▼') : '⇅'}
                            </span>
                          </button>
                        </th>
                      ))}
                      <th aria-label="Actions" />
                    </tr>
                  </thead>
                  <tbody>
                    {sortedQueue.map((b) => {
                      const sub = b.totalPrice + (b.lateCheckoutCharge || 0) + (b.foodTotal || 0);
                      const due = sub - (b.advanceAmount || 0);
                      return (
                        <tr key={b.id} className="history-table__row">
                          <td className="history-table__strong">
                            {b.guestName}
                            {b.bookingNumber && <div className="history-table__note">{b.bookingNumber}</div>}
                          </td>
                          <td>
                            <span className="history-table__where">{b.roomNumber}</span>
                          </td>
                          <td className="billing-sheet__stay">
                            <span>{shortDay(b.checkInDate)} → {shortDay(b.checkOutDate)}</span>
                          </td>
                          <td className="history-table__num billing-sheet__charge-col">{formatPrice(b.totalPrice)}</td>
                          {hasLate && <td className="history-table__num billing-sheet__charge-col">{b.lateCheckoutCharge ? formatPrice(b.lateCheckoutCharge) : '—'}</td>}
                          <td className="history-table__num billing-sheet__charge-col">{b.foodTotal ? formatPrice(b.foodTotal) : '—'}</td>
                          <td className="history-table__num history-table__strong">{formatPrice(sub)}</td>
                          <td className="history-table__num billing-sheet__charge-col">{b.advanceAmount ? `− ${formatPrice(b.advanceAmount)}` : '—'}</td>
                          <td className="history-table__num billing-sheet__due-cell">{formatPrice(due)}</td>
                          <td className="history-table__actions">
                            <div className="history-table__actions-inner">
                              <button type="button" className="history-table__btn" onClick={() => openStayView(b.id)}>
                                View
                              </button>
                              <button type="button" className="history-table__btn history-table__btn--primary" onClick={() => openBilling({ kind: 'STAY', bookingId: b.id })}>
                                Bill
                              </button>
                            </div>
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                  <tfoot>
                    <tr>
                      <td colSpan={3}>{sortedQueue.length} stay{sortedQueue.length === 1 ? '' : 's'} to bill</td>
                      <td className="history-table__num billing-sheet__charge-col">{formatPrice(sortedQueue.reduce((n, b) => n + b.totalPrice, 0))}</td>
                      {hasLate && <td className="history-table__num billing-sheet__charge-col">{formatPrice(sortedQueue.reduce((n, b) => n + (b.lateCheckoutCharge || 0), 0))}</td>}
                      <td className="history-table__num billing-sheet__charge-col">{formatPrice(sortedQueue.reduce((n, b) => n + (b.foodTotal || 0), 0))}</td>
                      <td className="history-table__num">{formatPrice(sortedQueue.reduce((n, b) => n + b.totalPrice + (b.lateCheckoutCharge || 0) + (b.foodTotal || 0), 0))}</td>
                      <td className="history-table__num billing-sheet__charge-col">{sortedQueue.some((b) => b.advanceAmount) ? `− ${formatPrice(sortedQueue.reduce((n, b) => n + (b.advanceAmount || 0), 0))}` : '—'}</td>
                      <td className="history-table__num billing-sheet__due-cell">{formatPrice(sortedQueue.reduce((n, b) => n + b.totalPrice + (b.lateCheckoutCharge || 0) + (b.foodTotal || 0) - (b.advanceAmount || 0), 0))}</td>
                      <td />
                    </tr>
                  </tfoot>
                </table>
              </div>
              <p className="billing-sheet__note">
                To collect = room charge + late checkout + food − advance already paid. Amounts are before GST: tax is worked out on the bill, night by night, when it is issued.
              </p>
            </section>
          )}
          {/* Same card language as the kitchen queue (order-card): a tinted
              ticket with a head, a meta line, a body of line items and a
              foot with the number that matters. There the body is the
              dishes a cook works through; here it's the charges that make
              up the bill, named section by section instead of left for the
              desk to reconstruct from one lump sum. */}
          {!queueError && queue && filteredQueue.length > 0 && listView === 'cards' && (
            <div className="orders-grid">
              {sortedQueue.map((b) => {
                const nights = nightsBetween(b.checkInDate, b.checkOutDate);
                const due = b.totalPrice + (b.lateCheckoutCharge || 0) + (b.foodTotal || 0) - (b.advanceAmount || 0);
                return (
                  <div className="order-card order-card--ready billing-card" key={b.id}>
                    <div className="order-card__head">
                      <span className="order-card__number billing-card__guest">{b.guestName}</span>
                      {b.bookingNumber && <span className="order-card__elapsed">{b.bookingNumber}</span>}
                      <span className="order-card__badge">{nights} night{nights === 1 ? '' : 's'}</span>
                    </div>

                    <div className="order-card__meta">
                      <span className="order-card__target">{b.roomNumber} · {b.categoryName}</span>
                      <span className="order-card__sep" aria-hidden="true">
                        ·
                      </span>
                      <span className="order-card__elapsed">{shortDay(b.checkInDate)} → {shortDay(b.checkOutDate)}</span>
                    </div>

                    <ul className="order-card__items">
                      <li className="order-card__item">
                        <span className="order-card__item-name">Room charge</span>
                        <span className="order-card__item-price">{formatPrice(b.totalPrice)}</span>
                      </li>
                      {b.lateCheckoutCharge > 0 && (
                        <li className="order-card__item">
                          <span className="order-card__item-name">Late checkout</span>
                          <span className="order-card__item-price">{formatPrice(b.lateCheckoutCharge)}</span>
                        </li>
                      )}
                      {b.foodTotal > 0 && (
                        <li className="order-card__item">
                          <span className="order-card__item-name">Food</span>
                          <span className="order-card__item-price">{formatPrice(b.foodTotal)}</span>
                        </li>
                      )}
                      {b.advanceAmount > 0 && (
                        <li className="order-card__item">
                          <span className="order-card__item-name">Advance paid</span>
                          <span className="order-card__item-price billing-card__advance">− {formatPrice(b.advanceAmount)}</span>
                        </li>
                      )}
                    </ul>

                    <div className="order-card__foot">
                      <span className="order-card__count">To collect</span>
                      <span className="order-card__total billing-card__due">{formatPrice(due)}</span>
                    </div>

                    <div className="order-card__actions">
                      <button type="button" className="order-btn billing-card__view" onClick={() => openStayView(b.id)}>
                        View
                      </button>
                      <button type="button" className="order-btn" onClick={() => openBilling({ kind: 'STAY', bookingId: b.id })}>
                        Bill
                      </button>
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      )}

      {activeTab === 'functions' && (
        <div className="chart-section chart-section--snug">
          {eventQueueError && <div className="form-banner form-banner--error">{eventQueueError}</div>}
          {!eventQueueError && !eventQueue && <PageLoader inline label="Loading" />}
          {!eventQueueError && eventQueue && eventQueue.length === 0 && (
            <div className="dash-state">Nothing waiting — functions appear here once they are completed.</div>
          )}
          {!eventQueueError && eventQueue && eventQueue.length > 0 && listView === 'sheet' && (
            <section className="history-sheet billing-sheet">
              <div className="history-table-wrap">
                <table className="history-table billing-sheet__ready">
                  <thead>
                    <tr>
                      <th>Function</th>
                      <th>Organiser</th>
                      <th>Venue</th>
                      <th>Date</th>
                      <th className="history-table__num">Guests</th>
                      <th className="history-table__num">Total</th>
                      <th className="history-table__num">Advance paid</th>
                      <th className="history-table__num">To collect</th>
                      <th aria-label="Actions" />
                    </tr>
                  </thead>
                  <tbody>
                    {eventQueue.map((ev) => (
                      <tr key={ev.id} className="history-table__row">
                        <td>
                          <span className="history-table__strong">{ev.title}</span>
                          {/* The bill will not issue while an extra has no price. */}
                          {ev.unpricedExtras > 0 && (
                            <span className="history-table__note">
                              {ev.unpricedExtras} extra{ev.unpricedExtras === 1 ? '' : 's'} still to price
                            </span>
                          )}
                        </td>
                        <td>
                          {ev.organiserName}
                          {ev.organiserPhone && <span className="history-table__note">{ev.organiserPhone}</span>}
                        </td>
                        <td>{ev.venueName}</td>
                        <td>{formatBillDate(ev.startAt)}</td>
                        <td className="history-table__num">{ev.billablePax || '—'}</td>
                        <td className="history-table__num history-table__strong">{formatPrice(ev.totalAmount)}</td>
                        <td className="history-table__num">{ev.advanceAmount ? `− ${formatPrice(ev.advanceAmount)}` : '—'}</td>
                        <td className="history-table__num billing-sheet__due-cell">{formatPrice(ev.balanceDue)}</td>
                        <td className="history-table__actions">
                          <div className="history-table__actions-inner">
                            <button
                              type="button"
                              className="history-table__btn history-table__btn--primary"
                              onClick={() => openBilling({ kind: 'EVENT', eventBookingId: ev.id })}
                            >
                              Bill
                            </button>
                          </div>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                  <tfoot>
                    <tr>
                      <td colSpan={5}>
                        {eventQueue.length} function{eventQueue.length === 1 ? '' : 's'} to bill
                      </td>
                      <td className="history-table__num">{formatPrice(eventQueue.reduce((n, ev) => n + ev.totalAmount, 0))}</td>
                      <td className="history-table__num">
                        {eventQueue.some((ev) => ev.advanceAmount) ? `− ${formatPrice(eventQueue.reduce((n, ev) => n + (ev.advanceAmount || 0), 0))}` : '—'}
                      </td>
                      <td className="history-table__num">{formatPrice(eventQueue.reduce((n, ev) => n + ev.balanceDue, 0))}</td>
                      <td />
                    </tr>
                  </tfoot>
                </table>
              </div>
              <p className="billing-sheet__note">
                To collect = the quoted total − advance already paid. The final figure is worked out on the bill when it is issued.
              </p>
            </section>
          )}
          {!eventQueueError && eventQueue && eventQueue.length > 0 && listView === 'cards' && (
            <div className="orders-grid">
              {eventQueue.map((ev) => (
                <div className="order-card order-card--ready billing-card" key={ev.id}>
                  <div className="order-card__head">
                    <span className="order-card__number billing-card__guest">{ev.title}</span>
                    <span className="order-card__badge">{ev.billablePax ? `${ev.billablePax} guests` : formatBillDate(ev.startAt)}</span>
                  </div>

                  <div className="order-card__meta">
                    <span className="order-card__target">{ev.organiserName}</span>
                    <span className="order-card__sep" aria-hidden="true">
                      ·
                    </span>
                    <span className="order-card__elapsed">{ev.venueName} · {formatBillDate(ev.startAt)}</span>
                  </div>

                  <ul className="order-card__items">
                    <li className="order-card__item">
                      <span className="order-card__item-name">Quoted total</span>
                      <span className="order-card__item-price">{formatPrice(ev.totalAmount)}</span>
                    </li>
                    {ev.advanceAmount > 0 && (
                      <li className="order-card__item">
                        <span className="order-card__item-name">Advance paid</span>
                        <span className="order-card__item-price billing-card__advance">− {formatPrice(ev.advanceAmount)}</span>
                      </li>
                    )}
                  </ul>

                  {/* The bill will not issue while an extra has no price —
                      called out here the same as on the sheet, so a desk
                      working from cards isn't the one surprised by it. */}
                  {ev.unpricedExtras > 0 && (
                    <div className="order-card__note">
                      {ev.unpricedExtras} extra{ev.unpricedExtras === 1 ? '' : 's'} still to price
                    </div>
                  )}

                  <div className="order-card__foot">
                    <span className="order-card__count">To collect</span>
                    <span className="order-card__total billing-card__due">{formatPrice(ev.balanceDue)}</span>
                  </div>

                  <div className="order-card__actions">
                    <button type="button" className="order-btn" onClick={() => openBilling({ kind: 'EVENT', eventBookingId: ev.id })}>
                      Bill
                    </button>
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
      )}

      {activeTab === 'bills' && (
        <div className="chart-section">
          {invoicesError && <div className="form-banner form-banner--error">{invoicesError}</div>}
          {!invoicesError && !documents && <PageLoader inline label="Loading" />}
          {!invoicesError && documents && documents.length === 0 && (
            <div className="dash-state">No bills issued yet.</div>
          )}
          {!invoicesError && documents && documents.length > 0 && (
            <>
              {/* The dates a bill was issued between, with the shortcuts for the
                  common answers underneath. Search sits alongside for the one
                  bill somebody is holding a copy of. Grouped into one card so
                  the toolbar reads as a single control surface rather than a
                  loose stack of rows. */}
              <div className="billing-panel__toolbar">
                <div className="billing-panel__bill-tools">
                  <div className="billing-panel__bill-range">
                    <div className="field">
                      <input
                        type="date"
                        aria-label="Bills issued from"
                        value={billFrom}
                        max={billTo || undefined}
                        onChange={(e) => {
                          const v = e.target.value;
                          setBillFrom(v);
                          // A start after the current end drags the end along, so the
                          // range can never be backwards.
                          if (v && billTo && v > billTo) setBillTo(v);
                        }}
                      />
                    </div>
                    <span className="billing-panel__bill-range-dash" aria-hidden="true">
                      –
                    </span>
                    <div className="field">
                      <input
                        type="date"
                        aria-label="Bills issued up to"
                        value={billTo}
                        min={billFrom || undefined}
                        onChange={(e) => {
                          const v = e.target.value;
                          // Typed dates bypass the picker's min, so refuse an end before the start.
                          if (v && billFrom && v < billFrom) return;
                          setBillTo(v);
                        }}
                      />
                    </div>
                  </div>

                  {/* Shortcuts into the same range the date boxes above hold —
                      the four questions asked often enough that typing two
                      dates for them is work nobody should be doing twice a
                      day. */}
                  <div className="billing-panel__bill-presets">
                    {BILL_DATE_PRESETS.map((p) => (
                      <button
                        key={p.key}
                        type="button"
                        className="billing-panel__bill-preset"
                        aria-pressed={activePreset?.key === p.key}
                        onClick={() => applyPreset(p)}
                      >
                        {p.label}
                      </button>
                    ))}
                    <button
                      type="button"
                      className="billing-panel__bill-preset"
                      aria-pressed={!billFrom && !billTo}
                      onClick={clearBillDates}
                    >
                      All time
                    </button>
                  </div>

                  <div className="billing-panel__bill-tools-right">
                    {billsFiltered && (
                      <span className="billing-panel__bill-count">
                        {visibleInvoices.length} of {documents.length}
                        <button type="button" className="billing-panel__bill-clear" onClick={clearBillFilters}>
                          Clear
                        </button>
                      </span>
                    )}
                  </div>
                </div>

                {invalidRange && (
                  <p className="billing-panel__bill-note">
                    The “to” date is before the “from” date, so nothing can match. Swap them or clear
                    the dates.
                  </p>
                )}

                <div className="billing-panel__bill-search-row billing-panel__bill-search-row--compact billing-panel__bill-search-row--first">
                  <div className="field billing-panel__bill-search">
                    <svg
                      className="billing-panel__bill-search-icon"
                      width="16"
                      height="16"
                      viewBox="0 0 24 24"
                      fill="none"
                      stroke="currentColor"
                      strokeWidth="2"
                      strokeLinecap="round"
                      aria-hidden="true"
                    >
                      <circle cx="11" cy="11" r="7" />
                      <path d="m20 20-3.5-3.5" />
                    </svg>
                    <input
                      aria-label="Search bills"
                      value={billSearch}
                      onChange={(e) => setBillSearch(e.target.value)}
                      placeholder="Bill no., guest, room or phone"
                    />
                    {billSearch && (
                      <button
                        type="button"
                        className="billing-panel__bill-search-clear"
                        onClick={() => setBillSearch('')}
                        aria-label="Clear search"
                      >
                        ×
                      </button>
                    )}
                  </div>

                  {/* Skipped when everything issued is of one type — a single chip
                      filters nothing and only costs a row of screen. */}
                  {billFilters.length > 1 && (
                    <div className="billing-panel__filters">
                      <button
                        type="button"
                        className="billing-panel__filter"
                        aria-pressed={activeFilter == null}
                        onClick={() => setBillFilter('ALL')}
                      >
                        All
                        {/* Counted within the dates and search on screen, like every
                            other chip — "All 42" above a list of six would be
                            describing a list nobody is looking at. */}
                        <span className="billing-panel__filter-count">
                          {documents.filter((i) => matchesDate(i) && matchesSearch(i)).length}
                        </span>
                      </button>
                      {billFilters.map((f) => (
                        <button
                          type="button"
                          key={f.key}
                          className="billing-panel__filter"
                          aria-pressed={activeFilter?.key === f.key}
                          onClick={() => setBillFilter(f.key)}
                        >
                          <span className={`bill-tag__dot bill-tag__dot--${tagClass(f.key)}`} aria-hidden="true" />
                          {f.label}
                          <span className="billing-panel__filter-count">{f.count}</span>
                        </button>
                      ))}
                    </div>
                  )}
                  <span className="billing-panel__ready-view">
                    <ListViewToggle view={listView} onChange={setListView} />
                  </span>
                </div>
              </div>

              {/* Nothing left after filtering is a different thing from having
                  issued no bills, and says so — with the way out beside it. */}
              {visibleInvoices.length === 0 && (
                <div className="billing-empty">
                  <span className="billing-empty__icon" aria-hidden="true">
                    <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
                      <path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z" />
                      <path d="M14 3v5h5M9 13h6M9 17h4" />
                    </svg>
                  </span>
                  <h4 className="billing-empty__title">No bills found</h4>
                  <p className="billing-empty__text">
                    {invalidRange
                      ? 'The “to” date is before the “from” date.'
                      : `Nothing matches ${[
                          (billFrom || billTo) && 'the selected dates',
                          billQuery && `“${billSearch.trim()}”`,
                          activeFilter && activeFilter.label.toLowerCase(),
                        ]
                          .filter(Boolean)
                          .join(', ') || 'these filters'}. Try a wider date range or clear the filters.`}
                  </p>
                  <button type="button" className="billing-empty__btn" onClick={clearBillFilters}>
                    Clear filters
                  </button>
                </div>
              )}

              {visibleInvoices.length > 0 && listView === 'sheet' && (
                <section className="history-sheet billing-sheet billing-sheet__bills billing-sheet__page-scroll">
                  <div className="history-table-wrap">
                    <table className="history-table">
                      <thead>
                        <tr>
                          {REPORT_COLUMNS.map((column) => (
                            <th
                              key={column.key}
                              className={column.className}
                              aria-sort={billSort.key === column.key ? (billSort.dir === 1 ? 'ascending' : 'descending') : undefined}
                            >
                              <button
                                type="button"
                                className="billing-sheet__sort"
                                onClick={() => toggleBillSort(column.key)}
                                title={`Sort by ${column.label}`}
                              >
                                {column.label}
                                <span className="billing-sheet__sort-icon" aria-hidden="true">
                                  {billSort.key === column.key ? (billSort.dir === 1 ? '▲' : '▼') : '⇅'}
                                </span>
                              </button>
                            </th>
                          ))}
                        </tr>
                      </thead>
                      <tbody>
                        {sheetInvoices.map((inv) => {
                          const source = billSource(inv);
                          return (
                            <tr
                              key={inv.rowKey ?? inv.id}
                              className={`history-table__row billing-sheet__row${inv.status === 'VOID' ? ' billing-sheet__row--void' : ''}`}
                              onClick={() => openDetail(inv)}
                              tabIndex={0}
                              onKeyDown={(e) => e.key === 'Enter' && openDetail(inv)}
                            >
                              <td className="history-table__strong">{inv.invoiceNumber}</td>
                              <td>{inv.createdAt ? formatBillDate(inv.createdAt) : '—'}</td>
                              <td>
                                <span className={`bill-tag bill-tag--${tagClass(source)}`}>{sourceLabel(inv)}</span>
                              </td>
                              <td>
                                {inv.kind === 'FOOD'
                                  ? inv.tableLabel || 'Counter'
                                  : inv.kind === 'SERVICE'
                                    ? inv.guestName || inv.tableLabel || 'Walk-in'
                                    : inv.kind === 'EVENT'
                                      ? `${inv.guestName} · ${inv.venueName || 'Function'}`
                                      : inv.guestName}
                                {inv.bookingNumber && <div className="history-table__note">{inv.bookingNumber}</div>}
                              </td>
                              <td>{inv.kind === 'FOOD' || inv.kind === 'EVENT' || inv.kind === 'SERVICE' ? '—' : inv.roomNumber || '—'}</td>
                              <td>
                                <span className={`bill-tag bill-tag--${DOCUMENT_TAG[inv.documentType]}`}>
                                  {DOCUMENT_LABEL[inv.documentType]}
                                </span>
                              </td>
                              <td>
                                {inv.status === 'VOID' ? (
                                  <span className="bill-tag bill-tag--void">Void</span>
                                ) : inv.kind === 'ADVANCE' && inv.cancelled ? (
                                  <span className="billing-sheet__cancelled">
                                    Cancelled — {advanceSettlementLabel(inv)}
                                  </span>
                                ) : inv.kind === 'ADVANCE' && inv.balanceDue > 0 ? (
                                  <span className="billing-sheet__due">{formatPrice(inv.balanceDue)} due</span>
                                ) : (
                                  <span className="billing-sheet__ok">Issued</span>
                                )}
                              </td>
                              <td className="history-table__num history-table__strong">{formatPrice(inv.totalAmount)}</td>
                              <CreditCell inv={inv} />
                            </tr>
                          );
                        })}
                      </tbody>
                      <tfoot>
                        <tr>
                          <td colSpan={7}>
                            {visibleInvoices.length} document{visibleInvoices.length === 1 ? '' : 's'} (void bills not counted)
                          </td>
                          <td className="history-table__num">
                            {formatPrice(visibleInvoices.reduce((n, i) => (i.status === 'VOID' ? n : n + Number(i.totalAmount || 0)), 0))}
                          </td>
                          <td className="history-table__num">{formatPrice(sumCredit(visibleInvoices))}</td>
                        </tr>
                      </tfoot>
                    </table>
                  </div>
                </section>
              )}
              <div className="chart-list" hidden={listView !== 'cards'}>
                {visibleInvoices.map((inv) => {
                  const source = billSource(inv);
                  return (
                    <button
                      type="button"
                      className={`chart-row billing-panel__invoice-row billing-panel__invoice-row--${tagClass(source)}${
                        inv.status === 'VOID' ? ' billing-panel__invoice-row--void' : ''
                      }`}
                      key={inv.rowKey ?? inv.id}
                      onClick={() => openDetail(inv)}
                    >
                      <span className="chart-row__name">
                        <span className="billing-panel__invoice-id">
                          {inv.invoiceNumber}
                          <span className={`bill-tag bill-tag--${tagClass(source)}`}>{sourceLabel(inv)}</span>
                        </span>
                        <span className="chart-row__dates">
                          {/* A food bill has no guest and no room to name, so it
                              identifies itself by the table it closed. The date
                              earns its place now the list filters by month —
                              without it a row can't say why it is on screen. */}
                          {inv.kind === 'FOOD'
                            ? inv.tableLabel || 'Counter'
                            : inv.kind === 'SERVICE'
                              ? inv.guestName || inv.tableLabel || 'Walk-in'
                              : inv.kind === 'EVENT'
                                ? `${inv.guestName} · ${inv.venueName || 'Function'}`
                                : `${inv.guestName} · ${inv.roomNumber}`}
                          {inv.bookingNumber && ` · ${inv.bookingNumber}`}
                          {inv.createdAt && ` · ${formatBillDate(inv.createdAt)}`}
                          {/* Why anybody looks a receipt up again: what is
                              still to come on the stay it was taken against,
                              or — once that stay fell through — what became
                              of the money instead. */}
                          {inv.kind === 'ADVANCE' &&
                            inv.cancelled &&
                            ` · Cancelled — ${advanceSettlementLabel(inv)}`}
                          {inv.kind === 'ADVANCE' &&
                            !inv.cancelled &&
                            inv.balanceDue > 0 &&
                            ` · ${formatPrice(inv.balanceDue)} due`}
                        </span>
                      </span>
                      <span className="billing-panel__queue-actions">
                        <span className={`bill-tag bill-tag--${DOCUMENT_TAG[inv.documentType]}`}>
                          {DOCUMENT_LABEL[inv.documentType]}
                        </span>
                        {inv.status === 'VOID' && <span className="bill-tag bill-tag--void">Void</span>}
                        <span className="chart-row__value">{formatPrice(inv.totalAmount)}</span>
                      </span>
                    </button>
                  );
                })}
              </div>
            </>
          )}
        </div>
      )}

        </>
      )}

      {/* The same read-only StayDetails the bill modal's own "View full stay
          details" uses, reached straight from the queue row instead — a desk
          checking what a figure is made of shouldn't have to start writing a
          bill first just to look. */}
      {viewStay && (
        <div className="glass-backdrop billing-panel__backdrop" style={{ zIndex: 110 }} onClick={closeStayView}>
          <div className="glass-panel billing-panel__modal stay-view" onClick={(e) => e.stopPropagation()}>
            <div className="billing-panel__detail-header">
              <div className="stay-view__title">
                <span className="stay-view__title-icon"><BedIcon /></span>
                <h3>Stay Details</h3>
              </div>
              <button type="button" className="bill-close" onClick={closeStayView} aria-label="Close">
                ×
              </button>
            </div>
            {viewStayError && <div className="form-banner form-banner--error">{viewStayError}</div>}
            {!viewStayError && !viewStay.booking && <PageLoader inline label="Loading" />}
            {!viewStayError && viewStay.booking && (
              <StaySummary
                booking={viewStay.booking}
                idProofError={viewIdProofError}
                onViewIdProof={viewStay.booking.hasIdProofDocument ? () => openIdProofView() : undefined}
                onViewGuestIdProof={openIdProofView}
              />
            )}
            {viewIdProofUrl && (
              <div className="glass-backdrop billing-panel__backdrop" onClick={closeIdProofView}>
                <div className="glass-panel modal-form__panel" role="dialog" aria-modal="true" aria-label="ID proof" onClick={(e) => e.stopPropagation()}>
                  <div className="modal-form">
                    <div className="modal-form__head">
                      <div className="modal-form__head-row">
                        <h3>ID proof</h3>
                        <button type="button" className="btn-secondary btn-close-red id-proof-preview__btn" onClick={closeIdProofView}>
                          Close
                        </button>
                      </div>
                    </div>
                    <iframe className="id-proof-preview__frame" src={viewIdProofUrl} title="ID proof" />
                  </div>
                </div>
              </div>
            )}
            {!viewStayError && viewStay.booking && (
              <div className="billing-panel__actions stay-view__actions">
                <button type="button" className="btn-secondary btn-close-red" onClick={closeStayView}>
                  Close
                </button>
                <button
                  type="button"
                  className="btn-accent"
                  onClick={() => {
                    const bookingId = viewStay.bookingId;
                    closeStayView();
                    openBilling({ kind: 'STAY', bookingId });
                  }}
                >
                  Issue bill
                </button>
              </div>
            )}
          </div>
        </div>
      )}

      {/* One modal, two steps: take the payment, then hand over the document.
          These were two dialogs, and issuing closed the first before opening the
          second — which read as the screen throwing the desk out and starting
          again, with the booking panel flashing up in between.
          The backdrop closes whichever step is showing, so a click outside
          always means the same thing. */}
      {viewError && modalOnly && (
        <div className="glass-backdrop billing-panel__backdrop" onClick={() => onClose?.()}>
          <div className="glass-panel billing-panel__modal" onClick={(e) => e.stopPropagation()}>
            <div className="form-banner form-banner--error">{viewError}</div>
            <button type="button" className="btn-secondary btn-close-red" onClick={() => onClose?.()}>
              Close
            </button>
          </div>
        </div>
      )}

      {(billTarget || (detailInvoiceId && detailInvoice)) && (
        <div
          className="glass-backdrop billing-panel__backdrop"
          onClick={billTarget ? closeBilling : closeDetail}
        >
          <div
            ref={modalScrollRef}
            className="glass-panel billing-panel__modal billing-steps"
            onClick={(e) => e.stopPropagation()}
          >
            {/* key, so React remounts on the change of step rather than
                reconciling one into the other — without it the pane swaps its
                contents in place and the slide never plays. */}
            {billTarget ? (
              <div className="billing-steps__pane" key="collect">
            <div className="issue-bill__head">
              <span className="issue-bill__icon" aria-hidden="true">
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
                  <path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z" />
                  <path d="M14 3v5h5M9 13h6M9 17h4" />
                </svg>
              </span>
              <div className="issue-bill__titles">
                <h3>{billTarget?.settle ? (roomMode ? 'Settle room & check out' : 'Bill & check out') : 'Issue Bill'}</h3>
                <p>
                  {billTarget?.settle
                    ? roomMode
                      ? `Room ${preview?.roomNumber ?? ''} leaves once its balance is paid`
                      : 'The guest checks out once the bill is paid in full'
                    : 'Review charges and collect payment'}
                </p>
              </div>
              <button type="button" className="bill-close" onClick={closeBilling} disabled={submitting} aria-label="Close">
                ×
              </button>
            </div>

            {previewError && <div className="form-banner form-banner--error">{previewError}</div>}
            {!previewError && !preview && <PageLoader inline label="Loading" />}

            {!previewError && preview && (
              <form onSubmit={handleIssue} noValidate>
                {preview.alreadyInvoiced && (
                  <div className="form-banner form-banner--info">
                    This booking already has an issued bill. Void it first to reissue.
                  </div>
                )}

                {billTarget.kind === 'EVENT' && (
                  <div className="form-section">
                    <div className="issue-bill__summary">
                      <div className="issue-bill__summary-head">
                        <span className="issue-bill__label">Event summary</span>
                      </div>
                      <div className="issue-bill__summary-grid">
                        <div>
                          <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><circle cx="12" cy="8" r="4" /><path d="M4 21a8 8 0 0 1 16 0" /></svg></span>
                          <span className="issue-bill__cell">
                            <small>Organiser</small>
                            <strong>{preview.guestName}</strong>
                          </span>
                        </div>
                        <div>
                          <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M3 21h18M5 21V7l7-4 7 4v14M9 21v-6h6v6" /></svg></span>
                          <span className="issue-bill__cell">
                            <small>Function</small>
                            <strong>{preview.eventTitle} · {preview.venueName}</strong>
                          </span>
                        </div>
                        {/* The larger of the final count and the guarantee —
                            what the kitchen bought for is what gets billed. */}
                        <div>
                          <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M7 3v8a2 2 0 0 0 2 2v8M11 3v8M7 7h4M17 21V3c-2 1-3 4-3 7s1 4 3 4" /></svg></span>
                          <span className="issue-bill__cell">
                            <small>Plates billed</small>
                            <strong>{preview.billablePax}</strong>
                          </span>
                        </div>
                        {preview.startAt && (
                          <div>
                            <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><rect x="3" y="4" width="18" height="18" rx="2" /><path d="M16 2v4M8 2v4M3 10h18" /></svg></span>
                            <span className="issue-bill__cell">
                              <small>Date</small>
                              <strong>
                                {billDay(preview.startAt)}
                                {preview.endAt && billDay(preview.endAt) !== billDay(preview.startAt) && ` – ${billDay(preview.endAt)}`}
                              </strong>
                            </span>
                          </div>
                        )}
                      </div>
                    </div>
                    <div className="chart-list">
                      {(preview.roomCharges ?? []).map((line) => (
                        <div className="chart-row" key={line.label}>
                          <span className="chart-row__name">{line.label}</span>
                          <span className="chart-row__value">{formatPrice(line.amount)}</span>
                        </div>
                      ))}
                      {preview.quotedDiscount > 0 && (
                        <div className="chart-row">
                          <span className="chart-row__name">Concession agreed at quoting</span>
                          <span className="chart-row__value">−{formatPrice(preview.quotedDiscount)}</span>
                        </div>
                      )}
                    </div>
                    {/* What the desk wrote down while the function was on. Named
                        here so the biller checks it against what was actually
                        supplied before the total goes on paper. */}
                    {(preview.extrasOnDay ?? []).length > 0 && (
                      <div className="form-banner form-banner--info" style={{ marginTop: 10 }}>
                        <strong>Added on the day:</strong>{' '}
                        {preview.extrasOnDay
                          .map((x) => `${x.label}${x.quantity > 1 ? ` × ${x.quantity}` : ''} (${formatPrice(x.amount)})`)
                          .join(' · ')}
                        {' '}— included in the lines above.
                      </div>
                    )}
                  </div>
                )}

                {billTarget.kind === 'STAY' && (
                  <div className="form-section">
                    <div className="issue-bill__summary">
                      <div className="issue-bill__summary-head">
                        <span className="issue-bill__label">Stay summary</span>
                        <button type="button" className="issue-bill__link" onClick={() => openStayView(billTarget.bookingId)}>
                          View stay details <span aria-hidden="true">›</span>
                        </button>
                      </div>
                      <div className="issue-bill__summary-grid">
                        <div>
                          <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><circle cx="12" cy="8" r="4" /><path d="M4 21a8 8 0 0 1 16 0" /></svg></span>
                          <span className="issue-bill__cell">
                            <small>Guest</small>
                            <strong>{preview.guestName}</strong>
                          </span>
                        </div>
                        <div>
                          <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M3 18v-7a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v7M3 18h18M3 14h18M7 9V6h4v3" /></svg></span>
                          <span className="issue-bill__cell">
                            <small>Room</small>
                            <strong>{preview.roomNumber} · {preview.categoryName}</strong>
                          </span>
                        </div>
                        <div>
                          <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M21 12.8A9 9 0 1 1 11.2 3 7 7 0 0 0 21 12.8Z" /></svg></span>
                          <span className="issue-bill__cell">
                            <small>Duration</small>
                            <strong>{preview.nights} night{preview.nights === 1 ? '' : 's'}</strong>
                          </span>
                        </div>
                        {preview.checkInDate && preview.checkOutDate && (
                          <div>
                            <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><rect x="3" y="4" width="18" height="18" rx="2" /><path d="M16 2v4M8 2v4M3 10h18" /></svg></span>
                            <span className="issue-bill__cell">
                              <small>Dates</small>
                              <strong>{billDay(preview.checkInDate)} – {billDay(preview.checkOutDate)}</strong>
                            </span>
                          </div>
                        )}
                      </div>
                    </div>
                    <div className="chart-list">
                      {/* Only when reception agreed one at the desk. The
                          amount stays legible even when it is being dropped —
                          the decision here is whether to bill it, and that
                          can't be taken with the number hidden. */}
                      {preview.lateCheckoutAgreed > 0 && (
                        <div className="chart-row">
                          <span className="chart-row__name">
                            Late checkout
                            {preview.lateCheckoutMinutes != null && (
                              <span className="chart-row__dates">
                                {lateLabel(preview.lateCheckoutMinutes)}
                              </span>
                            )}
                          </span>
                          <span
                            className={`chart-row__value${
                              includeLateCheckout ? '' : ' billing-panel__late--dropped'
                            }`}
                          >
                            {formatPrice(preview.lateCheckoutAgreed)}
                          </span>
                        </div>
                      )}
                    </div>

                    {/* Reception agreed this with the guest at the door, but
                        the bill is written here — a manager who decides the
                        overstay isn't worth charging drops it without sending
                        the guest back to the desk. Dropping it affects this
                        document only: the booking keeps what was agreed and
                        how late the guest actually was. */}
                    {preview.lateCheckoutAgreed > 0 && (
                      <>
                        <div className="toggle-group">
                          <button
                            type="button"
                            aria-pressed={includeLateCheckout}
                            onClick={() => setIncludeLateCheckout(true)}
                          >
                            Add to bill
                          </button>
                          <button
                            type="button"
                            aria-pressed={!includeLateCheckout}
                            onClick={() => setIncludeLateCheckout(false)}
                          >
                            Leave it off
                          </button>
                        </div>
                        <p className="billing-panel__hint">
                          {includeLateCheckout
                            ? 'Charged as part of the room, so it is taxed at the room’s own rate.'
                            : `Not charged on this bill. The stay stays on record as ${lateLabel(
                                preview.lateCheckoutMinutes ?? 0
                              )}.`}
                        </p>
                      </>
                    )}

                    {/* A guest who left before their booked nights ran out.
                        The bill still carries every night that was sold; this
                        is where the desk decides whether to give the unused
                        ones back. It fills the discount below. */}
                    {preview.earlyCheckout && (
                      <div
                        className={`billing-panel__early${earlyReducing ? ' billing-panel__early--on' : ''}`}
                        role="group"
                        aria-labelledby="earlyCheckoutTitle"
                      >
                        <div className="billing-panel__early-head">
                          <span className="billing-panel__early-icon" aria-hidden="true">
                            !
                          </span>
                          <div>
                            <div id="earlyCheckoutTitle" className="billing-panel__early-title">
                              Guest left early
                            </div>
                            <div className="billing-panel__early-sub">
                              Stayed {preview.earlyCheckout.actualNights} of{' '}
                              {preview.earlyCheckout.plannedNights} nights booked ·{' '}
                              {preview.earlyCheckout.unusedNights} night
                              {preview.earlyCheckout.unusedNights === 1 ? '' : 's'} unused
                            </div>
                          </div>
                          <strong className="billing-panel__early-amount">
                            {formatPrice(preview.earlyCheckout.unusedAmount)}
                          </strong>
                        </div>

                        <div className="billing-panel__early-row">
                          <label htmlFor="earlyDiscount" className="billing-panel__early-label">
                            Early-leaving discount
                            <span>Leave blank to charge in full</span>
                          </label>
                          <div className="billing-panel__early-input">
                            <span aria-hidden="true">₹</span>
                            <input
                              id="earlyDiscount"
                              type="number"
                              min="0"
                              step="1"
                              inputMode="decimal"
                              placeholder="0"
                              value={earlyReducing ? discountInput : ''}
                              onChange={(e) => {
                                const v = e.target.value;
                                if (v === '') {
                                  setDiscountInput('');
                                  setDiscountReason('');
                                } else {
                                  setDiscountInput(v);
                                  setDiscountReason(EARLY_DISCOUNT_REASON);
                                }
                              }}
                            />
                          </div>
                        </div>
                        <p className="billing-panel__early-status">
                          {earlyReducing && cycleDiscount > 0
                            ? `${formatPrice(preview.discountAmount ?? 0)} off · printed on the bill as "Discount – ${EARLY_DISCOUNT_REASON}"`
                            : `Charging in full · all ${preview.earlyCheckout.plannedNights} booked nights`}
                        </p>
                      </div>
                    )}

                  </div>
                )}

                {/* Who a takeaway is for — required at the counter to place
                    it, so it exists on every counter tab and never on a table
                    or room one, which is more than one payer or belongs to
                    whoever is already checked in. Shown once, above the items,
                    rather than folded into the section title: the biller reads
                    it to confirm the walk-in in front of them before the bill
                    is cut, the same way the STAY section confirms the guest. */}
                {(billTarget.kind === 'FOOD' || billTarget.kind === 'SERVICE') && preview.customerName && (
                  <div className="form-section">
                    <div className="issue-bill__summary issue-bill__summary--compact">
                      <div className="issue-bill__summary-grid issue-bill__summary-grid--customer">
                        <div>
                          <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><circle cx="12" cy="8" r="4" /><path d="M4 21a8 8 0 0 1 16 0" /></svg></span>
                          <span className="issue-bill__cell">
                            <small>Customer</small>
                            <strong>{preview.customerName}</strong>
                          </span>
                        </div>
                        {/* A room guest's order carries "Room N" as its label;
                            anyone else with a customer name is a walk-in. */}
                        <div>
                          <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M3 18v-7a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v7M3 18h18M3 14h18M7 9V6h4v3" /></svg></span>
                          <span className="issue-bill__cell">
                            <small>From</small>
                            <strong>{/^room/i.test(preview.tableLabel || '') ? preview.tableLabel : 'Walk-in'}</strong>
                          </span>
                        </div>
                        {preview.customerPhone && (
                          <div>
                            <span className="issue-bill__cell-icon" aria-hidden="true"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M22 16.9v3a2 2 0 0 1-2.2 2 19.8 19.8 0 0 1-8.6-3.1 19.5 19.5 0 0 1-6-6A19.8 19.8 0 0 1 2.1 4.2 2 2 0 0 1 4.1 2h3a2 2 0 0 1 2 1.7c.1 1 .4 1.9.7 2.8a2 2 0 0 1-.5 2.1L8 9.9a16 16 0 0 0 6 6l1.3-1.3a2 2 0 0 1 2.1-.4c.9.3 1.8.6 2.8.7a2 2 0 0 1 1.7 2Z" /></svg></span>
                            <span className="issue-bill__cell">
                              <small>Phone</small>
                              <strong>{preview.customerPhone}</strong>
                            </span>
                          </div>
                        )}
                      </div>
                    </div>
                  </div>
                )}

                {/* What's being swept onto this bill, itemised — staff read
                    this back against what actually went to the table before
                    committing to a document they can only void. The order
                    numbers are noted alongside so a query can be traced back to
                    a specific ticket. */}
                {preview.foodItems?.length > 0 && (
                  <div className="form-section">
                    <div className="form-section__title">
                      {billTarget.kind === 'FOOD'
                        ? billTarget.label
                        : billTarget.kind === 'EVENT'
                          ? 'Catering'
                          : 'Food ordered during the stay'}
                    </div>
                    <div className="chart-list">
                      {preview.foodItems.map((item, index) => (
                        <div className="chart-row" key={`${item.name}-${item.unitPrice}-${index}`}>
                          <span className="chart-row__name">
                            {item.name}
                            <span className="chart-row__dates">
                              {item.quantity} × {formatPrice(item.unitPrice)}
                            </span>
                          </span>
                          <span className="chart-row__value">{formatPrice(item.lineTotal)}</span>
                        </div>
                      ))}
                    </div>
                    {(preview.orders ?? preview.foodOrders ?? []).length > 0 && (
                      <p className="billing-panel__hint">
                        From order{(preview.orders ?? preview.foodOrders).length === 1 ? '' : 's'}{' '}
                        {(preview.orders ?? preview.foodOrders).map((o) => `#${o.orderNumber}`).join(', ')}
                      </p>
                    )}
                  </div>
                )}

                {/* Other services on this bill, itemised the same way. */}
                {preview.serviceItems?.length > 0 && (
                  <div className="form-section">
                    <div className="form-section__title">Other services</div>
                    <div className="chart-list">
                      {preview.serviceItems.map((item) => (
                        <div className="chart-row" key={item.id}>
                          <span className="chart-row__name">
                            {item.name}
                            <span className="chart-row__dates">
                              {item.quantity}
                              {item.headcount > 1 ? ` × ${item.headcount}` : ''} × {formatPrice(item.unitPrice)}
                              {item.gstRatePercent > 0 ? ` · GST ${item.gstRatePercent}%` : ''}
                            </span>
                          </span>
                          <span className="chart-row__value">{formatPrice(item.lineTotal)}</span>
                        </div>
                      ))}
                    </div>
                  </div>
                )}

                {/* Bar orders posted to this room, itemised the same way. */}
                {preview.barItems?.length > 0 && (
                  <div className="form-section">
                    <div className="form-section__title">Bar</div>
                    <div className="chart-list">
                      {preview.barItems.map((item, index) => (
                        <div className="chart-row" key={`${item.orderNumber}-${item.name}-${index}`}>
                          <span className="chart-row__name">
                            {item.name}
                            <span className="chart-row__dates">
                              {item.size ? `${item.size} · ` : ''}{item.quantity} × {formatPrice(item.unitPrice)} · Order #{item.orderNumber}
                            </span>
                          </span>
                          <span className="chart-row__value">{formatPrice(item.lineTotal)}</span>
                        </div>
                      ))}
                    </div>
                  </div>
                )}

                {/* Which side a bill is issued on isn't the desk's call — it
                    follows the property's registration. Offering the choice
                    only invited a cash receipt to be cut by mistake, which
                    would open a second, parallel invoice series and produce a
                    document sitting outside the GST returns. */}
                <div className="form-section issue-bill__breakdown">
                  <div className="form-section__title">Bill breakdown</div>
                  <p className="billing-panel__hint">
                    {preview.isGstRegistered
                      ? `Issued under GSTIN ${preview.gstin}.`
                      : 'This property isn’t GST registered — every bill is a cash receipt.'}
                  </p>

                  {activeAmounts && (
                    <div className="sim-result">
                      <div className="issue-bill__thead">
                        <span>Description</span>
                        <span>Amount</span>
                      </div>
                      {/* Room and food are shown as separate taxed blocks
                          because they are separate supplies on different SACs
                          at different rates — merging them would hide the very
                          split GSTR-1 reports on. */}
                      {activeAmounts.subtotal > 0 && (
                        <>
                          {/* What the room charge is actually made of — base
                              rate, season uplift, each switched-on extra —
                              read back from the booking's own snapshot. Staff
                              are asked here to commit to a document they can
                              only void, and a guest querying the total asks
                              about these lines, not the sum of them.

                              Empty for stays booked before the breakdown was
                              snapshotted, which fall through to the subtotal
                              line below on its own, exactly as before. */}
                          {preview.roomCharges?.map((line) => (
                            <div className="sim-result__line sim-result__line--part" key={line.label}>
                              <span>
                                {line.label}
                                {/* Rates only — a concession is one decision
                                    on the whole stay, not one taken per night. */}
                                {line.nights > 1 && line.amount > 0 && (
                                  <span className="sim-result__part-nights">× {line.nights} nights</span>
                                )}
                              </span>
                              <span>{formatPrice(line.amount)}</span>
                            </div>
                          ))}
                          {/* Sits with the parts rather than the totals: it is
                              inside this subtotal and taxed at the room's rate.
                              Absent, not struck through, when the desk drops it
                              — the toggle above is where that decision reads. */}
                          {preview.extraCharges?.map((c, i) => (
                            <div className="sim-result__line sim-result__line--part" key={'extra' + i}>
                              <span>{c.label}</span>
                              <span>{formatPrice(c.amount)}</span>
                            </div>
                          ))}
                          {preview.roomCharges?.length > 0 && preview.lateCheckoutCharge > 0 && (
                            <div className="sim-result__line sim-result__line--part">
                              <span>Late checkout</span>
                              <span>{formatPrice(preview.lateCheckoutCharge)}</span>
                            </div>
                          )}
                          <div className="sim-result__line">
                            <span>Room charges</span>
                            <span>{formatPrice(activeAmounts.subtotal)}</span>
                          </div>
                        </>
                      )}

                      {activeAmounts.foodSubtotal > 0 && (
                        <div className="sim-result__line">
                          <span>Food</span>
                          <span>{formatPrice(activeAmounts.foodSubtotal)}</span>
                        </div>
                      )}
                      {/* A restaurant bill's extras are part of its food total. */}
                      {billTarget.kind === 'FOOD' &&
                        preview.extraCharges?.map((c, i) => (
                          <div className="sim-result__line sim-result__line--part" key={'fx' + i}>
                            <span>{c.label}</span>
                            <span>{formatPrice(c.amount)}</span>
                          </div>
                        ))}
                      {activeAmounts.foodDiscountAmount > 0 && (
                        <div className="sim-result__line">
                          <span>Restaurant discount</span>
                          <span>-{formatPrice(activeAmounts.foodDiscountAmount)}</span>
                        </div>
                      )}

                      {activeAmounts.barSubtotal + activeAmounts.barFoodSubtotal > 0 && (
                        <div className="sim-result__line">
                          <span>Bar</span>
                          <span>{formatPrice(activeAmounts.barSubtotal + activeAmounts.barFoodSubtotal)}</span>
                        </div>
                      )}
                      {activeAmounts.barDiscountAmount > 0 && (
                        <div className="sim-result__line">
                          <span>Bar discount</span>
                          <span>-{formatPrice(activeAmounts.barDiscountAmount)}</span>
                        </div>
                      )}

                      {activeAmounts.serviceSubtotal > 0 && (
                        <div className="sim-result__line">
                          <span>Other services</span>
                          <span>{formatPrice(activeAmounts.serviceSubtotal)}</span>
                        </div>
                      )}

                      {/* Before every tax line, because that is where it is
                          actually applied: GST is computed on the subtotal
                          less this, not on the subtotal. Printed under the tax
                          it had already reduced, it read as a deduction from
                          the taxed total — which is the one thing a discount
                          on an invoice must not appear to be. */}
                      {activeAmounts.discountAmount - (activeAmounts.foodDiscountAmount || 0) - (activeAmounts.barDiscountAmount || 0) > 0 && (
                        <div className="sim-result__line">
                          <span>
                            Discount
                            {cycleDiscount > 0 && discountReason.trim() && ` · ${discountReason.trim()}`}
                          </span>
                          <span>-{formatPrice(activeAmounts.discountAmount - (activeAmounts.foodDiscountAmount || 0) - (activeAmounts.barDiscountAmount || 0))}</span>
                        </div>
                      )}

                      {/* Room and food taxed separately — different SACs at
                          different rates, which is the split GSTR-1 reports
                          on. Both sit below the discount because both were
                          computed on the amounts left after it. */}
                      {(activeAmounts.cgstAmount > 0 || activeAmounts.sgstAmount > 0) && (
                        <>
                          <div className="sim-result__line sim-result__line--incl">
                            <span>CGST ({activeAmounts.cgstRatePercent}%) <em>included</em></span>
                            <span>{formatPrice(activeAmounts.cgstAmount)}</span>
                          </div>
                          <div className="sim-result__line sim-result__line--incl">
                            <span>SGST ({activeAmounts.sgstRatePercent}%) <em>included</em></span>
                            <span>{formatPrice(activeAmounts.sgstAmount)}</span>
                          </div>
                        </>
                      )}

                      {(activeAmounts.foodCgstAmount > 0 || activeAmounts.foodSgstAmount > 0) && (
                        <>
                          <div className="sim-result__line sim-result__line--incl">
                            <span>CGST ({activeAmounts.foodCgstRatePercent}%) on food <em>included</em></span>
                            <span>{formatPrice(activeAmounts.foodCgstAmount)}</span>
                          </div>
                          <div className="sim-result__line sim-result__line--incl">
                            <span>SGST ({activeAmounts.foodSgstRatePercent}%) on food <em>included</em></span>
                            <span>{formatPrice(activeAmounts.foodSgstAmount)}</span>
                          </div>
                        </>
                      )}
                      {(activeAmounts.serviceCgstAmount > 0 || activeAmounts.serviceSgstAmount > 0) && (
                        <>
                          <div className="sim-result__line sim-result__line--incl">
                            <span>CGST ({activeAmounts.serviceCgstRatePercent}%) on services <em>included</em></span>
                            <span>{formatPrice(activeAmounts.serviceCgstAmount)}</span>
                          </div>
                          <div className="sim-result__line sim-result__line--incl">
                            <span>SGST ({activeAmounts.serviceSgstRatePercent}%) on services <em>included</em></span>
                            <span>{formatPrice(activeAmounts.serviceSgstAmount)}</span>
                          </div>
                        </>
                      )}
                      {activeAmounts.roundOff !== 0 && (
                        <div className="sim-result__line">
                          <span>Round off</span>
                          <span>{formatPrice(activeAmounts.roundOff)}</span>
                        </div>
                      )}
                      <div className="sim-result__total">
                        <span>{DOCUMENT_LABEL[activeAmounts.documentType]}</span>
                        <span>{formatPrice(activeAmounts.totalAmount)}</span>
                      </div>
                      {advancePaid > 0 && (
                        <div className="sim-result__line">
                          <span>
                            {roomMode ? 'Advance applied to this room' : 'Advance already paid'}
                          </span>
                          <span>
                            -{formatPrice(roomMode ? Math.min(advancePaid, activeAmounts.totalAmount) : preview.advanceOnly ?? advancePaid)}
                          </span>
                        </div>
                      )}
                      {!roomMode && preview.roomPaymentsPaid > 0 && (
                        <div className="sim-result__line">
                          <span>Paid at earlier room checkouts</span>
                          <span>-{formatPrice(preview.roomPaymentsPaid)}</span>
                        </div>
                      )}
                      <div className="sim-result__total">
                        <span>Balance due</span>
                        <span>{formatPrice(balanceDue)}</span>
                      </div>
                    </div>
                  )}
                </div>

                {/* Anything else the guest asked for that the rate doesn't cover ("Extra 1 hour"). Free text
                    and a price; billed as part of the room, so taxed at the room's rate. It sits under the
                    breakdown it changes, so the balance above moves as it is added. Not offered when one room
                    of several is leaving alone: that part-bill has nowhere to carry it. */}
                {billTarget.kind !== 'SERVICE' && preview.settleMode !== 'ROOM' && (
                  <div className="form-section billing-panel__extras">
                    <div className="billing-panel__extras-head">
                      <div className="form-section__title">
                        Extra charges <span className="issue-bill__optional">(optional)</span>
                      </div>
                      <button
                        type="button"
                        className="billing-panel__add"
                        onClick={() => setExtraRows((rows) => [...rows, { label: '', amount: '' }])}
                      >
                        + Add charge
                      </button>
                    </div>
                    {billTarget?.kind !== 'FOOD' && <ExtraSuggestions path="/billing/extra-charge-suggestions" token={token} rows={extraRows} onChange={setExtraRows} />}
                    {extraRows.length > 0 && (
                      <div className="billing-panel__extras-list">
                        {extraRows.map((row, i) => (
                          <div className="billing-panel__extras-row" key={i}>
                            <input
                              type="text"
                              maxLength={100}
                              placeholder="e.g. Extra 1 hour"
                              aria-label="Extra charge name"
                              value={row.label}
                              onChange={(e) =>
                                setExtraRows((rows) => rows.map((r, j) => (j === i ? { ...r, label: e.target.value } : r)))
                              }
                            />
                            <div className="issue-bill__money">
                              <span aria-hidden="true">₹</span>
                              <input
                                type="number"
                                min="0"
                                step="1"
                                inputMode="decimal"
                                placeholder="Price"
                                aria-label="Extra charge price"
                                value={row.amount}
                                onChange={(e) =>
                                  setExtraRows((rows) => rows.map((r, j) => (j === i ? { ...r, amount: e.target.value } : r)))
                                }
                              />
                            </div>
                            <button
                              type="button"
                              className="billing-panel__extras-remove"
                              aria-label="Remove extra charge"
                              onClick={() => setExtraRows((rows) => rows.filter((_, j) => j !== i))}
                            >
                              ×
                            </button>
                          </div>
                        ))}
                      </div>
                    )}
                  </div>
                )}

                {/* Only a cycle property discounts here: on the other two
                    modes the bill is what the stay costs and any concession
                    is settled through what the guest hands over. The reason
                    prints on the bill beside the amount, so a discount
                    reads as a rule ("Leaving early") and not a favour. */}
                {(billTarget.kind === 'STAY' || billTarget.kind === 'EVENT' || billTarget.kind === 'FOOD') && !roomMode && (
                  <div className="form-section billing-panel__discount">
                    <div className="form-section__title">Discount <span className="issue-bill__optional">(optional)</span></div>
                    <div className="field-row">
                      <div className="field">
                        <label htmlFor="cycleDiscount">Amount</label>
                        <div className="issue-bill__money">
                          <span aria-hidden="true">₹</span>
                          <input
                            id="cycleDiscount"
                            type="number"
                            min="0"
                            step="1"
                            inputMode="decimal"
                            placeholder="0"
                            value={discountInput}
                            onChange={(e) => setDiscountInput(e.target.value)}
                          />
                        </div>
                      </div>
                    </div>
                    <p className="billing-panel__hint">
                      {cycleDiscount > 0
                        ? `Shown on the bill as "Discount${
                            discountReason.trim() ? ` – ${discountReason.trim()}` : ''
                          }" of ${formatPrice(preview.discountAmount ?? 0)}.${
                            preview.earlyCheckout
                              ? ` The booking keeps its ${preview.earlyCheckout.plannedNights} nights on record.`
                              : ''
                          }`
                        : 'No discount on this bill.'}
                    </p>
                  </div>
                )}

                {/* Pay later, for any kind of bill. Decided before the payment rows: what goes on credit
                    sets what is left to collect, and the rows below follow it. */}
                {!nothingDue && (
                  <div className="form-section billing-panel__credit">
                    <div className="form-section__title">
                      Pay later <span className="issue-bill__optional">(optional)</span>
                    </div>
                    <CreditSection
                      value={credit}
                      onChange={changeCredit}
                      due={Math.max(0, balanceDue)}
                      token={token}
                      idPrefix="billCredit"
                      prefillName={preview.customerName || preview.guestName || ''}
                      prefillPhone={preview.customerPhone || preview.guestPhone || ''}
                      error={issueFieldError('credit')}
                    />
                  </div>
                )}

                {/* The decision as it is actually made at a counter: the guest
                    hands over a figure, and whatever the bill has to give up to
                    land there is the discount. Typing it here rather than
                    working out a discount first is the difference between
                    "he gave me 1500" and arithmetic. */}
                <div className="form-section billing-panel__collect">
                  {/* An instruction, not a heading. "Balance collected" sat
                      directly under "Balance due" and read as a second figure
                      the modal was reporting back — one more line of the
                      summary above it — rather than as the one thing on this
                      form the desk still has to answer. The rows below it went
                      unnoticed until the bill was refused for them. */}
                  <div className="form-section__title">
                    Payment collection
                    {/* The rows below are the one thing on this form the desk
                        must answer, and they carry no label of their own to
                        hang the mark on — so it goes on the heading that names
                        them. Only inside the !nothingDue branch: with nothing
                        to collect there is nothing being required. */}
                    {!nothingToPay && <Req />}
                  </div>
                  {/* Names the figure the rows have to reach. The amount is
                      prefilled with it, so this is confirmation of what is
                      being settled rather than a sum to work out — and when a
                      discount moves the balance, it moves here too. */}
                  <p className="billing-panel__hint billing-panel__collect-hint">
                    {nothingDue
                      ? 'The advance already covers this bill. Nothing is left to collect — issue it as it stands.'
                      : nothingToPay
                        ? `Balance ${formatPrice(balanceDue)} — all of it goes on credit. Nothing to collect now.`
                        : creditAmt > 0
                          ? `Balance ${formatPrice(balanceDue)}: collect ${formatPrice(payDue)} now, ${formatPrice(creditAmt)} on credit.`
                          : `Balance due ${formatPrice(balanceDue)}. Add each payment received below.`}
                  </p>
                  {/* No Amount box: what the guest handed over is however much
                      these rows add up to. The discount the bill has to give up
                      to land on that figure is still solved server-side — see
                      the target effect, which waits for the rows to be complete
                      before moving it.

                      No rows at all when nothing is due. They used to sit here
                      empty, marked required, under a line saying there was
                      nothing to collect — a form contradicting itself, and one
                      that refused to submit until a payment was made up. */}
                  {!nothingToPay && (
                  <PaymentLines
                    lines={payLines}
                    onChange={setPayLinesInput}
                    idPrefix="bill"
                    // A bill is written when the guest settles, so unlike an
                    // advance there is no such thing as leaving this blank —
                    // the rows say so on sight rather than at the failed
                    // submit.
                    required
                    error={
                      <>
                        {issueFieldError('collectedAmount')}
                        {issueFieldError('paymentLines')}
                        {collectedProblem && !issueError && (
                          <p className="field__error">{collectedProblem}</p>
                        )}
                      </>
                    }
                  />
                  )}
                </div>

                {/* Last on the form, because everything above it changes what
                    prints — the discount, whether the overstay is billed, what
                    was collected. Opened before committing to a document that
                    can then only be voided, never edited.

                    Built by the same code that shapes an issued bill and drawn
                    by the same component, so this is the document, not an
                    impression of it. */}
                {preview.document && (
                  <details
                    ref={previewDetailsRef}
                    className="form-section--collapsible billing-panel__bill-preview"
                    onToggle={(e) => setPreviewOpen(e.currentTarget.open)}
                  >
                    <summary>
                      <span className="issue-bill__sum-icon" aria-hidden="true">
                        <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round"><path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12Z" /><circle cx="12" cy="12" r="3" /></svg>
                      </span>
                      Preview bill
                    </summary>
                    {previewOpen && (
                      <>
                        <p className="billing-panel__hint">
                          The number and date are stamped on when it is issued.
                        </p>
                        {/* Marked as the print target too: staff do print
                            from the issue form to check a bill before
                            committing to it. */}
                        <div
                          className="bill-print-target"
                          style={
                            issuePreviewHeight
                              ? { '--bill-preview-h': `${issuePreviewHeight}px` }
                              : undefined
                          }
                        >
                          <BillDocument ref={attachIssuePreview} invoice={documentPreview} lang={billLang} />
                        </div>
                      </>
                    )}
                  </details>
                )}

                {/* The sheet is chosen here, while the bill is still being put
                    together — by the time the issued bill's own modal opens,
                    the desk already has the paper in the tray. The choice is
                    one piece of state, so whatever is picked here is what
                    Print and the PDF use afterwards. */}
                {preview.document && (
                  <details
                    className="form-section--collapsible billing-panel__paper-previews"
                    onToggle={(e) => setIssuePaperOpen(e.currentTarget.open)}
                  >
                    <summary>
                      <span className="issue-bill__sum-icon" aria-hidden="true">
                        <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round"><path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z" /><path d="M14 3v5h5" /></svg>
                      </span>
                      Paper size
                      <span className="billing-panel__paper-current">{paperById(paperSize).label}</span>
                    </summary>
                    {issuePaperOpen && (
                      <>
                        <p className="billing-panel__hint">
                          How this bill sits on each sheet. The pick carries through to Print and the PDF once
                          the bill is issued.
                        </p>
                        {/* The same choice twice on purpose: the dropdown for
                            a desk that already knows its stock, the sheets
                            below for one deciding by eye. */}
                        <div className="billing-panel__print-options">
                          <PaperSelect value={paperSize} onChange={setPaperSize} />
                <BillLangSelect value={billLang} onChange={setBillLang} />
                          <BillLangSelect value={billLang} onChange={setBillLang} />
                        </div>
                        <PaperSizeGrid
                          invoice={documentPreview}
                          billHeight={issueBillHeight}
                          value={paperSize}
                          onChange={setPaperSize}
                          lang={billLang}
                        />
                        {/* What the thumbnails measure from: the draft at the
                            same fixed width the PDF captures at. Offscreen —
                            the copies on screen are inside modals whose width
                            varies with the viewport. */}
                        <div
                          className="billing-panel__pdf-source"
                          style={{ width: BILL_PDF_WIDTH }}
                          aria-hidden="true"
                        >
                          <BillDocument ref={attachIssueMeasure} invoice={documentPreview} lang={billLang} />
                        </div>
                      </>
                    )}
                  </details>
                )}

                {/* Only what has no single input behind it — a refusal from
                    the server, mostly. Anything about a box the desk can fix is
                    printed under that box instead: this form is long, and a
                    message down here about a field several sections up is a
                    message about something off-screen. */}
                {issueError && !issueField && (
                  <div ref={issueErrorRef} className="form-banner form-banner--error form-banner--flash">
                    {issueError}
                  </div>
                )}

                <div className="billing-panel__actions issue-bill__foot">
                  <button type="button" className="btn-secondary" onClick={closeBilling} disabled={submitting}>
                    Cancel
                  </button>
                  <span className="issue-bill__foot-spacer" />
                  {preview.document && (
                    <button
                      type="button"
                      className="btn-secondary issue-bill__preview-btn"
                      onClick={() => {
                        const d = previewDetailsRef.current;
                        if (!d) return;
                        d.open = true;
                        d.scrollIntoView({ behavior: 'smooth', block: 'center' });
                      }}
                    >
                      Preview bill
                    </button>
                  )}
                  <button
                    className="btn-accent"
                    type="submit"
                    disabled={submitting || preview.alreadyInvoiced || Boolean(collectedProblem)}
                  >
                    {submitting
                      ? billTarget?.settle
                        ? 'Checking out…'
                        : 'Issuing…'
                      : actionLabel}
                  </button>
                </div>
              </form>
            )}
              </div>
            ) : (
              <div className="billing-steps__pane" key="issued">
            <div className="billing-panel__detail-header">
              <h3>{detailInvoice.invoiceNumber}</h3>
              {/* Both tags, in the same colours as the list row that opened
                  this — the document type alone left a voided bill and a live
                  one looking identical until you read the word. */}
              <span className="billing-panel__detail-tags">
                <span className={`bill-tag bill-tag--${tagClass(billSource(detailInvoice))}`}>
                  {sourceLabel(detailInvoice)}
                </span>
                <span className={`bill-tag bill-tag--${DOCUMENT_TAG[detailInvoice.documentType]}`}>
                  {DOCUMENT_LABEL[detailInvoice.documentType]}
                </span>
                {detailInvoice.status === 'VOID' && <span className="bill-tag bill-tag--void">Void</span>}
                <button type="button" className="bill-close" onClick={closeDetail} aria-label="Close">
                  ×
                </button>
              </span>
            </div>

            {/* A voided bill has no action strip, so it gets its own way out. */}
            {detailInvoice.status !== 'ISSUED' && (
              <div className="bill-actions">
                <div className="bill-actions__buttons">
                  <button type="button" className="btn-secondary btn-close-red" onClick={closeDetail}>
                    Close
                  </button>
                </div>
              </div>
            )}

            {/* The bill at full size, and the ref the PDF capture measures to
                size its offscreen copy. It has to stay unscaled: offsetWidth
                on a transformed node reports the drawn width, and the capture
                would be laid out to a figure the document never used. */}
            {/* Above the bill, not below it. The document is a full sheet of
                paper — with the actions underneath, printing meant scrolling
                past the whole thing to reach the button, every time. What the
                desk does here is act on the bill, so the actions sit where the
                eye already is when the modal opens.

                Paper and language ride with Print and the download because they
                govern both: the two have to agree about the sheet. */}
            {detailInvoice.status === 'ISSUED' && !showVoidForm && (
              <div className="bill-actions">
                <div className="bill-actions__sheet">
                  <PaperSelect value={paperSize} onChange={setPaperSize} />
                  <BillLangSelect value={billLang} onChange={setBillLang} />
                </div>
                <div className="bill-actions__buttons">
                  {/* An explicit way out. Backdrop-click alone is fine when this
                      sits over the bills list, but the desk reaches it straight
                      from a checkout now, with nothing behind it to click back
                      to. */}
                  <button type="button" className="btn-secondary" onClick={closeDetail}>
                    Done
                  </button>
                  <button
                    type="button"
                    className="btn-secondary"
                    onClick={handlePrint}
                    disabled={pdfBusy !== null}
                    title={pdfBusy === 'print' ? 'Preparing…' : 'Print this bill'}
                  >
                    {pdfBusy === 'print' ? 'Preparing…' : 'Print'}
                  </button>
                  {/* Two actions, two buttons. The single control they
                      replaced could only ever do one of them: it opened the
                      OS share sheet where the device had one and downloaded
                      where it didn't, so a tablet could not save the file and
                      a desktop could not send it. The desk does both, often
                      for the same bill.

                      Download keeps the accent — it is the one that always
                      finishes on its own. */}
                  <button
                    type="button"
                    className="btn-accent bill-actions__icon-btn"
                    onClick={handleDownloadPdf}
                    disabled={pdfBusy !== null}
                    aria-label={
                      pdfBusy === 'download' ? 'Preparing the PDF' : 'Download this bill as a PDF'
                    }
                    title={pdfBusy === 'download' ? 'Preparing…' : 'Download PDF'}
                  >
                    <DownloadIcon />
                  </button>
                  {/* One press: the bill is sent to the guest's WhatsApp
                      number by the server, link only — no chat to attach it
                      in. */}
                  {!readOnly && (
                    <ShareMenu
                      onShare={handleShare}
                      disabled={pdfBusy !== null}
                      busy={pdfBusy === 'share'}
                      guestPhone={detailInvoice.guestPhone}
                      label="Send this bill to the guest on WhatsApp"
                    />
                  )}
                  {/* Last, and a link rather than a button: voiding is the one
                      irreversible thing on this screen and must not read as a
                      peer of Print. */}
                  {!readOnly && (
                    <button
                      type="button"
                      className="billing-panel__danger-link"
                      onClick={() => setShowVoidForm(true)}
                    >
                      Void this bill
                    </button>
                  )}
                </div>
              </div>
            )}

            {/* The one copy that prints. The wrapper carries the marker the
                print stylesheet keys off — the modal holds other copies of the
                same document (the PDF source, the paper thumbnails) and only
                this one is the bill. */}
            <div
              className="bill-print-target"
              // The bill's own height, for the box it is scaled inside. Unset
              // until measured, and the box then falls back to its natural
              // (unscaled) height for that first frame rather than to a guess.
              style={previewHeight ? { '--bill-preview-h': `${previewHeight}px` } : undefined}
            >
              <BillDocument ref={attachPreview} invoice={detailInvoice} lang={billLang} />
            </div>

            {/* The same bill on each stock it can be printed on, drawn to the
                real proportions of the sheet. The picker below chooses one; a
                desk deciding between them needs to see the choice, not read
                two sets of millimetres and imagine it. */}
            <details
              className="form-section--collapsible billing-panel__paper-previews"
              onToggle={(e) => setPaperPreviewsOpen(e.currentTarget.open)}
            >
              <summary>Preview on each paper size</summary>
              {paperPreviewsOpen && (
                <>
                  <p className="billing-panel__hint">
                    How the bill sits on each sheet. Selecting one here sets the paper for Print and the PDF.
                  </p>
                  <PaperSizeGrid
                    invoice={detailInvoice}
                    billHeight={billHeight}
                    value={paperSize}
                    onChange={setPaperSize}
                    lang={billLang}
                  />
                </>
              )}
            </details>

            {/* What the PDF is rasterised from: the same document again, parked
                offscreen and sized by buildBillPdfBlob to the width of the
                visible copy above — so the file shows exactly the layout the
                user approved, without restyling the bill under them while it
                downloads. */}
            {/* The initial width matters, not just the capture-time one: a
                position:fixed box parked at -10000px with width:auto may
                stretch from that offset to the viewport edge, so without this
                the copy laid itself out ~10,000px wide and its amount column
                poked into the page. buildBillPdfBlob overwrites this same
                inline style with the preview's measured width. */}
            <div
              className="billing-panel__pdf-source"
              style={{ width: BILL_PDF_WIDTH }}
              aria-hidden="true"
            >
              <BillDocument ref={attachBill} invoice={detailInvoice} lang={billLang} />
            </div>

            {/* A void reason is not another detail row. It was rendered as
                one — same weight, same grey as the guest's phone number — and
                the single most important fact about the document on screen,
                that it is cancelled and why, read as filler. It gets the
                danger treatment instead, above the document rather than under
                it, so it is seen before the amounts are. */}
            {detailInvoice.status === 'VOID' && (
              <div className="billing-panel__void-note" role="status">
                <span className="billing-panel__void-tag">Void</span>
                <span className="billing-panel__void-reason">
                  {detailInvoice.voidReason || 'No reason recorded.'}
                </span>
              </div>
            )}

            {voidError && (
              <div ref={voidErrorRef} className="form-banner form-banner--error form-banner--flash">
                {voidError}
              </div>
            )}
            {pdfError && <div className="form-banner form-banner--error">{pdfError}</div>}

            {detailInvoice.status === 'ISSUED' && showVoidForm && (
              <form onSubmit={handleVoid} className="form-section">
                <div className="form-section__title">
                  <label htmlFor="voidReason">
                    Reason for voiding
                    {/* Voiding is refused without one, so the field says so
                        before the submit does. A real label rather than a bare
                        heading, so the mark has something to belong to and the
                        input is named to anything reading the form. */}
                    <Req />
                  </label>
                </div>
                <div className="field">
                  <input
                    id="voidReason"
                    value={voidReason}
                    onChange={(e) => setVoidReason(e.target.value)}
                    placeholder="e.g. Guest wants a different billing side"
                    autoFocus
                  />
                </div>
                <div className="billing-panel__actions">
                  <button
                    type="button"
                    className="btn-secondary"
                    onClick={() => setShowVoidForm(false)}
                    disabled={voidSubmitting}
                  >
                    Back
                  </button>
                  <button className="btn-accent" type="submit" disabled={voidSubmitting}>
                    {voidSubmitting ? 'Voiding…' : 'Confirm void'}
                  </button>
                </div>
              </form>
            )}
              </div>
            )}
          </div>
        </div>
      )}

      {/* An advance receipt opened from the list: reprint, share, or void. No
          booking is passed, so it opens straight on the document with no form —
          the money was taken when the booking was made. */}
      {detailReceipt && (
        <AdvanceReceiptModal
          initialReceipt={detailReceipt}
          onClose={() => setDetailReceipt(null)}
          onVoided={() => {
            loadReceipts();
            loadQueue();
          }}
        />
      )}

    </div>
  );
}

// Spreadsheet or cards for the bills lists. The spreadsheet is the default: a
// bill list is read down a column, and the totals row adds it up.
function ListViewToggle({ view, onChange }) {
  return (
    <div className="billing-view-toggle" role="group" aria-label="View">
      {[
        ['sheet', 'Spreadsheet view', <path key="p" d="M3 5h18v14H3zM3 10h18M3 15h18M9 5v14M15 5v14" />],
        ['cards', 'Card view', <path key="p" d="M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z" />],
      ].map(([key, label, icon]) => (
        <button
          key={key}
          type="button"
          className={`billing-view-toggle__btn${view === key ? ' billing-view-toggle__btn--on' : ''}`}
          aria-pressed={view === key}
          aria-label={label}
          title={label}
          onClick={() => onChange(key)}
        >
          <svg viewBox="0 0 24 24" width="17" height="17" fill="none" stroke="currentColor" strokeWidth="2" strokeLinejoin="round" aria-hidden="true">
            {icon}
          </svg>
        </button>
      ))}
    </div>
  );
}

// "29 Sep" — the year is on the bill; the queue only needs the day.
function shortDay(iso) {
  return new Date(`${iso}T00:00:00`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' });
}

function nightsBetween(a, b) {
  return Math.max(1, Math.round((new Date(`${b}T00:00:00`) - new Date(`${a}T00:00:00`)) / 86400000));
}

// The Bills report: every issued bill in a period as a spreadsheet, to look at and
// print — nothing here issues, voids or sends a bill, and it reads through
// reports.view, so an accountant can be given Reports alone. Clicking a row opens
// the bill itself, read-only.
const REPORT_TYPES = [
  ['ALL', 'All bills'],
  ['room', 'Room'],
  ['restaurant', 'Restaurant'],
  ['event', 'Events'],
];
const isoDay = (d) => new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10);

// "1 Oct 2026" — the stay's dates on the issue form's summary card.
const billDay = (iso) =>
  new Date(`${String(iso).slice(0, 10)}T00:00:00`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' });

// Who a bill is for, as the Guest / Table column shows it — and sorts by it.
const billParty = (inv) =>
  inv.kind === 'FOOD'
    ? inv.tableLabel || 'Counter'
    : inv.kind === 'EVENT'
      ? `${inv.guestName} · ${inv.venueName || 'Function'}`
      : inv.guestName;

// What the Status column actually shows, named once so the column that sorts
// by it and the cells that render it can't drift apart the way they had —
// sorting only ever told Void from everything else, while the cell in the
// Bills tab shows four different states (Void, a cancelled advance, an
// advance with a balance still due, or plainly Issued). Clicking the Status
// heading moved rows between two buckets that didn't match the three or four
// a desk could actually see, which is what read as "sorting doesn't work".
function invoiceStatusLabel(inv) {
  if (inv.status === 'VOID') return 'Void';
  if (inv.kind === 'ADVANCE' && inv.cancelled) return 'Cancelled';
  if (inv.kind === 'ADVANCE' && inv.balanceDue > 0) return 'Due';
  return 'Issued';
}

// The bills table's columns, and what each one sorts on. A number sorts as a
// number; everything else as text, with digits read as numbers so bill 9 comes
// before bill 10 and room 2 before room 12.
const REPORT_COLUMNS = [
  { key: 'number', label: 'Bill no.', value: (inv) => inv.invoiceNumber ?? '' },
  { key: 'date', label: 'Date', value: (inv) => String(inv.createdAt ?? '') },
  { key: 'source', label: 'Billed for', value: (inv) => sourceLabel(inv) },
  { key: 'party', label: 'Guest / Table', value: (inv) => billParty(inv) ?? '' },
  { key: 'room', label: 'Room', value: (inv) => (inv.kind === 'FOOD' || inv.kind === 'EVENT' ? '' : inv.roomNumber || '') },
  { key: 'document', label: 'Document', value: (inv) => DOCUMENT_LABEL[inv.documentType] ?? '' },
  { key: 'status', label: 'Status', value: (inv) => invoiceStatusLabel(inv) },
  { key: 'amount', label: 'Amount', value: (inv) => Number(inv.totalAmount || 0), className: 'history-table__num' },
  // The part of the bill left to collect later (credit). The amount above is what was billed.
  { key: 'credit', label: 'On credit', value: (inv) => Number(inv.creditAmount || 0), className: 'history-table__num' },
];

// A bill's credit cell: the amount, with who owes it underneath.
function CreditCell({ inv }) {
  if (!(Number(inv.creditAmount) > 0)) return <td className="history-table__num">—</td>;
  return (
    <td className="history-table__num">
      {formatPrice(inv.creditAmount)}
      {inv.creditPartyName && <div className="billing-sheet__muted-line">{inv.creditPartyName}</div>}
    </td>
  );
}

const sumCredit = (list) => list.reduce((n, i) => (i.status === 'VOID' ? n : n + Number(i.creditAmount || 0)), 0);

// Services to bill table: columns and what each sorts on.
const SERVICE_COLUMNS = [
  { key: 'service', label: 'Service', value: (u) => u.serviceName ?? '' },
  { key: 'guest', label: 'Room / Guest', value: (u) => `${u.roomNumber ?? ''} ${u.guestName ?? ''}`.trim() },
  { key: 'qty', label: 'Qty', value: (u) => Number(u.quantity || 0), className: 'history-table__num' },
  { key: 'amount', label: 'Amount', value: (u) => Number(u.lineTotal || 0), className: 'history-table__num' },
];

// Ready to bill table: columns and what each sorts on.
const readySub = (b) => b.totalPrice + (b.lateCheckoutCharge || 0) + (b.foodTotal || 0);
const READY_COLUMNS = [
  { key: 'guest', label: 'Guest', value: (b) => b.guestName ?? '' },
  { key: 'room', label: 'Room', value: (b) => b.roomNumber ?? '' },
  { key: 'stay', label: 'Stay', value: (b) => String(b.checkInDate ?? '') },
  { key: 'charge', label: 'Room charge', value: (b) => Number(b.totalPrice || 0), className: 'history-table__num' },
  { key: 'late', label: 'Late checkout', value: (b) => Number(b.lateCheckoutCharge || 0), className: 'history-table__num' },
  { key: 'food', label: 'Food', value: (b) => Number(b.foodTotal || 0), className: 'history-table__num' },
  { key: 'subtotal', label: 'Subtotal', value: (b) => readySub(b), className: 'history-table__num' },
  { key: 'advance', label: 'Advance paid', value: (b) => Number(b.advanceAmount || 0), className: 'history-table__num' },
  { key: 'due', label: 'To collect', value: (b) => readySub(b) - (b.advanceAmount || 0), className: 'history-table__num' },
];

export function BillsReport({ lodge }) {
  const token = getSession()?.token;
  const today = new Date();
  const [from, setFrom] = useState(isoDay(new Date(today.getFullYear(), today.getMonth(), 1)));
  const [to, setTo] = useState(isoDay(today));
  const [type, setType] = useState('ALL');
  const [search, setSearch] = useState('');
  const [invoices, setInvoices] = useState(null);
  const [error, setError] = useState('');
  const [viewId, setViewId] = useState(null);
  // Newest first until a heading is clicked. Clicking the sorted heading again
  // turns it round.
  const [sort, setSort] = useState({ key: 'date', dir: -1 });
  const toggleSort = (key) => setSort((cur) => (cur.key === key ? { key, dir: -cur.dir } : { key, dir: 1 }));

  useEffect(() => {
    let stale = false;
    apiGet('/billing/invoices', { token })
      .then((data) => !stale && setInvoices(data.invoices))
      .catch((err) => !stale && setError(err instanceof ApiError ? err.message : 'Could not load bills.'));
    return () => {
      stale = true;
    };
  }, [token]);

  const needle = search.trim().toLowerCase();
  const inRange = (inv) => {
    const day = billDateOf(inv);
    return !day || ((!from || day >= from) && (!to || day <= to));
  };
  const rows = (invoices ?? [])
    .filter((inv) => inRange(inv) && (type === 'ALL' || streamOf(inv) === type) && billMatchesSearch(inv, needle))
    .sort((a, b) => {
      const column = REPORT_COLUMNS.find((c) => c.key === sort.key);
      const x = column.value(a);
      const y = column.value(b);
      const order = typeof x === 'number' ? x - y : String(x).localeCompare(String(y), undefined, { numeric: true, sensitivity: 'base' });
      // Bills that tie stay newest first, whichever way the column runs.
      return order * sort.dir || String(b.createdAt ?? '').localeCompare(String(a.createdAt ?? ''));
    });
  // Bills per type under the current dates and search, so each chip's number is
  // what clicking it would show.
  const typeCounts = { ALL: 0, room: 0, restaurant: 0, event: 0 };
  for (const inv of invoices ?? []) {
    if (!inRange(inv) || !billMatchesSearch(inv, needle)) continue;
    typeCounts.ALL += 1;
    const stream = streamOf(inv);
    if (stream in typeCounts) typeCounts[stream] += 1;
  }
  const live = rows.filter((i) => i.status !== 'VOID');
  const total = live.reduce((n, i) => n + Number(i.totalAmount || 0), 0);

  const preset = (key) => {
    const d = new Date();
    if (key === 'month') {
      setFrom(isoDay(new Date(d.getFullYear(), d.getMonth(), 1)));
      setTo(isoDay(d));
    } else if (key === 'prev') {
      setFrom(isoDay(new Date(d.getFullYear(), d.getMonth() - 1, 1)));
      setTo(isoDay(new Date(d.getFullYear(), d.getMonth(), 0)));
    } else {
      setFrom('');
      setTo('');
    }
  };

  return (
    <div className="billing-report">
      <div className="dash-card billing-report__bar">
        <div className="field">
          <label htmlFor="brFrom">From</label>
          <input id="brFrom" type="date" value={from} onChange={(e) => setFrom(e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="brTo">To</label>
          <input id="brTo" type="date" value={to} min={from || undefined} onChange={(e) => setTo(e.target.value)} />
        </div>
        <div className="billing-report__presets">
          <button type="button" className="btn-secondary" onClick={() => preset('month')}>This month</button>
          <button type="button" className="btn-secondary" onClick={() => preset('prev')}>Last month</button>
          <button type="button" className="btn-secondary" onClick={() => preset('all')}>All time</button>
        </div>
        <div className="field billing-report__search">
          <label htmlFor="brSearch">Find a bill</label>
          <input id="brSearch" value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Bill number, guest, room or table" />
        </div>
        <div className="billing-report__types" role="group" aria-label="Bill type">
          {REPORT_TYPES.map(([key, label]) => (
            <button key={key} type="button" className={`history-chip${type === key ? ' history-chip--on' : ''}`} aria-pressed={type === key} onClick={() => setType(key)}>
              {label}
              {invoices && <span className="history-chip__count">{typeCounts[key]}</span>}
            </button>
          ))}
        </div>
      </div>

      {error && <div className="form-banner form-banner--error">{error}</div>}
      {!error && !invoices && <PageLoader inline label="Loading bills" />}
      {!error && invoices && (
        <section className="history-sheet billing-sheet billing-sheet__bills billing-sheet__page-scroll">
          <div className="history-table-wrap">
            <table className="history-table">
              <thead>
                <tr>
                  {REPORT_COLUMNS.map((column) => (
                    <th
                      key={column.key}
                      className={column.className}
                      aria-sort={sort.key === column.key ? (sort.dir === 1 ? 'ascending' : 'descending') : undefined}
                    >
                      <button
                        type="button"
                        className="billing-sheet__sort"
                        onClick={() => toggleSort(column.key)}
                        title={`Sort by ${column.label}`}
                      >
                        {column.label}
                        <span className="billing-sheet__sort-icon" aria-hidden="true">
                          {sort.key === column.key ? (sort.dir === 1 ? '▲' : '▼') : '⇅'}
                        </span>
                      </button>
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {rows.length === 0 && (
                  <tr>
                    <td colSpan={8} className="history-table__none">No bills match.</td>
                  </tr>
                )}
                {rows.map((inv) => {
                  const source = billSource(inv);
                  return (
                    <tr
                      key={inv.id}
                      className={`history-table__row billing-sheet__row${inv.status === 'VOID' ? ' billing-sheet__row--void' : ''}`}
                      onClick={() => setViewId(inv.id)}
                      tabIndex={0}
                      onKeyDown={(e) => e.key === 'Enter' && setViewId(inv.id)}
                    >
                      <td className="history-table__strong">{inv.invoiceNumber}</td>
                      <td>{inv.createdAt ? formatBillDate(inv.createdAt) : '—'}</td>
                      <td>
                        <span className={`bill-tag bill-tag--${tagClass(source)}`}>{sourceLabel(inv)}</span>
                      </td>
                      <td className="billing-sheet__guest-cell">{billParty(inv)}</td>
                      <td>{inv.kind === 'FOOD' || inv.kind === 'EVENT' ? '—' : inv.roomNumber || '—'}</td>
                      <td>
                        <span className={`bill-tag bill-tag--${DOCUMENT_TAG[inv.documentType]}`}>{DOCUMENT_LABEL[inv.documentType]}</span>
                      </td>
                      <td>
                        {inv.status === 'VOID' ? <span className="bill-tag bill-tag--void">Void</span> : <span className="billing-sheet__ok">Issued</span>}
                      </td>
                      <td className="history-table__num history-table__strong">{formatPrice(inv.totalAmount)}</td>
                      <CreditCell inv={inv} />
                    </tr>
                  );
                })}
              </tbody>
              <tfoot>
                <tr>
                  <td colSpan={7}>
                    {rows.length} bill{rows.length === 1 ? '' : 's'}
                    {live.length !== rows.length ? ` (${rows.length - live.length} void, not counted)` : ''}
                  </td>
                  <td className="history-table__num">{formatPrice(total)}</td>
                  <td className="history-table__num">{formatPrice(sumCredit(live))}</td>
                </tr>
              </tfoot>
            </table>
          </div>
        </section>
      )}

      {viewId != null && <Billing lodge={lodge} viewInvoiceId={viewId} modalOnly readOnly onClose={() => setViewId(null)} />}
    </div>
  );
}
