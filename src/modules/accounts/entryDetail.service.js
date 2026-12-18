// What is behind one ledger row: the stay, function, order, bill or payment it
// came from, shaped as titled sections both apps draw as they are, plus which
// full records this user may go on to open. Read-only, and every query is held
// to the caller's lodge. No guest phone, address or ID proof leaves here: the
// Accounts permission is not the Guests one.

const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const { toIsoDate, istDay } = require('./accounts.logic');

const MAY_OPEN = {
  BOOKING: ['bookings.manage'],
  EVENT: ['events.manage'],
  INVOICE: ['billing.manage', 'reports.view'],
  BAR_BILL: ['bar.bill'],
};

const LABELS = {
  CASH: 'Cash', UPI: 'UPI', CARD: 'Card', CHEQUE: 'Cheque', BANK_TRANSFER: 'Bank transfer', WALLET: 'Wallet', OTHER: 'Other',
  BOOKED: 'Booked', CHECKED_IN: 'Checked in', CHECKED_OUT: 'Checked out', CANCELLED: 'Cancelled', NO_SHOW: 'No show',
  PAID: 'Paid', PARTIAL: 'Partly paid', PENDING: 'Pending', ACTIVE: 'Active', ISSUED: 'Issued', VOID: 'Void',
  COUNTER: 'Counter', TABLE: 'Table', ROOM: 'Room',
};

// An unknown code still reads as words: TENTATIVE -> Tentative.
const word = (v) => (v ? LABELS[v] ?? v[0] + v.slice(1).toLowerCase().replace(/_/g, ' ') : null);

const text = (label, value) => ({ label, value: value == null ? '' : String(value), format: 'text' });
// A zero figure says nothing, so it is dropped with the other empty fields.
const money = (label, value) => ({ label, value: Number(value) ? Number(value) : '', format: 'money' });
const date = (label, value) => ({ label, value: toIsoDate(value) ?? '', format: 'date' });
const moment = (label, value) => ({ label, value: istDay(value) ?? '', format: 'date' });

function section(title, fields, items) {
  const shown = fields.filter((f) => f.value !== '');
  if (!shown.length && !items?.length) return null;
  return { title, fields: shown, ...(items?.length ? { items } : {}) };
}

const item = (name, qty, amount) => ({ name, qty: qty == null ? null : Number(qty), amount: Number(amount) });

// ---------------------------------------------------------------------------
// The loaders. `q(text, params)` returns rows; `lodgeId` is always bound.
// ---------------------------------------------------------------------------

async function booking(q, id) {
  const [b] = await q(
    `SELECT b.id, b.booking_number, b.guest_name, b.num_guests, b.num_children, b.status, b.check_in_date, b.check_out_date,
            b.total_price, b.advance_amount, b.source, b.channel, b.cancelled_at, b.cancel_reason, b.cancellation_charge, b.refund_amount,
            COALESCE((SELECT STRING_AGG(rr.room_number, ', ') FROM dbo.booking_rooms br JOIN dbo.rooms rr ON rr.id = br.room_id
                      WHERE br.booking_id = b.id AND br.status <> 'CANCELLED'), r.room_number) AS room_number
     FROM dbo.bookings b LEFT JOIN dbo.rooms r ON r.id = b.room_id
     WHERE b.id = @id AND b.lodge_id = @lodgeId`,
    { id }
  );
  if (!b) return null;
  const nights = Math.round((Date.parse(toIsoDate(b.check_out_date)) - Date.parse(toIsoDate(b.check_in_date))) / 86400000);
  return {
    sections: [
      section('Room booking', [
        text('Booking no.', b.booking_number),
        text('Guest', b.guest_name),
        text('Room', b.room_number),
        date('Check-in', b.check_in_date),
        date('Check-out', b.check_out_date),
        text('Nights', nights > 0 ? nights : null),
        text('Guests', b.num_guests ? `${b.num_guests}${b.num_children ? ` + ${b.num_children} children` : ''}` : null),
        text('Booked through', b.source === 'OTA' ? b.channel : null),
        text('Status', word(b.status)),
        money('Room total', b.total_price),
        money('Advance', b.advance_amount),
      ]),
      b.status === 'CANCELLED' &&
        section('Cancellation', [
          moment('Cancelled on', b.cancelled_at),
          text('Reason', b.cancel_reason),
          money('Fee kept', b.cancellation_charge),
          money('Refunded', b.refund_amount),
        ]),
    ],
    links: [{ type: 'BOOKING', id: Number(b.id), label: 'View full booking' }],
  };
}

