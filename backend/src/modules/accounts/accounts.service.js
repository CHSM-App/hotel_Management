const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const { splitAcross } = require('../reports/reports.service');
const { INVOICE_COLUMNS, istDate, splitSettlements } = require('../reports/sales');
const logic = require('./accounts.logic');
const books = require('./books');
const guestMoney = require('./guestMoney');
const { todayIst } = require('./accounts.schema');

// Read-only ledger views over the tables the app already writes, plus the
// manual vouchers table. Nothing here changes billing, payments, credit or
// expenses.

const MAX_DAYS = 366;

function resolveRange(query) {
  const today = todayIst();
  const to = query.to ?? today;
  const from = query.from ?? `${to.slice(0, 7)}-01`;
  if (from > to) throw new ApiError('The start date is after the end date.', 400, 'from');
  const days = (Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86400000 + 1;
  if (days > MAX_DAYS) throw new ApiError('Choose a range of a year or less.', 400, 'to');
  return { from, to };
}

function rangeRequest(pool, lodgeId, { from, to }) {
  return pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, from)
    .input('toDate', sql.Date, to);
}

function linesByParent(rows) {
  const map = new Map();
  for (const r of rows) {
    const key = String(r.parent_id);
    const list = map.get(key) ?? [];
    list.push({ method: r.method, amount: Number(r.amount), reference: r.reference });
    map.set(key, list);
  }
  return map;
}

// byPayment also brings in credit sales whose money arrived in the range.
async function manualVouchers(pool, lodgeId, range, types, includeCancelled, byPayment = false) {
  const dated = byPayment
    ? '(voucher_date BETWEEN @fromDate AND @toDate OR paid_date BETWEEN @fromDate AND @toDate)'
    : 'voucher_date BETWEEN @fromDate AND @toDate';
  const result = await rangeRequest(pool, lodgeId, range).query(`
    SELECT id, voucher_type, voucher_no, voucher_date, category, party_name, description,
           amount, tax_amount, payment_method, reference, status, paid_date, paid_method, paid_reference
    FROM dbo.acc_manual_vouchers
    WHERE lodge_id = @lodgeId AND ${dated}
      AND voucher_type IN (${types.map((t) => `'${t}'`).join(',')})
      ${includeCancelled ? '' : "AND status = 'ACTIVE'"}
    ORDER BY voucher_date ASC, id ASC
  `);
  return result.recordset;
}

function envelope(range, days, totals, categories, extra = {}) {
  return { from: range.from, to: range.to, days, totals, categories, ...extra };
}

// ---------------------------------------------------------------------------
// Sales
// ---------------------------------------------------------------------------

async function salesLedger(lodgeId, query) {
  const range = resolveRange(query);
  const pool = await getPool();

  const [invoices, barBills, manual, invoiceModes, barModes] = await Promise.all([
    rangeRequest(pool, lodgeId, range).query(`
      SELECT ${INVOICE_COLUMNS}, ${istDate('i.created_at')} AS bill_day,
             COALESCE(b.guest_name, eb.organiser_name, i.customer_name) AS party,
             (SELECT STRING_AGG(CAST(fo.order_number AS NVARCHAR(10)), ', ')
                FROM dbo.food_orders fo WHERE fo.invoice_id = i.id) AS order_numbers
      FROM dbo.invoices i
      LEFT JOIN dbo.bookings b ON b.id = i.booking_id
      LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
      WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
        AND ${istDate('i.created_at')} BETWEEN @fromDate AND @toDate
      ORDER BY i.created_at ASC
    `),
    rangeRequest(pool, lodgeId, range).query(`
      SELECT id, bill_seq, bill_date, subtotal, food_subtotal, tax_amount, food_tax_amount, total, customer_name, credit_amount
      FROM dbo.bar_bills
      WHERE lodge_id = @lodgeId AND voided_at IS NULL AND bill_date BETWEEN @fromDate AND @toDate
      ORDER BY bill_date ASC, bill_seq ASC
    `),
    manualVouchers(pool, lodgeId, range, ['SALE'], query.includeCancelled),
    // Every way an invoice was paid: its balance tenders and the advances taken
    // against its booking or event (UNION drops repeats of the same method).
    rangeRequest(pool, lodgeId, range).query(`
      SELECT x.parent_id, x.method FROM (
        SELECT pl.invoice_id AS parent_id, pl.method
          FROM dbo.payment_lines pl JOIN dbo.invoices i ON i.id = pl.invoice_id
          WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
            AND ${istDate('i.created_at')} BETWEEN @fromDate AND @toDate
        UNION
        SELECT i.id, i.balance_payment_method
          FROM dbo.invoices i
          WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED' AND i.balance_collected > 0
            AND i.balance_payment_method IS NOT NULL
            AND ${istDate('i.created_at')} BETWEEN @fromDate AND @toDate
        UNION
        SELECT i.id, ar.payment_method
          FROM dbo.invoices i
          JOIN dbo.advance_receipts ar ON ar.lodge_id = i.lodge_id AND ar.status = 'ISSUED'
           AND ((i.booking_id IS NOT NULL AND ar.booking_id = i.booking_id)
             OR (i.event_booking_id IS NOT NULL AND ar.event_booking_id = i.event_booking_id))
          WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
            AND ${istDate('i.created_at')} BETWEEN @fromDate AND @toDate
        UNION
        SELECT i.id, pl.method
          FROM dbo.invoices i
          JOIN dbo.advance_receipts ar ON ar.lodge_id = i.lodge_id AND ar.status = 'ISSUED'
           AND ((i.booking_id IS NOT NULL AND ar.booking_id = i.booking_id)
             OR (i.event_booking_id IS NOT NULL AND ar.event_booking_id = i.event_booking_id))
          JOIN dbo.payment_lines pl ON pl.advance_receipt_id = ar.id
          WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
            AND ${istDate('i.created_at')} BETWEEN @fromDate AND @toDate
      ) x
    `),
    rangeRequest(pool, lodgeId, range).query(`
      SELECT DISTINCT p.bill_id AS parent_id, p.method
      FROM dbo.bar_bill_payments p JOIN dbo.bar_bills bb ON bb.id = p.bill_id
      WHERE bb.lodge_id = @lodgeId AND bb.bill_date BETWEEN @fromDate AND @toDate
    `),
  ]);

  const modesOf = (rows) => {
    const map = new Map();
    for (const r of rows) {
      const key = String(r.parent_id);
      const list = map.get(key) ?? [];
      if (r.method && !list.includes(r.method)) list.push(r.method);
      map.set(key, list);
    }
    return map;
  };
  const invModes = modesOf(invoiceModes.recordset);
  const barModeMap = modesOf(barModes.recordset);

  let entries = [
    ...invoices.recordset.flatMap((r) => logic.streamEntries({ ...r, modes: invModes.get(String(r.id)) })),
    ...barBills.recordset.map((r) => logic.barBillEntry({ ...r, modes: barModeMap.get(String(r.id)) })),
    ...manual.map(logic.manualSaleEntry),
  ];
  entries = entries.filter((e) => logic.matchesQuery(e, query.q));
  const categories = logic.byCategory(entries);
  if (query.category) entries = entries.filter((e) => e.category === query.category);

  return envelope(
    range,
    logic.groupByDay(entries, logic.salesTotals),
    {
      all: logic.salesTotals(entries),
      app: logic.salesTotals(entries.filter((e) => !e.isManual)),
      manual: logic.salesTotals(entries.filter((e) => e.isManual)),
    },
    categories
  );
}

