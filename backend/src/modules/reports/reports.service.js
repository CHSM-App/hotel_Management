const { getPool, sql } = require('../../config/connection');
const { netOfDiscount, applyDiscounts } = require('../billing/billing.service');
const assetsService = require('../assets/assets.service');
const housekeepingService = require('../housekeeping/housekeeping.service');
const { depreciationForAssets, fyStart, fyEnd } = require('../assets/depreciation');

function round2(n) {
  return Math.round(n * 100) / 100;
}

// BigInt keys arrive as number or string depending on the driver's mood, so
// they are stringified on both sides of the Map.
function linesByParent(result) {
  const map = new Map();
  for (const row of result.recordset) {
    const key = String(row.parent_id);
    const list = map.get(key) ?? [];
    list.push({ method: row.method, amount: Number(row.amount) });
    map.set(key, list);
  }
  return map;
}

function toIsoDate(d) {
  if (d == null) return null; // an open-ended stay has no check-out date
  if (typeof d === 'string') return d.slice(0, 10);
  return d.toISOString().slice(0, 10);
}

// Where an open-ended stay (no check-out date yet) counts up to: the end of
// today in IST, so it is occupying its room every night so far and tonight.
function openStayEnd() {
  return new Date(Date.now() + 5.5 * 60 * 60 * 1000 + 86400000).toISOString().slice(0, 10);
}

// The rooms_json column from a FOR JSON PATH subquery — null when a booking
// predates booking_rooms and was never backfilled, in which case the single
// room this query already joined is the only one to report.
function parseRoomsJson(json, fallback) {
  if (!json) return [fallback];
  const rows = JSON.parse(json);
  if (rows.length === 0) return [fallback];
  return rows.map((r) => ({
    roomNumber: r.room_number,
    checkInDate: toIsoDate(r.check_in_date),
    checkOutDate: toIsoDate(r.check_out_date),
  }));
}

// Inclusive of both ends — a report for "1 Aug to 3 Aug" covers all three
// calendar days, matching how an owner reads a date-range picker.
function datesInRange(fromDate, toDate) {
  const dates = [];
  const cur = new Date(`${fromDate}T00:00:00Z`);
  const end = new Date(`${toDate}T00:00:00Z`);
  while (cur <= end) {
    dates.push(cur.toISOString().slice(0, 10));
    cur.setUTCDate(cur.getUTCDate() + 1);
  }
  return dates;
}

// Attributes one payment across the ways it arrived.
//
// The amount is the authority, never the lines. It comes from the money column
// this report has always summed — and the parts returned here add up to it
// exactly whatever the lines say. That is the whole guarantee that adding split
// payments cannot move a total in a month somebody has already reconciled.
//
// Lines are therefore clamped rather than trusted. bookings.advance_amount has
// five writers (booking create, a receipt top-up, an edit that sets an
// arbitrary value, receipt issue, and a void that reduces it), so a booking can
// genuinely hold less than its issued receipts add up to. A JOIN that assumed
// sum(lines) === amount would be a money bug waiting on the first booking edit.
//
// Whatever the lines do not cover goes to the fallback method. That remainder
// is money taken before payment lines existed, and the scalar column is the
// only record of how it arrived — which is exactly why issueAdvanceReceipt
// refuses to overwrite that column on a split.
function splitAcross(amount, lines, fallbackMethod) {
  const parts = [];
  let left = amount;
  for (const line of lines ?? []) {
    const take = Math.min(Number(line.amount), left);
    if (take > 0) {
      parts.push({ method: line.method, amount: round2(take) });
      left = round2(left - take);
    }
  }
  if (left > 0) parts.push({ method: fallbackMethod, amount: left });
  return parts;
}

const BOOKING_STATUSES = ['BOOKED', 'CHECKED_IN', 'CHECKED_OUT', 'CANCELLED'];
// Mirrors ck_bookings_payment_method / ck_invoices_payment_method.
const PAYMENT_METHODS = ['CASH', 'UPI', 'CARD'];
// Mirrors ck_invoices_document_type.
const DOCUMENT_TYPES = ['TAX_INVOICE', 'BILL_OF_SUPPLY', 'CASH_RECEIPT'];

// Two payments are combined per method — two cards on one bill report as one
// CARD figure — and returned in a stable order so a document reads the same
// on every run.
function mergeTenders(parts) {
  const byMethod = new Map();
  for (const part of parts) {
    const key = PAYMENT_METHODS.includes(part.method) ? part.method : 'UNRECORDED';
    byMethod.set(key, round2((byMethod.get(key) ?? 0) + part.amount));
  }
  return [...PAYMENT_METHODS, 'UNRECORDED']
    .filter((m) => byMethod.has(m))
    .map((method) => ({ method, amount: byMethod.get(method) }));
}

// The figures a bill states, derived from its stored columns exactly the way
// the printed document derives them — so the register row and the bill in the
// guest's hand can never disagree.
//
// Every price in this system is GST-inclusive. room_subtotal and food_subtotal
// are the gross (what was sold, tax inside, before any discount); the discount
// is stored once for the whole bill and was apportioned across the two supplies
// when the tax was computed. The taxable value is therefore what is left of the
// discounted gross once the tax inside it comes out — never the gross itself,
// which would overstate the taxable value by exactly the tax.
//
// The identity every reader can check on the page:
//   gross − discount = net;  net − CGST − SGST = taxable;
//   taxable + CGST + SGST + round off = billed total.
function billFigures(row) {
  const roomGross = Number(row.room_subtotal ?? 0);
  const foodGross = Number(row.food_subtotal ?? 0);
  const roomCgst = Number(row.cgst_amount ?? 0);
  const roomSgst = Number(row.sgst_amount ?? 0);
  const foodCgst = Number(row.food_cgst_amount ?? 0);
  const foodSgst = Number(row.food_sgst_amount ?? 0);
  // Other services — a third supply (see billing.service buildBreakdown).
  const serviceGross = Number(row.service_subtotal ?? 0);
  const serviceCgst = Number(row.service_cgst_amount ?? 0);
  const serviceSgst = Number(row.service_sgst_amount ?? 0);
  // Bar orders posted to the room bill: drinks (no GST, the bar's own tax) and dishes (food GST).
  const barGross = round2(Number(row.bar_subtotal ?? 0) + Number(row.bar_food_subtotal ?? 0));
  const barFoodTax = Number(row.bar_food_tax_amount ?? 0);
  const discountAmount = Number(row.discount_amount ?? 0);
  const grossAmount = round2(roomGross + foodGross + serviceGross + barGross);
  const foodDiscount = Number(row.food_discount_amount ?? 0);
  const barDiscount = Number(row.bar_discount_amount ?? 0);
  const [roomNetOfDiscount, foodNetOfDiscount, serviceNetOfDiscount, barNetOfDiscount] = applyDiscounts(
    [roomGross, foodGross, serviceGross, barGross],
    { foodDiscount, barDiscount, general: round2(discountAmount - foodDiscount - barDiscount) }
  ).net;
  const roomTaxable = round2(roomNetOfDiscount - roomCgst - roomSgst);
  const foodTaxable = round2(foodNetOfDiscount - foodCgst - foodSgst);
  const serviceTaxable = round2(serviceNetOfDiscount - serviceCgst - serviceSgst);
  // Only the dishes' GST is GST; the drinks tax stays inside the bar's taxable value.
  const barCgst = round2(barFoodTax / 2);
  const barSgst = round2(barFoodTax - barCgst);
  const barTaxable = round2(barNetOfDiscount - barFoodTax);
  return {
    grossAmount,
    barGross,
    barTaxable,
    barCgst,
    barSgst,
    // What the bar part of the bill came to, tax inside, after its share of the discount.
    barBilled: barNetOfDiscount,
    roomGross,
    foodGross,
    serviceGross,
    discountAmount,
    netAmount: round2(grossAmount - discountAmount),
    lateCheckoutCharge: Number(row.late_checkout_charge ?? 0),
    roomTaxable,
    foodTaxable,
    serviceTaxable,
    taxableValue: round2(roomTaxable + foodTaxable + serviceTaxable + barTaxable),
    roomCgst,
    roomSgst,
    foodCgst,
    foodSgst,
    serviceCgst,
    serviceSgst,
    cgstAmount: round2(roomCgst + foodCgst + serviceCgst + barCgst),
    sgstAmount: round2(roomSgst + foodSgst + serviceSgst + barSgst),
    totalTax: round2(roomCgst + foodCgst + serviceCgst + roomSgst + foodSgst + serviceSgst + barCgst + barSgst),
    roundOff: Number(row.round_off ?? 0),
    billedAmount: Number(row.total_amount ?? 0),
  };
}

// Money actually taken in the period, on a cash basis — which is a different
// question to the booking register's, and needs its own queries.
//
// The register lists stays by check-in date. Collections cannot use that date:
// an advance taken in September for an October stay is September's money, and
// keying it to check-in reports it a month late. So each payment is dated by
// when it moved:
//
//   - an advance by the receipt that acknowledged it. A booking can take more
//     than one (a top-up before arrival), each on its own date, so the booking's
//     single advance_amount cannot date them. Money on a booking that no receipt
//     covers — advances taken before receipts existed — falls back to the
//     booking's creation date, the only date there is for it;
//   - a balance by the bill it was settled on.
//
// The two halves cover different sets of bookings, and neither need match the
// register on screen — that is the point of a cash-basis figure, and the report
// labels it as such rather than pretending it reconciles.
async function getCollectionsInPeriod(pool, lodgeId, fromDate, toDate) {
  const byPaymentMode = Object.fromEntries(
    [...PAYMENT_METHODS, 'UNRECORDED'].map((m) => [m, { advance: 0, balance: 0, total: 0 }])
  );
  const add = (method, kind, amount) => {
    if (!amount) return;
    const key = PAYMENT_METHODS.includes(method) ? method : 'UNRECORDED';
    byPaymentMode[key][kind] = round2(byPaymentMode[key][kind] + amount);
    byPaymentMode[key].total = round2(byPaymentMode[key].total + amount);
  };

  const period = (request) =>
    request
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('fromDate', sql.Date, fromDate)
      .input('toDate', sql.Date, toDate);

  // Cancelled stays are excluded from the advance and balance halves: their
  // advances largely went back to the guest, and counting them as income would
  // overstate takings on exactly the stays that produced none. What a
  // cancellation *kept* is different — since cancellations settle the money
  // (refund recorded, remainder held as the cancellation charge), the kept
  // slice is real income, and it is reported below as its own line, dated by
  // the day of cancellation, rather than folded into the advance figure it
  // would only muddy. Cancellations from before settlements existed have no
  // charge recorded and still contribute nothing, which is truthful for them.
  const stayPeriodCase = `
    CASE
      WHEN b.check_in_date < @fromDate THEN 'EARLIER'
      WHEN b.check_in_date > @toDate THEN 'LATER'
      ELSE 'THIS'
    END AS stay_period`;

  const receipts = await period(pool.request()).query(`
    SELECT ar.id, ar.amount_received, ar.payment_method, ${stayPeriodCase}
    FROM dbo.advance_receipts ar
    JOIN dbo.bookings b ON b.id = ar.booking_id
    WHERE ar.lodge_id = @lodgeId
      AND ar.status = 'ISSUED'
      AND b.status <> 'CANCELLED'
      AND ar.amount_received > 0
      AND CAST(ar.created_at AS DATE) BETWEEN @fromDate AND @toDate
  `);

  // Advance money on a booking that its issued receipts do not account for.
  // Dated by the booking, because nothing else dates it.
  const unreceipted = await period(pool.request()).query(`
    SELECT b.id, b.advance_amount - ISNULL(r.total, 0) AS remainder, b.advance_payment_method,
           ${stayPeriodCase}
    FROM dbo.bookings b
    OUTER APPLY (
      SELECT SUM(amount_received) AS total
      FROM dbo.advance_receipts
      WHERE booking_id = b.id AND status = 'ISSUED'
    ) r
    WHERE b.lodge_id = @lodgeId
      AND b.status <> 'CANCELLED'
      AND b.advance_amount > ISNULL(r.total, 0)
      AND CAST(b.created_at AS DATE) BETWEEN @fromDate AND @toDate
  `);

  // Money kept from cancelled stays, dated by when each stay was cancelled —
  // that is the day the advance stopped being a deposit and became income.
  const cancellationCharges = await period(pool.request()).query(`
    SELECT b.id, b.cancellation_charge, ${stayPeriodCase}
    FROM dbo.bookings b
    WHERE b.lodge_id = @lodgeId
      AND b.status = 'CANCELLED'
      AND b.cancellation_charge > 0
      AND CAST(b.cancelled_at AS DATE) BETWEEN @fromDate AND @toDate
  `);

  // The extra columns past balance_collected are only here so each row's
  // balance can be split room/food the same way billFigures does for a bill's
  // own total — a ROOM_FOOD stay pays one combined balance, and this report
  // is the room register, not the restaurant's.
  const balances = await period(pool.request()).query(`
    SELECT i.id, i.balance_collected, i.credit_amount, i.balance_payment_method, ${stayPeriodCase},
           i.room_subtotal, i.food_subtotal, i.service_subtotal,
           i.bar_subtotal, i.bar_food_subtotal, i.bar_tax_amount, i.bar_food_tax_amount,
           i.cgst_amount, i.sgst_amount, i.food_cgst_amount, i.food_sgst_amount,
           i.service_cgst_amount, i.service_sgst_amount, i.discount_amount, i.food_discount_amount, i.bar_discount_amount,
           i.round_off, i.total_amount
    FROM dbo.invoices i
    JOIN dbo.bookings b ON b.id = i.booking_id
    WHERE i.lodge_id = @lodgeId
      AND i.status = 'ISSUED'
      AND b.status <> 'CANCELLED'
      AND (i.balance_collected > 0 OR i.credit_amount > 0)
      AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
  `);

  // The lines behind those figures, over exactly the same filtered sets —
  // separate queries rather than a JOIN so no receipt or invoice row is
  // multiplied. Grouped by method, ordered by the first line's id, so the
  // clamp in splitAcross spends the earliest tender first every run.
  const receiptLines = linesByParent(
    await period(pool.request()).query(`
      SELECT pl.advance_receipt_id AS parent_id, pl.method, SUM(pl.amount) AS amount
      FROM dbo.payment_lines pl
      JOIN dbo.advance_receipts ar ON ar.id = pl.advance_receipt_id
      JOIN dbo.bookings b ON b.id = ar.booking_id
      WHERE pl.lodge_id = @lodgeId
        AND ar.lodge_id = @lodgeId
        AND ar.status = 'ISSUED'
        AND b.status <> 'CANCELLED'
        AND CAST(ar.created_at AS DATE) BETWEEN @fromDate AND @toDate
      GROUP BY pl.advance_receipt_id, pl.method
      ORDER BY pl.advance_receipt_id, MIN(pl.id)
    `)
  );

  const balanceLines = linesByParent(
    await period(pool.request()).query(`
      SELECT pl.invoice_id AS parent_id, pl.method, SUM(pl.amount) AS amount
      FROM dbo.payment_lines pl
      JOIN dbo.invoices i ON i.id = pl.invoice_id
      JOIN dbo.bookings b ON b.id = i.booking_id
      WHERE pl.lodge_id = @lodgeId
        AND i.lodge_id = @lodgeId
        AND i.status = 'ISSUED'
        AND b.status <> 'CANCELLED'
        AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
      GROUP BY pl.invoice_id, pl.method
      ORDER BY pl.invoice_id, MIN(pl.id)
    `)
  );

  // Each payment is also filed by *which* stay it was for, relative to the
  // period being reported. That is the breakdown that answers "how much of
  // this month's takings is for this month, and how much is for later" —
  // without it a single advances figure hides money that is really next
  // month's business, which is exactly what looks like a mismatch.
  const bucket = () => ({ advance: 0, balance: 0, total: 0, count: 0 });
  const byStayPeriod = { EARLIER: bucket(), THIS: bucket(), LATER: bucket() };
  const file = (row, kind, amount) => {
    const b = byStayPeriod[row.stay_period] || byStayPeriod.THIS;
    b[kind] = round2(b[kind] + amount);
    b.total = round2(b.total + amount);
    b.count += 1;
  };

  let advanceCollected = 0;
  let advanceCount = 0;
  for (const row of receipts.recordset) {
    const amount = Number(row.amount_received);
    advanceCollected = round2(advanceCollected + amount);
    advanceCount += 1;
    for (const part of splitAcross(amount, receiptLines.get(String(row.id)), row.payment_method)) {
      add(part.method, 'advance', part.amount);
    }
    file(row, 'advance', amount);
  }
  for (const row of unreceipted.recordset) {
    const amount = round2(Number(row.remainder));
    advanceCollected = round2(advanceCollected + amount);
    advanceCount += 1;
    add(row.advance_payment_method, 'advance', amount);
    file(row, 'advance', amount);
  }

  let balanceCollected = 0;
  let balanceCount = 0;
  // Credit given on stay bills, split room/food/bar so the room register only carries its own share.
  let roomCreditGiven = 0;
  let foodCreditGiven = 0;
  let barCreditGiven = 0;
  // The food share of balance_collected on a ROOM_FOOD invoice — reported
  // separately (see getBookingsReport's foodBalanceCollected) rather than
  // folded into this register, which is room-only throughout.
  let foodBalanceCollected = 0;
  for (const row of balances.recordset) {
    const amount = Number(row.balance_collected);
    // The advance was always room money (taken before any room-service food
    // existed to bill), so it's the room side that's already partly paid —
    // food is still owed in full. The balance therefore settles food first,
    // up to what food actually cost, and whatever is left over is room's.
    // This isn't a guess at which literal rupee paid for which dish; it's
    // the split that makes balanceDue land on exactly 0 for a settled bill,
    // which a proportional share of the whole bill cannot guarantee once an
    // advance is in the mix.
    const figures = billFigures(row);
    const foodBilled = round2(figures.foodTaxable + figures.foodCgst + figures.foodSgst);
    const foodPart = round2(Math.min(amount, foodBilled));
    // Bar orders on the stay bill come next; they are reported under Bar, not as room money.
    const barPart = round2(Math.min(amount - foodPart, figures.barBilled));
    const roomPart = round2(amount - foodPart - barPart);
    // Credit is the part of the balance nobody paid yet. It settles whatever cash left open, in the same
    // order cash does — food, then bar, then room — so room cash + room credit lands on the room's share.
    const credit = round2(Number(row.credit_amount ?? 0));
    const foodCredit = round2(Math.min(credit, Math.max(0, foodBilled - foodPart)));
    const barCredit = round2(Math.min(credit - foodCredit, Math.max(0, figures.barBilled - barPart)));
    const roomCredit = round2(credit - foodCredit - barCredit);
    roomCreditGiven = round2(roomCreditGiven + roomCredit);
    foodCreditGiven = round2(foodCreditGiven + foodCredit);
    barCreditGiven = round2(barCreditGiven + barCredit);
    if (amount > 0) {
      balanceCount += 1;
      balanceCollected = round2(balanceCollected + roomPart);
      foodBalanceCollected = round2(foodBalanceCollected + foodPart);
      for (const part of splitAcross(roomPart, balanceLines.get(String(row.id)), row.balance_payment_method)) {
        add(part.method, 'balance', part.amount);
      }
      file(row, 'balance', roomPart);
    }
  }

  // Money received later against bills put on credit: cash of THIS period, whenever the bill was written.
  // Kept out of byPaymentMode / byStayPeriod — it is not for this period's stays — and reported by method.
  const creditRecovered = await getCreditRecoveredInPeriod(pool, lodgeId, fromDate, toDate);

  // Summed on its own rather than through add()/file(): the charge was
  // tendered when the advance was, possibly split across methods, so filing
  // it under a payment mode here would claim a precision the record does not
  // have. It is a figure of its own, and the report prints it as one.
  let cancellationChargesKept = 0;
  for (const row of cancellationCharges.recordset) {
    cancellationChargesKept = round2(cancellationChargesKept + Number(row.cancellation_charge));
  }

  return {
    advanceCollected,
    advanceCount,
    balanceCollected,
    balanceCount,
    // The food share this register leaves out of balanceCollected/
    // totalCollected above — surfaced so the bookings summary can point to
    // it (and the Restaurant report can show it) rather than it just vanishing.
    foodBalanceCollected,
    // Cancellation charges are income of the period too — money the house
    // kept when a stay fell through — but they ride outside the advance and
    // balance halves, so byPaymentMode still foots against those two alone.
    cancellationChargesKept,
    cancellationChargeCount: cancellationCharges.recordset.length,
    totalCollected: round2(advanceCollected + balanceCollected + cancellationChargesKept),
    // Billed but not paid yet: the room register's own share, and what is still owed overall.
    creditGiven: roomCreditGiven,
    foodCreditGiven,
    barCreditGiven,
    creditRecovered,
    // Cash actually received in the period for rooms: collected at billing + earlier credit paid now.
    totalCashReceived: round2(advanceCollected + balanceCollected + cancellationChargesKept + creditRecovered.rooms.total),
    byPaymentMode,
    byStayPeriod,
  };
}

