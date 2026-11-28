// Pure helpers for the Accounts ledgers: no database, so every rule here is
// unit-tested. The service runs the SQL and hands rows to these.

const { billFigures } = require('../reports/reports.service');

const MODES = ['CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER', 'WALLET', 'OTHER'];
const SALE_CATEGORIES = ['ROOM', 'EVENT', 'RESTAURANT', 'BAR', 'OTHER'];

function round2(n) {
  return Math.round(n * 100) / 100;
}

// A SQL DATE or DATETIMEOFFSET arrives as a Date (or an ISO string); a ledger
// day is the calendar date it carries, the same CAST(... AS DATE) the existing
// reports use.
function toIsoDate(d) {
  if (d == null) return null;
  if (typeof d === 'string') return d.slice(0, 10);
  return d.toISOString().slice(0, 10);
}

function normalizeMode(method) {
  return MODES.includes(method) ? method : 'UNRECORDED';
}

// ---------------------------------------------------------------------------
// Sales
// ---------------------------------------------------------------------------

// One invoice becomes one entry per supply it carries, so a stay bill with
// room, food and bar shows each under its own category and the category
// totals tie to the GST summary (same billFigures arithmetic). An event
// bill's room/food/service columns are all the function, so they all go to
// EVENT; its bar part stays BAR.
function streamEntries(row) {
  const f = billFigures(row);
  const isEvent = !!row.event_booking_id;
  const hasBooking = !!row.booking_id;
  const base = {
    date: toIsoDate(row.created_at),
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
  const orders = row.order_numbers ? `Order ${row.order_numbers}` : null;
  const streams = [
    {
      category: isEvent ? 'EVENT' : hasBooking ? 'ROOM' : 'OTHER',
      description: isEvent ? 'Event venue and catering' : hasBooking ? 'Room stay' : 'Room charges',
      taxable: f.roomTaxable,
      cgst: f.roomCgst,
      sgst: f.roomSgst,
    },
    {
      category: isEvent ? 'EVENT' : 'RESTAURANT',
      description: isEvent ? 'Event food' : orders ? `Restaurant · ${orders}` : 'Restaurant',
      taxable: f.foodTaxable,
      cgst: f.foodCgst,
      sgst: f.foodSgst,
    },
    {
      category: isEvent ? 'EVENT' : 'OTHER',
      description: 'Other services',
      taxable: f.serviceTaxable,
      cgst: f.serviceCgst,
      sgst: f.serviceSgst,
    },
    {
      category: 'BAR',
      description: 'Bar',
      taxable: f.barTaxable,
      cgst: f.barCgst,
      sgst: f.barSgst,
    },
  ];
  return streams
    .map((s) => {
      const tax = round2(s.cgst + s.sgst);
      return {
        ...base,
        category: s.category,
        description: s.description,
        taxable: s.taxable,
        cgst: s.cgst,
        sgst: s.sgst,
        tax,
        amount: round2(s.taxable + tax),
      };
    })
    .filter((e) => e.amount > 0);
}

// A counter bar bill: total is what was billed, tax what it states.
function barBillEntry(row) {
  const tax = round2(Number(row.tax_amount ?? 0) + Number(row.food_tax_amount ?? 0));
  const amount = Number(row.total);
  return {
    date: toIsoDate(row.bill_date),
    docNo: `Bar #${row.bill_seq}`,
    party: row.customer_name ?? null,
    category: 'BAR',
    description: 'Bar counter bill',
    taxable: round2(amount - tax),
    cgst: 0,
    sgst: 0,
    tax,
    amount,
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
    onCredit: v.payment_method == null,
    status: v.status,
    mode: v.payment_method ?? null,
    modes: v.payment_method ? [v.payment_method] : [],
  };
}

// ---------------------------------------------------------------------------
// Money in / out
// ---------------------------------------------------------------------------

function moneyEntry({ date, docNo, party, description, category, source, direction, amount, mode, reference, sourceType, sourceId }) {
  return {
    date: toIsoDate(date),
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

function manualMoneyEntries(v) {
  const common = {
    date: toIsoDate(v.voucher_date),
    docNo: v.voucher_no,
    party: v.party_name ?? null,
    amount: Number(v.amount),
    mode: normalizeMode(v.payment_method),
    reference: v.reference ?? null,
    sourceType: 'MANUAL',
    sourceId: Number(v.id),
    voucherId: Number(v.id),
    isManual: true,
    status: v.status,
  };
  if (v.voucher_type === 'SALE') {
    // A sale left on credit moved no money; the ledger shows it once, under Sales.
    if (v.payment_method == null) return [];
    return [{ ...common, direction: 'IN', source: v.category, category: v.category, description: v.description ?? 'Manual sale' }];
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
  const t = { count: 0, amount: 0, taxable: 0, tax: 0 };
  for (const e of entries.filter(counts)) {
    t.count += 1;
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
  const t = { count: 0, taxable: 0, cgst: 0, sgst: 0, tax: 0, amount: 0 };
  for (const e of entries) {
    t.count += 1;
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

// Manual-voucher numbers: MV-S-0001, MV-R-0001, MV-P-0001.
const VOUCHER_PREFIX = { SALE: 'MV-S', RECEIPT: 'MV-R', PAYMENT: 'MV-P' };
function voucherNumber(type, n) {
  return `${VOUCHER_PREFIX[type]}-${String(n).padStart(4, '0')}`;
}

module.exports = {
  MODES,
  SALE_CATEGORIES,
  round2,
  toIsoDate,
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