// ---------------------------------------------------------------------------
// GST collected: the same rows and arithmetic as the GST summary report
// (reports.service getGstSummary), shown day by day.
// ---------------------------------------------------------------------------

async function gstLedger(lodgeId, query) {
  const range = resolveRange(query);
  const pool = await getPool();
  const [result, bars] = await Promise.all([
    rangeRequest(pool, lodgeId, range).query(`
      SELECT ${INVOICE_COLUMNS}, ${istDate('i.created_at')} AS bill_day,
             COALESCE(b.guest_name, eb.organiser_name, i.customer_name) AS party
      FROM dbo.invoices i
      LEFT JOIN dbo.bookings b ON b.id = i.booking_id
      LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
      WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
        AND ${istDate('i.created_at')} BETWEEN @fromDate AND @toDate
      ORDER BY i.created_at ASC
    `),
    rangeRequest(pool, lodgeId, range).query(`
      SELECT id, bill_seq, bill_date, subtotal, food_subtotal, tax_amount, food_tax_amount, total, customer_name, credit_amount
      FROM dbo.bar_bills
      WHERE lodge_id = @lodgeId AND voided_at IS NULL AND bill_date BETWEEN @fromDate AND @toDate
      ORDER BY bill_date ASC, bill_seq ASC
    `),
  ]);
  let entries = [
    ...result.recordset.flatMap(logic.streamEntries),
    ...bars.recordset.map(logic.barBillEntry),
  ].filter((e) => logic.matchesQuery(e, query.q));
  const categories = logic.byCategory(entries, (e) => e.tax);
  if (query.category) entries = entries.filter((e) => e.category === query.category);
  return envelope(range, logic.groupByDay(entries, logic.gstTotals), { all: logic.gstTotals(entries) }, categories);
}

// ---------------------------------------------------------------------------
// Expenses: every expense row is a voucher; categories are the owner's own.
// ---------------------------------------------------------------------------

function paidOf(row) {
  if (row.payment_status === 'PAID') return Number(row.amount);
  if (row.payment_status === 'PARTIAL') return Number(row.amount_paid ?? 0);
  return 0;
}

// What had been paid by the end of the period, so a past month shows what was
// still owed then. Older rows with no payment records keep their stored status.
function paidAsOf(row) {
  if (!Number(row.payment_count)) return { paid: paidOf(row), paymentStatus: row.payment_status };
  const paid = Number(row.paid_by_end ?? 0);
  return { paid, paymentStatus: paid <= 0 ? 'PENDING' : paid + 0.005 >= Number(row.amount) ? 'PAID' : 'PARTIAL' };
}

async function expensesLedger(lodgeId, query) {
  const range = resolveRange(query);
  const pool = await getPool();
  const result = await rangeRequest(pool, lodgeId, range).query(`
    SELECT e.id, e.title, e.description, e.amount, e.payment_method, e.payment_status, e.amount_paid,
           (SELECT COUNT(*) FROM dbo.expense_payments p WHERE p.expense_id = e.id) AS payment_count,
           (SELECT SUM(p.amount) FROM dbo.expense_payments p WHERE p.expense_id = e.id AND p.paid_date <= @toDate) AS paid_by_end,
           e.expense_date, e.category_id, ec.name AS category_name, v.name AS vendor_name
    FROM dbo.expenses e
    JOIN dbo.expense_categories ec ON ec.id = e.category_id
    LEFT JOIN dbo.vendors v ON v.id = e.vendor_id
    WHERE e.lodge_id = @lodgeId AND e.expense_date BETWEEN @fromDate AND @toDate
    ORDER BY e.expense_date ASC, e.id ASC
  `);
  let entries = result.recordset.map((r) => ({
    ...paidAsOf(r),
    date: logic.toIsoDate(r.expense_date),
    docNo: `EXP-${r.id}`,
    party: r.vendor_name ?? null,
    description: r.title,
    category: r.category_name,
    categoryId: Number(r.category_id),
    amount: Number(r.amount),
    mode: logic.normalizeMode(r.payment_method),
    reference: null,
    sourceType: 'EXPENSE',
    sourceId: Number(r.id),
    isManual: false,
    status: 'ACTIVE',
  }));
  entries = entries.filter((e) => logic.matchesQuery(e, query.q));
  const categories = logic.byCategory(entries).map((c) => ({
    ...c,
    id: entries.find((e) => e.category === c.key).categoryId,
  }));
  if (query.categoryId) entries = entries.filter((e) => e.categoryId === query.categoryId);
  if (query.status) entries = entries.filter((e) => e.paymentStatus === query.status);
  return envelope(range, logic.groupByDay(entries, logic.expenseTotals), { all: logic.expenseTotals(entries) }, categories);
}