const CREDIT_RECEIPT_METHODS = ['CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER'];

// Payments received in the period against credit, by method and by what the bill was for. `rooms`
// is the stay/room slice the bookings register reports; `all` is the whole property.
async function getCreditRecoveredInPeriod(pool, lodgeId, fromDate, toDate) {
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT r.method, e.source_type, SUM(a.amount) AS amount
      FROM dbo.credit_receipt_allocations a
      JOIN dbo.credit_receipts r ON r.id = a.receipt_id
      JOIN dbo.credit_entries e ON e.id = a.credit_entry_id
      WHERE r.lodge_id = @lodgeId AND e.lodge_id = @lodgeId AND r.status = 'ACTIVE'
        AND CAST(r.received_at AS DATE) BETWEEN @fromDate AND @toDate
      GROUP BY r.method, e.source_type
    `);
  const blank = () => ({ total: 0, byMethod: Object.fromEntries(CREDIT_RECEIPT_METHODS.map((m) => [m, 0])) });
  const rooms = blank();
  const all = { ...blank(), bySource: {} };
  for (const row of result.recordset) {
    const amount = round2(Number(row.amount));
    const put = (bucket) => {
      bucket.total = round2(bucket.total + amount);
      bucket.byMethod[row.method] = round2((bucket.byMethod[row.method] ?? 0) + amount);
    };
    put(all);
    all.bySource[row.source_type] = round2((all.bySource[row.source_type] ?? 0) + amount);
    if (row.source_type === 'ROOM') put(rooms);
  }
  return { rooms, all };
}

// How each stay in the register was paid — every tender behind its advance and
// its balance, so a split payment reads as "Cash 2,000 + UPI 3,000" on the row
// rather than as the first tender alone.
async function getTendersForBookings(pool, lodgeId, bookingIds) {
  if (bookingIds.length === 0) return { advance: new Map(), balance: new Map() };
  const withIds = (request) => {
    request.input('lodgeId', sql.BigInt, lodgeId);
    bookingIds.forEach((id, i) => request.input(`b${i}`, sql.BigInt, id));
    return request;
  };
  const list = bookingIds.map((_, i) => `@b${i}`).join(', ');

  const advance = linesByParent(
    await withIds(pool.request()).query(`
      SELECT ar.booking_id AS parent_id, pl.method, SUM(pl.amount) AS amount
      FROM dbo.payment_lines pl
      JOIN dbo.advance_receipts ar ON ar.id = pl.advance_receipt_id
      WHERE pl.lodge_id = @lodgeId AND ar.lodge_id = @lodgeId
        AND ar.status = 'ISSUED' AND ar.booking_id IN (${list})
      GROUP BY ar.booking_id, pl.method
      ORDER BY ar.booking_id, MIN(pl.id)
    `)
  );
  const balance = linesByParent(
    await withIds(pool.request()).query(`
      SELECT i.booking_id AS parent_id, pl.method, SUM(pl.amount) AS amount
      FROM dbo.payment_lines pl
      JOIN dbo.invoices i ON i.id = pl.invoice_id
      WHERE pl.lodge_id = @lodgeId AND i.lodge_id = @lodgeId
        AND i.status = 'ISSUED' AND i.booking_id IN (${list})
      GROUP BY i.booking_id, pl.method
      ORDER BY i.booking_id, MIN(pl.id)
    `)
  );
  return { advance, balance };
}

// Every receipt number an advance has been issued under, oldest first — a
// booking can carry more than one (a top-up issues a second receipt), so the
// register shows all of them rather than picking one arbitrarily.
async function getAdvanceReceiptNumbersForBookings(pool, lodgeId, bookingIds) {
  if (bookingIds.length === 0) return new Map();
  const request = pool.request().input('lodgeId', sql.BigInt, lodgeId);
  bookingIds.forEach((id, i) => request.input(`b${i}`, sql.BigInt, id));
  const list = bookingIds.map((_, i) => `@b${i}`).join(', ');

  const result = await request.query(`
    SELECT booking_id AS parent_id, receipt_number
    FROM dbo.advance_receipts
    WHERE lodge_id = @lodgeId AND status = 'ISSUED' AND booking_id IN (${list})
    ORDER BY booking_id, created_at, id
  `);

  const map = new Map();
  for (const row of result.recordset) {
    const key = String(row.parent_id);
    const list = map.get(key) ?? [];
    list.push(row.receipt_number);
    map.set(key, list);
  }
  return map;
}

// Occupied nights only count stays that actually happened — CHECKED_IN
// (in progress) or CHECKED_OUT (completed). A BOOKED reservation that
// never arrived, or a CANCELLED one, never occupied the room.
async function getOccupancyReport(lodgeId, fromDate, toDate) {
  const pool = await getPool();

  const roomsResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT COUNT(*) AS total FROM dbo.rooms WHERE lodge_id = @lodgeId AND is_active = 1');
  const totalRooms = roomsResult.recordset[0].total;

  const bookingsResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT br.room_id, br.check_in_date, br.check_out_date
      FROM dbo.booking_rooms br
      JOIN dbo.bookings b ON b.id = br.booking_id
      WHERE b.lodge_id = @lodgeId AND br.status IN ('CHECKED_IN', 'CHECKED_OUT')
        AND br.check_in_date < DATEADD(day, 1, @toDate) AND COALESCE(br.check_out_date, '9999-12-31') > @fromDate
    `);

  const dates = datesInRange(fromDate, toDate);
  const occupiedByDate = new Map(dates.map((d) => [d, new Set()]));

  for (const row of bookingsResult.recordset) {
    const stayStart = toIsoDate(row.check_in_date);
    const stayEnd = toIsoDate(row.check_out_date) ?? openStayEnd();
    for (const date of dates) {
      if (date >= stayStart && date < stayEnd) {
        occupiedByDate.get(date).add(row.room_id);
      }
    }
  }

  const days = dates.map((date) => {
    const occupiedRooms = occupiedByDate.get(date).size;
    return {
      date,
      occupiedRooms,
      totalRooms,
      occupancyPercent: totalRooms > 0 ? round2((occupiedRooms / totalRooms) * 100) : 0,
    };
  });

  const occupiedRoomNights = days.reduce((sum, d) => sum + d.occupiedRooms, 0);
  const totalRoomNights = totalRooms * dates.length;

  return {
    fromDate,
    toDate,
    totalRooms,
    days,
    summary: {
      occupiedRoomNights,
      totalRoomNights,
      occupancyPercent: totalRoomNights > 0 ? round2((occupiedRoomNights / totalRoomNights) * 100) : 0,
    },
  };
}

function emptyTotals() {
  return { count: 0, taxableValue: 0, cgstAmount: 0, sgstAmount: 0, totalAmount: 0 };
}

function addToTotals(totals, invoice) {
  totals.count += 1;
  totals.taxableValue = round2(totals.taxableValue + invoice.taxableValue);
  totals.cgstAmount = round2(totals.cgstAmount + invoice.cgstAmount);
  totals.sgstAmount = round2(totals.sgstAmount + invoice.sgstAmount);
  totals.totalAmount = round2(totals.totalAmount + invoice.totalAmount);
}

