const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const { splitAcross } = require('../reports/reports.service');
const logic = require('./accounts.logic');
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

async function manualVouchers(pool, lodgeId, range, types, includeCancelled) {
  const result = await rangeRequest(pool, lodgeId, range).query(`
    SELECT id, voucher_type, voucher_no, voucher_date, category, party_name, description,
           amount, tax_amount, payment_method, reference, status
    FROM dbo.acc_manual_vouchers
    WHERE lodge_id = @lodgeId AND voucher_date BETWEEN @fromDate AND @toDate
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
      SELECT i.id, i.invoice_number, i.created_at, i.booking_id, i.event_booking_id, i.credit_amount,
             i.room_subtotal, i.cgst_amount, i.sgst_amount, i.round_off, i.total_amount,
             i.discount_amount, i.food_discount_amount, i.bar_discount_amount,
             i.food_subtotal, i.food_cgst_amount, i.food_sgst_amount,
             i.service_subtotal, i.service_cgst_amount, i.service_sgst_amount,
             i.bar_subtotal, i.bar_food_subtotal, i.bar_food_tax_amount,
             COALESCE(b.guest_name, eb.organiser_name, i.customer_name) AS party,
             (SELECT STRING_AGG(CAST(fo.order_number AS NVARCHAR(10)), ', ')
                FROM dbo.food_orders fo WHERE fo.invoice_id = i.id) AS order_numbers
      FROM dbo.invoices i
      LEFT JOIN dbo.bookings b ON b.id = i.booking_id
      LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
      WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
        AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
      ORDER BY i.created_at ASC
    `),
    rangeRequest(pool, lodgeId, range).query(`
      SELECT id, bill_seq, bill_date, tax_amount, food_tax_amount, total, customer_name, credit_amount
      FROM dbo.bar_bills
      WHERE lodge_id = @lodgeId AND bill_date BETWEEN @fromDate AND @toDate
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
            AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
        UNION
        SELECT i.id, i.balance_payment_method
          FROM dbo.invoices i
          WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED' AND i.balance_collected > 0
            AND i.balance_payment_method IS NOT NULL
            AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
        UNION
        SELECT i.id, ar.payment_method
          FROM dbo.invoices i
          JOIN dbo.advance_receipts ar ON ar.lodge_id = i.lodge_id AND ar.status = 'ISSUED'
           AND ((i.booking_id IS NOT NULL AND ar.booking_id = i.booking_id)
             OR (i.event_booking_id IS NOT NULL AND ar.event_booking_id = i.event_booking_id))
          WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
            AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
        UNION
        SELECT i.id, pl.method
          FROM dbo.invoices i
          JOIN dbo.advance_receipts ar ON ar.lodge_id = i.lodge_id AND ar.status = 'ISSUED'
           AND ((i.booking_id IS NOT NULL AND ar.booking_id = i.booking_id)
             OR (i.event_booking_id IS NOT NULL AND ar.event_booking_id = i.event_booking_id))
          JOIN dbo.payment_lines pl ON pl.advance_receipt_id = ar.id
          WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
            AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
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
  const result = await rangeRequest(pool, lodgeId, range).query(`
    SELECT i.id, i.invoice_number, i.created_at, i.booking_id, i.event_booking_id, i.credit_amount,
           i.room_subtotal, i.cgst_amount, i.sgst_amount, i.round_off, i.total_amount,
           i.discount_amount, i.food_discount_amount, i.bar_discount_amount,
           i.food_subtotal, i.food_cgst_amount, i.food_sgst_amount,
           i.service_subtotal, i.service_cgst_amount, i.service_sgst_amount,
           COALESCE(b.guest_name, eb.organiser_name, i.customer_name) AS party
    FROM dbo.invoices i
    LEFT JOIN dbo.bookings b ON b.id = i.booking_id
    LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
    WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
      AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
    ORDER BY i.created_at ASC
  `);
  let entries = result.recordset.flatMap(logic.streamEntries).filter((e) => logic.matchesQuery(e, query.q));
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

async function expensesLedger(lodgeId, query) {
  const range = resolveRange(query);
  const pool = await getPool();
  const result = await rangeRequest(pool, lodgeId, range).query(`
    SELECT e.id, e.title, e.description, e.amount, e.payment_method, e.payment_status, e.amount_paid,
           e.expense_date, e.category_id, ec.name AS category_name, v.name AS vendor_name
    FROM dbo.expenses e
    JOIN dbo.expense_categories ec ON ec.id = e.category_id
    LEFT JOIN dbo.vendors v ON v.id = e.vendor_id
    WHERE e.lodge_id = @lodgeId AND e.expense_date BETWEEN @fromDate AND @toDate
    ORDER BY e.expense_date ASC, e.id ASC
  `);
  let entries = result.recordset.map((r) => ({
    date: logic.toIsoDate(r.expense_date),
    docNo: `EXP-${r.id}`,
    party: r.vendor_name ?? null,
    description: r.title,
    category: r.category_name,
    categoryId: Number(r.category_id),
    amount: Number(r.amount),
    paid: paidOf(r),
    paymentStatus: r.payment_status,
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
  ] = await Promise.all([
    q(`SELECT ar.id, ar.receipt_number, ar.created_at, ar.amount_received, ar.payment_method, ar.payment_reference,
              ar.event_booking_id, COALESCE(b.guest_name, eb.organiser_name) AS party
       FROM dbo.advance_receipts ar
       LEFT JOIN dbo.bookings b ON b.id = ar.booking_id
       LEFT JOIN dbo.event_bookings eb ON eb.id = ar.event_booking_id
       WHERE ar.lodge_id = @lodgeId AND ar.status = 'ISSUED'
         AND CAST(ar.created_at AS DATE) BETWEEN @fromDate AND @toDate
       ORDER BY ar.created_at ASC`),
    q(`SELECT pl.advance_receipt_id AS parent_id, pl.method, pl.amount, pl.reference
       FROM dbo.payment_lines pl
       JOIN dbo.advance_receipts ar ON ar.id = pl.advance_receipt_id
       WHERE ar.lodge_id = @lodgeId AND ar.status = 'ISSUED'
         AND CAST(ar.created_at AS DATE) BETWEEN @fromDate AND @toDate
       ORDER BY pl.id`),
    q(`SELECT i.id, i.invoice_number, i.created_at, i.balance_collected, i.balance_payment_method,
              i.booking_id, i.event_booking_id, COALESCE(b.guest_name, eb.organiser_name, i.customer_name) AS party
       FROM dbo.invoices i
       LEFT JOIN dbo.bookings b ON b.id = i.booking_id
       LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
       WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED' AND i.balance_collected > 0
         AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
       ORDER BY i.created_at ASC`),
    q(`SELECT pl.invoice_id AS parent_id, pl.method, pl.amount, pl.reference
       FROM dbo.payment_lines pl
       JOIN dbo.invoices i ON i.id = pl.invoice_id
       WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED' AND i.balance_collected > 0
         AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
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
         AND CAST(cr.received_at AS DATE) BETWEEN @fromDate AND @toDate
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
         AND CAST(b.cancelled_at AS DATE) BETWEEN @fromDate AND @toDate`),
    q(`SELECT eb.id, eb.organiser_name AS party, eb.refund_amount, eb.refund_payment_method, eb.cancelled_at
       FROM dbo.event_bookings eb
       WHERE eb.lodge_id = @lodgeId AND eb.status = 'CANCELLED' AND eb.refund_amount > 0
         AND CAST(eb.cancelled_at AS DATE) BETWEEN @fromDate AND @toDate`),
    manualVouchers(pool, lodgeId, range, ['SALE', 'RECEIPT', 'PAYMENT'], includeCancelled),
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

  const invLines = linesByParent(invoiceLines.recordset);
  for (const r of invoices.recordset) {
    const source = r.event_booking_id ? 'EVENT' : r.booking_id ? 'ROOM' : 'RESTAURANT';
    split(r.balance_collected, invLines.get(String(r.id)), r.balance_payment_method, (p, ref) =>
      logic.moneyEntry({
        date: r.created_at, docNo: r.invoice_number, party: r.party,
        description: `Bill payment · ${r.invoice_number}`,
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

  for (const r of [...incomeReceipts.recordset, ...incomeNoReceipts.recordset]) {
    if (!(Number(r.amount) > 0)) continue;
    entries.push(
      logic.moneyEntry({
        date: r.received_date, docNo: null, party: r.party, description: r.title,
        category: r.category_name, source: 'OTHER_INCOME', direction: 'IN',
        amount: r.amount, mode: r.payment_method, reference: r.reference_number, sourceType: 'INCOME', sourceId: r.id,
      })
    );
  }

  for (const r of [...expensePayments.recordset, ...expensesNoPayments.recordset]) {
    if (!(Number(r.amount) > 0)) continue;
    entries.push(
      logic.moneyEntry({
        date: r.paid_date, docNo: null, party: r.party, description: r.title,
        category: r.category_name, source: 'EXPENSE', direction: 'OUT',
        amount: r.amount, mode: r.payment_method, reference: r.reference_number, sourceType: 'EXPENSE', sourceId: r.id,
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

  for (const v of manual) entries.push(...logic.manualMoneyEntries(v));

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
  const pool = await getPool();
  const result = await bindVoucher(pool.request(), input)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .query(`
      UPDATE dbo.acc_manual_vouchers
      SET voucher_date = @date, category = @category, party_name = @partyName, description = @description,
          amount = @amount, tax_amount = @taxAmount, payment_method = @method, reference = @reference,
          updated_at = SYSDATETIMEOFFSET()
      OUTPUT inserted.*
      WHERE lodge_id = @lodgeId AND id = @id AND status = 'ACTIVE'
    `);
  if (result.recordset.length === 0) throw new ApiError('Voucher not found.', 404);
  return mapVoucher(result.recordset[0]);
}

async function cancelVoucher(lodgeId, id, reason) {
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

module.exports = {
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