// ---------------------------------------------------------------------------
// Money in / out. Every document is counted once: payment lines only split a
// document's own total (splitAcross), never add to it.
// ---------------------------------------------------------------------------

const SIBLING_SETTLEMENTS = `rs.booking_id IN (
  SELECT s2.booking_id FROM dbo.room_settlements s2
  LEFT JOIN dbo.invoices i2 ON i2.id = s2.invoice_id
  WHERE s2.lodge_id = @lodgeId
    AND (${istDate('s2.created_at')} BETWEEN @fromDate AND @toDate
         OR ${istDate('i2.created_at')} BETWEEN @fromDate AND @toDate))`;

async function moneyEntries(pool, lodgeId, range, includeCancelled) {
  const q = (text) => rangeRequest(pool, lodgeId, range).query(text);
  const [
    advances,
    advanceLines,
    invoices,
    invoiceLines,
    barPayments,
    creditReceipts,
    incomeReceipts,
    incomeNoReceipts,
    expensePayments,
    expensesNoPayments,
    bookingRefunds,
    eventRefunds,
    manual,
    unreceipted,
    cancellationFees,
    settlements,
    settlementLines,
    guestPayments,
    repaidAdvances,
    otaPayouts,
  ] = await Promise.all([
    q(`SELECT ar.id, ar.receipt_number, ar.created_at, ar.amount_received, ar.payment_method, ar.payment_reference,
              ar.event_booking_id, COALESCE(b.guest_name, eb.organiser_name) AS party
       FROM dbo.advance_receipts ar
       LEFT JOIN dbo.bookings b ON b.id = ar.booking_id
       LEFT JOIN dbo.event_bookings eb ON eb.id = ar.event_booking_id
       WHERE ar.lodge_id = @lodgeId AND ar.status = 'ISSUED'
         AND ${istDate('ar.created_at')} BETWEEN @fromDate AND @toDate
       ORDER BY ar.created_at ASC`),
    q(`SELECT pl.advance_receipt_id AS parent_id, pl.method, pl.amount, pl.reference
       FROM dbo.payment_lines pl
       JOIN dbo.advance_receipts ar ON ar.id = pl.advance_receipt_id
       WHERE ar.lodge_id = @lodgeId AND ar.status = 'ISSUED'
         AND ${istDate('ar.created_at')} BETWEEN @fromDate AND @toDate
       ORDER BY pl.id`),
    q(`SELECT i.id, i.invoice_number, i.created_at, i.balance_collected, i.balance_payment_method, i.status,
              i.booking_id, i.event_booking_id, COALESCE(b.guest_name, eb.organiser_name, i.customer_name) AS party
       FROM dbo.invoices i
       LEFT JOIN dbo.bookings b ON b.id = i.booking_id
       LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
       WHERE i.lodge_id = @lodgeId AND (i.status = 'ISSUED' OR (i.status = 'VOID' AND i.track_balance = 1))
         AND i.balance_collected > 0
         AND ${istDate('i.created_at')} BETWEEN @fromDate AND @toDate
       ORDER BY i.created_at ASC`),
    q(`SELECT pl.invoice_id AS parent_id, pl.method, pl.amount, pl.reference
       FROM dbo.payment_lines pl
       JOIN dbo.invoices i ON i.id = pl.invoice_id
       WHERE i.lodge_id = @lodgeId AND (i.status = 'ISSUED' OR (i.status = 'VOID' AND i.track_balance = 1))
         AND i.balance_collected > 0
         AND ${istDate('i.created_at')} BETWEEN @fromDate AND @toDate
       ORDER BY pl.id`),
    q(`SELECT p.id, p.method, p.amount, p.reference, bb.id AS bill_id, bb.bill_seq, bb.bill_date, bb.customer_name
       FROM dbo.bar_bill_payments p
       JOIN dbo.bar_bills bb ON bb.id = p.bill_id
       WHERE bb.lodge_id = @lodgeId AND bb.bill_date BETWEEN @fromDate AND @toDate
       ORDER BY bb.bill_date ASC, p.id ASC`),
    q(`SELECT cr.id, cr.receipt_number, cr.amount, cr.method, cr.reference, cr.received_at, cp.name AS party
       FROM dbo.credit_receipts cr
       JOIN dbo.credit_parties cp ON cp.id = cr.party_id
       WHERE cr.lodge_id = @lodgeId AND cr.status = 'ACTIVE'
         AND ${istDate('cr.received_at')} BETWEEN @fromDate AND @toDate
       ORDER BY cr.received_at ASC`),
    q(`SELECT ir.id, ir.amount, ir.payment_method, ir.reference_number, ir.received_date,
              ie.title, ic.name AS category_name, v.name AS party
       FROM dbo.income_receipts ir
       JOIN dbo.income_entries ie ON ie.id = ir.income_id
       JOIN dbo.income_categories ic ON ic.id = ie.category_id
       LEFT JOIN dbo.vendors v ON v.id = ie.payer_id
       WHERE ie.lodge_id = @lodgeId AND ir.received_date BETWEEN @fromDate AND @toDate
       ORDER BY ir.received_date ASC, ir.id ASC`),
    // Income logged as received but with no receipt rows (older entries): one line from the entry itself.
    q(`SELECT ie.id, ie.title, ie.payment_method, ie.income_date AS received_date, ic.name AS category_name, v.name AS party,
              CASE ie.payment_status WHEN 'PAID' THEN ie.amount ELSE COALESCE(ie.amount_received, 0) END AS amount
       FROM dbo.income_entries ie
       JOIN dbo.income_categories ic ON ic.id = ie.category_id
       LEFT JOIN dbo.vendors v ON v.id = ie.payer_id
       WHERE ie.lodge_id = @lodgeId AND ie.income_date BETWEEN @fromDate AND @toDate
         AND NOT EXISTS (SELECT 1 FROM dbo.income_receipts r WHERE r.income_id = ie.id)
         AND ie.payment_status <> 'PENDING'
       ORDER BY ie.income_date ASC, ie.id ASC`),
    q(`SELECT ep.id, ep.amount, ep.payment_method, ep.reference_number, ep.paid_date,
              e.title, ec.name AS category_name, v.name AS party
       FROM dbo.expense_payments ep
       JOIN dbo.expenses e ON e.id = ep.expense_id
       JOIN dbo.expense_categories ec ON ec.id = e.category_id
       LEFT JOIN dbo.vendors v ON v.id = e.vendor_id
       WHERE e.lodge_id = @lodgeId AND ep.paid_date BETWEEN @fromDate AND @toDate
       ORDER BY ep.paid_date ASC, ep.id ASC`),
    q(`SELECT e.id, e.title, e.payment_method, e.expense_date AS paid_date, ec.name AS category_name, v.name AS party,
              CASE e.payment_status WHEN 'PAID' THEN e.amount ELSE COALESCE(e.amount_paid, 0) END AS amount
       FROM dbo.expenses e
       JOIN dbo.expense_categories ec ON ec.id = e.category_id
       LEFT JOIN dbo.vendors v ON v.id = e.vendor_id
       WHERE e.lodge_id = @lodgeId AND e.expense_date BETWEEN @fromDate AND @toDate
         AND NOT EXISTS (SELECT 1 FROM dbo.expense_payments p WHERE p.expense_id = e.id)
         AND e.payment_status <> 'PENDING'
       ORDER BY e.expense_date ASC, e.id ASC`),
    q(`SELECT b.id, b.guest_name AS party, b.refund_amount, b.refund_payment_method, b.cancelled_at
       FROM dbo.bookings b
       WHERE b.lodge_id = @lodgeId AND b.status = 'CANCELLED' AND b.refund_amount > 0
         AND ${istDate('b.cancelled_at')} BETWEEN @fromDate AND @toDate`),
    q(`SELECT eb.id, eb.organiser_name AS party, eb.refund_amount, eb.refund_payment_method, eb.cancelled_at
       FROM dbo.event_bookings eb
       WHERE eb.lodge_id = @lodgeId AND eb.status = 'CANCELLED' AND eb.refund_amount > 0
         AND ${istDate('eb.cancelled_at')} BETWEEN @fromDate AND @toDate`),
    manualVouchers(pool, lodgeId, range, ['SALE', 'RECEIPT', 'PAYMENT'], includeCancelled, true),
    // Advance money no receipt covers, dated by the booking.
    q(`SELECT b.id, b.guest_name AS party, b.created_at, b.advance_payment_method,
              b.advance_amount - ISNULL(r.total, 0) AS amount
       FROM dbo.bookings b
       OUTER APPLY (SELECT SUM(amount_received) AS total FROM dbo.advance_receipts
                    WHERE booking_id = b.id AND status = 'ISSUED') r
       WHERE b.lodge_id = @lodgeId AND b.advance_amount > ISNULL(r.total, 0)
         AND ${istDate('b.created_at')} BETWEEN @fromDate AND @toDate`),
    // A fee paid at cancellation by a guest who had paid no advance.
    q(`SELECT b.id, b.guest_name AS party, b.cancellation_charge AS amount, b.cancellation_charge_payment_method AS method,
              b.cancelled_at
       FROM dbo.bookings b
       WHERE b.lodge_id = @lodgeId AND b.status = 'CANCELLED' AND b.cancellation_charge > 0
         AND ISNULL(b.advance_amount, 0) = 0
         AND ${istDate('b.cancelled_at')} BETWEEN @fromDate AND @toDate`),
    // Rooms paid for at their own checkout (and their siblings, so the payment
    // lines moved onto the final bill can be handed back in order).
    q(`SELECT rs.id, rs.collected, rs.invoice_id, rs.created_at, b.guest_name AS party,
              CASE WHEN ${istDate('rs.created_at')} BETWEEN @fromDate AND @toDate THEN 1 ELSE 0 END AS in_period
       FROM dbo.room_settlements rs
       JOIN dbo.bookings b ON b.id = rs.booking_id
       WHERE rs.lodge_id = @lodgeId AND rs.collected > 0 AND ${SIBLING_SETTLEMENTS}
       ORDER BY rs.id`),
    q(`SELECT DISTINCT pl.id, pl.method, pl.amount, pl.reference, pl.invoice_id, pl.room_settlement_id
       FROM dbo.room_settlements rs
       JOIN dbo.payment_lines pl
         ON pl.room_settlement_id = rs.id OR (rs.invoice_id IS NOT NULL AND pl.invoice_id = rs.invoice_id)
       WHERE rs.lodge_id = @lodgeId AND pl.lodge_id = @lodgeId AND ${SIBLING_SETTLEMENTS}
       ORDER BY pl.id`),
    q(`SELECT g.id, g.direction, g.amount, g.method, g.reference, g.pay_date,
              COALESCE(CAST(i.invoice_number AS NVARCHAR(40)), CONCAT('BAR-', bb.bill_seq)) AS bill_no,
              COALESCE(b.guest_name, eb.organiser_name, i.customer_name, bb.customer_name) AS party
       FROM dbo.acc_guest_payments g
       LEFT JOIN dbo.invoices i ON i.id = g.invoice_id
       LEFT JOIN dbo.bookings b ON b.id = i.booking_id
       LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
       LEFT JOIN dbo.bar_bills bb ON bb.id = g.bar_bill_id
       WHERE g.lodge_id = @lodgeId AND g.pay_date BETWEEN @fromDate AND @toDate
       ORDER BY g.pay_date ASC, g.id ASC`),
    q(`SELECT a.id, a.settled_amount AS amount, a.settled_method AS method, a.settled_date, e.name AS party
       FROM dbo.acc_salary_advances a
       JOIN dbo.acc_employees e ON e.id = a.employee_id
       WHERE a.lodge_id = @lodgeId AND a.settled_kind = 'REPAID' AND a.settled_date BETWEEN @fromDate AND @toDate`),
    q(`SELECT b.id, b.guest_name AS party, b.channel, b.external_booking_id, b.ota_payout_amount AS amount,
              b.ota_payout_method AS method, b.ota_payout_reference AS reference, b.ota_payout_date
       FROM dbo.bookings b
       WHERE b.lodge_id = @lodgeId AND b.ota_payout_date BETWEEN @fromDate AND @toDate
       ORDER BY b.ota_payout_date ASC, b.id ASC`),
  ]);

  const entries = [];
  const split = (amount, lines, fallbackMethod, build) => {
    for (const part of splitAcross(Number(amount), lines, fallbackMethod)) {
      const ref = (lines ?? []).find((l) => l.method === part.method)?.reference ?? null;
      entries.push(build(part, ref));
    }
  };

  const advLines = linesByParent(advanceLines.recordset);
  for (const r of advances.recordset) {
    const isEvent = r.event_booking_id != null;
    split(r.amount_received, advLines.get(String(r.id)), r.payment_method, (p, ref) =>
      logic.moneyEntry({
        date: r.created_at, docNo: r.receipt_number, party: r.party,
        description: isEvent ? 'Event advance' : 'Room advance',
        category: 'Advance', source: isEvent ? 'EVENT' : 'ROOM', direction: 'IN',
        amount: p.amount, mode: p.method, reference: ref ?? r.payment_reference,
        sourceType: 'ADVANCE_RECEIPT', sourceId: r.id,
      })
    );
  }

  for (const r of unreceipted.recordset) {
    entries.push(
      logic.moneyEntry({
        date: r.created_at, docNo: null, party: r.party, description: 'Room advance (no receipt)',
        category: 'Advance', source: 'ROOM', direction: 'IN', amount: r.amount,
        mode: r.advance_payment_method, reference: null, sourceType: 'BOOKING_ADVANCE', sourceId: r.id,
      })
    );
  }

  const invLines = linesByParent(invoiceLines.recordset);
  // Money taken at a room's own checkout is dated that day, and is not counted
  // again on the final bill it was later folded into.
  const settledByInvoice = new Map();
  const byBill = new Map();
  for (const s of settlements.recordset) {
    const key = s.invoice_id == null ? `open-${s.id}` : String(s.invoice_id);
    const list = byBill.get(key) ?? [];
    list.push(s);
    byBill.set(key, list);
  }
  for (const [key, list] of byBill) {
    const ids = new Set(list.map((s) => String(s.id)));
    const lines = settlementLines.recordset.filter((l) =>
      l.invoice_id != null ? String(l.invoice_id) === key : ids.has(String(l.room_settlement_id))
    );
    const split = splitSettlements(lines, list, null);
    if (!key.startsWith('open-')) {
      settledByInvoice.set(key, logic.round2(list.reduce((sum, s) => sum + Number(s.collected), 0)));
      invLines.set(key, split.remainingLines);
    }
    for (const s of split.settlements) {
      if (!s.in_period) continue;
      for (const part of s.tenders) {
        entries.push(
          logic.moneyEntry({
            date: s.created_at, docNo: null, party: s.party, description: 'Room payment at checkout',
            category: 'Bill payment', source: 'ROOM', direction: 'IN', amount: part.amount,
            mode: part.method, reference: part.reference ?? null, sourceType: 'ROOM_SETTLEMENT', sourceId: s.id,
          })
        );
      }
    }
  }

  for (const r of invoices.recordset) {
    const source = r.event_booking_id ? 'EVENT' : r.booking_id ? 'ROOM' : 'RESTAURANT';
    const onBill = logic.round2(Number(r.balance_collected) - (settledByInvoice.get(String(r.id)) ?? 0));
    split(onBill, invLines.get(String(r.id)), r.balance_payment_method, (p, ref) =>
      logic.moneyEntry({
        date: r.created_at, docNo: r.invoice_number, party: r.party,
        description: `Bill payment · ${r.invoice_number}${r.status === 'VOID' ? ' (bill later voided)' : ''}`,
        category: 'Bill payment', source, direction: 'IN',
        amount: p.amount, mode: p.method, reference: ref,
        sourceType: 'INVOICE', sourceId: r.id,
      })
    );
  }

  for (const r of barPayments.recordset) {
    entries.push(
      logic.moneyEntry({
        date: r.bill_date, docNo: `Bar #${r.bill_seq}`, party: r.customer_name,
        description: 'Bar bill payment', category: 'Bill payment', source: 'BAR', direction: 'IN',
        amount: r.amount, mode: r.method, reference: r.reference, sourceType: 'BAR_BILL', sourceId: r.bill_id,
      })
    );
  }

  for (const r of creditReceipts.recordset) {
    entries.push(
      logic.moneyEntry({
        date: r.received_at, docNo: r.receipt_number, party: r.party,
        description: 'Credit payment received', category: 'Credit recovery', source: 'CREDIT', direction: 'IN',
        amount: r.amount, mode: r.method, reference: r.reference, sourceType: 'CREDIT_RECEIPT', sourceId: r.id,
      })
    );
  }

  // A payment's row carries the payment's id, a record with none its own: the type says which.
  const incomePayments = new Set(incomeReceipts.recordset);
  const outPayments = new Set(expensePayments.recordset);
  for (const r of [...incomeReceipts.recordset, ...incomeNoReceipts.recordset]) {
    if (!(Number(r.amount) > 0)) continue;
    entries.push(
      logic.moneyEntry({
        date: r.received_date, docNo: null, party: r.party, description: r.title,
        category: r.category_name, source: 'OTHER_INCOME', direction: 'IN',
        amount: r.amount, mode: r.payment_method, reference: r.reference_number,
        sourceType: incomePayments.has(r) ? 'INCOME_RECEIPT' : 'INCOME', sourceId: r.id,
      })
    );
  }

  for (const r of [...expensePayments.recordset, ...expensesNoPayments.recordset]) {
    if (!(Number(r.amount) > 0)) continue;
    entries.push(
      logic.moneyEntry({
        date: r.paid_date, docNo: null, party: r.party, description: r.title,
        category: r.category_name, source: 'EXPENSE', direction: 'OUT',
        amount: r.amount, mode: r.payment_method, reference: r.reference_number,
        sourceType: outPayments.has(r) ? 'EXPENSE_PAYMENT' : 'EXPENSE', sourceId: r.id,
      })
    );
  }

  for (const [rows, label, type] of [
    [bookingRefunds.recordset, 'Room', 'BOOKING_REFUND'],
    [eventRefunds.recordset, 'Event', 'EVENT_REFUND'],
  ]) {
    for (const r of rows) {
      entries.push(
        logic.moneyEntry({
          date: r.cancelled_at, docNo: null, party: r.party, description: `${label} cancellation refund`,
          category: 'Refund', source: 'REFUND', direction: 'OUT',
          amount: r.refund_amount, mode: r.refund_payment_method, reference: null, sourceType: type, sourceId: r.id,
        })
      );
    }
  }

  for (const r of guestPayments.recordset) {
    const out = r.direction === 'OUT';
    entries.push(
      logic.moneyEntry({
        date: r.pay_date, docNo: r.bill_no, party: r.party,
        description: out ? `Refund on bill ${r.bill_no}` : `Collected later on bill ${r.bill_no}`,
        category: out ? 'Refund' : 'Bill payment', source: out ? 'REFUND' : 'ROOM', direction: out ? 'OUT' : 'IN',
        amount: r.amount, mode: r.method, reference: r.reference, sourceType: 'GUEST_PAYMENT', sourceId: r.id,
      })
    );
  }
  for (const r of otaPayouts.recordset) {
    entries.push(
      logic.moneyEntry({
        date: r.ota_payout_date, docNo: r.external_booking_id, party: r.party,
        description: `Payout from ${r.channel}`, category: 'OTA payout', source: 'ROOM', direction: 'IN',
        amount: r.amount, mode: r.method, reference: r.reference, sourceType: 'OTA_PAYOUT', sourceId: r.id,
      })
    );
  }
  for (const r of repaidAdvances.recordset) {
    entries.push(
      logic.moneyEntry({
        date: r.settled_date, docNo: null, party: r.party, description: 'Salary advance repaid',
        category: 'Advance repaid', source: 'EXPENSE', direction: 'IN', amount: r.amount, mode: r.method,
        reference: null, sourceType: 'ADVANCE_REPAYMENT', sourceId: r.id,
      })
    );
  }

  for (const r of cancellationFees.recordset) {
    entries.push(
      logic.moneyEntry({
        date: r.cancelled_at, docNo: null, party: r.party, description: 'Cancellation fee collected',
        category: 'Cancellation fee', source: 'ROOM', direction: 'IN', amount: r.amount,
        mode: r.method, reference: null, sourceType: 'BOOKING_CANCEL_FEE', sourceId: r.id,
      })
    );
  }

  for (const v of manual) entries.push(...logic.manualMoneyEntries(v, range));

  // Stable order within a day: documents as the queries returned them, grouped by date later.
  return entries;
}

