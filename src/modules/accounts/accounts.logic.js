// Pure helpers for the Accounts ledgers: no database, so every rule here is
// unit-tested. The service runs the SQL and hands rows to these.

const { invoiceLines, barBillFigures } = require('../reports/sales');

const MODES = ['CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER', 'WALLET', 'OTHER'];
const SALE_CATEGORIES = ['ROOM', 'EVENT', 'RESTAURANT', 'BAR', 'OTHER'];

function round2(n) {
  return Math.round(n * 100) / 100;
}

// A SQL DATE or DATETIMEOFFSET arrives as a Date (or an ISO string); a ledger
// day is the calendar date it carries.
function toIsoDate(d) {
  if (d == null) return null;
  if (typeof d === 'string') return d.slice(0, 10);
  return d.toISOString().slice(0, 10);
}

// The India calendar day of a moment. A plain SQL DATE (midnight UTC) stays on
// its own day.
function istDay(d) {
  if (d == null || typeof d === 'string') return toIsoDate(d);
  return new Date(d.getTime() + 5.5 * 3600 * 1000).toISOString().slice(0, 10);
}

function normalizeMode(method) {
  return MODES.includes(method) ? method : 'UNRECORDED';
}

// ---------------------------------------------------------------------------
// Sales
// ---------------------------------------------------------------------------

// One invoice becomes one entry per section it sold (see reports/sales.js, the
// same split the GST report, P&L and Analytics use). `taxable` is GST supplies
// only; liquor and drinks are in `nonGst`, so amount = taxable + tax + nonGst.
const SECTION_DESCRIPTION = {
  ROOM: 'Room stay',
  RESTAURANT: 'Restaurant',
  BAR: 'Bar',
  EVENT: 'Event venue, food and services',
  OTHER: 'Other services',
};

function streamEntries(row) {
  const base = {
    date: toIsoDate(row.bill_day ?? row.created_at),
    docNo: row.invoice_number,
    party: row.party ?? null,
    reference: null,
    sourceType: 'INVOICE',
    sourceId: Number(row.id),
    isManual: false,
    onCredit: Number(row.credit_amount ?? 0) > 0,
    // How the bill was settled: advance + balance tenders, in any mix.
    modes: row.modes ?? [],
    status: 'ACTIVE',
  };
  // A bill's round off is not part of any section; it rides on the bill's first
  // line so the rows add up to exactly what the bills say:
  // taxable + nonGst + tax + roundOff = amount.
  const roundOff = Number(row.round_off ?? 0);
  // A bill raised on the non-GST side. Whether it belongs in a return is the
  // accountant's call, so it is reported apart as well as in the totals.
  const nonGstBill = row.billing_side === 'NON_GST';
  return invoiceLines(row).map((l, index) => ({
    ...base,
    category: l.stream,
    description:
      l.stream === 'RESTAURANT' && row.order_numbers
        ? `Restaurant · Order ${row.order_numbers}`
        : SECTION_DESCRIPTION[l.stream],
    taxable: l.taxable,
    cgst: l.cgst,
    sgst: l.sgst,
    tax: round2(l.cgst + l.sgst),
    nonGst: l.nonGst,
    roundOff: index === 0 ? roundOff : 0,
    nonGstBillValue: nonGstBill ? l.taxable : 0,
    amount: round2(l.billed + (index === 0 ? roundOff : 0)),
  }));
}

// A counter bar bill: GST on its dishes, drinks outside GST.
function barBillEntry(row) {
  const bar = barBillFigures(row);
  return {
    date: toIsoDate(row.bill_date),
    docNo: `Bar #${row.bill_seq}`,
    party: row.customer_name ?? null,
    category: 'BAR',
    description: 'Bar counter bill',
    taxable: bar.taxable,
    cgst: bar.cgst,
    sgst: bar.sgst,
    tax: round2(bar.cgst + bar.sgst),
    nonGst: bar.nonGst,
    roundOff: 0,
    nonGstBillValue: 0,
    amount: bar.total,
    reference: null,
    sourceType: 'BAR_BILL',
    sourceId: Number(row.id),
    isManual: false,
    onCredit: Number(row.credit_amount ?? 0) > 0,
    modes: row.modes ?? [],
    status: 'ACTIVE',
  };
}