// A GST filing summary, not a GSTR-1 export — invoice-wise totals grouped
// by document type, the shape a lodge owner (or their CA) needs to fill in
// the actual return. Void bills are excluded; they carry no tax liability.
async function getGstSummary(lodgeId, fromDate, toDate) {
  const pool = await getPool();

  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT i.id, i.document_type, i.billing_side, i.invoice_number, i.room_subtotal,
             i.cgst_amount, i.sgst_amount, i.round_off, i.total_amount, i.created_at,
             i.event_booking_id, i.booking_id, i.discount_amount, i.food_discount_amount, i.bar_discount_amount,
             i.food_subtotal, i.food_cgst_amount, i.food_sgst_amount,
             i.service_subtotal, i.service_cgst_amount, i.service_sgst_amount,
             COALESCE(b.guest_name, eb.organiser_name) AS guest_name
      FROM dbo.invoices i
      -- LEFT: a food bill has no stay and a function's bill has no booking row;
      -- an inner join here dropped both from the filing summary.
      LEFT JOIN dbo.bookings b ON b.id = i.booking_id
      LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
      WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
        AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
      ORDER BY i.created_at ASC
    `);

  const invoices = result.recordset.map((row) => {
    const figures = billFigures(row);
    return {
      id: row.id,
      invoiceNumber: row.invoice_number,
      documentType: row.document_type,
      billingSide: row.billing_side,
      guestName: row.guest_name,
      // The register's "taxable value" is net of GST and includes food, the
      // same identity billFigures derives for the printed bill — never the
      // gross room_subtotal, which would double-count the tax inside it and
      // omit food entirely.
      taxableValue: figures.taxableValue,
      cgstAmount: figures.cgstAmount,
      sgstAmount: figures.sgstAmount,
      roundOff: Number(row.round_off),
      totalAmount: Number(row.total_amount),
      createdAt: row.created_at,
      // Same discriminator getAnalyticsOverview uses: an EVENT invoice's "room"
      // columns hold the venue/catering charge, never room revenue, and
      // food_subtotal/food_cgst/food_sgst is food tax wherever it rides —
      // including room-service food billed onto a stay's own invoice.
      isEvent: row.event_booking_id != null,
      // What the bill was raised against, for the register's "Against" column.
      source: row.event_booking_id != null ? 'EVENT' : row.booking_id != null ? 'STAY' : 'FOOD',
      roomCgst: figures.roomCgst,
      roomSgst: figures.roomSgst,
      foodCgst: figures.foodCgst,
      foodSgst: figures.foodSgst,
      foodTaxable: figures.foodTaxable,
      serviceCgst: figures.serviceCgst,
      serviceSgst: figures.serviceSgst,
      barTaxable: figures.barTaxable,
      barCgst: figures.barCgst,
      barSgst: figures.barSgst,
      serviceTaxable: figures.serviceTaxable,
    };
  });

  const totals = emptyTotals();
  const byDocumentType = {};
  const byRevenueStream = {
    ROOMS: { cgstAmount: 0, sgstAmount: 0 },
    FUNCTIONS: { cgstAmount: 0, sgstAmount: 0 },
    FOOD: { cgstAmount: 0, sgstAmount: 0 },
    SERVICES: { cgstAmount: 0, sgstAmount: 0 },
  };

  for (const invoice of invoices) {
    addToTotals(totals, invoice);
    if (!byDocumentType[invoice.documentType]) {
      byDocumentType[invoice.documentType] = emptyTotals();
    }
    addToTotals(byDocumentType[invoice.documentType], invoice);

    const primaryStream = invoice.isEvent ? 'FUNCTIONS' : 'ROOMS';
    byRevenueStream[primaryStream].cgstAmount = round2(byRevenueStream[primaryStream].cgstAmount + invoice.roomCgst);
    byRevenueStream[primaryStream].sgstAmount = round2(byRevenueStream[primaryStream].sgstAmount + invoice.roomSgst);
    byRevenueStream.FOOD.cgstAmount = round2(byRevenueStream.FOOD.cgstAmount + invoice.foodCgst);
    byRevenueStream.FOOD.sgstAmount = round2(byRevenueStream.FOOD.sgstAmount + invoice.foodSgst);
    byRevenueStream.SERVICES.cgstAmount = round2(byRevenueStream.SERVICES.cgstAmount + invoice.serviceCgst);
    byRevenueStream.SERVICES.sgstAmount = round2(byRevenueStream.SERVICES.sgstAmount + invoice.serviceSgst);
  }

  // Voided bill numbers: excluded from every figure above, but a return has to
  // account for the whole number series, so they are listed rather than dropped.
  const voidedResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT invoice_number, document_type, total_amount, created_at
      FROM dbo.invoices
      WHERE lodge_id = @lodgeId AND status = 'VOID'
        AND CAST(created_at AS DATE) BETWEEN @fromDate AND @toDate
      ORDER BY created_at ASC
    `);
  const voided = voidedResult.recordset.map((row) => ({
    invoiceNumber: row.invoice_number,
    documentType: row.document_type,
    totalAmount: Number(row.total_amount),
    createdAt: row.created_at,
  }));

  const lodgeResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT name, gstin, is_gst_registered FROM dbo.lodges WHERE id = @lodgeId');
  const lodge = lodgeResult.recordset[0];

  return {
    fromDate,
    toDate,
    lodgeName: lodge?.name || null,
    gstin: lodge?.is_gst_registered ? lodge.gstin || null : null,
    generatedAt: new Date().toISOString(),
    totals,
    byDocumentType,
    byRevenueStream,
    invoices,
    voided,
  };
}

// The bill-level totals the report foots: one set for every issued bill in the
// register, and one per document type so a tax invoice's figures are never
// blended with a cash receipt's.
function emptyBillTotals() {
  return {
    count: 0,
    grossAmount: 0,
    discountAmount: 0,
    netAmount: 0,
    roomTaxable: 0,
    foodTaxable: 0,
    taxableValue: 0,
    roomCgst: 0,
    roomSgst: 0,
    foodCgst: 0,
    foodSgst: 0,
    cgstAmount: 0,
    sgstAmount: 0,
    totalTax: 0,
    roundOff: 0,
    totalAmount: 0,
  };
}

function addBill(totals, figures) {
  totals.count += 1;
  for (const key of Object.keys(totals)) {
    if (key === 'count') continue;
    const source = key === 'totalAmount' ? figures.billedAmount : figures[key];
    totals[key] = round2(totals[key] + (source || 0));
  }
}

// A booking belongs to the period it *arrives* in — check_in_date inside the
// range — not every period its stay touches. That's the only reading under
// which a stay is counted once and the twelve monthly reports for a year add
// up to the year's total; the guest register's overlap rule answers a
// different question ("who was here on this date").
async function getBookingsReport(lodgeId, fromDate, toDate, billingSide = 'ALL') {
  const pool = await getPool();

  const lodgeResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT name, gstin, is_gst_registered, serves_food FROM dbo.lodges WHERE id = @lodgeId');

  // Filtering on the bill's side necessarily drops stays that carry no bill at
  // all — i.billing_side is NULL for them, so they match neither GST nor
  // NON_GST. That is the intent: asked for "GST bills", an owner means the
  // bills, not the bookings that have yet to produce one.
  const billingFilter =
    billingSide === 'ALL' ? '' : 'AND i.billing_side = @billingSide';

  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .input('billingSide', sql.NVarChar, billingSide)
    .query(`
      SELECT b.id, b.guest_name, b.guest_phone, b.num_guests, b.status,
             b.check_in_date, b.check_out_date,
             DATEDIFF(day, b.check_in_date, COALESCE(b.check_out_date, CAST(DATEADD(minute, 330, SYSUTCDATETIME()) AS DATE))) AS nights,
             b.actual_check_in_at, b.actual_check_out_at,
             b.total_price, b.advance_amount, b.advance_payment_method, b.created_at,
             b.cancel_reason, b.refund_amount, b.cancellation_charge,
             COALESCE((SELECT STRING_AGG(rr.room_number, ', ') WITHIN GROUP (ORDER BY brm.id)
                       FROM dbo.booking_rooms brm JOIN dbo.rooms rr ON rr.id = brm.room_id
                       WHERE brm.booking_id = b.id AND (brm.status <> 'CANCELLED' OR b.status = 'CANCELLED')),
                      r.room_number) AS room_number,
             c.name AS category_name,
             -- Every room this booking holds, each with its own dates — a
             -- multi-room booking need not have every room on the same
             -- nights, and the register lists each one as its own line
             -- rather than folding them into one row under a combined
             -- room-number string.
             (SELECT rr.room_number, brm.check_in_date, brm.check_out_date
              FROM dbo.booking_rooms brm JOIN dbo.rooms rr ON rr.id = brm.room_id
              WHERE brm.booking_id = b.id AND (brm.status <> 'CANCELLED' OR b.status = 'CANCELLED')
              ORDER BY brm.id
              FOR JSON PATH) AS rooms_json,
             i.invoice_number, i.document_type, i.billing_side, i.created_at AS invoice_created_at,
             i.room_subtotal, i.food_subtotal,
             i.service_subtotal, i.service_cgst_amount, i.service_sgst_amount,
             i.bar_subtotal, i.bar_food_subtotal, i.bar_tax_amount, i.bar_food_tax_amount,
             i.cgst_amount, i.sgst_amount, i.food_cgst_amount, i.food_sgst_amount,
             i.late_checkout_charge, i.discount_amount, i.food_discount_amount, i.bar_discount_amount,
             i.round_off, i.total_amount,
             i.advance_paid, i.balance_collected, i.balance_payment_method,
             i.credit_amount, i.credit_party_id,
             (SELECT cp.name FROM dbo.credit_parties cp WHERE cp.id = i.credit_party_id AND cp.lodge_id = @lodgeId) AS credit_party_name,
             (SELECT SUM(ce.amount - ce.paid_amount) FROM dbo.credit_entries ce
              WHERE ce.invoice_id = i.invoice_id AND ce.lodge_id = @lodgeId AND ce.status <> 'VOID') AS credit_open
      FROM dbo.bookings b
      JOIN dbo.rooms r ON r.id = b.room_id
      JOIN dbo.room_categories c ON c.id = r.category_id
      OUTER APPLY (
        SELECT TOP 1 id AS invoice_id, invoice_number, document_type, billing_side, created_at,
               credit_amount, credit_party_id,
               room_subtotal, food_subtotal,
               service_subtotal, service_cgst_amount, service_sgst_amount,
               bar_subtotal, bar_food_subtotal, bar_tax_amount, bar_food_tax_amount,
               cgst_amount, sgst_amount, food_cgst_amount, food_sgst_amount,
               late_checkout_charge, discount_amount, food_discount_amount, bar_discount_amount, round_off,
               total_amount, advance_paid, balance_collected, balance_payment_method
        FROM dbo.invoices
        WHERE booking_id = b.id AND status = 'ISSUED'
        ORDER BY created_at DESC
      ) i
      WHERE b.lodge_id = @lodgeId
        AND b.check_in_date BETWEEN @fromDate AND @toDate
        ${billingFilter}
      ORDER BY b.created_at DESC, b.id DESC
    `);

  const bookingIds = result.recordset.map((row) => row.id);
  const tenders = await getTendersForBookings(pool, lodgeId, bookingIds);
  const advanceReceiptNumbers = await getAdvanceReceiptNumbersForBookings(pool, lodgeId, bookingIds);

  const bookings = result.recordset.map((row) => {
    const billed = row.invoice_number != null;
    const figures = billed ? billFigures(row) : null;
    // The room report is about rooms: food that rode on the stay bill is reported
    // under Restaurant, so every money figure here is the room side only (room +
    // other services), and the food slice is carried as a memo.
    const roomSide = figures && {
      gross: round2(figures.roomGross + figures.serviceGross),
      taxable: round2(figures.roomTaxable + figures.serviceTaxable),
      cgst: round2(figures.roomCgst + figures.serviceCgst),
      sgst: round2(figures.roomSgst + figures.serviceSgst),
      foodBilled: round2(figures.foodTaxable + figures.foodCgst + figures.foodSgst),
    };
    if (roomSide) {
      roomSide.net = round2(roomSide.taxable + roomSide.cgst + roomSide.sgst);
      roomSide.billed = round2(figures.billedAmount - roomSide.foodBilled - figures.barBilled);
    }
    const advanceAmount = row.advance_amount != null ? Number(row.advance_amount) : 0;
    // The advance was always room money (taken before any room-service food
    // existed to bill), so it's the room side that already carries a
    // payment — food is still owed in full. The one balance payment that
    // settles both therefore reads as food first, up to what food actually
    // cost, and whatever is left over is room's. That isn't a claim about
    // which literal rupee paid for which dish; it's the split that makes
    // balanceDue land on exactly 0 for a settled bill, every figure below
    // reads room-only and foots against the others, same as billedAmount
    // above — a proportional share of the whole bill can't promise either.
    const balanceCollectedRaw = billed ? Number(row.balance_collected ?? 0) : null;
    const foodBalanceCollected = billed ? round2(Math.min(balanceCollectedRaw, roomSide.foodBilled)) : null;
    const balanceCollected = billed ? round2(balanceCollectedRaw - foodBalanceCollected) : null;
    // What was left on credit settles whatever cash left open, food first, then bar, then room, so the
    // room side's own credit is what remains. A bill with no credit gives 0 and nothing below changes.
    const creditTotal = billed ? round2(Number(row.credit_amount ?? 0)) : 0;
    const barCash = billed ? round2(Math.min(Math.max(balanceCollectedRaw - foodBalanceCollected, 0), figures.barBilled)) : 0;
    const foodCredit = billed ? round2(Math.min(creditTotal, Math.max(0, roomSide.foodBilled - foodBalanceCollected))) : 0;
    const barCredit = billed ? round2(Math.min(creditTotal - foodCredit, Math.max(0, figures.barBilled - barCash))) : 0;
    const roomCredit = billed ? round2(creditTotal - foodCredit - barCredit) : 0;
    const creditOpenTotal = billed && row.credit_open != null ? Number(row.credit_open) : 0;
    const roomCreditOutstanding = creditTotal > 0 ? round2((creditOpenTotal * roomCredit) / creditTotal) : 0;
    return {
      id: row.id,
      guestName: row.guest_name,
      guestPhone: row.guest_phone,
      numGuests: row.num_guests,
      roomNumber: row.room_number,
      categoryName: row.category_name,
      checkInDate: toIsoDate(row.check_in_date),
      checkOutDate: toIsoDate(row.check_out_date),
      nights: row.nights,
      // Each room this booking holds, with its own dates — one entry even on
      // a single-room stay, so the register can always read a booking's
      // rooms off this list rather than special-casing the common case.
      // Falls back to the booking-level room/dates for a pre-multi-room
      // booking that never got a booking_rooms row.
      rooms: parseRoomsJson(row.rooms_json, {
        roomNumber: row.room_number,
        checkInDate: toIsoDate(row.check_in_date),
        checkOutDate: toIsoDate(row.check_out_date),
      }),
      status: row.status,
      // When the guest actually arrived and left, as against the dates the stay
      // was booked for. Null until it happens — a BOOKED reservation has neither,
      // and a late checkout can land these on a different date to the booked one.
      actualCheckInAt: row.actual_check_in_at || null,
      actualCheckOutAt: row.actual_check_out_at || null,
      totalPrice: Number(row.total_price),
      // Money the property holds against this stay, and how it arrived — every
      // tender, so a split advance is not misreported as its first tender.
      advanceAmount,
      advancePaymentMethod: row.advance_payment_method || null,
      advanceTenders: mergeTenders(
        splitAcross(advanceAmount, tenders.advance.get(String(row.id)), row.advance_payment_method)
      ),
      // Receipt number(s) the advance was issued under — joined for display
      // when a booking's advance was topped up across more than one receipt.
      advanceReceiptNo: (advanceReceiptNumbers.get(String(row.id)) ?? []).join(', ') || null,
      // How a cancellation settled the advance: refunded to the guest, and
      // kept as the cancellation charge. Null on live stays, and on
      // cancellations that never settled the money.
      cancelReason: row.cancel_reason || null,
      refundAmount: row.refund_amount != null ? Number(row.refund_amount) : null,
      cancellationCharge: row.cancellation_charge != null ? Number(row.cancellation_charge) : null,
      invoiceNumber: row.invoice_number || null,
      documentType: row.document_type || null,
      billingSide: row.billing_side || null,
      invoiceDate: row.invoice_created_at || null,
      // The bill's own figures — null on every one of them until a bill exists.
      // See billFigures for the identity that ties them together.
      grossAmount: roomSide?.gross ?? null,
      roomGross: figures?.roomGross ?? null,
      foodGross: figures?.foodGross ?? null,
      discountAmount: roomSide ? round2(roomSide.gross - roomSide.net) : null,
      netAmount: roomSide?.net ?? null,
      lateCheckoutCharge: figures?.lateCheckoutCharge ?? null,
      roomTaxable: figures?.roomTaxable ?? null,
      foodTaxable: figures?.foodTaxable ?? null,
      taxableValue: roomSide?.taxable ?? null,
      roomCgst: figures?.roomCgst ?? null,
      roomSgst: figures?.roomSgst ?? null,
      foodCgst: figures?.foodCgst ?? null,
      foodSgst: figures?.foodSgst ?? null,
      cgstAmount: roomSide?.cgst ?? null,
      sgstAmount: roomSide?.sgst ?? null,
      totalTax: roomSide ? round2(roomSide.cgst + roomSide.sgst) : null,
      roundOff: figures?.roundOff ?? null,
      billedAmount: roomSide?.billed ?? null,
      // Food charged on this stay's bill (incl. its GST): reported under Restaurant.
      foodBilledAmount: roomSide?.foodBilled ?? null,
      // What the bill deducted as advance and what was collected on it. The
      // advance deducted is the booking's advance as it stood at issue; a
      // receipt raised after the bill would leave it behind, so the register
      // shows the booking's figure and the bill's separately.
      advancePaid: billed ? Number(row.advance_paid ?? 0) : null,
      balanceCollected,
      // The food share left out of balanceCollected above — same memo role
      // foodBilledAmount plays for billedAmount.
      foodBalanceCollected,
      balancePaymentMethod: row.balance_payment_method || null,
      // Against the room-only balance, same reason billedAmount above is
      // room-only: this report's figures are meant to foot against each
      // other within the room side, not restate the bill's full payment.
      balanceTenders: billed
        ? mergeTenders(
            splitAcross(balanceCollected, tenders.balance.get(String(row.id)), row.balance_payment_method)
          )
        : [],
      // Left unpaid on the room side — 0 on a stay whose bill is settled.
      // Against roomSide.billed/balanceCollected rather than the bill's full
      // figures, so it reads consistently with everything else in this row.
      // Credit given is not unpaid-and-forgotten: it is reported on its own below, so this stays 0 on a
      // settled bill whether the guest paid in cash or the room's share went on credit.
      balanceDue: billed
        ? round2(roomSide.billed - Number(row.advance_paid ?? 0) - balanceCollected - roomCredit)
        : null,
      // Put on credit (this stay's room share), to whom, and how much of it is still unpaid today.
      creditAmount: billed ? roomCredit : null,
      creditParty: billed && creditTotal > 0 ? row.credit_party_name || null : null,
      creditOutstanding: billed ? roomCreditOutstanding : null,
      createdAt: row.created_at,
    };
  });

  const byStatus = Object.fromEntries(BOOKING_STATUSES.map((s) => [s, 0]));
  // What cancelled stays would have added, kept aside rather than discarded so
  // the report can name the figure it is leaving out. A number an owner can see
  // and dismiss is very different from one that silently went missing.
  const cancelled = { count: 0, bookedValue: 0, advanceHeld: 0, refunded: 0, chargesKept: 0 };
  const summary = {
    totalBookings: bookings.length,
    activeBookings: 0,
    roomNights: 0,
    // What the stays were priced at, versus what an issued bill actually
    // charged. They diverge whenever a bill is still pending, so an owner
    // reading only one of the two would draw the wrong conclusion.
    bookedValue: 0,
    unbilledCount: 0,
    unbilledValue: 0,
    billedAmount: 0,
    // Food on these stays' bills, left out of every figure above.
    foodBilledAmount: 0,
    billedCount: 0,
    // Money attached to the stays listed in this register — i.e. keyed to
    // check-in date, so an advance for one of these stays may well have been
    // taken in an earlier period. These reconcile with the rows on the page.
    // What was actually banked in the period is `collections` below, which is
    // dated by when each payment moved and deliberately does not match these.
    stayAdvance: 0,
    stayBalance: 0,
    stayBalanceDue: 0,
    // Room-side credit on these stays' bills, and what of it is still unpaid.
    stayCreditGiven: 0,
    stayCreditOutstanding: 0,
  };
  const bills = emptyBillTotals();
  const byDocumentType = Object.fromEntries(DOCUMENT_TYPES.map((t) => [t, emptyBillTotals()]));

  for (const booking of bookings) {
    if (byStatus[booking.status] === undefined) byStatus[booking.status] = 0;
    byStatus[booking.status] += 1;

    if (booking.status === 'CANCELLED') {
      cancelled.count += 1;
      cancelled.bookedValue = round2(cancelled.bookedValue + booking.totalPrice);
      cancelled.advanceHeld = round2(cancelled.advanceHeld + booking.advanceAmount);
      // Where the held money went, on the stays whose cancellation settled it.
      // The two need not add to advanceHeld: older cancellations recorded
      // neither figure, and their advances stay unaccounted for.
      cancelled.refunded = round2(cancelled.refunded + (booking.refundAmount ?? 0));
      cancelled.chargesKept = round2(cancelled.chargesKept + (booking.cancellationCharge ?? 0));
      continue;
    }

    summary.activeBookings += 1;
    summary.roomNights += booking.nights;
    summary.bookedValue = round2(summary.bookedValue + booking.totalPrice);
    summary.stayAdvance = round2(summary.stayAdvance + booking.advanceAmount);

    if (booking.billedAmount == null) {
      summary.unbilledCount += 1;
      summary.unbilledValue = round2(summary.unbilledValue + booking.totalPrice);
      continue;
    }

    summary.billedCount += 1;
    summary.billedAmount = round2(summary.billedAmount + booking.billedAmount);
    summary.foodBilledAmount = round2(summary.foodBilledAmount + (booking.foodBilledAmount || 0));
    summary.stayBalance = round2(summary.stayBalance + booking.balanceCollected);
    summary.stayBalanceDue = round2(summary.stayBalanceDue + booking.balanceDue);
    summary.stayCreditGiven = round2(summary.stayCreditGiven + (booking.creditAmount || 0));
    summary.stayCreditOutstanding = round2(summary.stayCreditOutstanding + (booking.creditOutstanding || 0));
    addBill(bills, booking);
    if (!byDocumentType[booking.documentType]) byDocumentType[booking.documentType] = emptyBillTotals();
    addBill(byDocumentType[booking.documentType], booking);
  }

  summary.stayTotal = round2(summary.stayAdvance + summary.stayBalance);
  summary.cancelled = cancelled;

  // Cash basis, dated by when the money moved rather than by check-in. This is
  // the answer to "what did we take this month"; the stay* figures above answer
  // "what is attached to the stays on this page". They are not expected to
  // agree, and the report prints them under separate headings for that reason.
  const collections = await getCollectionsInPeriod(pool, lodgeId, fromDate, toDate);
  summary.advanceCollected = collections.advanceCollected;
  summary.balanceCollected = collections.balanceCollected;
  summary.cancellationChargesKept = collections.cancellationChargesKept;
  summary.totalCollected = collections.totalCollected;
  // Cash basis, rooms only: credit given in the period is not cash; credit recovered is cash.
  summary.creditGiven = collections.creditGiven;
  summary.creditRecovered = collections.creditRecovered.rooms.total;
  summary.totalCashReceived = collections.totalCashReceived;
  // The food share of balanceCollected, left out of the room-only figures
  // above — shown as an aside here, same as foodBilledAmount, and it's what
  // the Restaurant report's room-service card reads.
  summary.foodBalanceCollected = collections.foodBalanceCollected;

  return {
    fromDate,
    toDate,
    billingSide,
    generatedAt: new Date().toISOString(),
    lodgeName: lodgeResult.recordset[0]?.name || '',
    // A rooms-only lodge has no food supply, so the report drops the food
    // columns entirely rather than printing a column of zeroes.
    servesFood: Boolean(lodgeResult.recordset[0]?.serves_food),
    gstin: lodgeResult.recordset[0]?.is_gst_registered ? lodgeResult.recordset[0]?.gstin || null : null,
    summary: {
      ...summary,
      byStatus,
      // The mode breakdown belongs to the collections figures it is printed
      // under, so it is dated on the same cash basis and adds up to them.
      byPaymentMode: collections.byPaymentMode,
      collections,
      // Every issued bill in the register, footed; and the same split by the
      // kind of document, which is what a return is filled in from.
      bills,
      byDocumentType,
      // Kept under its old name for readers that still look here. Same figures
      // as `bills`, plus the aliases they used.
      tax: {
        ...bills,
        roomSubtotal: bills.roomTaxable,
        foodSubtotal: bills.foodTaxable,
      },
    },
    bookings,
  };
}