async function moneyLedger(lodgeId, query) {
  const range = resolveRange(query);
  const pool = await getPool();
  let entries = await moneyEntries(pool, lodgeId, range, query.includeCancelled);
  entries = entries.filter((e) => logic.matchesQuery(e, query.q));
  const sources = logic.byCategory(entries.map((e) => ({ ...e, category: e.source })));
  if (query.direction) entries = entries.filter((e) => e.direction === query.direction);
  if (query.mode) entries = entries.filter((e) => e.mode === query.mode);
  if (query.source) entries = entries.filter((e) => e.source === query.source);
  return envelope(
    range,
    logic.groupByDay(entries, logic.moneyTotals),
    {
      all: logic.moneyTotals(entries),
      app: logic.moneyTotals(entries.filter((e) => !e.isManual)),
      manual: logic.moneyTotals(entries.filter((e) => e.isManual)),
    },
    sources
  );
}

// ---------------------------------------------------------------------------
// Manual vouchers
// ---------------------------------------------------------------------------

async function nextVoucherNumber(tx, lodgeId, type) {
  const bump = () =>
    new sql.Request(tx)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('type', sql.NVarChar, type)
      .query(`
        UPDATE dbo.acc_voucher_counters
        SET next_number = next_number + 1
        OUTPUT inserted.next_number - 1 AS allocated
        WHERE lodge_id = @lodgeId AND voucher_type = @type
      `);
  let res = await bump();
  if (res.recordset.length === 0) {
    // First voucher of this type for the lodge: seed the counter at 2 and use 1.
    await new sql.Request(tx)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('type', sql.NVarChar, type)
      .query(`
        IF NOT EXISTS (SELECT 1 FROM dbo.acc_voucher_counters WHERE lodge_id = @lodgeId AND voucher_type = @type)
          INSERT INTO dbo.acc_voucher_counters (lodge_id, voucher_type, next_number) VALUES (@lodgeId, @type, 1)
      `);
    res = await bump();
  }
  return Number(res.recordset[0].allocated);
}