async function eventBooking(q, id) {
  const [e] = await q(
    `SELECT e.id, e.event_number, e.title, e.event_type, e.organiser_name, e.status, e.start_at, e.end_at, e.expected_pax, e.final_pax,
            e.total_amount, e.advance_amount, e.cancelled_at, e.cancel_reason, e.cancellation_charge, e.refund_amount, v.name AS venue_name
     FROM dbo.event_bookings e LEFT JOIN dbo.event_venues v ON v.id = e.venue_id
     WHERE e.id = @id AND e.lodge_id = @lodgeId`,
    { id }
  );
  if (!e) return null;
  return {
    sections: [
      section('Event', [
        text('Event no.', e.event_number),
        text('Function', e.title || word(e.event_type)),
        text('Organiser', e.organiser_name),
        text('Venue', e.venue_name),
        moment('From', e.start_at),
        moment('To', e.end_at),
        text('People', e.final_pax ?? e.expected_pax),
        text('Status', word(e.status)),
        money('Total', e.total_amount),
        money('Advance', e.advance_amount),
      ]),
      e.status === 'CANCELLED' &&
        section('Cancellation', [
          moment('Cancelled on', e.cancelled_at),
          text('Reason', e.cancel_reason),
          money('Fee kept', e.cancellation_charge),
          money('Refunded', e.refund_amount),
        ]),
    ],
    links: [{ type: 'EVENT', id: Number(e.id), label: 'View full event' }],
  };
}

// The stay or function a payment or bill hangs off.
async function parentOf(q, row) {
  if (row.booking_id != null) return booking(q, row.booking_id);
  if (row.event_booking_id != null) return eventBooking(q, row.event_booking_id);
  return null;
}

const merge = (own, parent) => ({
  sections: [...own.sections, ...(parent?.sections ?? [])],
  links: [...own.links, ...(parent?.links ?? [])],
});

// Rows of order lines, grouped into one section per order.
function orderSections(rows, title, facts) {
  const orders = new Map();
  for (const r of rows) {
    if (!orders.has(String(r.order_id))) orders.set(String(r.order_id), []);
    orders.get(String(r.order_id)).push(r);
  }
  return [...orders.values()].map((lines) =>
    section(
      `${title} #${lines[0].order_number}`,
      facts(lines[0]),
      lines.map((l) => item(l.portion_label ? `${l.item_name} (${l.portion_label})` : l.item_name, l.quantity, l.line_total))
    )
  );
}