const EVENT_STATUSES = ['DRAFT', 'CONFIRMED', 'SETTLED', 'CANCELLED'];

function emptyEventTotals() {
  return { count: 0, venueCharge: 0, cateringAmount: 0, addonsTotal: 0, discountAmount: 0, totalAmount: 0, advanceAmount: 0, balanceDue: 0, creditAmount: 0, creditOutstanding: 0 };
}

function addEventTotals(totals, ev) {
  totals.count += 1;
  totals.venueCharge = round2(totals.venueCharge + ev.venueCharge);
  totals.cateringAmount = round2(totals.cateringAmount + ev.cateringAmount);
  totals.addonsTotal = round2(totals.addonsTotal + ev.addonsTotal);
  totals.discountAmount = round2(totals.discountAmount + ev.discountAmount);
  totals.totalAmount = round2(totals.totalAmount + ev.totalAmount);
  totals.advanceAmount = round2(totals.advanceAmount + ev.advanceAmount);
  totals.balanceDue = round2(totals.balanceDue + ev.balanceDue);
  totals.creditAmount = round2(totals.creditAmount + (ev.creditAmount || 0));
  totals.creditOutstanding = round2(totals.creditOutstanding + (ev.creditOutstanding || 0));
}

// A function belongs to the period it *starts* in, the same reading the
// booking register gives a stay: a function running past midnight is counted
// once, on the evening it begins, not on every day it touches.
async function getEventsReport(lodgeId, fromDate, toDate) {
  const pool = await getPool();

  const lodgeResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT name FROM dbo.lodges WHERE id = @lodgeId');

  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.DateTimeOffset, new Date(`${fromDate}T00:00:00+05:30`))
    .input('toDate', sql.DateTimeOffset, (() => {
      const after = new Date(`${toDate}T00:00:00+05:30`);
      after.setUTCDate(after.getUTCDate() + 1);
      return after;
    })())
    .query(`
      SELECT e.id, e.event_type, e.title, e.organiser_name, e.organiser_phone,
             e.start_at, e.end_at, e.expected_pax, e.guaranteed_pax, e.final_pax,
             e.venue_charge, e.catering_amount, e.addons_total, e.discount_amount,
             e.total_amount, e.advance_amount, e.advance_payment_method,
             e.status, e.cancel_reason, e.refund_amount, e.cancellation_charge,
             v.name AS venue_name,
             i.invoice_number, i.document_type, i.created_at AS invoice_created_at,
             i.credit_amount, i.balance_collected,
             (SELECT cp.name FROM dbo.credit_parties cp WHERE cp.id = i.credit_party_id AND cp.lodge_id = @lodgeId) AS credit_party_name,
             (SELECT SUM(ce.amount - ce.paid_amount) FROM dbo.credit_entries ce
              WHERE ce.invoice_id = i.invoice_id AND ce.lodge_id = @lodgeId AND ce.status <> 'VOID') AS credit_open
      FROM dbo.event_bookings e
      JOIN dbo.event_venues v ON v.id = e.venue_id
      OUTER APPLY (
        SELECT TOP 1 id AS invoice_id, invoice_number, document_type, created_at, credit_amount, credit_party_id, balance_collected
        FROM dbo.invoices
        WHERE event_booking_id = e.id AND status = 'ISSUED'
        ORDER BY created_at DESC
      ) i
      WHERE e.lodge_id = @lodgeId AND e.start_at >= @fromDate AND e.start_at < @toDate
      ORDER BY e.start_at ASC
    `);

  const events = result.recordset.map((row) => {
    const advanceAmount = row.advance_amount != null ? Number(row.advance_amount) : 0;
    const totalAmount = Number(row.total_amount);
    const invoiced = row.invoice_number != null;
    const creditAmount = invoiced ? round2(Number(row.credit_amount ?? 0)) : 0;
    const creditOutstanding = invoiced && row.credit_open != null ? round2(Number(row.credit_open)) : 0;
    return {
      id: row.id,
      eventType: row.event_type,
      title: row.title,
      organiserName: row.organiser_name,
      organiserPhone: row.organiser_phone,
      venueName: row.venue_name,
      startAt: row.start_at,
      endAt: row.end_at,
      expectedPax: Number(row.expected_pax),
      guaranteedPax: Number(row.guaranteed_pax),
      finalPax: row.final_pax == null ? null : Number(row.final_pax),
      venueCharge: Number(row.venue_charge),
      cateringAmount: Number(row.catering_amount),
      addonsTotal: Number(row.addons_total),
      discountAmount: Number(row.discount_amount),
      totalAmount,
      advanceAmount,
      advancePaymentMethod: row.advance_payment_method || null,
      // Still to be paid: before billing, what the function will cost beyond the advance; once billed,
      // only what was left on credit and not yet received (a settled bill is 0).
      balanceDue: invoiced ? creditOutstanding : round2(totalAmount - advanceAmount),
      // How a billed function was settled: cash at billing, credit, and who owes the credit.
      collectedAtBilling: invoiced ? round2(Number(row.balance_collected ?? 0)) : null,
      creditAmount: invoiced ? creditAmount : null,
      creditParty: invoiced && creditAmount > 0 ? row.credit_party_name || null : null,
      creditOutstanding: invoiced ? creditOutstanding : null,
      status: row.status,
      cancelReason: row.cancel_reason || null,
      refundAmount: row.refund_amount != null ? Number(row.refund_amount) : null,
      cancellationCharge: row.cancellation_charge != null ? Number(row.cancellation_charge) : null,
      invoiceNumber: row.invoice_number || null,
      documentType: row.document_type || null,
      invoiceDate: row.invoice_created_at || null,
    };
  });

  const byStatus = Object.fromEntries(EVENT_STATUSES.map((s) => [s, 0]));
  const cancelled = { count: 0, advanceHeld: 0, refunded: 0, chargesKept: 0 };
  const totals = emptyEventTotals();
  const byEventType = {};

  for (const ev of events) {
    if (byStatus[ev.status] === undefined) byStatus[ev.status] = 0;
    byStatus[ev.status] += 1;

    if (ev.status === 'CANCELLED') {
      cancelled.count += 1;
      cancelled.advanceHeld = round2(cancelled.advanceHeld + ev.advanceAmount);
      cancelled.refunded = round2(cancelled.refunded + (ev.refundAmount ?? 0));
      cancelled.chargesKept = round2(cancelled.chargesKept + (ev.cancellationCharge ?? 0));
      continue;
    }

    addEventTotals(totals, ev);
    if (!byEventType[ev.eventType]) byEventType[ev.eventType] = emptyEventTotals();
    addEventTotals(byEventType[ev.eventType], ev);
  }

  return {
    fromDate,
    toDate,
    generatedAt: new Date().toISOString(),
    lodgeName: lodgeResult.recordset[0]?.name || '',
    summary: {
      totalEvents: events.length,
      byStatus,
      cancelled,
      totals,
      byEventType,
    },
    events,
  };
}