function manualSaleEntry(v) {
  const tax = Number(v.tax_amount ?? 0);
  const amount = Number(v.amount);
  return {
    date: toIsoDate(v.voucher_date),
    docNo: v.voucher_no,
    party: v.party_name ?? null,
    category: v.category,
    description: v.description ?? 'Manual sale',
    taxable: round2(amount - tax),
    cgst: 0,
    sgst: 0,
    tax,
    amount,
    reference: v.reference ?? null,
    sourceType: 'MANUAL',
    sourceId: Number(v.id),
    voucherId: Number(v.id),
    isManual: true,
    // Still owed: left on credit and nothing received since.
    onCredit: v.payment_method == null && v.paid_date == null,
    status: v.status,
    mode: v.payment_method ?? v.paid_method ?? null,
    modes: v.payment_method ? [v.payment_method] : v.paid_method ? [v.paid_method] : [],
    nonGst: 0,
    roundOff: 0,
    nonGstBillValue: 0,
  };
}

// ---------------------------------------------------------------------------
// Money in / out
// ---------------------------------------------------------------------------

function moneyEntry({ date, docNo, party, description, category, source, direction, amount, mode, reference, sourceType, sourceId }) {
  return {
    date: istDay(date),
    docNo: docNo ?? null,
    party: party ?? null,
    description: description ?? null,
    category,
    source,
    direction,
    amount: round2(Number(amount)),
    mode: normalizeMode(mode),
    reference: reference ?? null,
    sourceType,
    sourceId: sourceId == null ? null : Number(sourceId),
    isManual: false,
    status: 'ACTIVE',
  };
}

// A sale voucher moves money when it was paid: at the sale (payment_method) or
// later (paid_date). `range` keeps only the movements inside the dates asked for.
function manualMoneyEntries(v, range = null) {
  const paidLater = v.voucher_type === 'SALE' && v.payment_method == null && v.paid_date != null;
  const movedOn = toIsoDate(paidLater ? v.paid_date : v.voucher_date);
  if (range && (movedOn < range.from || movedOn > range.to)) return [];
  const common = {
    date: movedOn,
    docNo: v.voucher_no,
    party: v.party_name ?? null,
    amount: Number(v.amount),
    mode: normalizeMode(paidLater ? v.paid_method : v.payment_method),
    reference: (paidLater ? v.paid_reference : v.reference) ?? null,
    sourceType: 'MANUAL',
    sourceId: Number(v.id),
    voucherId: Number(v.id),
    isManual: true,
    status: v.status,
  };
  if (v.voucher_type === 'SALE') {
    // A sale left on credit moved no money; the ledger shows it once, under Sales.
    if (v.payment_method == null && !paidLater) return [];
    return [{
      ...common, direction: 'IN', source: v.category, category: v.category,
      description: paidLater ? `Payment for credit sale ${v.voucher_no}` : v.description ?? 'Manual sale',
    }];
  }
  const incoming = v.voucher_type === 'RECEIPT';
  return [
    {
      ...common,
      direction: incoming ? 'IN' : 'OUT',
      source: 'MANUAL',
      category: v.category,
      description: v.description ?? (incoming ? 'Manual receipt' : 'Manual payment'),
    },
  ];
}

// ---------------------------------------------------------------------------
// Grouping and totals
// ---------------------------------------------------------------------------

// Cancelled manual vouchers stay visible (when asked for) but never count.
const counts = (e) => e.status !== 'CANCELLED';

function salesTotals(entries) {
  const t = { count: 0, amount: 0, taxable: 0, tax: 0, nonGst: 0, roundOff: 0 };
  for (const e of entries.filter(counts)) {
    t.count += 1;
    t.nonGst = round2(t.nonGst + (e.nonGst ?? 0));
    t.roundOff = round2(t.roundOff + (e.roundOff ?? 0));
    t.amount = round2(t.amount + e.amount);
    t.taxable = round2(t.taxable + e.taxable);
    t.tax = round2(t.tax + e.tax);
  }
  return t;
}

function moneyTotals(entries) {
  const t = { count: 0, in: 0, out: 0, net: 0 };
  for (const e of entries.filter(counts)) {
    t.count += 1;
    if (e.direction === 'IN') t.in = round2(t.in + e.amount);
    else t.out = round2(t.out + e.amount);
  }
  t.net = round2(t.in - t.out);
  return t;
}

function expenseTotals(entries) {
  const t = { count: 0, amount: 0, paid: 0, due: 0 };
  for (const e of entries) {
    t.count += 1;
    t.amount = round2(t.amount + e.amount);
    t.paid = round2(t.paid + e.paid);
    t.due = round2(t.due + (e.amount - e.paid));
  }
  return t;
}