async function invoice(q, id) {
  const [i] = await q(
    `SELECT id, invoice_number, booking_id, event_booking_id, total_amount, status, created_at, customer_name,
            balance_collected, balance_payment_method, credit_amount
     FROM dbo.invoices WHERE id = @id AND lodge_id = @lodgeId`,
    { id }
  );
  if (!i) return null;
  const [parent, food, drinks, services, tenders, advances] = await Promise.all([
    parentOf(q, i),
    q(
      `SELECT o.id AS order_id, o.order_number, o.source, o.placed_at, o.is_parcel, t.label AS table_label, r.room_number,
              fi.item_name, fi.quantity, fi.line_total
       FROM dbo.food_orders o
       JOIN dbo.food_order_items fi ON fi.order_id = o.id
       LEFT JOIN dbo.dining_tables t ON t.id = o.table_id
       LEFT JOIN dbo.rooms r ON r.id = o.room_id
       WHERE o.lodge_id = @lodgeId AND (o.invoice_id = @id OR o.voided_invoice_id = @id) AND o.status <> 'CANCELLED'
       ORDER BY o.id, fi.id`,
      { id }
    ),
    q(
      `SELECT o.id AS order_id, o.order_number, bi.item_name, bi.size_label AS portion_label, bi.quantity, bi.line_total
       FROM dbo.bar_orders o JOIN dbo.bar_order_items bi ON bi.order_id = o.id
       WHERE o.lodge_id = @lodgeId AND o.invoice_id = @id AND bi.is_cancelled = 0
       ORDER BY o.id, bi.id`,
      { id }
    ),
    q(
      `SELECT service_name, quantity, line_total FROM dbo.service_usages
       WHERE lodge_id = @lodgeId AND (invoice_id = @id OR voided_invoice_id = @id) ORDER BY id`,
      { id }
    ),
    q(
      `SELECT pl.method, pl.amount FROM dbo.payment_lines pl
       WHERE pl.invoice_id = @id AND pl.lodge_id = @lodgeId ORDER BY pl.id`,
      { id }
    ),
    // Advances taken earlier against the same stay or function, one line per
    // method (a receipt can itself be split).
    q(
      `SELECT COALESCE(pl.method, ar.payment_method) AS method, COALESCE(pl.amount, ar.amount_received) AS amount
       FROM dbo.advance_receipts ar
       LEFT JOIN dbo.payment_lines pl ON pl.advance_receipt_id = ar.id
       WHERE ar.lodge_id = @lodgeId AND ar.status = 'ISSUED'
         AND ((ar.booking_id IS NOT NULL AND ar.booking_id = (SELECT booking_id FROM dbo.invoices WHERE id = @id))
           OR (ar.event_booking_id IS NOT NULL AND ar.event_booking_id = (SELECT event_booking_id FROM dbo.invoices WHERE id = @id)))
       ORDER BY ar.id, pl.id`,
      { id }
    ),
  ]);
  // The split of how this bill was settled: advances, balance tenders, credit.
  const balance = tenders.length
    ? tenders
    : Number(i.balance_collected) > 0 && i.balance_payment_method
      ? [{ method: i.balance_payment_method, amount: i.balance_collected }]
      : [];
  const split = [
    ...advances.map((a) => item(`Advance · ${word(a.method)}`, null, a.amount)),
    ...balance.map((b) => item(word(b.method), null, b.amount)),
    ...(Number(i.credit_amount) > 0 ? [item('On credit (unpaid)', null, i.credit_amount)] : []),
  ].filter((it) => it.amount);
  const own = {
    sections: [
      section('Bill', [
        text('Bill no.', i.invoice_number),
        moment('Billed on', i.created_at),
        text('Customer', i.customer_name),
        money('Bill total', i.total_amount),
        text('Bill status', i.status === 'ISSUED' ? null : word(i.status)),
      ]),
      // Shown only for a real split; one method is already on the row.
      split.length > 1 ? section('Paid by', [], split) : null,
    ],
    links: [{ type: 'INVOICE', id: Number(i.id), label: 'View bill' }],
  };
  const merged = merge(own, parent);
  merged.sections.push(
    ...orderSections(food, 'Restaurant order', (o) => [
      text('Served to', o.table_label ?? (o.room_number ? `Room ${o.room_number}` : o.is_parcel ? 'Parcel' : word(o.source))),
      moment('Ordered on', o.placed_at),
    ]),
    ...orderSections(drinks, 'Bar order', () => []),
    section('Other services', [], services.map((s) => item(s.service_name, s.quantity, s.line_total)))
  );
  return merged;
}