// ---------------------------------------------------------------------------
// Food orders
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Other services (laundry, pool, gaming ...)
// ---------------------------------------------------------------------------

// A use belongs to the period by the day it started. Cancelled uses are listed
// but are not sales; a use whose bill was voided is reported as voided, neither
// sold nor waiting to be billed.
async function getServicesReport(lodgeId, fromDate, toDate) {
  const pool = await getPool();
  const lodgeResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT name FROM dbo.lodges WHERE id = @lodgeId');
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT u.id, u.service_name, u.unit_label, u.unit_price, u.quantity, u.headcount, u.line_total, u.gst_rate_percent,
             u.guest_name, u.status, u.on_room_bill, u.started_at, u.completed_at,
             r.room_number, i.invoice_number, i.status AS invoice_status
      FROM dbo.service_usages u
      LEFT JOIN dbo.rooms r ON r.id = u.room_id
      -- The bill whatever its state, so a voided one is reported as voided.
      LEFT JOIN dbo.invoices i ON i.id = COALESCE(u.invoice_id, u.voided_invoice_id)
      WHERE u.lodge_id = @lodgeId AND CAST(u.started_at AS DATE) BETWEEN @fromDate AND @toDate
      ORDER BY u.started_at ASC
    `);

  const usages = result.recordset.map((row) => ({
    id: row.id,
    serviceName: row.service_name,
    unitLabel: row.unit_label,
    unitPrice: Number(row.unit_price),
    quantity: Number(row.quantity),
    headcount: Number(row.headcount),
    lineTotal: Number(row.line_total),
    gstRatePercent: Number(row.gst_rate_percent),
    guestName: row.guest_name || null,
    roomNumber: row.room_number || null,
    status: row.status,
    startedAt: row.started_at,
    completedAt: row.completed_at || null,
    invoiceNumber: row.invoice_number || null,
    billed: row.invoice_number != null && row.invoice_status === 'ISSUED',
    voided: row.invoice_status === 'VOID',
    // Charged to a stay's room bill rather than billed on its own invoice.
    onRoomBill: !!row.on_room_bill,
  }));

  const byService = new Map();
  const totals = { count: 0, cancelledCount: 0, voidedCount: 0, completedValue: 0, billedValue: 0, unbilledValue: 0 };
  for (const u of usages) {
    if (u.status === 'CANCELLED') {
      totals.cancelledCount += 1;
      continue;
    }
    if (u.voided) {
      totals.voidedCount += 1;
      continue;
    }
    totals.count += 1;
    const row = byService.get(u.serviceName) ?? { serviceName: u.serviceName, uses: 0, quantity: 0, value: 0 };
    row.uses += 1;
    row.quantity = round2(row.quantity + u.quantity);
    row.value = round2(row.value + u.lineTotal);
    byService.set(u.serviceName, row);
    if (u.status === 'COMPLETED') {
      totals.completedValue = round2(totals.completedValue + u.lineTotal);
      if (u.billed) totals.billedValue = round2(totals.billedValue + u.lineTotal);
      else totals.unbilledValue = round2(totals.unbilledValue + u.lineTotal);
    }
  }

  return {
    fromDate,
    toDate,
    generatedAt: new Date().toISOString(),
    lodgeName: lodgeResult.recordset[0]?.name || '',
    totals,
    byService: [...byService.values()].sort((a, b) => b.value - a.value),
    usages,
  };
}

// ---------------------------------------------------------------------------
// Laundry — hotel linen through the wash, and guests' laundry orders
// ---------------------------------------------------------------------------

// Counts, not money. A linen movement belongs to the period by the day it was
// recorded; a guest order by the day the clothes were taken in. What a guest
// order earned is already in the Other services report and on its bill, so the
// value here is for information and must not be added to any sales total.
async function getLaundryReport(lodgeId, fromDate, toDate) {
  const pool = await getPool();
  const request = () =>
    pool.request().input('lodgeId', sql.BigInt, lodgeId).input('fromDate', sql.Date, fromDate).input('toDate', sql.Date, toDate);

  const lodgeResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT name FROM dbo.lodges WHERE id = @lodgeId');

  const [moves, orderRows, stock] = await Promise.all([
    request().query(`
      SELECT m.linen_item_id, m.kind, m.source, LTRIM(RTRIM(ISNULL(m.washed_by, ''))) AS washed_by, SUM(m.quantity) AS quantity,
             SUM(ISNULL(m.wash_charge, 0)) AS charge
      FROM dbo.linen_movements m
      WHERE m.lodge_id = @lodgeId AND CAST(m.created_at AS DATE) BETWEEN @fromDate AND @toDate
      GROUP BY m.linen_item_id, m.kind, m.source, LTRIM(RTRIM(ISNULL(m.washed_by, '')))
    `),
    request().query(`
      SELECT o.id, o.tag_number, o.status, o.guest_name, o.received_at, o.delivered_at, o.washed_by, o.wash_charge, r.room_number,
             ISNULL(SUM(i.quantity), 0) AS pieces, ISNULL(SUM(i.unit_price * i.quantity), 0) AS total
      FROM dbo.laundry_orders o
      LEFT JOIN dbo.laundry_order_items i ON i.order_id = o.id
      LEFT JOIN dbo.rooms r ON r.id = o.room_id
      WHERE o.lodge_id = @lodgeId AND CAST(o.received_at AS DATE) BETWEEN @fromDate AND @toDate
      GROUP BY o.id, o.tag_number, o.status, o.guest_name, o.received_at, o.delivered_at, o.washed_by, o.wash_charge, r.room_number
      ORDER BY o.received_at ASC
    `),
    housekeepingService.listLinen(lodgeId),
  ]);

  const blank = () => ({ changed: 0, sent: 0, received: 0, lost: 0, damaged: 0 });
  const FIELD = { CHANGED: 'changed', SENT: 'sent', RECEIVED: 'received', LOST: 'lost', DAMAGED: 'damaged' };
  const itemCounts = new Map();
  const washers = new Map();
  const totals = blank();
  for (const row of moves.recordset) {
    const field = FIELD[row.kind];
    const quantity = Number(row.quantity);
    const item = itemCounts.get(String(row.linen_item_id)) ?? blank();
    item[field] += quantity;
    itemCounts.set(String(row.linen_item_id), item);
    totals[field] += quantity;

    // Only what went through the wash belongs to a washer: a towel lost from a
    // room is nobody's shortfall but the lodge's.
    const washed = row.kind === 'SENT' || row.kind === 'RECEIVED' || row.source === 'LAUNDRY';
    if (!washed) continue;
    const key = row.washed_by.toLowerCase();
    const washer = washers.get(key) ?? { washedBy: row.washed_by, sent: 0, received: 0, lost: 0, damaged: 0, charge: 0 };
    washer[field] += quantity;
    // What the washer charged, where it was entered. Money, not a count.
    washer.charge = round2(washer.charge + Number(row.charge ?? 0));
    washers.set(key, washer);
  }

  const byItem = stock
    .filter((i) => i.isActive || itemCounts.has(String(i.id)))
    .map((i) => ({ name: i.name, ...(itemCounts.get(String(i.id)) ?? blank()), owned: i.owned, inWashNow: i.inLaundry }));

  const byWasher = [...washers.values()]
    .map((w) => ({ ...w, notBack: Math.max(0, w.sent - w.received - w.lost - w.damaged) }))
    .sort((a, b) => b.sent - a.sent);

  const orders = orderRows.recordset.map((row) => ({
    id: row.id,
    tagNumber: row.tag_number,
    status: row.status,
    guestName: row.guest_name || null,
    roomNumber: row.room_number || null,
    receivedAt: row.received_at,
    deliveredAt: row.delivered_at || null,
    pieces: Number(row.pieces),
    total: round2(Number(row.total)),
    washedBy: row.washed_by || null,
    washCharge: row.wash_charge == null ? null : Number(row.wash_charge),
  }));
  // vendorCharge is what outside laundries charged the lodge for these orders:
  // a cost, never part of what guests were billed. handedOverVendorCharge
  // mirrors handedOverValue/openValue's own split — profit only makes sense
  // over orders where both the guest charge and the vendor cost are settled,
  // not an order that's still open and may not even have a vendor price yet.
  const guest = {
    takenIn: orders.length,
    handedOver: 0,
    cancelled: 0,
    open: 0,
    pieces: 0,
    handedOverValue: 0,
    openValue: 0,
    vendorCharge: 0,
    handedOverVendorCharge: 0,
  };
  for (const o of orders) {
    if (o.status === 'CANCELLED') {
      guest.cancelled += 1;
      continue;
    }
    guest.pieces += o.pieces;
    guest.vendorCharge = round2(guest.vendorCharge + (o.washCharge ?? 0));
    if (o.status === 'DELIVERED') {
      guest.handedOver += 1;
      guest.handedOverValue = round2(guest.handedOverValue + o.total);
      guest.handedOverVendorCharge = round2(guest.handedOverVendorCharge + (o.washCharge ?? 0));
    } else {
      guest.open += 1;
      guest.openValue = round2(guest.openValue + o.total);
    }
  }
  guest.profit = round2(guest.handedOverValue - guest.handedOverVendorCharge);

  const ordersWithProfit = orders.map((o) => ({
    ...o,
    profit: o.status === 'CANCELLED' ? null : round2(o.total - (o.washCharge ?? 0)),
  }));

  return {
    fromDate,
    toDate,
    generatedAt: new Date().toISOString(),
    lodgeName: lodgeResult.recordset[0]?.name || '',
    linen: {
      totals: { ...totals, inWashNow: stock.reduce((n, i) => n + i.inLaundry, 0) },
      byItem,
      byWasher,
    },
    guest: { totals: guest, orders: ordersWithProfit },
  };
}

const ORDER_STATUSES = ['PENDING', 'QUEUED', 'PREPARING', 'READY', 'DELIVERED', 'CANCELLED'];
const ORDER_SOURCES = ['ROOM', 'TABLE', 'COUNTER'];

// An order belongs to the period by its order_date — the IST calendar day it
// was placed on, the same day the kitchen's own counters key off of. Delivered
// and cancelled orders are counted; a live order still in the queue when this
// report is pulled counts too, under whatever status it is currently in.
async function getFoodOrdersReport(lodgeId, fromDate, toDate) {
  const pool = await getPool();

  const lodgeResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT name FROM dbo.lodges WHERE id = @lodgeId');

  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT o.id, o.order_number, o.order_date, o.source,
             -- A room order taken at the counter carries its guest's identity
             -- on the booking, not typed again onto the order itself — same
             -- fallback listOrders/getOrder use for the live queue and billing.
             COALESCE(o.guest_name, bk.guest_name) AS guest_name,
             COALESCE(o.guest_phone, bk.guest_phone) AS guest_phone,
             o.status, o.subtotal, o.placed_at, o.delivered_at, o.cancelled_at, o.cancel_reason,
             r.room_number, t.label AS table_label,
             i.invoice_number, i.document_type, i.status AS invoice_status,
             i.booking_id AS invoice_booking_id, i.event_booking_id AS invoice_event_id
      FROM dbo.food_orders o
      LEFT JOIN dbo.rooms r ON r.id = o.room_id
      LEFT JOIN dbo.dining_tables t ON t.id = o.table_id
      LEFT JOIN dbo.bookings bk ON bk.id = o.booking_id
      -- The bill whatever its state: a voided one must still be reported, as voided.
      LEFT JOIN dbo.invoices i ON i.id = o.invoice_id
      WHERE o.lodge_id = @lodgeId AND o.order_date BETWEEN @fromDate AND @toDate
        AND o.bar_order_id IS NULL -- food ordered on a bar order is reported under Bar
      ORDER BY o.placed_at ASC
    `);

  const orderIds = result.recordset.map((row) => row.id);
  const itemCounts = new Map();
  if (orderIds.length > 0) {
    const itemsRequest = pool.request();
    orderIds.forEach((id, i) => itemsRequest.input(`o${i}`, sql.BigInt, id));
    const itemsResult = await itemsRequest.query(`
      SELECT order_id, SUM(quantity) AS qty
      FROM dbo.food_order_items
      WHERE order_id IN (${orderIds.map((_, i) => `@o${i}`).join(', ')})
      GROUP BY order_id
    `);
    for (const row of itemsResult.recordset) itemCounts.set(String(row.order_id), Number(row.qty));
  }

  // Bar drinks ordered on these restaurant orders are restaurant sales: counted with the order
  // they were ordered on (cancelled drinks and cancelled bar orders are left out).
  const drinksByOrder = new Map();
  if (orderIds.length > 0) {
    const drinksRequest = pool.request().input('lodgeId', sql.BigInt, lodgeId);
    orderIds.forEach((id, i) => drinksRequest.input(`d${i}`, sql.BigInt, id));
    const drinksResult = await drinksRequest.query(`
      SELECT bo.restaurant_order_id AS food_order_id, SUM(bi.quantity) AS qty, SUM(bi.line_total) AS amount
      FROM dbo.bar_orders bo
      JOIN dbo.bar_order_items bi ON bi.order_id = bo.id AND bi.is_cancelled = 0
      WHERE bo.lodge_id = @lodgeId AND bo.status <> 'CANCELLED'
        AND bo.restaurant_order_id IN (${orderIds.map((_, i) => `@d${i}`).join(', ')})
      GROUP BY bo.restaurant_order_id
    `);
    for (const row of drinksResult.recordset) {
      drinksByOrder.set(String(row.food_order_id), { qty: Number(row.qty), amount: round2(Number(row.amount)) });
    }
  }

  // Items sold: the same orders as the register above (restaurant only, no bar-linked
  // food), less cancelled orders and voided bills - what was actually sold.
  const itemsSold = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT it.item_name, it.portion_label, SUM(it.quantity) AS qty, SUM(it.line_total) AS amount
      FROM dbo.food_order_items it
      JOIN dbo.food_orders o ON o.id = it.order_id
      LEFT JOIN dbo.invoices i ON i.id = o.invoice_id
      WHERE o.lodge_id = @lodgeId AND o.order_date BETWEEN @fromDate AND @toDate
        AND o.bar_order_id IS NULL AND o.status <> 'CANCELLED'
        AND (i.id IS NULL OR i.status <> 'VOID')
      GROUP BY it.item_name, it.portion_label
      ORDER BY SUM(it.line_total) DESC, it.item_name
    `);

  const drinksSold = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT bi.item_name, bi.size_label, SUM(bi.quantity) AS qty, SUM(bi.line_total) AS amount
      FROM dbo.bar_order_items bi
      JOIN dbo.bar_orders bo ON bo.id = bi.order_id
      JOIN dbo.food_orders o ON o.id = bo.restaurant_order_id
      LEFT JOIN dbo.invoices i ON i.id = o.invoice_id
      WHERE o.lodge_id = @lodgeId AND o.order_date BETWEEN @fromDate AND @toDate
        AND o.bar_order_id IS NULL AND o.status <> 'CANCELLED'
        AND bo.status <> 'CANCELLED' AND bi.is_cancelled = 0
        AND (i.id IS NULL OR i.status <> 'VOID')
      GROUP BY bi.item_name, bi.size_label
      ORDER BY SUM(bi.line_total) DESC, bi.item_name
    `);

  const allOrders = result.recordset.map((row) => ({
    id: row.id,
    orderNumber: row.order_number,
    orderDate: toIsoDate(row.order_date),
    source: row.source,
    roomNumber: row.room_number || null,
    tableLabel: row.table_label || null,
    guestName: row.guest_name || null,
    guestPhone: row.guest_phone || null,
    status: row.status,
    itemCount: (itemCounts.get(String(row.id)) || 0) + (drinksByOrder.get(String(row.id))?.qty || 0),
    // Dishes plus any bar drinks ordered on this order.
    drinksTotal: drinksByOrder.get(String(row.id))?.amount || 0,
    subtotal: round2(Number(row.subtotal) + (drinksByOrder.get(String(row.id))?.amount || 0)),
    placedAt: row.placed_at,
    deliveredAt: row.delivered_at || null,
    cancelledAt: row.cancelled_at || null,
    cancelReason: row.cancel_reason || null,
    invoiceNumber: row.invoice_number || null,
    documentType: row.document_type || null,
    billed: row.invoice_number != null && row.invoice_status === 'ISSUED',
    // Its bill was voided: not sales, and not waiting to be billed either.
    voided: row.invoice_status === 'VOID',
    // Which kind of bill carried it: a dedicated food bill, or room service riding
    // on a stay (or function) bill. Either way it is restaurant revenue.
    billedOn: row.invoice_number == null ? null : row.invoice_booking_id != null ? 'STAY' : row.invoice_event_id != null ? 'EVENT' : 'FOOD',
  }));

  // An order whose bill was voided is not part of this report at all: it is left
  // out of the list and every count and total. Only the memo below says that some
  // were left out, so the gap is visible rather than silent.
  const orders = allOrders.filter((o) => !o.voided);
  const byStatus = Object.fromEntries(ORDER_STATUSES.map((s) => [s, 0]));
  const bySource = Object.fromEntries(ORDER_SOURCES.map((s) => [s, 0]));
  let deliveredCount = 0;
  let deliveredValue = 0;
  let cancelledCount = 0;
  let billedCount = 0;
  let billedValue = 0;
  let unbilledDeliveredValue = 0;
  let voidedCount = 0;
  let voidedValue = 0;
  let onStayBillValue = 0;
  for (const o of allOrders) {
    if (o.voided) {
      voidedCount += 1;
      voidedValue = round2(voidedValue + o.subtotal);
    }
  }

  for (const order of orders) {
    if (byStatus[order.status] === undefined) byStatus[order.status] = 0;
    byStatus[order.status] += 1;
    if (bySource[order.source] === undefined) bySource[order.source] = 0;
    bySource[order.source] += 1;

    if (order.status === 'CANCELLED') {
      cancelledCount += 1;
      continue;
    }
    if (order.status === 'DELIVERED') {
      deliveredCount += 1;
      deliveredValue = round2(deliveredValue + order.subtotal);
    }
    if (order.billed) {
      billedCount += 1;
      billedValue = round2(billedValue + order.subtotal);
      if (order.billedOn === 'STAY') onStayBillValue = round2(onStayBillValue + order.subtotal);
    } else if (order.status === 'DELIVERED') {
      unbilledDeliveredValue = round2(unbilledDeliveredValue + order.subtotal);
    }
  }

  return {
    fromDate,
    toDate,
    generatedAt: new Date().toISOString(),
    lodgeName: lodgeResult.recordset[0]?.name || '',
    summary: {
      totalOrders: orders.length,
      byStatus,
      bySource,
      deliveredCount,
      deliveredValue,
      cancelledCount,
      billedCount,
      billedValue,
      unbilledDeliveredValue,
      voidedCount,
      voidedValue,
      // Part of billedValue that went out on guests' room bills.
      onStayBillValue,
    },
    orders,
    byItem: [
      ...itemsSold.recordset.map((r) => ({
        name: r.item_name,
        portion: r.portion_label || '',
        quantity: Number(r.qty),
        amount: round2(Number(r.amount)),
        kind: 'FOOD',
      })),
      // Bar drinks ordered on restaurant orders.
      ...drinksSold.recordset.map((r) => ({
        name: r.item_name,
        portion: r.size_label || '',
        quantity: Number(r.qty),
        amount: round2(Number(r.amount)),
        kind: 'DRINK',
      })),
    ].sort((a, b) => b.amount - a.amount),
  };
}