function gstTotals(entries) {
  const t = { count: 0, taxable: 0, cgst: 0, sgst: 0, tax: 0, nonGst: 0, roundOff: 0, nonGstBillValue: 0, amount: 0 };
  for (const e of entries) {
    t.count += 1;
    t.nonGst = round2(t.nonGst + (e.nonGst ?? 0));
    t.roundOff = round2(t.roundOff + (e.roundOff ?? 0));
    t.nonGstBillValue = round2(t.nonGstBillValue + (e.nonGstBillValue ?? 0));
    t.taxable = round2(t.taxable + e.taxable);
    t.cgst = round2(t.cgst + e.cgst);
    t.sgst = round2(t.sgst + e.sgst);
    t.tax = round2(t.tax + e.tax);
    t.amount = round2(t.amount + e.amount);
  }
  return t;
}

// Newest day first, entries inside a day in the order given.
function groupByDay(entries, totalsFn) {
  const byDate = new Map();
  for (const e of entries) {
    const list = byDate.get(e.date) ?? [];
    list.push(e);
    byDate.set(e.date, list);
  }
  return [...byDate.keys()]
    .sort((a, b) => (a < b ? 1 : a > b ? -1 : 0))
    .map((date) => ({ date, entries: byDate.get(date), totals: totalsFn(byDate.get(date)) }));
}

// Per-category totals so the screen can show chips with their counts.
function byCategory(entries, amountOf = (e) => e.amount) {
  const map = new Map();
  for (const e of entries.filter(counts)) {
    const cur = map.get(e.category) ?? { key: e.category, count: 0, amount: 0 };
    cur.count += 1;
    cur.amount = round2(cur.amount + amountOf(e));
    map.set(e.category, cur);
  }
  return [...map.values()].sort((a, b) => b.amount - a.amount);
}

function matchesQuery(entry, q) {
  if (!q) return true;
  const needle = q.toLowerCase();
  return [entry.party, entry.docNo, entry.description, entry.reference, entry.category]
    .some((v) => v != null && String(v).toLowerCase().includes(needle));
}

// Categories that belong somewhere else in the books, by voucher type.
const BLOCKED_CATEGORY = {
  RECEIPT: {
    'customer payment': 'Record customer payments under Credit. For a manual credit sale, open it and use Receive payment.',
  },
  PAYMENT: {
    'supplier payment': 'Record the supplier bill under Expenses and pay it there, so it is counted once and reaches Profit & Loss.',
  },
};
const blockedCategory = (type, category) => BLOCKED_CATEGORY[type]?.[String(category ?? '').toLowerCase()] ?? null;

// What an edit may not do. Once a voucher has moved money, its amount, date and
// way of paying are history: a mistake is cancelled (with a reason) and entered
// again, so both stay on record.
function voucherEditProblem(existing, input) {
  const moved = existing.type !== 'SALE' || existing.paymentMethod != null || existing.paidDate != null;
  if (moved) {
    if (Number(input.amount) !== Number(existing.amount)) {
      return { field: 'amount', message: 'Money has already moved on this voucher. Cancel it and enter it again to change the amount.' };
    }
    if (input.date !== existing.date) {
      return { field: 'date', message: 'Money has already moved on this voucher. Cancel it and enter it again to change the date.' };
    }
    if ((input.paymentMethod ?? null) !== (existing.paymentMethod ?? null)) {
      return { field: 'paymentMethod', message: 'Money has already moved on this voucher. Cancel it and enter it again to change how it was paid.' };
    }
  }
  const blocked = blockedCategory(existing.type, input.category);
  if (blocked && String(input.category).toLowerCase() !== String(existing.category).toLowerCase()) {
    return { field: 'category', message: blocked };
  }
  return null;
}

// Manual-voucher numbers: MV-S-0001, MV-R-0001, MV-P-0001.
const VOUCHER_PREFIX = { SALE: 'MV-S', RECEIPT: 'MV-R', PAYMENT: 'MV-P' };
function voucherNumber(type, n) {
  return `${VOUCHER_PREFIX[type]}-${String(n).padStart(4, '0')}`;
}

module.exports = {
  blockedCategory,
  voucherEditProblem,
  MODES,
  SALE_CATEGORIES,
  round2,
  toIsoDate,
  istDay,
  normalizeMode,
  streamEntries,
  barBillEntry,
  manualSaleEntry,
  moneyEntry,
  manualMoneyEntries,
  salesTotals,
  moneyTotals,
  expenseTotals,
  gstTotals,
  groupByDay,
  byCategory,
  matchesQuery,
  voucherNumber,
};
