import { useEffect, useState } from 'react';
import { createPortal } from 'react-dom';
import { useSearchParams } from 'react-router-dom';
import { apiGet, apiGetBlob, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { readCache, writeCache } from '../../lib/dataCache';
import { useUrlState } from '../../lib/urlState';
import { STAY_STATUS_CHIP_LABEL } from './stayFormat';
import { formatPrice } from './priceFormat';
import { CountText } from './AnalyticsCharts';
import Bookings from './Bookings';
import '../internal/LodgesDashboard.css';
import './forms.css';
import './InventoryPanel.css';
import './GuestRegister.css';
import './stayDetails.css';
import PageLoader from '../../components/PageLoader';
import OtaBadge from './OtaBadge';

// Coloured as the tape chart colours the same states, so a stay recognised by
// its red tile on the chart is recognised by a red badge here. A cancelled stay
// has no tile there and keeps the register's danger wash: it reads as a problem,
// not as another finished one, and the register is scanned for exceptions as
// often as it's read row by row.
const STATUS_BADGE = {
  BOOKED: 'guest-register__status-badge--booked',
  CHECKED_IN: 'guest-register__status-badge--checked-in',
  CHECKED_OUT: 'guest-register__status-badge--checked-out',
  CANCELLED: 'guest-register__status-badge--cancelled',
};

// A draft worth listing. Deliberately looser than the tape chart's own check:
// that one guards the booking form it restores into, which crashes on a payload
// saved against an older shape. The register only reads the scalar fields the
// server lifted out of the payload and shows a dash where one is missing, so a
// draft with an unreadable form is still a real parked row and still openable
// from the chart. All that is required is an identity to key the row by.
function listableDraft(draft) {
  return Boolean(draft && draft.id != null);
}

function todayIso() {
  return new Date().toISOString().slice(0, 10);
}

function startOfMonthIso() {
  const d = new Date();
  return new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), 1)).toISOString().slice(0, 10);
}