// ---------------------------------------------------------------------------
// Analytics overview — cross-stream aggregates for the Overview/Functions/Food
// tabs. Kept separate from the register-style reports above: those answer
// "list every booking/event/order", this answers "how did the property do,
// shaped for a chart" — different enough queries that bolting them onto the
// existing reports would mean fetching (and discarding) a full register just
// to draw a line chart.
// ---------------------------------------------------------------------------

// An invoice's revenue, split into the stream it belongs to. STAY and EVENT
// invoices are told apart by event_booking_id (mirrors billing.service's
// mapInvoice kind test); an EVENT invoice's "room" columns actually hold the
// venue/catering charge, never room revenue, so it is never added to
// roomRevenue even when event_booking_id is set. food_subtotal is added to
// foodRevenue regardless of which invoice carries it — a stay's invoice can
// include room-service food, and that slice is food revenue wherever it rides.
const STREAM_REVENUE_EXPR = `
  SUM(CASE WHEN i.event_booking_id IS NULL THEN i.room_subtotal + i.cgst_amount + i.sgst_amount ELSE 0 END) AS room_revenue,
  SUM(CASE WHEN i.event_booking_id IS NOT NULL THEN i.room_subtotal + i.cgst_amount + i.sgst_amount ELSE 0 END) AS function_revenue,
  SUM(ISNULL(i.food_subtotal, 0) + ISNULL(i.food_cgst_amount, 0) + ISNULL(i.food_sgst_amount, 0)) AS food_revenue,
  SUM(ISNULL(i.service_subtotal, 0) + ISNULL(i.service_cgst_amount, 0) + ISNULL(i.service_sgst_amount, 0)) AS service_revenue
`;

// Revenue per calendar day, split by stream, dated by when the bill was
// issued — the same basis Overview's hero and getCollectionsInPeriod use,
// since a chart of "how the month went" has to move with when money was
// actually billed, not with when a stay happened to start.
async function getDailyRevenueByStream(pool, lodgeId, fromDate, toDate) {
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT CAST(i.created_at AS DATE) AS day, ${STREAM_REVENUE_EXPR}
      FROM dbo.invoices i
      WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
        AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
      GROUP BY CAST(i.created_at AS DATE)
    `);

  const byDate = new Map();
  for (const row of result.recordset) {
    byDate.set(toIsoDate(row.day), {
      roomRevenue: round2(Number(row.room_revenue)),
      functionRevenue: round2(Number(row.function_revenue)),
      foodRevenue: round2(Number(row.food_revenue)),
      serviceRevenue: round2(Number(row.service_revenue)),
    });
  }
  return byDate;
}

// Occupied rooms per calendar day, optionally narrowed to one room category —
// the per-day overlap loop getOccupancyReport already runs, generalised so
// occupancyByCategory can reuse it instead of re-deriving the same logic.
async function getOccupiedRoomsByDate(pool, lodgeId, fromDate, toDate, categoryId = null) {
  const request = pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate);
  if (categoryId != null) request.input('categoryId', sql.BigInt, categoryId);

  const categoryJoin = categoryId != null ? 'JOIN dbo.rooms r ON r.id = br.room_id' : '';
  const categoryFilter = categoryId != null ? 'AND r.category_id = @categoryId' : '';

  const result = await request.query(`
    SELECT br.room_id, br.check_in_date, br.check_out_date
    FROM dbo.booking_rooms br
    JOIN dbo.bookings b ON b.id = br.booking_id
    ${categoryJoin}
    WHERE b.lodge_id = @lodgeId AND br.status IN ('CHECKED_IN', 'CHECKED_OUT')
      AND br.check_in_date < DATEADD(day, 1, @toDate) AND COALESCE(br.check_out_date, '9999-12-31') > @fromDate
      ${categoryFilter}
  `);

  const dates = datesInRange(fromDate, toDate);
  const occupiedByDate = new Map(dates.map((d) => [d, new Set()]));
  for (const row of result.recordset) {
    const stayStart = toIsoDate(row.check_in_date);
    const stayEnd = toIsoDate(row.check_out_date) ?? openStayEnd();
    for (const date of dates) {
      if (date >= stayStart && date < stayEnd) occupiedByDate.get(date).add(row.room_id);
    }
  }
  return occupiedByDate;
}

// event_bookings.start_at is DATETIMEOFFSET, not DATE — comparing it to a
// plain @fromDate/@toDate would compare across types and silently coerce.
// getEventsReport already carries this exact pair; reused here so the
// pipeline/venue queries bound a function's day the same way its own report
// does, IST midnight to IST midnight.
function eventDateBounds(fromDate, toDate) {
  const from = new Date(`${fromDate}T00:00:00+05:30`);
  const to = new Date(`${toDate}T00:00:00+05:30`);
  to.setUTCDate(to.getUTCDate() + 1);
  return { from, to };
}

// The immediately preceding span of the same length — "the 7 days before
// this 7-day range", "the 30 days before this month". The default comparison,
// since it works for any range the date pickers can produce, not just a
// whole calendar month.
function shiftPriorPeriod(fromDate, toDate) {
  const from = new Date(`${fromDate}T00:00:00Z`);
  const to = new Date(`${toDate}T00:00:00Z`);
  const days = Math.round((to - from) / 86400000) + 1;
  const priorTo = new Date(from);
  priorTo.setUTCDate(priorTo.getUTCDate() - 1);
  const priorFrom = new Date(priorTo);
  priorFrom.setUTCDate(priorFrom.getUTCDate() - (days - 1));
  return { fromDate: toIsoDate(priorFrom), toDate: toIsoDate(priorTo) };
}

// The same span exactly one year earlier — "September 2025" for "September
// 2026". Read literally off the calendar (subtract a year from each date)
// rather than by day-count, so a whole-month range compares against the same
// whole month last year even when the two years' month lengths differ.
function shiftPriorYear(fromDate, toDate) {
  const shiftYear = (iso) => {
    const [y, m, d] = iso.split('-').map(Number);
    return `${y - 1}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
  };
  return { fromDate: shiftYear(fromDate), toDate: shiftYear(toDate) };
}

const COMPARE_MODES = ['previous_period', 'previous_year'];