async function barBill(q, id) {
  const [b] = await q(
    `SELECT id, bill_seq, bill_date, total, customer_name, discount_amount, credit_amount, voided_at
     FROM dbo.bar_bills WHERE id = @id AND lodge_id = @lodgeId`,
    { id }
  );
  if (!b) return null;
  const [drinks, dishes, payments] = await Promise.all([
    q(
      `SELECT i.item_name, i.size_label, SUM(i.quantity) AS quantity, SUM(i.line_total) AS line_total
       FROM dbo.bar_order_items i JOIN dbo.bar_orders o ON o.id = i.order_id
       WHERE o.lodge_id = @lodgeId AND o.bill_id = @id AND i.is_cancelled = 0
       GROUP BY i.item_name, i.size_label ORDER BY i.item_name`,
      { id }
    ),
    q(
      `SELECT fi.item_name, SUM(fi.quantity) AS quantity, SUM(fi.line_total) AS line_total
       FROM dbo.food_order_items fi
       JOIN dbo.food_orders fo ON fo.id = fi.order_id
       JOIN dbo.bar_orders o ON o.id = fo.bar_order_id
       WHERE o.lodge_id = @lodgeId AND fo.lodge_id = @lodgeId AND o.bill_id = @id AND fo.status <> 'CANCELLED'
       GROUP BY fi.item_name ORDER BY fi.item_name`,
      { id }
    ),
    q(
      `SELECT p.method, p.amount FROM dbo.bar_bill_payments p JOIN dbo.bar_bills bb ON bb.id = p.bill_id
       WHERE p.bill_id = @id AND bb.lodge_id = @lodgeId ORDER BY p.id`,
      { id }
    ),
  ]);
  return {
    sections: [
      section('Bar bill', [
        text('Bill no.', `Bar #${b.bill_seq}`),
        date('Billed on', b.bill_date),
        text('Customer', b.customer_name),
        money('Discount', b.discount_amount),
        money('Bill total', b.total),
        money('Left on credit', b.credit_amount),
        text('Bill status', b.voided_at ? 'Void' : null),
      ]),
      section('Drinks', [], drinks.map((d) => item(`${d.item_name} (${d.size_label})`, d.quantity, d.line_total))),
      section('Food', [], dishes.map((d) => item(d.item_name, d.quantity, d.line_total))),
      section('Paid by', [], payments.map((p) => item(word(p.method), null, p.amount))),
    ],
    links: [{ type: 'BAR_BILL', id: Number(b.id), label: 'View bar bill' }],
  };
}

async function advanceReceipt(q, id) {
  const [r] = await q(
    `SELECT receipt_number, booking_id, event_booking_id, amount_received, stay_total, created_at, status
     FROM dbo.advance_receipts WHERE id = @id AND lodge_id = @lodgeId`,
    { id }
  );
  if (!r) return null;
  const own = {
    sections: [
      section('Advance receipt', [
        text('Receipt no.', r.receipt_number),
        moment('Received on', r.created_at),
        money('Received', r.amount_received),
        money(r.event_booking_id ? 'Function total' : 'Stay total', r.stay_total),
        text('Receipt status', r.status === 'ISSUED' ? null : word(r.status)),
      ]),
    ],
    links: [],
  };
  return merge(own, await parentOf(q, r));
}

async function roomSettlement(q, id) {
  const [s] = await q(
    `SELECT booking_id, invoice_id, room_total, late_charge, advance_applied, collected, created_at
     FROM dbo.room_settlements WHERE id = @id AND lodge_id = @lodgeId`,
    { id }
  );
  if (!s) return null;
  const own = {
    sections: [
      section('Room checkout payment', [
        moment('Paid on', s.created_at),
        money('Room charges', s.room_total),
        money('Late checkout', s.late_charge),
        money('Advance used', s.advance_applied),
        money('Collected', s.collected),
      ]),
    ],
    links: s.invoice_id != null ? [{ type: 'INVOICE', id: Number(s.invoice_id), label: 'View bill' }] : [],
  };
  return merge(own, await booking(q, s.booking_id));
}

async function guestPayment(q, id) {
  const [g] = await q(
    `SELECT invoice_id, bar_bill_id, note, pay_date, amount, direction
     FROM dbo.acc_guest_payments WHERE id = @id AND lodge_id = @lodgeId`,
    { id }
  );
  if (!g) return null;
  const own = {
    sections: [
      section(g.direction === 'OUT' ? 'Refund' : 'Later payment', [
        date('Paid on', g.pay_date),
        money('Amount', g.amount),
        text('Note', g.note),
      ]),
    ],
    links: [],
  };
  const bill = g.invoice_id != null ? await invoice(q, g.invoice_id) : g.bar_bill_id != null ? await barBill(q, g.bar_bill_id) : null;
  return merge(own, bill);
}