function mapVoucher(row) {
  return {
    id: Number(row.id),
    type: row.voucher_type,
    voucherNo: row.voucher_no,
    date: logic.toIsoDate(row.voucher_date),
    category: row.category,
    partyName: row.party_name ?? '',
    description: row.description ?? '',
    amount: Number(row.amount),
    taxAmount: row.tax_amount == null ? null : Number(row.tax_amount),
    paymentMethod: row.payment_method ?? null,
    referenceNumber: row.reference ?? '',
    status: row.status,
    cancelReason: row.cancel_reason ?? null,
    paidDate: logic.toIsoDate(row.paid_date ?? null),
    paidMethod: row.paid_method ?? null,
    paidReference: row.paid_reference ?? '',
    history: row.history ? JSON.parse(row.history) : [],
  };
}

function bindVoucher(request, input) {
  return request
    .input('date', sql.Date, input.date)
    .input('category', sql.NVarChar, input.category)
    .input('partyName', sql.NVarChar, input.partyName || null)
    .input('description', sql.NVarChar, input.description || null)
    .input('amount', sql.Decimal(12, 2), input.amount)
    .input('taxAmount', sql.Decimal(12, 2), input.taxAmount ?? null)
    .input('method', sql.NVarChar, input.paymentMethod ?? null)
    .input('reference', sql.NVarChar, input.referenceNumber || null);
}