async function getAnalyticsOverview(lodgeId, fromDate, toDate, compareMode = 'previous_period') {
  const pool = await getPool();

  const lodgeResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT name FROM dbo.lodges WHERE id = @lodgeId');

  const totalRoomsResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT COUNT(*) AS total FROM dbo.rooms WHERE lodge_id = @lodgeId AND is_active = 1');
  const totalRooms = totalRoomsResult.recordset[0].total;

  const dates = datesInRange(fromDate, toDate);
  const [revenueByDate, occupiedByDate] = await Promise.all([
    getDailyRevenueByStream(pool, lodgeId, fromDate, toDate),
    getOccupiedRoomsByDate(pool, lodgeId, fromDate, toDate),
  ]);

  const dailyTrend = dates.map((date) => {
    const rev = revenueByDate.get(date) || { roomRevenue: 0, functionRevenue: 0, foodRevenue: 0, serviceRevenue: 0 };
    const occupiedRooms = occupiedByDate.get(date).size;
    return {
      date,
      roomRevenue: rev.roomRevenue,
      functionRevenue: rev.functionRevenue,
      foodRevenue: rev.foodRevenue,
      serviceRevenue: rev.serviceRevenue,
      totalRevenue: round2(rev.roomRevenue + rev.functionRevenue + rev.foodRevenue + rev.serviceRevenue),
      occupiedRooms,
      totalRooms,
      occupancyPercent: totalRooms > 0 ? round2((occupiedRooms / totalRooms) * 100) : 0,
    };
  });

  const priorRange = compareMode === 'previous_year'
    ? shiftPriorYear(fromDate, toDate)
    : shiftPriorPeriod(fromDate, toDate);
  const priorRevenueByDate = await getDailyRevenueByStream(pool, lodgeId, priorRange.fromDate, priorRange.toDate);
  const priorDailyTrend = datesInRange(priorRange.fromDate, priorRange.toDate).map((date) => {
    const rev = priorRevenueByDate.get(date) || { roomRevenue: 0, functionRevenue: 0, foodRevenue: 0, serviceRevenue: 0 };
    return {
      date,
      totalRevenue: round2(rev.roomRevenue + rev.functionRevenue + rev.foodRevenue + rev.serviceRevenue),
    };
  });

  const revenueByRoomCategoryResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT rc.id AS category_id, rc.name AS category_name,
             SUM((i.room_subtotal + i.cgst_amount + i.sgst_amount)
                 * CASE WHEN bt.total > 0 THEN CAST(br.total_price AS DECIMAL(18,6)) / bt.total
                        ELSE CAST(1 AS DECIMAL(18,6)) / bt.n END) AS revenue
      FROM dbo.invoices i
      JOIN dbo.bookings b ON b.id = i.booking_id
      JOIN dbo.booking_rooms br ON br.booking_id = b.id AND br.status <> 'CANCELLED'
      CROSS APPLY (
        SELECT SUM(x.total_price) AS total, COUNT(*) AS n
        FROM dbo.booking_rooms x WHERE x.booking_id = b.id AND x.status <> 'CANCELLED'
      ) bt
      JOIN dbo.rooms r ON r.id = br.room_id
      JOIN dbo.room_categories rc ON rc.id = r.category_id
      WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED' AND i.event_booking_id IS NULL
        AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
      GROUP BY rc.id, rc.name
      ORDER BY revenue DESC
    `);
  const revenueByRoomCategory = revenueByRoomCategoryResult.recordset.map((row) => ({
    categoryId: row.category_id,
    categoryName: row.category_name,
    revenue: round2(Number(row.revenue)),
  }));

  const revenueByFunctionTypeResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT e.event_type, COUNT(*) AS cnt,
             SUM(i.room_subtotal + i.cgst_amount + i.sgst_amount + ISNULL(i.food_subtotal, 0) + ISNULL(i.food_cgst_amount, 0) + ISNULL(i.food_sgst_amount, 0)) AS revenue
      FROM dbo.invoices i
      JOIN dbo.event_bookings e ON e.id = i.event_booking_id
      WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
        AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
      GROUP BY e.event_type
      ORDER BY revenue DESC
    `);
  const revenueByFunctionType = revenueByFunctionTypeResult.recordset.map((row) => ({
    eventType: row.event_type,
    count: row.cnt,
    revenue: round2(Number(row.revenue)),
  }));

  // Payment mix across all three streams, invoices only (advances are a
  // deposit against a bill not yet issued, so mixing them in here would count
  // some of this period's money twice once the bill it belongs to lands in a
  // later period's mix).
  const paymentMixResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT pl.method, SUM(pl.amount) AS amount
      FROM dbo.payment_lines pl
      JOIN dbo.invoices i ON i.id = pl.invoice_id
      WHERE pl.lodge_id = @lodgeId AND i.lodge_id = @lodgeId AND i.status = 'ISSUED'
        AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
      GROUP BY pl.method
    `);
  const paymentMixByMethod = new Map(
    paymentMixResult.recordset.map((row) => [row.method, round2(Number(row.amount))])
  );
  const paymentMix = [...PAYMENT_METHODS, 'UNRECORDED']
    .filter((m) => paymentMixByMethod.has(m))
    .map((method) => ({ method, amount: paymentMixByMethod.get(method) }));

  // What was billed but left on credit in the same period, so the mix still adds up to the bills written:
  // cash + UPI + card + credit. Shown as its own slice; it is not money received.
  const creditMixResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT COALESCE(SUM(credit_amount), 0) AS amount
      FROM dbo.invoices
      WHERE lodge_id = @lodgeId AND status = 'ISSUED' AND credit_amount > 0
        AND CAST(created_at AS DATE) BETWEEN @fromDate AND @toDate
    `);
  const creditMix = round2(Number(creditMixResult.recordset[0]?.amount ?? 0));
  if (creditMix > 0) paymentMix.push({ method: 'CREDIT', amount: creditMix });

  const topGuestsResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT TOP 10 b.guest_name, b.guest_phone,
             SUM(b.total_price) AS spend, COUNT(*) AS cnt
      FROM dbo.bookings b
      WHERE b.lodge_id = @lodgeId AND b.status <> 'CANCELLED'
        AND b.check_in_date BETWEEN @fromDate AND @toDate
      GROUP BY b.guest_name, b.guest_phone
      ORDER BY spend DESC
    `);
  const topGuests = topGuestsResult.recordset.map((row) => ({
    guestName: row.guest_name,
    guestPhone: row.guest_phone,
    totalSpend: round2(Number(row.spend)),
    bookingCount: row.cnt,
  }));

  // Pipeline is by *value on offer at each stage*, not billed revenue — a
  // CONFIRMED function's total_amount hasn't been billed yet, and the point
  // of this table is to show what is moving through the stages, not what has
  // landed (that's revenueByFunctionType and the GST report's job).
  const pipelineBounds = eventDateBounds(fromDate, toDate);
  const pipelineResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.DateTimeOffset, pipelineBounds.from)
    .input('toDate', sql.DateTimeOffset, pipelineBounds.to)
    .query(`
      SELECT status, COUNT(*) AS cnt, SUM(total_amount) AS value
      FROM dbo.event_bookings
      WHERE lodge_id = @lodgeId AND start_at >= @fromDate AND start_at < @toDate
      GROUP BY status
    `);
  const pipelineByStatus = new Map(
    pipelineResult.recordset.map((row) => [row.status, { count: row.cnt, value: round2(Number(row.value)) }])
  );
  const functionsPipeline = EVENT_STATUSES.map((status) => ({
    status,
    count: pipelineByStatus.get(status)?.count ?? 0,
    value: pipelineByStatus.get(status)?.value ?? 0,
  }));

  // Forward-looking regardless of the report's own date range — "what's
  // coming up" is a different question to "how did the period do", and an
  // owner asking it does not want it narrowed to whatever month they last
  // had the reports page open on.
  const upcomingResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`
      SELECT TOP 20 e.id, e.title, e.event_type, e.start_at, e.end_at, e.status,
             e.total_amount, e.advance_amount, v.name AS venue_name
      FROM dbo.event_bookings e
      JOIN dbo.event_venues v ON v.id = e.venue_id
      WHERE e.lodge_id = @lodgeId AND e.status = 'CONFIRMED'
        AND e.start_at >= SYSDATETIMEOFFSET()
      ORDER BY e.start_at ASC
    `);
  const upcomingFunctions = upcomingResult.recordset.map((row) => ({
    id: row.id,
    title: row.title,
    eventType: row.event_type,
    venueName: row.venue_name,
    startAt: row.start_at,
    endAt: row.end_at,
    status: row.status,
    totalAmount: round2(Number(row.total_amount)),
    advanceAmount: round2(Number(row.advance_amount)),
  }));

  const venueBounds = eventDateBounds(fromDate, toDate);
  const venueUtilizationResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.DateTimeOffset, venueBounds.from)
    .input('toDate', sql.DateTimeOffset, venueBounds.to)
    .query(`
      SELECT v.id AS venue_id, v.name AS venue_name, COUNT(*) AS cnt
      FROM dbo.event_bookings e
      JOIN dbo.event_venues v ON v.id = e.venue_id
      WHERE e.lodge_id = @lodgeId AND e.start_at >= @fromDate AND e.start_at < @toDate
        AND e.status <> 'CANCELLED'
      GROUP BY v.id, v.name
      ORDER BY cnt DESC
    `);
  const venueUtilization = venueUtilizationResult.recordset.map((row) => ({
    venueId: row.venue_id,
    venueName: row.venue_name,
    eventCount: row.cnt,
  }));

  const ordersByHourResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT DATEPART(HOUR, placed_at) AS hr, COUNT(*) AS cnt
      FROM dbo.food_orders
      WHERE lodge_id = @lodgeId AND order_date BETWEEN @fromDate AND @toDate AND bar_order_id IS NULL
      GROUP BY DATEPART(HOUR, placed_at)
    `);
  const ordersByHourMap = new Map(ordersByHourResult.recordset.map((row) => [row.hr, row.cnt]));
  const ordersByHour = Array.from({ length: 24 }, (_, hour) => ({
    hour,
    orderCount: ordersByHourMap.get(hour) ?? 0,
  }));

  const topFoodItemsResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT TOP 10 foi.item_name,
             SUM(foi.quantity) AS qty,
             SUM(foi.quantity * foi.unit_price) AS revenue
      FROM dbo.food_order_items foi
      JOIN dbo.food_orders fo ON fo.id = foi.order_id
      WHERE fo.lodge_id = @lodgeId AND fo.order_date BETWEEN @fromDate AND @toDate
        AND fo.status <> 'CANCELLED' AND fo.bar_order_id IS NULL
      GROUP BY foi.item_name
      ORDER BY revenue DESC
    `);
  const topFoodItems = topFoodItemsResult.recordset.map((row) => ({
    itemName: row.item_name,
    quantity: Number(row.qty),
    revenue: round2(Number(row.revenue)),
  }));

  return {
    fromDate,
    toDate,
    generatedAt: new Date().toISOString(),
    lodgeName: lodgeResult.recordset[0]?.name || '',
    compareMode,
    dailyTrend,
    priorPeriod: { fromDate: priorRange.fromDate, toDate: priorRange.toDate, dailyTrend: priorDailyTrend },
    revenueByRoomCategory,
    revenueByFunctionType,
    paymentMix,
    topGuests,
    functionsPipeline,
    upcomingFunctions,
    venueUtilization,
    ordersByHour,
    topFoodItems,
  };
}

// Room-specific figures the Rooms tab needs beyond the booking register:
// RevPAR, average length of stay, cancellation rate, an occupancy trend line,
// a length-of-stay histogram, and occupancy broken out by category.
async function getRoomsAnalytics(lodgeId, fromDate, toDate) {
  const pool = await getPool();
  const dates = datesInRange(fromDate, toDate);

  const categoriesResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`
      SELECT rc.id AS category_id, rc.name AS category_name, COUNT(r.id) AS room_count
      FROM dbo.room_categories rc
      JOIN dbo.rooms r ON r.category_id = rc.id AND r.is_active = 1
      WHERE rc.lodge_id = @lodgeId AND rc.is_active = 1
      GROUP BY rc.id, rc.name
    `);
  const totalRooms = categoriesResult.recordset.reduce((sum, row) => sum + row.room_count, 0);

  const occupiedByDate = await getOccupiedRoomsByDate(pool, lodgeId, fromDate, toDate);
  const occupancyTrend = dates.map((date) => {
    const occupiedRooms = occupiedByDate.get(date).size;
    return {
      date,
      occupiedRooms,
      totalRooms,
      occupancyPercent: totalRooms > 0 ? round2((occupiedRooms / totalRooms) * 100) : 0,
    };
  });

  const occupiedRoomNights = occupancyTrend.reduce((sum, d) => sum + d.occupiedRooms, 0);
  const totalRoomNights = totalRooms * dates.length;

  const roomRevenueResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT SUM(i.room_subtotal + i.cgst_amount + i.sgst_amount) AS revenue
      FROM dbo.invoices i
      WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED' AND i.event_booking_id IS NULL
        AND i.booking_id IS NOT NULL
        AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
    `);
  const roomRevenue = round2(Number(roomRevenueResult.recordset[0].revenue ?? 0));
  const revpar = totalRoomNights > 0 ? round2(roomRevenue / totalRoomNights) : 0;

  const stayStatsResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT status, DATEDIFF(day, check_in_date, COALESCE(check_out_date, CAST(DATEADD(minute, 330, SYSUTCDATETIME()) AS DATE))) AS nights
      FROM dbo.bookings
      WHERE lodge_id = @lodgeId AND check_in_date BETWEEN @fromDate AND @toDate
    `);
  let cancelledCount = 0;
  let activeCount = 0;
  let nightsSum = 0;
  // Nights <= 0 (a same-day booking) has no bucket of its own and files
  // under '1' — the shortest stay this histogram distinguishes.
  const losBuckets = { '1': 0, '2': 0, '3': 0, '4+': 0 };
  for (const row of stayStatsResult.recordset) {
    if (row.status === 'CANCELLED') {
      cancelledCount += 1;
      continue;
    }
    activeCount += 1;
    nightsSum += row.nights;
    const bucket = row.nights >= 4 ? '4+' : String(Math.max(1, row.nights));
    losBuckets[bucket] += 1;
  }
  const totalStays = cancelledCount + activeCount;
  const alos = activeCount > 0 ? round2(nightsSum / activeCount) : 0;
  const cancellationRate = totalStays > 0 ? round2((cancelledCount / totalStays) * 100) : 0;
  const losHistogram = ['1', '2', '3', '4+'].map((bucket) => ({ bucket, count: losBuckets[bucket] }));

  // Occupancy by category runs the same per-day overlap loop once per
  // category — categories per lodge number in the single digits, so this
  // stays a handful of queries rather than needing a combined GROUP BY.
  const occupancyByCategory = [];
  for (const cat of categoriesResult.recordset) {
    const catOccupiedByDate = await getOccupiedRoomsByDate(pool, lodgeId, fromDate, toDate, cat.category_id);
    const occupiedNights = dates.reduce((sum, d) => sum + catOccupiedByDate.get(d).size, 0);
    const availableNights = cat.room_count * dates.length;
    occupancyByCategory.push({
      categoryId: cat.category_id,
      categoryName: cat.category_name,
      occupiedNights,
      availableNights,
      occupancyPercent: availableNights > 0 ? round2((occupiedNights / availableNights) * 100) : 0,
    });
  }

  return {
    fromDate,
    toDate,
    generatedAt: new Date().toISOString(),
    revpar,
    alos,
    cancellationRate,
    occupancyTrend,
    losHistogram,
    occupancyByCategory,
  };
}

// ---------------------------------------------------------------------------
// Profit & Loss
// ---------------------------------------------------------------------------
//
// Revenue net of GST (taxable value — GST collected is the government's
// money, never the hotel's income) minus operating expenses minus
// depreciation. Depreciation is WDV at Income Tax Act block rates (see
// assets/depreciation.js), apportioned to whatever slice of each financial
// year falls inside the report's date range.

// Taxable (net-of-GST) revenue by stream, for exactly the identity
// billFigures/getGstSummary use elsewhere: taxable = gross − discount − tax.
// A dedicated query rather than reusing getGstSummary's per-invoice loop —
// P/L only needs the three stream totals, not every invoice row.
async function getRevenueByStream(pool, lodgeId, fromDate, toDate) {
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT i.room_subtotal, i.food_subtotal, i.cgst_amount, i.sgst_amount,
             i.food_cgst_amount, i.food_sgst_amount, i.discount_amount, i.food_discount_amount, i.bar_discount_amount, i.event_booking_id,
             i.service_subtotal, i.service_cgst_amount, i.service_sgst_amount,
             i.bar_subtotal, i.bar_food_subtotal, i.bar_tax_amount, i.bar_food_tax_amount
      FROM dbo.invoices i
      WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
        AND CAST(i.created_at AS DATE) BETWEEN @fromDate AND @toDate
    `);

  let roomRevenue = 0;
  let functionRevenue = 0;
  let foodRevenue = 0;
  let serviceRevenue = 0;
  for (const row of result.recordset) {
    const figures = billFigures(row);
    if (row.event_booking_id != null) {
      functionRevenue = round2(functionRevenue + figures.roomTaxable);
    } else {
      roomRevenue = round2(roomRevenue + figures.roomTaxable);
    }
    foodRevenue = round2(foodRevenue + figures.foodTaxable);
    serviceRevenue = round2(serviceRevenue + figures.serviceTaxable);
  }
  return {
    roomRevenue,
    functionRevenue,
    foodRevenue,
    serviceRevenue,
    totalRevenue: round2(roomRevenue + functionRevenue + foodRevenue + serviceRevenue),
  };
}

