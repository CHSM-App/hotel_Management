// Small helpers every Accounts screen shares: ISO dates, the quick date ranges
// and the ledger query string. The /accounts endpoints take plain ISO dates
// (from, to) and a handful of optional filters.

const pad = (n) => String(n).padStart(2, '0');

// Local calendar date as yyyy-mm-dd (toISOString would shift it to UTC).
export const isoDate = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;

// Money in, money out, money waiting — one colour class each across Accounts.
export const TONE = { in: 'acc-tone--in', out: 'acc-tone--out', wait: 'acc-tone--wait' };

export const todayIso = () => isoDate(new Date());

export const RANGE_PRESETS = ['Today', 'Yesterday', 'Last 7 days', 'This month', 'Last month'];

export function presetRange(name, now = new Date()) {
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  const day = (offset) => new Date(today.getFullYear(), today.getMonth(), today.getDate() + offset);
  switch (name) {
    case 'Today':
      return { from: isoDate(today), to: isoDate(today) };
    case 'Yesterday':
      return { from: isoDate(day(-1)), to: isoDate(day(-1)) };
    case 'Last 7 days':
      return { from: isoDate(day(-6)), to: isoDate(today) };
    case 'Next month':
      return {
        from: isoDate(new Date(today.getFullYear(), today.getMonth() + 1, 1)),
        to: isoDate(new Date(today.getFullYear(), today.getMonth() + 2, 0)),
      };
    case 'Last month':
      return {
        from: isoDate(new Date(today.getFullYear(), today.getMonth() - 1, 1)),
        to: isoDate(new Date(today.getFullYear(), today.getMonth(), 0)),
      };
    case 'This month':
    default:
      return {
        from: isoDate(new Date(today.getFullYear(), today.getMonth(), 1)),
        to: isoDate(new Date(today.getFullYear(), today.getMonth() + 1, 0)),
      };
  }
}

// Dates a report passed on when one of its figures opened this page (?rfrom, ?rto).
export function handedRange() {
  const params = new URLSearchParams(window.location.search);
  const from = params.get('rfrom');
  const to = params.get('rto');
  return /^\d{4}-\d{2}-\d{2}$/.test(from || '') && /^\d{4}-\d{2}-\d{2}$/.test(to || '') && from <= to ? { preset: 'Custom', from, to } : null;
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

// "4 Dec 2026"
export function formatDay(iso) {
  if (!iso) return '';
  const [y, m, d] = String(iso).slice(0, 10).split('-').map(Number);
  if (!y || !m || !d) return String(iso);
  return `${d} ${MONTHS[m - 1]} ${y}`;
}

// "Fri, 4 Dec 2026"
export function formatDayLong(iso) {
  const [y, m, d] = String(iso).slice(0, 10).split('-').map(Number);
  if (!y || !m || !d) return String(iso);
  return `${WEEKDAYS[new Date(y, m - 1, d).getDay()]}, ${formatDay(iso)}`;
}

// "1 Dec – 4 Dec 2026", or one date when the range is a single day.
export function formatRange(from, to) {
  if (!from || !to) return '';
  if (from === to) return formatDay(from);
  const sameYear = from.slice(0, 4) === to.slice(0, 4);
  const start = formatDay(from);
  return `${sameYear ? start.replace(/ \d{4}$/, '') : start} – ${formatDay(to)}`;
}

// Query string for GET /accounts/{kind}. Empty filters are left out so the
// server sees exactly what the screen is narrowing by.
export function ledgerPath(kind, { from, to, q, category, categoryId, source, mode, direction, status, includeCancelled }) {
  const params = new URLSearchParams({ from, to });
  if (q) params.set('q', q);
  if (category) params.set('category', category);
  if (categoryId != null && categoryId !== '') params.set('categoryId', String(categoryId));
  if (source) params.set('source', source);
  if (mode) params.set('mode', mode);
  if (direction) params.set('direction', direction);
  if (status) params.set('status', status);
  if (includeCancelled) params.set('includeCancelled', 'true');
  return `/accounts/${kind}?${params.toString()}`;
}

// What a ledger's category / source key reads as.
export const CATEGORY_LABEL = {
  ROOM: 'Room',
  EVENT: 'Event',
  RESTAURANT: 'Restaurant',
  BAR: 'Bar',
  // The sales and GST books use OTHER for the other-services section.
  OTHER: 'Other services',
  OTHER_INCOME: 'Other income',
  CREDIT: 'Credit recovery',
  EXPENSE: 'Expenses',
  REFUND: 'Refunds',
  MANUAL: 'Manual',
};

export const categoryLabel = (key) => CATEGORY_LABEL[key] || key || '';

// "Not recorded" is what the money ledger calls a payment with no mode.
export const modeLabel = (labels, mode) => (mode ? labels[mode] || mode : '');