function addDaysIso(dateStr, days) {
  const d = new Date(`${dateStr}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

// The ranges a desk actually asks for. Typing two dates to see today's arrivals
// is three interactions for a question asked twenty times a day.
const RANGE_PRESETS = [
  { key: 'today', label: 'Today', range: () => [todayIso(), todayIso()] },
  { key: 'week', label: 'Last 7 days', range: () => [addDaysIso(todayIso(), -6), todayIso()] },
  { key: 'month', label: 'This month', range: () => [startOfMonthIso(), todayIso()] },
  {
    key: 'prev',
    label: 'Last month',
    range: () => {
      const d = new Date();
      const first = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() - 1, 1));
      const last = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), 0));
      return [first.toISOString().slice(0, 10), last.toISOString().slice(0, 10)];
    },
  },
];

// Worded as the tape chart's legend words them, so a colour followed from the
// chart lands on a chip that says the same thing. All has no counterpart there —
// the chart has no "everything" tile — and Cancelled never reaches it, since a
// cancelled stay holds no nights to draw.
// swatch is the dot the chip carries, in the tape chart's colour for that state
// — the same swatch the chart's own legend shows, so the colour a desk learned
// from the chart is the colour it picks a cut by here. 'ALL' has no dot: it is
// not a state, it is the absence of a cut.
const STATUS_FILTERS = [
  { key: 'ALL', label: 'All' },
  { key: 'CHECKED_IN', label: STAY_STATUS_CHIP_LABEL.CHECKED_IN, swatch: 'checked-in' },
  { key: 'BOOKED', label: STAY_STATUS_CHIP_LABEL.BOOKED, swatch: 'booked' },
  { key: 'CHECKED_OUT', label: STAY_STATUS_CHIP_LABEL.CHECKED_OUT, swatch: 'checked-out' },
  { key: 'CANCELLED', label: STAY_STATUS_CHIP_LABEL.CANCELLED, swatch: 'cancelled' },
];

// Parked forms, kept out of STATUS_FILTERS because a draft is not a booking
// status — it is a different kind of record, and the cuts above all divide the
// same list of stays. Appended to the row only when there are drafts to show,
// so a desk that never parks a form never sees a chip for them.
//
// Yellow, as the chart draws them: a draft is not a weaker booking but a
// different thing, which is why the chart gives it a hue of its own.
const DRAFT_FILTER = { key: 'DRAFT', label: 'Draft', swatch: 'draft' };

// A stay that actually happened or is going to. What the Stays and Guests tiles
// count — both skip cancellations, since a cancelled booking is nobody staying
// and nobody to count — so it is also the cut those tiles hand over when they
// are clicked. Filtering to exactly what a tile totalled is the whole point of
// making it clickable: a tile reading 12 that produces a list of 15 is worse
// than one that does nothing at all.
const REAL_STAY_STATUSES = ['BOOKED', 'CHECKED_IN', 'CHECKED_OUT'];

function nightsBetween(fromStr, toStr) {
  const ms = new Date(`${toStr}T00:00:00Z`) - new Date(`${fromStr}T00:00:00Z`);
  return Math.max(1, Math.round(ms / 86400000));
}

function formatDateShort(dateStr) {
  const d = new Date(`${dateStr}T00:00:00Z`);
  return d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', timeZone: 'UTC' });
}

// Split into its two lines so a register column can carry the day in the
// reading line and the clock time under it, instead of one long string that
// forces the column wide enough for both.
function splitStamp(value) {
  if (!value) return null;
  const d = new Date(value);
  return {
    date: d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short' }),
    time: d.toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit' }),
  };
}

// Actual check-in/out timestamps — null until that event has actually
// happened (a BOOKED reservation has neither yet).
function formatDateTime(value) {
  if (!value) return '—';
  return new Date(value).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
}

// What each sortable column sorts on. The register is read as much for "who
// owes the most" and "who came in last" as it is row by row, and until now the
// only order on offer was whatever the server sent.
//
// Keyed off the value, not the rendered cell: the Came in and Left columns show
// a date over a time but sort on the timestamp behind both, and Amount sorts on
// the number rather than on the formatted "₹ 1,200" that would sort as text.
//
// `numeric` decides the default direction as well as the comparison. A desk
// clicking Amount wants the biggest bill first and clicking Guest wants A
// before Z, so a money or date column opens descending and a text one ascending
// — one less click on the order that was actually being asked for.
const SORT_COLUMNS = {
  bookingId: { label: 'Booking ID', get: (b) => b.bookingNumber || '' },
  room: { label: 'Room', get: (b) => b.roomNumbers || b.roomNumber || '' },
  invoice: { label: 'Bill No', get: (b) => b.invoiceNumber || '' },
  guest: { label: 'Guest', get: (b) => b.guestName || '' },
  checkIn: { label: 'Came in', numeric: true, get: (b) => stampValue(b.actualCheckInAt, b.checkInDate) },
  checkOut: { label: 'Left', numeric: true, get: (b) => stampValue(b.actualCheckOutAt, b.checkOutDate) },
  amount: { label: 'Amount', numeric: true, get: (b) => b.billAmount || 0 },
  status: { label: 'Status', get: (b) => STAY_STATUS_CHIP_LABEL[b.status] || '' },
};

// A stay that hasn't arrived yet still belongs somewhere in a column of
// arrivals, and the day it is due is the honest answer — the cell already says
// "Due 14 Mar", so sorting on it puts the row where the cell claims it is.
function stampValue(actual, plannedDate) {
  if (actual) return new Date(actual).getTime();
  return plannedDate ? new Date(`${plannedDate}T00:00:00Z`).getTime() : 0;
}

// Compared with localeCompare rather than < so "Room 10" sorts after "Room 9"
// instead of before it — a register full of numbered rooms sorted as plain text
// is a register a desk can't use.
function compareValues(a, b, numeric) {
  if (numeric) return (a || 0) - (b || 0);
  return String(a).localeCompare(String(b), 'en-IN', { numeric: true, sensitivity: 'base' });
}

// One tile of the summary strip, and the control that narrows the list to the
// rows it counted. A button rather than a div with a click handler, so it is
// reachable by keyboard and announced as something that can be pressed —
// a figure that silently does something when clicked is worse than one that
// does nothing.
//
// aria-pressed rather than a plain label, because a tile is a toggle in effect:
// pressing it applies its cut and the tile stays lit while that cut is the one
// being shown, which is the only way to tell from the strip alone whether the
// list beneath answers all the stays or just these.
function StatTile({ label, value, note, active, hint, onClick, className = '' }) {
  return (
    <button
      type="button"
      className={`guest-register__stat guest-register__stat--action${
        active ? ' guest-register__stat--on' : ''
      } ${className}`}
      onClick={onClick}
      aria-pressed={active}
      title={hint}
    >
      <span className="guest-register__stat-label">{label}</span>
      <strong className="guest-register__stat-value"><CountText value={value} /></strong>
      {note && <span className="guest-register__stat-note">{note}</span>}
    </button>
  );
}

export default function GuestRegister({ onOpenDraft, onBillStay }) {
  const session = getSession();
  const token = session?.token;

  // The tape chart's Checked-in legend links here with range=today, so the
  // register opens on today's stays instead of the month-to-date default.
  const [initialParams] = useSearchParams();
  // The ID proof being viewed, shown in a modal rather than a new tab.
  const [idPreview, setIdPreview] = useState(null);
  const closeIdPreview = () =>
    setIdPreview((p) => {
      if (p) URL.revokeObjectURL(p.url);
      return null;
    });
  const [opensOnToday] = useState(() => initialParams.get('range') === 'today');
  const [fromDate, setFromDate] = useState(opensOnToday ? todayIso() : startOfMonthIso());
  const [toDate, setToDate] = useState(todayIso());
  const [search, setSearch] = useState('');
  // In the query string rather than component state, so the cut can be linked
  // to — the tape chart's legend points here with a status already chosen, and
  // a refresh keeps it. 'ALL' is the fallback, so the plain register stays a
  // clean /dashboard?section=guests with nothing appended.
  const [statusParam, setStatusParam] = useUrlState('status', 'ALL');
  // A hand-edited or stale link must not leave the chips showing nothing
  // selected while the list silently filters on a status that doesn't exist.
  //
  // DRAFT is checked alongside the statuses even though it isn't one of them:
  // it is a real cut this screen offers, and leaving it out of the guard made
  // choosing the Draft chip fall straight back to 'ALL' — the URL said DRAFT
  // and the list showed every booking.
  //
  // Several statuses at once, because the questions a desk actually asks of the
  // register are rarely one status wide: "who is still here or still to come"
  // is Reserved + Checked in, and asking it one chip at a time means reading
  // the list twice and holding the first half in your head. The URL carries
  // them comma-separated ('status=BOOKED,CHECKED_IN'), so a multi-status cut is
  // as linkable and as refresh-proof as a single one always was.
  const selectedStatuses = String(statusParam)
    .split(',')
    .map((s) => s.trim())
    .filter((s) => s === DRAFT_FILTER.key || STATUS_FILTERS.some((f) => f.key === s));
  // 'ALL' is the absence of a cut, so it cannot be one of several: a link that
  // names it alongside real statuses means the statuses. An empty or wholly
  // unrecognised param leaves nothing selected, which is the same thing as All.
  const statuses = selectedStatuses.filter((s) => s !== 'ALL');
  const showingAll = statuses.length === 0;
  const isStatusOn = (key) => (key === 'ALL' ? showingAll : statuses.includes(key));

  // Chips toggle rather than replace — except All, the one chip that means "no
  // cut at all", so choosing it clears the rest instead of joining them.
  // Toggling the last chip back off lands on All rather than on an empty cut,
  // which would show nothing with no chip pressed to explain why.
  const toggleStatus = (key) => {
    if (key === 'ALL') {
      setStatusParam('ALL');
      return;
    }
    const next = statuses.includes(key) ? statuses.filter((s) => s !== key) : [...statuses, key];
    setStatusParam(next.length ? next.join(',') : 'ALL');
  };
  // Both cuts in one write.
  //
  // useUrlState's setter builds the next URL from the params it captured on the
  // render it was created on, so two of them called in sequence do not compose:
  // the second starts from the URL as it was *before* the first ran and undoes
  // it. A tile setting the status and clearing the billing cut ended up setting
  // neither, and clicking it did nothing at all.
  //
  // The summary tiles are the only place that moves two cuts at once, so they
  // go through here instead. Same shape as the dashboard's own
  // showRegisterWithStatus, and for the same reason.
  const [, setRegisterParams] = useSearchParams();
  const applyCut = ({ status, billed }) => {
    setRegisterParams(
      (prev) => {
        const updated = new URLSearchParams(prev);
        // 'ALL' is each cut's fallback, and useUrlState keeps a fallback out of
        // the URL entirely — so the plain register stays a clean
        // ?section=guests rather than carrying two params that say "no filter".
        if (status && status !== 'ALL') updated.set('status', status);
        else updated.delete('status');
        if (billed && billed !== 'ALL') updated.set('billed', billed);
        else updated.delete('billed');
        return updated;
      },
      { replace: true }
    );
  };

  // Whether a stay has been invoiced. Not a booking status — a checked-out stay
  // can be either — so it is a cut of its own rather than another chip in the
  // status row, and the two combine: Checked in + Not billed is a real question
  // ("who is still here that I haven't raised a bill for") that neither cut
  // could answer alone.
  //
  // Its own param, so the Billed and Pending tiles can point at it and the
  // resulting view is still a link a desk can keep.
  const [billedParam, setBilledParam] = useUrlState('billed', 'ALL');
  const billedFilter = billedParam === 'YES' || billedParam === 'NO' ? billedParam : 'ALL';

  // In the query string for the same reason the status cut is: a register
  // sorted by amount and then refreshed should come back sorted by amount.
  // Held as one 'key:dir' param rather than two, so the two halves of one
  // setting can never be half-applied by a hand-trimmed link.
  const [sortParam, setSortParam] = useUrlState('sort', '');
  const [sortKeyRaw, sortDirRaw] = String(sortParam).split(':');
  // An unknown column falls back to the server's order rather than to an
  // arbitrary column — a stale link should show the register, not a cut of it
  // nobody asked for.
  const sortKey = SORT_COLUMNS[sortKeyRaw] ? sortKeyRaw : null;
  const sortDir = sortDirRaw === 'asc' || sortDirRaw === 'desc' ? sortDirRaw : 'asc';

  // First click sorts the column the way that column is usually wanted, second
  // click reverses it, third clears back to the register's own order — so the
  // header that applied a sort is also the way out of it.
  const toggleSort = (key) => {
    const openingDir = SORT_COLUMNS[key].numeric ? 'desc' : 'asc';
    if (sortKey !== key) setSortParam(`${key}:${openingDir}`);
    else if (sortDir === openingDir) setSortParam(`${key}:${openingDir === 'asc' ? 'desc' : 'asc'}`);
    else setSortParam('');
  };

  // Seeded from what this session already fetched for the range the page opens
  // on, so coming back paints the register immediately instead of showing a
  // loading state while a request crosses to the database. Changing the range
  // keeps the existing behaviour: the previous rows stay until the new ones
  // land, which is what the screen already did.
  const [bookings, setBookings] = useState(() =>
    readCache(`/bookings?fromDate=${startOfMonthIso()}&toDate=${todayIso()}`)
  );
  const [error, setError] = useState('');
  // Parked booking forms, shown only under their own filter. Null means "no
  // drafts to offer" — either none are parked, or this login can't read them:
  // /bookings/drafts requires bookings.manage, while the register itself opens
  // to guests.view, so a role with only the latter reaches this screen and is
  // refused that list. That refusal is expected, not an error, so it is held
  // apart from `error` and the Draft chip simply never appears.
  const [drafts, setDrafts] = useState(() => readCache('/bookings/drafts'));

  // Bumped to ask for the same range again — a failed fetch retried from the
  // message that reported it, or the desk pulling the range fresh after a
  // check-in without having to change the dates to force a reload.
  const [reloadToken, setReloadToken] = useState(0);
  const [loadedKey, setLoadedKey] = useState('');

  const validRange = fromDate && toDate && toDate >= fromDate;
  const rangeKey = `${fromDate}|${toDate}|${reloadToken}`;
  // What's on screen isn't what was asked for yet.
  const loading = validRange && loadedKey !== rangeKey;

  const load = () => {
    setError('');
    setReloadToken((t) => t + 1);
  };

  useEffect(() => {
    if (!validRange) return undefined;
    let active = true;
    apiGet(`/bookings?fromDate=${fromDate}&toDate=${toDate}`, { token })
      .then((data) => {
        if (!active) return;
        setBookings(writeCache(`/bookings?fromDate=${fromDate}&toDate=${toDate}`, data.bookings));
        setError('');
        setLoadedKey(rangeKey);
      })
      .catch((err) => {
        if (!active) return;
        setError(err instanceof ApiError ? err.message : 'Could not load the guest register.');
        setLoadedKey(rangeKey);
      });
    return () => {
      active = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [rangeKey]);

  // Drafts are not filed under a date range — a parked form may name no dates at
  // all — so they are fetched once per reload rather than per range, and the
  // range filter is not applied to them.
  useEffect(() => {
    let active = true;
    apiGet('/bookings/drafts', { token })
      .then((data) => {
        if (!active) return;
        setDrafts(writeCache('/bookings/drafts', (data.drafts || []).filter(listableDraft)));
      })
      // Deliberately silent. The commonest cause is a role that can read the
      // register but not the tape chart, for which "no drafts" is the correct
      // answer rather than a failure worth a banner over the whole screen.
      .catch(() => {
        if (active) setDrafts(null);
      });
    return () => {
      active = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [reloadToken]);

  // The default range's end is "today", but a lodge with reservations further
  // out than that would have the register open already hiding them. Asking
  // once, unfiltered, for the latest checkout on file and stretching the
  // opening 'To' out to meet it means the default range always covers every
  // booking that exists, not just the ones up to the day the page happened to
  // load on. Only stretches — it never pulls 'To' earlier than today — and
  // only runs once, so it doesn't fight a range the desk has since chosen.
  useEffect(() => {
    if (opensOnToday) return undefined;
    let active = true;
    apiGet('/bookings', { token })
      .then((data) => {
        if (!active) return;
        const latest = (data.bookings || []).reduce(
          (max, b) => (b.checkOutDate > max ? b.checkOutDate : max),
          ''
        );
        if (latest > todayIso()) {
          setToDate((current) => (current === todayIso() ? latest : current));
        }
        // Same idea at the other end: a guest still checked in from last month
        // would be hidden by a month-to-date opening range, so 'From' reaches
        // back to the oldest check-in that has not left yet. Only moves the
        // untouched default, never a range the desk has since chosen.
        const oldest = (data.bookings || [])
          .filter((b) => b.status === 'CHECKED_IN')
          .reduce((min, b) => (!min || b.checkInDate < min ? b.checkInDate : min), '');
        if (oldest && oldest < startOfMonthIso()) {
          setFromDate((current) => (current === startOfMonthIso() ? oldest : current));
        }
      })
      .catch(() => {});
    return () => {
      active = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const query = search.trim().toLowerCase();
  // Searched first, filtered by status second — so the status chips can carry
  // how many rows each one holds within what's been searched for.
  const searched = bookings?.filter((b) => {
    if (!query) return true;
    return (
      b.guestName.toLowerCase().includes(query) ||
      (b.roomNumbers || b.roomNumber).toLowerCase().includes(query) ||
      (b.invoiceNumber || '').toLowerCase().includes(query) ||
      (b.bookingNumber || '').toLowerCase().includes(query) ||
      (b.externalBookingId || '').toLowerCase().includes(query) ||
      (b.cmBookingId || '').toLowerCase().includes(query) ||
      (b.guestPhone || '').includes(query) ||
      // A party is booked under one name but the desk is as likely to be asked
      // for anyone travelling on it — the person at the counter is not always
      // the one the room was taken in. Matched field by field rather than on a
      // joined string so a query cannot run off the end of one name into the
      // start of the next.
      (b.coGuestNames || []).some((n) => n.toLowerCase().includes(query))
    );
  });

  // The same query against the two fields a parked form is likely to be looked
  // up by. A draft has no bill and often no phone, so there is less to match on
  // than a booking offers.
  const searchedDrafts = (drafts || []).filter((d) => {
    if (!query) return true;
    return (
      (d.guestName || '').toLowerCase().includes(query) ||
      (d.roomNumber || '').toLowerCase().includes(query)
    );
  });

  // Drafts are their own cut rather than a status within the stays, so the
  // booking list is emptied when that cut is chosen and vice versa. `filtered`
  // stays exactly what it was for every other filter — the summary strip and
  // the row table both read it, and neither can total a parked form.
  //
  // Drafts join the rows rather than replacing them once more than one chip is
  // pressed: "Draft + Reserved" is a question about both piles, and answering
  // it with only one of them would silently drop half of what was asked for.
  // Draft on its own still shows drafts only, exactly as it did.
  const showingDrafts = statuses.includes(DRAFT_FILTER.key);
  const showingStays = showingAll || statuses.some((s) => s !== DRAFT_FILTER.key);
  // Draft and nothing else — the one case where this screen stops being a
  // register of stays and becomes a list of parked forms, which is what the
  // card's title, its subtitle and the summary strip all key off.
  const draftsOnly = showingDrafts && !showingStays;
  const filtered = showingStays
    ? searched?.filter(
        (b) =>
          (showingAll || statuses.includes(b.status)) &&
          (billedFilter === 'ALL' || (billedFilter === 'YES') === Boolean(b.invoiceNumber))
      )
    : [];
  const filteredDrafts = showingDrafts ? searchedDrafts : [];

  // Sorted after filtering, so the order is over the rows actually on screen.
  // Null means the server's own order — the register opens the way it always
  // did, and a sort is something asked for rather than one imposed on arrival.
  const sorted = sortKey
    ? [...(filtered || [])].sort((a, b) => {
        const col = SORT_COLUMNS[sortKey];
        const cmp = compareValues(col.get(a), col.get(b), col.numeric);
        return sortDir === 'asc' ? cmp : -cmp;
      })
    : filtered;

  // The same order over the parked rows, for the columns a draft actually has.
  // A draft carries no bill, no arrival and no amount, so sorting by one of
  // those leaves them in the order they came in rather than inventing a rank
  // for a field that is a dash on every row.
  const sortedDrafts = sortKey
    ? [...filteredDrafts].sort((a, b) => {
        const get = { room: (d) => d.roomNumber || '', guest: (d) => d.guestName || '' }[sortKey];
        if (!get) return 0;
        const cmp = compareValues(get(a), get(b), false);
        return sortDir === 'asc' ? cmp : -cmp;
      })
    : filteredDrafts;

  // Counted within the billed cut as well as the search, so a chip promising
  // four rows hands over four rows. A count taken before the billed filter
  // would over-promise the moment Pending was chosen from the summary strip.
  const statusCounts = (searched || [])
    .filter((b) => billedFilter === 'ALL' || (billedFilter === 'YES') === Boolean(b.invoiceNumber))
    .reduce((acc, b) => {
      acc[b.status] = (acc[b.status] || 0) + 1;
      return acc;
    }, {});
  statusCounts[DRAFT_FILTER.key] = searchedDrafts.length;

  // Appended only when there is something parked to look at — see DRAFT_FILTER.
  //
  // Also kept while that cut is the one showing, even after the last draft is
  // finished or a link arrives before the drafts have loaded: a chip that
  // vanished from under the current selection would leave the row with nothing
  // pressed and the table showing drafts, with no way back but the browser.
  const statusFilters =
    drafts?.length || showingDrafts ? [...STATUS_FILTERS, DRAFT_FILTER] : STATUS_FILTERS;

  // Only the tiles that can still be totalled. With Draft pressed alongside a
  // status the strip goes on answering for the stays beside the drafts — it is
  // the stays half of the list it has always described — and it is dropped
  // entirely only when drafts are the whole of what's on screen, where every
  // tile would read zero against rows that are plainly there.
  const showStats = showingStays;

  // Read off the rows on screen, so the strip always answers for the range and
  // filter the register is currently showing rather than for the whole month.
  // Billed and pending are kept apart: an issued invoice is money the property
  // has actually raised, while an unbilled stay is only what the room comes to
  // so far. Adding the two together would overstate the takings for the range.
  const stats = (filtered || []).reduce(
    (acc, b) => {
      if (b.status === 'CANCELLED') return { ...acc, cancelled: acc.cancelled + 1 };
      const billed = Boolean(b.invoiceNumber);
      return {
        ...acc,
        stays: acc.stays + 1,
        people: acc.people + (b.numGuests || 0),
        inHouse: acc.inHouse + (b.status === 'CHECKED_IN' ? 1 : 0),
        amount: acc.amount + (billed ? b.billAmount || 0 : 0),
        billedCount: acc.billedCount + (billed ? 1 : 0),
        pending: acc.pending + (billed ? 0 : b.billAmount || 0),
        pendingCount: acc.pendingCount + (billed ? 0 : 1),
      };
    },
    { stays: 0, people: 0, inHouse: 0, amount: 0, billedCount: 0, pending: 0, pendingCount: 0, cancelled: 0 }
  );

  const activePreset = RANGE_PRESETS.find((p) => {
    const [f, t] = p.range();
    return f === fromDate && t === toDate;
  });

  const applyPreset = (preset) => {
    const [f, t] = preset.range();
    setFromDate(f);
    setToDate(t);
  };

  // What ALL is the whole of — every searched stay the billed cut still allows,
  // for the same reason the per-status counts respect it.
  const allCount = searched?.filter(
    (b) => billedFilter === 'ALL' || (billedFilter === 'YES') === Boolean(b.invoiceNumber)
  ).length;

  // Whether the list is currently showing exactly what the Stays and Guests
  // tiles count. Compared as a set rather than as a string, so the three chips
  // pressed by hand in any order light the tile the same way clicking the tile
  // does — the tile reports the cut being shown, not the click that caused it.
  const isRealStaysCut =
    billedFilter === 'ALL' &&
    statuses.length === REAL_STAY_STATUSES.length &&
    REAL_STAY_STATUSES.every((s) => statuses.includes(s));

  const filtersActive = Boolean(query) || !showingAll || billedFilter !== 'ALL';

  const clearFilters = () => {
    setSearch('');
    // One write, not two — see applyCut. Clearing them separately left whichever
    // cut was cleared first back in the URL, so "Clear filters" cleared one.
    applyCut({ status: 'ALL', billed: 'ALL' });
  };

  // A row opens the stay in the booking screen's own modal.
  const [fullBookingId, setFullBookingId] = useState(null);
  const openDetail = (bookingId) => setFullBookingId(bookingId);

  return (
    <div className="guest-register">
      {/* Same ID-proof modal as the booking form's "View" (Bookings.jsx). */}
      {idPreview &&
        createPortal(
          <div
            className="glass-backdrop"
            style={{ position: 'fixed', inset: 0, zIndex: 1000, display: 'flex', alignItems: 'center', justifyContent: 'center', padding: 20 }}
            onClick={closeIdPreview}
          >
            <div className="glass-panel idp" role="dialog" aria-modal="true" aria-label="ID proof" onClick={(e) => e.stopPropagation()}>
              <div className="idp__head">
                <span className="idp__avatar" aria-hidden="true">ID</span>
                <div className="idp__identity"><h3>ID proof</h3></div>
                <a className="idp__btn" href={idPreview.url} download="id-proof">Download</a>
                <button type="button" className="idp__close" onClick={closeIdPreview} aria-label="Close" title="Close">×</button>
              </div>
              <div className="idp__body">
                {idPreview.isPdf ? (
                  <iframe className="idp__frame" src={idPreview.url} title="ID proof" />
                ) : (
                  <img src={idPreview.url} alt="ID proof" style={{ maxWidth: '100%', maxHeight: '100%', margin: 'auto', objectFit: 'contain' }} />
                )}
              </div>
            </div>
          </div>,
          document.body
        )}
      {/* One control bar: the range on the left, what's being looked for on the
          right, and the status cut underneath — the three things a register is
          narrowed by, in the order they're reached for. */}
      <div className="dash-card guest-register__toolbar">
        <div className="guest-register__toolbar-top">
          <div className="guest-register__section guest-register__section--range">
              <span className="guest-register__section-icon" aria-hidden="true">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><rect x="3" y="4" width="18" height="18" rx="2" /><path d="M16 2v4M8 2v4M3 10h18" /></svg>
              </span>
            <div className="guest-register__section-body">
              <span className="guest-register__section-label">Date Range</span>
              <div className="guest-register__range">
                <input
                  id="fromDate"
                  type="date"
                  aria-label="From"
                  value={fromDate}
                  max={toDate || undefined}
                  onChange={(e) => setFromDate(e.target.value)}
                />
                <span className="guest-register__range-dash" aria-hidden="true">
                  –
                </span>
                <input
                  id="toDate"
                  type="date"
                  aria-label="To"
                  value={toDate}
                  min={fromDate || undefined}
                  onChange={(e) => setToDate(e.target.value)}
                />
              </div>
            </div>
            <div className="guest-register__presets">
              {RANGE_PRESETS.map((p) => (
                <button
                  key={p.key}
                  type="button"
                  className="guest-register__preset"
                  aria-pressed={activePreset?.key === p.key}
                  onClick={() => applyPreset(p)}
                >
                  {p.label}
                </button>
              ))}
            </div>
          </div>

          <div className="guest-register__section guest-register__section--search">
              <span className="guest-register__section-icon" aria-hidden="true">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><circle cx="9" cy="8" r="3.5" /><path d="M2.5 20a6.5 6.5 0 0 1 13 0M16 4.6a3.5 3.5 0 0 1 0 6.8M18 14.2a6.5 6.5 0 0 1 3.5 5.8" /></svg>
              </span>
            <div className="guest-register__section-body">
          <div className="guest-register__search">
            <label htmlFor="search" className="guest-register__section-label">Find a guest</label>
            <div className="guest-register__search-box">
              <svg
                className="guest-register__search-icon"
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
                id="search"
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                placeholder="Type a name, room number, phone or bill number"
              />
              {search && (
                <button
                  type="button"
                  className="guest-register__search-clear"
                  onClick={() => setSearch('')}
                  aria-label="Clear search"
                >
                  ×
                </button>
              )}
            </div>
          </div>
            </div>
          </div>
        </div>

        <div className="guest-register__toolbar-bottom">

          {/* Several cuts can be on at once, so the chips are checkboxes rather
              than a one-of-many choice, and the group is named as one. All is
              still the odd one out — it clears rather than joins — but it reads
              as another box in the same set, which is what it looks like. */}
          <div
            className="guest-register__status-filters"
            role="group"
            aria-label="Filter by status — pick as many as you need"
          >
            {statusFilters.map((s) => {
              // ALL counts stays only, not drafts — it is the whole of the list
              // the other status chips cut up, and a parked form is not in it.
              const count = s.key === 'ALL' ? allCount : statusCounts[s.key];
              const on = isStatusOn(s.key);
              return (
                <button
                  key={s.key}
                  type="button"
                  className={`guest-register__status-chip${
                    // Dimmed only once the rows are in — before that a count of
                    // zero means "not loaded", not "none of these".
                    bookings && s.swatch && !count ? ' guest-register__status-chip--empty' : ''
                  }`}
                  // Checked, not pressed: a set of chips several of which can be
                  // on at once is a set of checkboxes, and aria-pressed would
                  // have a screen reader announce each one as an independent
                  // button rather than as one of a group of cuts.
                  role="checkbox"
                  aria-checked={on}
                  aria-pressed={on}
                  onClick={() => toggleStatus(s.key)}
                >
                  {/* Decorative: the chip says its status in words beside it,
                      so the dot repeats rather than adds, and a screen reader
                      reading it out would only be noise. */}
                  {s.swatch && (
                    <i
                      aria-hidden="true"
                      className={`guest-register__status-swatch guest-register__status-swatch--${s.swatch}`}
                    />
                  )}
                  {s.label}
                  {bookings && <span className="guest-register__status-count">{count || 0}</span>}
                </button>
              );
            })}
          </div>

          {/* The billing cut, kept visible in the same row as the statuses so a
              cut arriving from the summary strip or from a link is something
              the desk can see and undo — a filter applied by a tile above and
              shown nowhere is a list that has silently gone short.

              Only two chips, and only while one is on: an unfiltered register
              needs no "Billed / Not billed" pair sitting permanently beside the
              statuses, and the tiles are how the cut is normally reached. */}
          {billedFilter !== 'ALL' && (
            <div
              className="guest-register__status-filters"
              role="group"
              aria-label="Filter by billing"
            >
              <button
                type="button"
                className="guest-register__status-chip"
                aria-pressed="true"
                onClick={() => setBilledParam('ALL')}
                title="Stop filtering by whether a bill was raised"
              >
                {billedFilter === 'YES' ? 'Billed' : 'Not billed'}
                <span className="guest-register__status-count" aria-hidden="true">
                  ×
                </span>
              </button>
            </div>
          )}

          {/* One way back to the full list, so a desk that has narrowed the
              register three times over never has to undo each one.

              Always in the layout, hidden rather than unmounted while there is
              nothing to clear. The toolbar is justify-content: space-between, so
              mounting a third child on the first cut would re-divide the row and
              slide the status chips left out from under the pointer that had
              just chosen one. Holding its space keeps the chips still. */}
          <button
            type="button"
            className={`guest-register__clear-filters${
              filtersActive ? '' : ' guest-register__clear-filters--idle'
            }`}
            onClick={clearFilters}
            // Inert while invisible, so it is not a tab stop and is not read
            // out as an offer to clear filters that are not applied.
            disabled={!filtersActive}
            aria-hidden={!filtersActive}
          >
            Clear filters
          </button>
        </div>

        {!validRange && (
          <p className="guest-register__hint guest-register__hint--warn">
            The “To” date is before the “From” date — pick a later day, or use one of the shortcuts above.
          </p>
        )}
      </div>

      {/* What the range came to, before the rows are read one by one. Not while
          the drafts cut is showing: every tile here totals stays — guests booked
          in, money billed — and a parked form has none of it, so the strip would
          read as four zeroes against rows that are plainly there.

          Every tile is also the way into the rows behind it. A number on a
          dashboard invites the question "which ones?", and until now the only
          answer was to work out which chips reproduced the tile and press them
          — so the tile applies that cut itself and the list below is the
          answer. Stays and Guests both count every stay but the cancelled ones,
          so that is the cut they hand over — the list that comes back is the
          rows the figure was made of, which is the only thing a total on a tile
          can honestly promise. */}
      {!error && bookings && showStats && (
        <div className="guest-register__stats">
          <StatTile
            label="Stays"
            value={stats.stays}
            note={stats.cancelled > 0 ? `${stats.cancelled} cancelled` : null}
            active={isRealStaysCut}
            hint="Show the stays counted here — everything but the cancelled ones"
            onClick={() => applyCut({ status: REAL_STAY_STATUSES.join(','), billed: 'ALL' })}
          />
          <StatTile
            label="Guests"
            value={stats.people}
            note="people booked in"
            active={isRealStaysCut}
            hint="Show the stays these guests are booked on"
            onClick={() => applyCut({ status: REAL_STAY_STATUSES.join(','), billed: 'ALL' })}
          />
          <StatTile
            label="In house"
            value={stats.inHouse}
            note="not checked out yet"
            active={statuses.length === 1 && statuses[0] === 'CHECKED_IN'}
            hint="Show only the guests currently in house"
            onClick={() => applyCut({ status: 'CHECKED_IN', billed: 'ALL' })}
          />
          {/* Filters the register to the stays a bill has been raised for, in
              place — the same way the Pending tile filters to the unbilled
              ones. It used to jump to the billing screen, which answered a
              different question than the one the tile's list-mates ask. */}
          <StatTile
            className="guest-register__stat--money"
            label="Billed"
            value={formatPrice(stats.amount)}
            note={`${stats.billedCount} ${stats.billedCount === 1 ? 'bill' : 'bills'} issued`}
            active={billedFilter === 'YES'}
            hint="Show only the stays a bill has been raised for"
            onClick={() => applyCut({ status: 'ALL', billed: 'YES' })}
          />

          {/* Only when there is something left to bill — an empty pending tile
              is a column of zero the desk has to read past every time. */}
          {stats.pending > 0 && (
            <StatTile
              className="guest-register__stat--pending"
              label="Pending"
              value={formatPrice(stats.pending)}
              note={`${stats.pendingCount} ${stats.pendingCount === 1 ? 'stay' : 'stays'} not billed yet`}
              active={billedFilter === 'NO'}
              hint="Show only the stays still to be billed"
              onClick={() => {
                applyCut({ status: 'ALL', billed: 'NO' });
              }}
            />
          )}
        </div>
      )}

      {/* Something went wrong is only half the message — the other half is the
          button that tries it again, so nobody has to reload the dashboard. */}
      {error && (
        <div className="dash-card">
          <div className="dash-state guest-register__empty">
            <p className="guest-register__empty-title">The register didn&apos;t load</p>
            <p>{error}</p>
            <div className="guest-register__empty-actions">
              <button type="button" className="btn-secondary" onClick={load} disabled={loading}>
                {loading ? 'Trying again…' : 'Try again'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Rows in outline while they load, so the page keeps its shape instead
          of collapsing to one line and jumping when the register arrives. */}
      {!error && validRange && !bookings && (
        <div className="dash-card">
          <div className="guest-register__skeleton" aria-hidden="true">
            {[0, 1, 2, 3, 4].map((i) => (
              <div className="guest-register__skeleton-row" key={i}>
                <span className="guest-register__skeleton-bar guest-register__skeleton-bar--wide" />
                <span className="guest-register__skeleton-bar" />
                <span className="guest-register__skeleton-bar guest-register__skeleton-bar--short" />
              </div>
            ))}
          </div>
          <PageLoader inline label="Loading the register" />
        </div>
      )}

      {/* Every empty state ends in the thing to do next, not just the news that
          there's nothing here. */}
      {!error && bookings && filtered.length === 0 && filteredDrafts.length === 0 && (
        <div className="dash-card">
          <div className="dash-state guest-register__empty">
            <span className="guest-register__empty-icon" aria-hidden="true">
              <svg
                width="26"
                height="26"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="1.6"
                strokeLinecap="round"
                strokeLinejoin="round"
              >
                <path d="M4 4h13l3 3v13H4z" />
                <path d="M8 10h8M8 14h5" />
              </svg>
            </span>
            <p className="guest-register__empty-title">
              {query
                ? `No guest matching “${search.trim()}”`
                : draftsOnly
                  ? 'Nothing parked right now'
                  : !showingAll
                    ? (statuses.length === 1 ? 'No stays with this status' : 'No stays with any of these statuses')
                    : 'No guests in these dates'}
            </p>
            <p>
              {/* Drafts aren't filed under the date range, so widening it would
                  do nothing — the only thing that can be wrong here is the
                  search. */}
              {draftsOnly
                ? query
                  ? 'Try a different spelling — drafts are found by guest name or room.'
                  : 'A booking form saved before it was finished will show up here.'
                : filtersActive
                  ? 'Try a different spelling, or widen the dates.'
                  : 'Nothing was recorded between these dates. Pick a wider range to look further back.'}
            </p>
            <div className="guest-register__empty-actions">
              {query && (
                <button type="button" className="btn-secondary" onClick={() => setSearch('')}>
                  Clear search
                </button>
              )}
              {!showingAll && (
                <button type="button" className="btn-secondary" onClick={() => setStatusParam('ALL')}>
                  Show all statuses
                </button>
              )}
              {billedFilter !== 'ALL' && (
                <button type="button" className="btn-secondary" onClick={() => setBilledParam('ALL')}>
                  {/* Named for the cut being lifted, not for the one in force —
                      the button says what pressing it gets you. */}
                  Show billed and unbilled
                </button>
              )}
              {activePreset?.key !== 'month' && (
                <button
                  type="button"
                  className="btn-secondary"
                  onClick={() => applyPreset(RANGE_PRESETS.find((p) => p.key === 'month'))}
                >
                  Look at this month
                </button>
              )}
            </div>
          </div>
        </div>
      )}

      {!error && bookings && (filtered.length > 0 || filteredDrafts.length > 0) && (
        <div className="dash-card">
          {/* The head stays put while the rows scroll — a register is read a
              long way down, and a column of bare timestamps is unreadable once
              its heading has scrolled off. */}
          <div className="dash-table-scroll guest-register__table-scroll">
            <table className="dash-table guest-register__table">
              <thead>
                <tr>
                  {/* Each heading is the control that sorts its own column —
                      the place a hand already goes when a register needs
                      reordering, rather than a separate menu naming the
                      columns a second time.

                      aria-sort is on the cell rather than the button so a
                      screen reader announces the order as a property of the
                      column, which is what it is. */}
                  {Object.entries(SORT_COLUMNS).map(([key, col]) => (
                    <th
                      key={key}
                      className={key === 'amount' ? 'guest-register__col-amount' : undefined}
                      aria-sort={
                        sortKey === key ? (sortDir === 'asc' ? 'ascending' : 'descending') : 'none'
                      }
                    >
                      <button type="button" className="asset-table__sort-btn" onClick={() => toggleSort(key)}>
                        {col.label}
                        <span className="asset-table__sort-icon" aria-hidden="true">
                          {sortKey === key ? (sortDir === 'desc' ? '▼' : '▲') : '⇅'}
                        </span>
                      </button>
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {sorted.map((b) => {
                  // Why this row is in the results when the name on it is not
                  // what was typed. Without it a co-guest hit reads as the
                  // search having gone wrong.
                  const matchedCoGuest = query
                    ? (b.coGuestNames || []).find((n) => n.toLowerCase().includes(query))
                    : null;
                  const cameIn = splitStamp(b.actualCheckInAt);
                  const left = splitStamp(b.actualCheckOutAt);
                  const nights = nightsBetween(b.checkInDate, b.checkOutDate);
                  return (
                    <tr
                      key={b.id}
                      className={`guest-register__row${
                        b.status === 'CHECKED_IN' ? ' guest-register__row--in-house' : ''
                      }`}
                      style={{ cursor: 'pointer' }}
                      tabIndex={0}
                      aria-label={`View details for ${b.guestName}`}
                      onClick={() => openDetail(b.id)}
                      onKeyDown={(e) => e.key === 'Enter' && e.target === e.currentTarget && openDetail(b.id)}
                    >
                      <td>
                        <span className="guest-register__bill-no">{b.bookingNumber || '—'}</span>
                      </td>
                      <td>
                        <div className="guest-register__cell-main">{b.roomNumbers || b.roomNumber}</div>
                        <div className="guest-register__cell-sub">{b.categoryName}</div>
                      </td>
                      <td>
                        {b.invoiceNumber ? (
                          <span className="guest-register__bill-no">{b.invoiceNumber}</span>
                        ) : (
                          <span className="guest-register__muted">Not billed</span>
                        )}
                      </td>
                      <td>
                        <div className="guest-register__cell-main">
                          {b.guestName} <OtaBadge booking={b} />
                          {b.externalBookingId && <span className="guest-register__muted"> {b.externalBookingId}</span>}
                          {/* The register's other half: whether a scan was
                              actually taken, not just which document was named. */}
                          {b.hasIdProofDocument && (
                            <button
                              type="button"
                              className="guest-register__id-tag"
                              title={`View ${b.idProofType || 'ID'} proof`}
                              aria-label={`View ID proof for ${b.guestName}`}
                              style={{ cursor: 'pointer', border: 0 }}
                              onClick={async (e) => {
                                // The row behind opens the stay.
                                e.stopPropagation();
                                try {
                                  const file = await apiGetBlob(`/bookings/${b.id}/id-proof`, { token });
                                  setIdPreview({ url: URL.createObjectURL(file), isPdf: file.type === 'application/pdf' });
                                } catch (err) {
                                  window.alert(err instanceof ApiError ? err.message : 'Could not open the ID proof.');
                                }
                              }}
                            >
                              ID
                            </button>
                          )}
                        </div>
                        <div className="guest-register__cell-sub">
                          {b.guestPhone || 'No phone'}
                          {b.numGuests > 1 ? ` · ${b.numGuests} people` : ''}
                        </div>
                        {b.guestAddress && <div className="guest-register__cell-sub">{b.guestAddress}</div>}
                        {matchedCoGuest && !b.guestName.toLowerCase().includes(query) && (
                          <div className="guest-register__cell-match">
                            with {matchedCoGuest}
                          </div>
                        )}
                      </td>
                      <td>
                        {cameIn ? (
                          <>
                            <div className="guest-register__cell-main">{cameIn.date}</div>
                            <div className="guest-register__cell-sub">{cameIn.time}</div>
                          </>
                        ) : (
                          <>
                            <div className="guest-register__cell-main guest-register__muted">Not arrived</div>
                            <div className="guest-register__cell-sub">Due {formatDateShort(b.checkInDate)}</div>
                          </>
                        )}
                      </td>
                      <td>
                        {left ? (
                          <>
                            <div className="guest-register__cell-main">{left.date}</div>
                            <div className="guest-register__cell-sub">{left.time}</div>
                          </>
                        ) : (
                          <>
                            <div className="guest-register__cell-main guest-register__muted">
                              {b.actualCheckInAt ? 'Still staying' : '—'}
                            </div>
                            <div className="guest-register__cell-sub">
                              Due {formatDateShort(b.checkOutDate)} · {nights}{' '}
                              {nights === 1 ? 'night' : 'nights'}
                            </div>
                          </>
                        )}
                      </td>
                      <td className="guest-register__col-amount">
                        <span className="guest-register__amount">{formatPrice(b.billAmount)}</span>
                      </td>
                      <td>
                        {/* Worded as the filter chips above the list are, so the
                            cut a desk asked for and the rows it got back say the
                            same thing — "Reserved" filtered, "Reserved" in the
                            column. */}
                        <span className={`badge ${STATUS_BADGE[b.status] || 'badge--off'}`}>
                          {STAY_STATUS_CHIP_LABEL[b.status]}
                        </span>
                      </td>
                    </tr>
                  );
                })}

                {/* A parked form, in the same eight columns. Most of them are
                    facts a draft doesn't have yet — it has no bill, nobody has
                    arrived or left, and there is no amount until a room and
                    dates are settled — so they read as dashes rather than being
                    filled with guesses. What a draft does carry is who it is
                    for, which room was being considered, and the nights it
                    named, and those sit where the eye already looks for them. */}
                {sortedDrafts.map((d) => {
                  // Only a draft the form can restore opens.
                  const open = onOpenDraft && d.form?.adults?.length ? () => onOpenDraft(d.id) : undefined;
                  return (
                  <tr
                    key={`draft-${d.id}`}
                    className="guest-register__row guest-register__row--draft"
                    style={open && { cursor: 'pointer' }}
                    tabIndex={open ? 0 : undefined}
                    onClick={open}
                    onKeyDown={(e) => e.key === 'Enter' && open?.()}
                  >
                    <td>
                      <span className="guest-register__muted">—</span>
                    </td>
                    <td>
                      {d.roomNumber ? (
                        <>
                          <div className="guest-register__cell-main">{d.roomNumber}</div>
                          <div className="guest-register__cell-sub">{d.categoryName}</div>
                        </>
                      ) : (
                        <div className="guest-register__cell-main guest-register__muted">No room</div>
                      )}
                    </td>
                    <td>
                      <span className="guest-register__muted">—</span>
                    </td>
                    <td>
                      <div className="guest-register__cell-main">
                        {d.guestName || <span className="guest-register__muted">Unnamed guest</span>}
                      </div>
                      <div className="guest-register__cell-sub">
                        {d.createdByName ? `Started by ${d.createdByName}` : 'Started at this desk'}
                      </div>
                    </td>
                    {/* The nights the form named, in the two date columns they
                        would eventually become — a draft has no arrival, only an
                        intention, so they are labelled as planned. */}
                    <td>
                      {d.checkInDate ? (
                        <>
                          <div className="guest-register__cell-main">{formatDateShort(d.checkInDate)}</div>
                          <div className="guest-register__cell-sub">planned</div>
                        </>
                      ) : (
                        <span className="guest-register__muted">—</span>
                      )}
                    </td>
                    <td>
                      {d.checkOutDate ? (
                        <>
                          <div className="guest-register__cell-main">{formatDateShort(d.checkOutDate)}</div>
                          <div className="guest-register__cell-sub">planned</div>
                        </>
                      ) : (
                        <span className="guest-register__muted">—</span>
                      )}
                    </td>
                    <td className="guest-register__col-amount">
                      <span className="guest-register__muted">—</span>
                    </td>
                    <td>
                      <span className="badge guest-register__status-badge--draft">Draft</span>
                      {!open && <div className="guest-register__cell-sub">Saved {formatDateTime(d.updatedAt)}</div>}
                    </td>
                  </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* The same Stay Details modal the tape chart opens, with every action. */}
      {fullBookingId && (
        <Bookings
          key={fullBookingId}
          modalOnly
          openBookingId={fullBookingId}
          onBillStay={onBillStay}
          onModalClose={() => {
            setFullBookingId(null);
            load();
          }}
        />
      )}
    </div>
  );
}