// Money the property keeps when a stay or function is cancelled — the
// advance retained, net of whatever was refunded. This is real revenue,
// but it never flows through dbo.invoices (a cancelled booking is never
// billed), so getRevenueByStream above can't see it; the booking register's
// own getCollectionsInPeriod reads the bookings half of this same figure
// for its cash-basis Collections tile, but that's a separate function from
// the P&L, so it's re-read here rather than assuming that call already ran.
// Dated by cancelled_at — the day the advance stopped being a refundable
// deposit and became income — not by when the stay/function was booked.
async function getCancellationChargesKept(pool, lodgeId, fromDate, toDate) {
  const bookings = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT ISNULL(SUM(cancellation_charge), 0) AS total
      FROM dbo.bookings
      WHERE lodge_id = @lodgeId AND status = 'CANCELLED' AND cancellation_charge > 0
        AND CAST(cancelled_at AS DATE) BETWEEN @fromDate AND @toDate
    `);
  const events = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT ISNULL(SUM(cancellation_charge), 0) AS total
      FROM dbo.event_bookings
      WHERE lodge_id = @lodgeId AND status = 'CANCELLED' AND cancellation_charge > 0
        AND CAST(cancelled_at AS DATE) BETWEEN @fromDate AND @toDate
    `);
  const roomsKept = round2(Number(bookings.recordset[0].total));
  const functionsKept = round2(Number(events.recordset[0].total));
  return { roomsKept, functionsKept, total: round2(roomsKept + functionsKept) };
}

// Operating expenses in the period, grouped by category — the P/L's cost
// side besides depreciation. Asset *purchases* specifically are excluded: a
// purchase is capital expenditure, and its cost already reaches the P/L
// through depreciation instead — counting the full purchase price *and*
// depreciating it would double-charge the same rupee. AMC/warranty coverage
// and repair costs (also logged against an asset, via the same asset_id) are
// genuine period expenses and stay in — only the purchase row itself is
// capital. logAssetExpense (assets.service.js) is the only writer of that
// title, so the prefix match is exact, not a guess.
//
// Categories tagged is_interest/is_tax (see migration 097) are excluded
// here too — they surface as their own P/L rows (getInterestAndTax below)
// instead of being buried inside "Expenses", so Operating Profit isn't
// double-counting loan interest or income tax as an operating cost.
async function getExpensesByCategory(pool, lodgeId, fromDate, toDate) {
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT ec.id AS category_id, ec.name AS category_name, SUM(e.amount) AS total
      FROM dbo.expenses e
      JOIN dbo.expense_categories ec ON ec.id = e.category_id
      WHERE e.lodge_id = @lodgeId
        AND e.expense_date BETWEEN @fromDate AND @toDate
        AND e.title NOT LIKE 'Asset purchase:%'
        AND ec.is_interest = 0 AND ec.is_tax = 0
      GROUP BY ec.id, ec.name
      ORDER BY total DESC
    `);
  const byCategory = result.recordset.map((row) => ({
    categoryId: row.category_id,
    categoryName: row.category_name,
    amount: round2(Number(row.total)),
  }));
  return {
    byCategory,
    totalExpenses: round2(byCategory.reduce((sum, c) => sum + c.amount, 0)),
  };
}

// Interest (loan EMI interest) and Tax (income tax paid) in the period —
// each the sum of expenses filed under a category an owner tagged
// is_interest / is_tax. null (not 0) when nothing is tagged yet, so the
// report can render a dash rather than implying "confirmed zero interest"
// for a lodge that just hasn't tagged a category.
async function getInterestAndTax(pool, lodgeId, fromDate, toDate) {
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT
        (SELECT COUNT(*) FROM dbo.expense_categories WHERE lodge_id = @lodgeId AND is_interest = 1) AS interest_tagged,
        (SELECT COUNT(*) FROM dbo.expense_categories WHERE lodge_id = @lodgeId AND is_tax = 1) AS tax_tagged,
        ISNULL((
          SELECT SUM(e.amount) FROM dbo.expenses e
          JOIN dbo.expense_categories ec ON ec.id = e.category_id
          WHERE e.lodge_id = @lodgeId AND ec.is_interest = 1
            AND e.expense_date BETWEEN @fromDate AND @toDate
        ), 0) AS interest_total,
        ISNULL((
          SELECT SUM(e.amount) FROM dbo.expenses e
          JOIN dbo.expense_categories ec ON ec.id = e.category_id
          WHERE e.lodge_id = @lodgeId AND ec.is_tax = 1
            AND e.expense_date BETWEEN @fromDate AND @toDate
        ), 0) AS tax_total
    `);
  const row = result.recordset[0];
  return {
    interest: row.interest_tagged > 0 ? round2(Number(row.interest_total)) : null,
    tax: row.tax_tagged > 0 ? round2(Number(row.tax_total)) : null,
  };
}

// Other income in the period, grouped by category — money the property took
// in that isn't room/food/function billing (interest, scrap sale, rent from
// a shop on the premises, a refund received). Same shape as
// getExpensesByCategory: amount is what was earned, regardless of how much
// of it has actually been received yet (payment_status), matching how the
// booking/GST reports already treat billed vs. collected as separate
// questions — this is the accrual figure the P/L's revenue side needs.
async function getOtherIncomeByCategory(pool, lodgeId, fromDate, toDate) {
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT ic.id AS category_id, ic.name AS category_name, SUM(i.amount) AS total
      FROM dbo.income_entries i
      JOIN dbo.income_categories ic ON ic.id = i.category_id
      WHERE i.lodge_id = @lodgeId
        AND i.income_date BETWEEN @fromDate AND @toDate
      GROUP BY ic.id, ic.name
      ORDER BY total DESC
    `);
  const byCategory = result.recordset.map((row) => ({
    categoryId: row.category_id,
    categoryName: row.category_name,
    amount: round2(Number(row.total)),
  }));
  return {
    byCategory,
    totalOtherIncome: round2(byCategory.reduce((sum, c) => sum + c.amount, 0)),
  };
}

// The ten Screener-style P/L figures for one period — Sales through Net
// Profit — shared by both the single-period report and each column of the
// multi-year history below, so the two can never compute a figure two
// different ways.
async function computePeriodFigures(pool, lodgeId, fromDate, toDate, assets) {
  const [revenue, otherIncome, expenses, interestAndTax, cancellationCharges] = await Promise.all([
    getRevenueByStream(pool, lodgeId, fromDate, toDate),
    getOtherIncomeByCategory(pool, lodgeId, fromDate, toDate),
    getExpensesByCategory(pool, lodgeId, fromDate, toDate),
    getInterestAndTax(pool, lodgeId, fromDate, toDate),
    getCancellationChargesKept(pool, lodgeId, fromDate, toDate),
  ]);

  const depreciation = depreciationForAssets(assets, fromDate, toDate);

  // Cancellation charges retained are real revenue (the advance stopped
  // being refundable and became income) but never pass through
  // dbo.invoices, so they're folded into Sales here rather than left
  // invisible to the P&L — see getCancellationChargesKept.
  const sales = round2(revenue.totalRevenue + cancellationCharges.total);
  const operatingProfit = round2(sales - expenses.totalExpenses);
  const opmPercent = sales > 0 ? round2((operatingProfit / sales) * 100) : null;
  const interest = interestAndTax.interest ?? 0;
  const profitBeforeTax = round2(
    operatingProfit + otherIncome.totalOtherIncome - interest - depreciation.totalDepreciation
  );
  const tax = interestAndTax.tax ?? 0;
  const taxPercent = interestAndTax.tax != null && profitBeforeTax !== 0
    ? round2((tax / profitBeforeTax) * 100)
    : null;
  const netProfit = round2(profitBeforeTax - tax);

  return {
    fromDate,
    toDate,
    sales,
    revenue,
    // Kept alongside `sales` (which already includes it) so a reader can
    // see how much of Sales is billed invoice revenue vs. retained
    // cancellation charges, without having to re-derive the split.
    cancellationCharges,
    expenses,
    operatingProfit,
    opmPercent,
    otherIncome,
    totalOtherIncome: otherIncome.totalOtherIncome,
    // null means "no category tagged yet", not "confirmed zero" — the
    // frontend renders that as a dash, same reasoning as depreciation's
    // skipped list flags what it couldn't compute rather than guessing 0.
    interest: interestAndTax.interest,
    depreciation: {
      totalDepreciation: depreciation.totalDepreciation,
      totalBookValue: depreciation.totalBookValue,
      byAsset: depreciation.byAsset,
      skipped: depreciation.skipped,
    },
    profitBeforeTax,
    tax: interestAndTax.tax,
    taxPercent,
    netProfit,
  };
}

async function getProfitLossReport(lodgeId, fromDate, toDate) {
  const pool = await getPool();

  const lodgeResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT name FROM dbo.lodges WHERE id = @lodgeId');

  // includeInactive: a retired asset keeps depreciating for the financial
  // year it died in (see depreciation.js), so it has to stay in the set
  // even though the everyday Asset Register hides it by default.
  const assets = await assetsService.listAssets(lodgeId, { includeInactive: true });
  const figures = await computePeriodFigures(pool, lodgeId, fromDate, toDate, assets);

  const totalIncome = round2(figures.sales + figures.totalOtherIncome);

  return {
    fromDate,
    toDate,
    generatedAt: new Date().toISOString(),
    lodgeName: lodgeResult.recordset[0]?.name || '',
    revenue: figures.revenue,
    cancellationCharges: figures.cancellationCharges,
    otherIncome: figures.otherIncome,
    totalIncome,
    expenses: figures.expenses,
    depreciation: figures.depreciation,
    netProfit: figures.netProfit,
  };
}

// The Screener-style multi-year table: one column per financial year that
// has any invoice/expense/income on file, oldest to newest, plus a trailing
// -12-month (TTM) column for "right now" — the same shape the reference
// report uses. Each column is computePeriodFigures over that FY's own
// Apr-Mar (or, for TTM, the last 365 days) range, so every number a single
// -period report would show for that year matches its column here exactly.
async function getProfitLossHistory(lodgeId, granularity = 'year') {
  const pool = await getPool();

  const lodgeResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT name FROM dbo.lodges WHERE id = @lodgeId');

  const earliestResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`
      SELECT MIN(d) AS earliest FROM (
        SELECT MIN(CAST(created_at AS DATE)) AS d FROM dbo.invoices WHERE lodge_id = @lodgeId AND status = 'ISSUED'
        UNION ALL SELECT MIN(expense_date) FROM dbo.expenses WHERE lodge_id = @lodgeId
        UNION ALL SELECT MIN(income_date) FROM dbo.income_entries WHERE lodge_id = @lodgeId
        UNION ALL SELECT MIN(purchase_date) FROM dbo.assets WHERE lodge_id = @lodgeId
      ) x
    `);
  const earliest = earliestResult.recordset[0]?.earliest;

  const todayIso = new Date().toISOString().slice(0, 10);
  const assets = await assetsService.listAssets(lodgeId, { includeInactive: true });

  const periods = [];
  if (earliest) {
    if (granularity === 'month') {
      const first = new Date(`${toIsoDate(earliest).slice(0, 7)}-01T00:00:00Z`);
      const last = new Date(`${todayIso.slice(0, 7)}-01T00:00:00Z`);
      for (const cursor = first; cursor <= last; cursor.setUTCMonth(cursor.getUTCMonth() + 1)) {
        const fromDate = cursor.toISOString().slice(0, 10);
        const monthEnd = new Date(Date.UTC(cursor.getUTCFullYear(), cursor.getUTCMonth() + 1, 0)).toISOString().slice(0, 10);
        periods.push({
          label: cursor.toLocaleDateString('en-IN', { month: 'short', year: 'numeric', timeZone: 'UTC' }),
          fromDate,
          toDate: monthEnd < todayIso ? monthEnd : todayIso,
        });
      }
    } else {
      let cursorFy = fyStart(toIsoDate(earliest));
      const lastFy = fyStart(todayIso);
      while (cursorFy <= lastFy) {
        const end = fyEnd(cursorFy);
        periods.push({
          label: `Mar ${String(Number(cursorFy.slice(0, 4)) + 1)}`,
          fromDate: cursorFy,
          toDate: end < todayIso ? end : todayIso,
        });
        cursorFy = `${Number(cursorFy.slice(0, 4)) + 1}-04-01`;
      }
    }
  }

  // Trailing 12 months, ending today — the reference report's own "TTM"
  // column, always present even when the current FY column already covers
  // part of the same period; they answer different questions (this FY so
  // far, vs. the last 365 days regardless of FY boundary).
  const ttmFrom = (() => {
    const d = new Date(`${todayIso}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() - 364);
    return d.toISOString().slice(0, 10);
  })();
  if (granularity === 'year') periods.push({ label: 'TTM', fromDate: ttmFrom, toDate: todayIso });

  const columns = [];
  for (const period of periods) {
    const figures = await computePeriodFigures(pool, lodgeId, period.fromDate, period.toDate, assets);
    columns.push({ label: period.label, fromDate: period.fromDate, toDate: period.toDate, ...figures });
  }

  return {
    generatedAt: new Date().toISOString(),
    lodgeName: lodgeResult.recordset[0]?.name || '',
    columns,
  };
}

// ---------------------------------------------------------------------------
// Guest feedback — the post-checkout "how was your stay" responses
// ---------------------------------------------------------------------------

// Submitted responses in the period, by submitted_at — the date a guest
// actually answered, not the date the sweep happened to ask (requested_at).
// A row with no submitted_at yet is an unanswered ask, not feedback, so it
// has nothing to say to this report.
async function getFeedbackReport(lodgeId, fromDate, toDate) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('fromDate', sql.Date, fromDate)
    .input('toDate', sql.Date, toDate)
    .query(`
      SELECT fr.id, fr.rating, fr.comment, fr.requested_at, fr.submitted_at,
             COALESCE(b.guest_name, eb.organiser_name) AS guest_name,
             -- A stay has a booked checkout date; a function has no such
             -- column, so the day it was marked complete stands in for it —
             -- same fallback shape billShare.service.js's stayDates uses.
             COALESCE(b.check_out_date, CAST(eb.completed_at AS DATE)) AS check_out_date
      FROM dbo.feedback_requests fr
      LEFT JOIN dbo.bookings b ON b.id = fr.booking_id
      LEFT JOIN dbo.event_bookings eb ON eb.id = fr.event_booking_id
      WHERE fr.lodge_id = @lodgeId AND fr.submitted_at IS NOT NULL
        AND CAST(fr.submitted_at AS DATE) BETWEEN @fromDate AND @toDate
      ORDER BY fr.submitted_at DESC
    `);

  const responses = result.recordset.map((row) => ({
    id: row.id,
    guestName: row.guest_name,
    checkOutDate: row.check_out_date,
    rating: row.rating,
    comment: row.comment || '',
    requestedAt: row.requested_at,
    submittedAt: row.submitted_at,
  }));

  const averageRating =
    responses.length > 0 ? round2(responses.reduce((sum, r) => sum + r.rating, 0) / responses.length) : null;

  return { fromDate, toDate, totals: { count: responses.length, averageRating }, responses };
}

module.exports = {
  getOccupancyReport,
  getGstSummary,
  getBookingsReport,
  getEventsReport,
  getFoodOrdersReport,
  getServicesReport,
  getLaundryReport,
  getFeedbackReport,
  getAnalyticsOverview,
  getRoomsAnalytics,
  getProfitLossReport,
  getProfitLossHistory,
  splitAcross,
  billFigures,
  mergeTenders,
  COMPARE_MODES,
};