// An expense or an other-income record with the payments made against it.
function recordLoader({ sql: recordSql, payments, title, party, when }) {
  return async (q, id) => {
    const [r] = await q(recordSql, { id });
    if (!r) return null;
    const rows = await q(payments, { id });
    const amount = Number(r.amount);
    // A record from before payments were listed one by one carries only its totals.
    const paid = rows.length
      ? rows.reduce((sum, p) => sum + Number(p.amount), 0)
      : r.payment_status === 'PAID'
        ? amount
        : Number(r.amount_paid) || 0;
    return {
      sections: [
        section(title, [
          text('Title', r.title),
          text('Category', r.category_name),
          text(party, r.party),
          date(when, r.on_date),
          text('Notes', r.description),
          money('Total', amount),
          money('Paid', paid),
          money('Due', Math.round((amount - paid) * 100) / 100),
          text('Status', word(r.payment_status)),
        ]),
        section(
          'Payments',
          [],
          rows.map((p) => item([toIsoDate(p.paid_date), word(p.payment_method), p.reference_number].filter(Boolean).join(' · '), null, p.amount))
        ),
      ],
      links: [],
    };
  };
}

const expense = recordLoader({
  title: 'Expense',
  party: 'Vendor',
  when: 'Expense date',
  sql: `SELECT e.title, e.description, e.amount, e.amount_paid, e.payment_status, e.expense_date AS on_date,
               ec.name AS category_name, v.name AS party
        FROM dbo.expenses e
        JOIN dbo.expense_categories ec ON ec.id = e.category_id
        LEFT JOIN dbo.vendors v ON v.id = e.vendor_id
        WHERE e.id = @id AND e.lodge_id = @lodgeId`,
  payments: `SELECT p.paid_date, p.payment_method, p.reference_number, p.amount
             FROM dbo.expense_payments p JOIN dbo.expenses e ON e.id = p.expense_id
             WHERE p.expense_id = @id AND e.lodge_id = @lodgeId ORDER BY p.paid_date, p.id`,
});

const income = recordLoader({
  title: 'Other income',
  party: 'Received from',
  when: 'Income date',
  sql: `SELECT ie.title, ie.description, ie.amount, ie.amount_received AS amount_paid, ie.payment_status, ie.income_date AS on_date,
               ic.name AS category_name, v.name AS party
        FROM dbo.income_entries ie
        JOIN dbo.income_categories ic ON ic.id = ie.category_id
        LEFT JOIN dbo.vendors v ON v.id = ie.payer_id
        WHERE ie.id = @id AND ie.lodge_id = @lodgeId`,
  payments: `SELECT r.received_date AS paid_date, r.payment_method, r.reference_number, r.amount
             FROM dbo.income_receipts r JOIN dbo.income_entries ie ON ie.id = r.income_id
             WHERE r.income_id = @id AND ie.lodge_id = @lodgeId ORDER BY r.received_date, r.id`,
});

// The money ledger's row is one payment; the record behind it is what to show.
function viaPayment(load, parentSql) {
  return async (q, id) => {
    const [p] = await q(parentSql, { id });
    return p ? load(q, p.parent_id) : null;
  };
}

async function creditReceipt(q, id) {
  const [c] = await q(
    `SELECT cr.receipt_number, cr.amount, cr.method, cr.reference, cr.notes, cr.received_at, cr.status, cp.name AS party
     FROM dbo.credit_receipts cr JOIN dbo.credit_parties cp ON cp.id = cr.party_id
     WHERE cr.id = @id AND cr.lodge_id = @lodgeId`,
    { id }
  );
  if (!c) return null;
  return {
    sections: [
      section('Credit payment', [
        text('Receipt no.', c.receipt_number),
        text('Account', c.party),
        moment('Received on', c.received_at),
        money('Amount', c.amount),
        text('Paid by', word(c.method)),
        text('Reference', c.reference),
        text('Notes', c.notes),
      ]),
    ],
    links: [],
  };
}