async function createVoucher(lodgeId, userId, input) {
  await books.assertOpen(lodgeId, input.date);
  const pool = await getPool();
  const tx = new sql.Transaction(pool);
  await tx.begin();
  try {
    const n = await nextVoucherNumber(tx, lodgeId, input.type);
    const result = await bindVoucher(new sql.Request(tx), input)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('userId', sql.BigInt, userId ?? null)
      .input('type', sql.NVarChar, input.type)
      .input('voucherNo', sql.NVarChar, logic.voucherNumber(input.type, n))
      .query(`
        INSERT INTO dbo.acc_manual_vouchers
          (lodge_id, voucher_type, voucher_no, voucher_date, category, party_name, description,
           amount, tax_amount, payment_method, reference, created_by)
        OUTPUT inserted.*
        VALUES (@lodgeId, @type, @voucherNo, @date, @category, @partyName, @description,
                @amount, @taxAmount, @method, @reference, @userId)
      `);
    await tx.commit();
    return mapVoucher(result.recordset[0]);
  } catch (err) {
    await tx.rollback().catch(() => {});
    throw err;
  }
}

async function getVoucher(lodgeId, id) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .query('SELECT * FROM dbo.acc_manual_vouchers WHERE lodge_id = @lodgeId AND id = @id');
  if (result.recordset.length === 0) throw new ApiError('Voucher not found.', 404);
  return mapVoucher(result.recordset[0]);
}

