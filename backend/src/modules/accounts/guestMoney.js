// Money still to move between the property and a guest after a bill exists:
// a refund on a voided or reduced bill, an advance bigger than the bill, or an
// extra amount on a bill that went up. Each payment is its own dated entry; the
// bill's original payments are never altered.
const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const { istDate } = require('../reports/sales');
const books = require('./books');

function round2(n) {
  return Math.round(n * 100) / 100;
}

// What the property holds beyond what the bill is worth. Positive: owed back to
// the guest. Negative: the guest still owes it. A voided bill is worth nothing,
// and its credit was cancelled with it.
function heldForGuest({ voided, total, advance = 0, collected = 0, credit = 0, paidOut = 0, paidIn = 0 }) {
  const taken = Number(advance) + Number(collected) + Number(paidIn) + (voided ? 0 : Number(credit));
  return round2(taken - Number(paidOut) - (voided ? 0 : Number(total)));
}

const PAID = (column, direction) => `(SELECT ISNULL(SUM(g.amount), 0) FROM dbo.acc_guest_payments g
  WHERE g.${column} = x.id AND g.lodge_id = @lodgeId AND g.direction = '${direction}')`;

async function openBills(lodgeId, only = {}) {
  const pool = await getPool();
  const request = pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('invoiceId', sql.BigInt, only.invoiceId ?? null)
    .input('barBillId', sql.BigInt, only.barBillId ?? null);
  const result = await request.query(`
    SELECT * FROM (
      SELECT 'INVOICE' AS kind, x.id, CAST(x.invoice_number AS NVARCHAR(40)) AS doc_no, ${istDate('x.created_at')} AS bill_day,
             COALESCE(b.guest_name, eb.organiser_name, x.customer_name) AS party,
             CASE WHEN x.status = 'VOID' THEN 1 ELSE 0 END AS voided, x.total_amount AS total,
             -- What the guest paid an online platform is in advance_paid so the bill
             -- balances, but the lodge never held it: it counts as covered while the
             -- bill stands and is not owed back to the guest if the bill is voided.
             x.advance_paid - ISNULL(b.ota_prepaid_amount, 0) AS advance, x.balance_collected AS collected,
             ISNULL(x.credit_amount, 0) + ISNULL(b.ota_prepaid_amount, 0) AS credit,
             ${PAID('invoice_id', 'OUT')} AS paid_out, ${PAID('invoice_id', 'IN')} AS paid_in
      FROM dbo.invoices x
      LEFT JOIN dbo.bookings b ON b.id = x.booking_id
      LEFT JOIN dbo.event_bookings eb ON eb.id = x.event_booking_id
      WHERE x.lodge_id = @lodgeId AND x.track_balance = 1
        AND @barBillId IS NULL AND (@invoiceId IS NULL OR x.id = @invoiceId)
      UNION ALL
      SELECT 'BAR', x.id, CONCAT('BAR-', x.bill_seq), x.bill_date, x.customer_name, 1, x.total, 0,
             (SELECT ISNULL(SUM(p.amount), 0) FROM dbo.bar_bill_payments p WHERE p.bill_id = x.id), 0,
             ${PAID('bar_bill_id', 'OUT')}, ${PAID('bar_bill_id', 'IN')}
      FROM dbo.bar_bills x
      WHERE x.lodge_id = @lodgeId AND x.voided_at IS NOT NULL
        AND @invoiceId IS NULL AND (@barBillId IS NULL OR x.id = @barBillId)
    ) t
    WHERE ABS(t.advance + t.collected + t.paid_in - t.paid_out
              + CASE WHEN t.voided = 1 THEN 0 ELSE t.credit - t.total END) >= 0.01
    ORDER BY t.bill_day, t.id
  `);
  return result.recordset.map((r) => {
    const held = heldForGuest({
      voided: !!r.voided, total: r.total, advance: r.advance, collected: r.collected,
      credit: r.credit, paidOut: r.paid_out, paidIn: r.paid_in,
    });
    return {
      kind: r.kind,
      id: Number(r.id),
      billNumber: r.doc_no,
      date: books.dayOf(r.bill_day),
      party: r.party ?? null,
      voided: !!r.voided,
      // OUT: pay it back to the guest. IN: collect it from them.
      direction: held > 0 ? 'OUT' : 'IN',
      amount: Math.abs(held),
    };
  });
}

async function recordPayment(lodgeId, userId, input) {
  await books.assertOpen(lodgeId, input.date);
  const only = input.kind === 'BAR' ? { barBillId: input.billId } : { invoiceId: input.billId };
  const [open] = await openBills(lodgeId, only);
  if (!open) throw new ApiError('Nothing is owed either way on this bill.', 409);
  if (input.amount > open.amount + 0.005) {
    throw new ApiError(`Only ₹${open.amount.toFixed(2)} is outstanding on this bill.`, 400, 'amount');
  }
  if (input.date < open.date) throw new ApiError('The payment cannot be dated before the bill.', 400, 'date');
  const pool = await getPool();
  await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('invoiceId', sql.BigInt, input.kind === 'BAR' ? null : input.billId)
    .input('barBillId', sql.BigInt, input.kind === 'BAR' ? input.billId : null)
    // The direction comes from the books, never from the caller.
    .input('direction', sql.NVarChar, open.direction)
    .input('amount', sql.Decimal(12, 2), input.amount)
    .input('method', sql.NVarChar, input.paymentMethod)
    .input('reference', sql.NVarChar, input.referenceNumber || null)
    .input('date', sql.Date, input.date)
    .input('note', sql.NVarChar, input.note || null)
    .input('userId', sql.BigInt, userId ?? null)
    .query(`
      INSERT INTO dbo.acc_guest_payments (lodge_id, invoice_id, bar_bill_id, direction, amount, method, reference, pay_date, note, created_by)
      VALUES (@lodgeId, @invoiceId, @barBillId, @direction, @amount, @method, @reference, @date, @note, @userId)
    `);
  return { direction: open.direction, remaining: round2(open.amount - input.amount) };
}

module.exports = { heldForGuest, openBills, recordPayment };