async function advanceRepayment(q, id) {
  const [a] = await q(
    `SELECT a.advance_date, a.amount, a.settled_amount, a.reason, e.name AS party, e.designation
     FROM dbo.acc_salary_advances a JOIN dbo.acc_employees e ON e.id = a.employee_id
     WHERE a.id = @id AND a.lodge_id = @lodgeId`,
    { id }
  );
  if (!a) return null;
  return {
    sections: [
      section('Salary advance', [
        text('Employee', a.party),
        text('Designation', a.designation),
        date('Given on', a.advance_date),
        money('Advance', a.amount),
        money('Settled so far', a.settled_amount),
        text('Reason', a.reason),
      ]),
    ],
    links: [],
  };
}

async function manual(q, id) {
  const [v] = await q(
    `SELECT voucher_no, voucher_date, party_name, description, amount, tax_amount, payment_method, reference, status,
            paid_date, paid_method, paid_reference, cancel_reason
     FROM dbo.acc_manual_vouchers WHERE id = @id AND lodge_id = @lodgeId`,
    { id }
  );
  if (!v) return null;
  return {
    sections: [
      section('Voucher', [
        text('Voucher no.', v.voucher_no),
        date('Voucher date', v.voucher_date),
        text('Party', v.party_name),
        text('Details', v.description),
        money('Amount', v.amount),
        money('GST', v.tax_amount),
        text('Paid by', word(v.payment_method)),
        text('Reference', v.reference),
        date('Received later on', v.paid_date),
        text('Received by', word(v.paid_method)),
        text('Later reference', v.paid_reference),
        text('Cancelled because', v.status === 'CANCELLED' ? v.cancel_reason : null),
      ]),
    ],
    links: [],
  };
}

const LOADERS = {
  INVOICE: invoice,
  BAR_BILL: barBill,
  ADVANCE_RECEIPT: advanceReceipt,
  ROOM_SETTLEMENT: roomSettlement,
  GUEST_PAYMENT: guestPayment,
  BOOKING_ADVANCE: booking,
  OTA_PAYOUT: booking,
  BOOKING_REFUND: booking,
  BOOKING_CANCEL_FEE: booking,
  EVENT_REFUND: eventBooking,
  EXPENSE: expense,
  EXPENSE_PAYMENT: viaPayment(
    expense,
    `SELECT p.expense_id AS parent_id FROM dbo.expense_payments p JOIN dbo.expenses e ON e.id = p.expense_id
     WHERE p.id = @id AND e.lodge_id = @lodgeId`
  ),
  INCOME: income,
  INCOME_RECEIPT: viaPayment(
    income,
    `SELECT r.income_id AS parent_id FROM dbo.income_receipts r JOIN dbo.income_entries ie ON ie.id = r.income_id
     WHERE r.id = @id AND ie.lodge_id = @lodgeId`
  ),
  CREDIT_RECEIPT: creditReceipt,
  ADVANCE_REPAYMENT: advanceRepayment,
  MANUAL: manual,
};

// Pure but for `q`, so tests can hand it rows.
async function describeEntry(q, type, id, permissions = []) {
  const found = await LOADERS[type](q, id);
  if (!found) throw new ApiError('That entry was not found.', 404);
  return {
    sections: found.sections.filter(Boolean),
    links: found.links.filter((l) => MAY_OPEN[l.type].some((p) => permissions.includes(p))),
  };
}

async function entryDetail(lodgeId, { type, id }, permissions) {
  const pool = await getPool();
  const q = async (query, params = {}) => {
    const request = pool.request().input('lodgeId', sql.BigInt, lodgeId);
    for (const [name, value] of Object.entries(params)) request.input(name, sql.BigInt, value);
    return (await request.query(query)).recordset;
  };
  return describeEntry(q, type, id, permissions);
}

module.exports = { entryDetail, describeEntry, ENTRY_TYPES: Object.keys(LOADERS) };