async function updateVoucher(lodgeId, id, input) {
  const existing = await getVoucher(lodgeId, id);
  if (existing.status !== 'ACTIVE') throw new ApiError('A cancelled voucher cannot be edited.', 409);
  if (existing.type !== input.type) throw new ApiError('A voucher cannot change its type.', 400, 'type');
  // Marking a credit sale as paid by editing it would date the money on the sale day.
  if (existing.type === 'SALE' && existing.paymentMethod == null && input.paymentMethod) {
    throw new ApiError('Use Receive payment, with the date the money came in.', 409, 'paymentMethod');
  }
  const problem = logic.voucherEditProblem(existing, input);
  if (problem) throw new ApiError(problem.message, 409, problem.field);
  await books.assertOpen(lodgeId, existing.date, existing.paidDate, input.date);
  // What the voucher said before this edit stays on record.
  const { history, ...before } = existing;
  const nextHistory = [...history, { ...before, changedAt: new Date().toISOString() }];
  const pool = await getPool();
  const result = await bindVoucher(pool.request(), input)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .input('history', sql.NVarChar(sql.MAX), JSON.stringify(nextHistory))
    .query(`
      UPDATE dbo.acc_manual_vouchers
      SET voucher_date = @date, category = @category, party_name = @partyName, description = @description,
          amount = @amount, tax_amount = @taxAmount, payment_method = @method, reference = @reference,
          history = @history, updated_at = SYSDATETIMEOFFSET()
      OUTPUT inserted.*
      WHERE lodge_id = @lodgeId AND id = @id AND status = 'ACTIVE'
    `);
  if (result.recordset.length === 0) throw new ApiError('Voucher not found.', 404);
  return mapVoucher(result.recordset[0]);
}

async function cancelVoucher(lodgeId, id, reason) {
  const existing = await getVoucher(lodgeId, id);
  // Cancelling takes it out of every day it appears on, so none may be closed.
  await books.assertOpen(lodgeId, existing.date, existing.paidDate);
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .input('reason', sql.NVarChar, reason)
    .query(`
      UPDATE dbo.acc_manual_vouchers
      SET status = 'CANCELLED', cancel_reason = @reason, cancelled_at = SYSDATETIMEOFFSET(),
          updated_at = SYSDATETIMEOFFSET()
      OUTPUT inserted.*
      WHERE lodge_id = @lodgeId AND id = @id AND status = 'ACTIVE'
    `);
  if (result.recordset.length === 0) throw new ApiError('Voucher not found or already cancelled.', 404);
  return mapVoucher(result.recordset[0]);
}

async function receiveVoucher(lodgeId, id, input) {
  const existing = await getVoucher(lodgeId, id);
  if (input.paidDate < existing.date) {
    throw new ApiError('The payment cannot be dated before the sale.', 400, 'paidDate');
  }
  await books.assertOpen(lodgeId, input.paidDate);
  const pool = await getPool();
  // The WHERE clause is the guard: two taps cannot receive the same sale twice.
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .input('paidDate', sql.Date, input.paidDate)
    .input('method', sql.NVarChar, input.paymentMethod)
    .input('reference', sql.NVarChar, input.referenceNumber || null)
    .query(`
      UPDATE dbo.acc_manual_vouchers
      SET paid_date = @paidDate, paid_method = @method, paid_reference = @reference, updated_at = SYSDATETIMEOFFSET()
      OUTPUT inserted.*
      WHERE lodge_id = @lodgeId AND id = @id AND status = 'ACTIVE' AND voucher_type = 'SALE'
        AND payment_method IS NULL AND paid_date IS NULL
    `);
  if (result.recordset.length === 0) throw new ApiError('This voucher has nothing left to receive.', 409);
  return mapVoucher(result.recordset[0]);
}

// Everything still open, whatever its date: expenses not fully paid and manual
// credit sales not yet received. (Billed credit lives in the Credit module.)
const billGroup = (items) => ({
  total: logic.round2(items.reduce((sum, b) => sum + b.amount, 0)),
  count: items.length,
  items: items.map((b) => ({
    id: b.id,
    kind: b.kind,
    date: b.date,
    party: b.party,
    description: `${b.kind === 'BAR' ? '' : 'Bill '}${b.billNumber}${b.voided ? ' (void)' : ''}`,
    due: b.amount,
  })),
});

async function dues(lodgeId) {
  const pool = await getPool();
  const request = () => pool.request().input('lodgeId', sql.BigInt, lodgeId);
  const [expenses, sales, income, salaries, bills] = await Promise.all([
    request().query(`
      SELECT e.id, e.title, e.amount, e.amount_paid, e.payment_status, e.expense_date, v.name AS party
      FROM dbo.expenses e
      LEFT JOIN dbo.vendors v ON v.id = e.vendor_id
      WHERE e.lodge_id = @lodgeId AND e.payment_status <> 'PAID'
      ORDER BY e.expense_date ASC, e.id ASC
    `),
    request().query(`
      SELECT id, voucher_no, voucher_date, party_name, description, amount
      FROM dbo.acc_manual_vouchers
      WHERE lodge_id = @lodgeId AND voucher_type = 'SALE' AND status = 'ACTIVE'
        AND payment_method IS NULL AND paid_date IS NULL
      ORDER BY voucher_date ASC, id ASC
    `),
    request().query(`
      SELECT ie.id, ie.title, ie.amount, ie.amount_received, ie.income_date, v.name AS party
      FROM dbo.income_entries ie
      LEFT JOIN dbo.vendors v ON v.id = ie.payer_id
      WHERE ie.lodge_id = @lodgeId AND ie.payment_status <> 'PAID'
      ORDER BY ie.income_date ASC, ie.id ASC
    `),
    // E6: saved salaries nobody has been paid anything of yet (a part-paid one
    // is an expense, already above).
    request().query(`
      SELECT s.id, s.net_amount, s.period, e.name
      FROM dbo.acc_salary_entries s
      JOIN dbo.acc_employees e ON e.id = s.employee_id
      WHERE s.lodge_id = @lodgeId AND s.net_amount > 0
        AND NOT EXISTS (SELECT 1 FROM dbo.expenses x WHERE x.salary_entry_id = s.id)
      ORDER BY s.period ASC
    `),
    guestMoney.openBills(lodgeId),
  ]);
  const group = (items) => ({
    total: logic.round2(items.reduce((sum, i) => sum + i.due, 0)),
    count: items.length,
    items,
  });
  return {
    payables: group([
      ...expenses.recordset
        .map((r) => ({
          id: Number(r.id),
          date: logic.toIsoDate(r.expense_date),
          party: r.party ?? null,
          description: r.title,
          due: logic.round2(Number(r.amount) - paidOf(r)),
        }))
        .filter((r) => r.due > 0),
      ...salaries.recordset.map((r) => ({
        id: Number(r.id),
        date: logic.toIsoDate(r.period),
        party: r.name,
        description: `Salary ${logic.toIsoDate(r.period).slice(0, 7)} (nothing paid yet)`,
        due: Number(r.net_amount),
      })),
    ].sort((a, b) => a.date.localeCompare(b.date))),
    incomeReceivables: group(
      income.recordset
        .map((r) => ({
          id: Number(r.id),
          date: logic.toIsoDate(r.income_date),
          party: r.party ?? null,
          description: r.title,
          due: logic.round2(Number(r.amount) - Number(r.amount_received ?? 0)),
        }))
        .filter((r) => r.due > 0)
    ),
    // Bills where money still has to move after billing.
    refundsDue: billGroup(bills.filter((b) => b.direction === 'OUT')),
    billShortfalls: billGroup(bills.filter((b) => b.direction === 'IN')),
    manualReceivables: group(
      sales.recordset.map((r) => ({
        id: Number(r.id),
        date: logic.toIsoDate(r.voucher_date),
        party: r.party_name ?? null,
        description: r.description ?? r.voucher_no,
        due: Number(r.amount),
      }))
    ),
  };
}

module.exports = {
  receiveVoucher,
  dues,
  salesLedger,
  gstLedger,
  expensesLedger,
  moneyLedger,
  createVoucher,
  getVoucher,
  updateVoucher,
  cancelVoucher,
  resolveRange,
};
