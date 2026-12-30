// The one place a bill is split into the business sections it belongs to:
// Room, Restaurant, Bar, Events & functions, Other services. GST summary, GST
// register, the Accounts ledgers, P&L and Analytics all read sales through
// here, so no two reports can describe the same bill differently.
//
// Money words used throughout (all prices are tax-inclusive):
//   taxable    value of GST supplies, GST taken out
//   cgst/sgst  GST inside the price
//   nonGst     liquor/drinks after discount, the bar's own tax still inside
//   nonGstTax  that bar tax
//   billed     taxable + cgst + sgst + nonGst (round off is per bill, kept apart)
//   netRevenue billed less every tax: what the property actually earned

function round2(n) {
  return Math.round(n * 100) / 100;
}

const STREAMS = ['ROOM', 'RESTAURANT', 'BAR', 'EVENT', 'OTHER'];
const STREAM_LABELS = {
  ROOM: 'Room',
  RESTAURANT: 'Restaurant',
  BAR: 'Bar',
  EVENT: 'Events & functions',
  OTHER: 'Other services',
};

// The calendar day in India for a DATETIMEOFFSET column, whatever offset the
// database server stamped it with.
const istDate = (column) => `CAST(SWITCHOFFSET(${column}, '+05:30') AS DATE)`;

const todayIst = () => new Date(Date.now() + 5.5 * 3600 * 1000).toISOString().slice(0, 10);

// Every column billFigures reads. A query that selects fewer silently reads the
// missing ones as zero, so every report query uses this list.
const INVOICE_COLUMNS = [
  'id', 'invoice_number', 'number_series', 'document_type', 'billing_side', 'created_at',
  'booking_id', 'event_booking_id', 'credit_amount',
  'room_subtotal', 'cgst_amount', 'sgst_amount',
  'food_subtotal', 'food_cgst_amount', 'food_sgst_amount',
  'service_subtotal', 'service_cgst_amount', 'service_sgst_amount',
  'bar_subtotal', 'bar_food_subtotal', 'bar_tax_amount', 'bar_food_tax_amount',
  'late_checkout_charge', 'discount_amount', 'food_discount_amount', 'bar_discount_amount',
  'advance_paid', 'balance_collected', 'round_off', 'total_amount',
].map((c) => `i.${c}`).join(', ');

// The figures a bill states, derived from its stored columns exactly the way
// the printed document derives them — so the register row and the bill in the
// guest's hand can never disagree.
//
// room_subtotal and food_subtotal are the gross (tax inside, before discount);
// the discount is stored once for the whole bill and was apportioned across the
// supplies when the tax was computed. The identity every reader can check:
//   gross − discount = net;  net − CGST − SGST = taxable;
//   taxable + CGST + SGST + round off = billed total.
// (Here `taxableValue` still holds the bar's drinks, as the printed bill does;
// GST reports take `nonGstValue` out of it — see streamLines.)
function billFigures(row) {
  // Required here, not at the top: billing loads credit, which loads this file.
  const { applyDiscounts } = require('../billing/billing.service');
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
  const barDrinks = Number(row.bar_subtotal ?? 0);
  const barGross = round2(barDrinks + Number(row.bar_food_subtotal ?? 0));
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
  // The drinks' share of what the bar part came to after discount.
  const nonGstValue = barGross > 0 ? round2((barNetOfDiscount * barDrinks) / barGross) : 0;
  return {
    grossAmount,
    barGross,
    barTaxable,
    barCgst,
    barSgst,
    nonGstValue,
    nonGstTax: Number(row.bar_tax_amount ?? 0),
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

function line(stream, { taxable = 0, cgst = 0, sgst = 0, nonGst = 0, nonGstTax = 0 }) {
  const billed = round2(taxable + cgst + sgst + nonGst);
  return {
    stream,
    taxable: round2(taxable),
    cgst: round2(cgst),
    sgst: round2(sgst),
    nonGst: round2(nonGst),
    nonGstTax: round2(nonGstTax),
    billed,
    netRevenue: round2(billed - cgst - sgst - nonGstTax),
  };
}

// One invoice as one line per section it sold. The rules:
//   - a function's bill: venue, catering and services are all the function;
//   - bar orders posted to a room or function bill are Bar;
//   - drinks on a restaurant bill (number_series FOOD) are Restaurant sales,
//     the same rule the Restaurant and Bar reports use.
function invoiceLines(row) {
  const f = billFigures(row);
  const isEvent = row.event_booking_id != null;
  const onRestaurantBill = row.number_series === 'FOOD';
  const barSupply = {
    taxable: round2(f.barTaxable - f.nonGstValue),
    cgst: f.barCgst,
    sgst: f.barSgst,
    nonGst: f.nonGstValue,
    nonGstTax: f.nonGstTax,
  };
  const parts = [
    [isEvent ? 'EVENT' : row.booking_id != null ? 'ROOM' : 'OTHER', { taxable: f.roomTaxable, cgst: f.roomCgst, sgst: f.roomSgst }],
    [isEvent ? 'EVENT' : 'RESTAURANT', { taxable: f.foodTaxable, cgst: f.foodCgst, sgst: f.foodSgst }],
    [isEvent ? 'EVENT' : 'OTHER', { taxable: f.serviceTaxable, cgst: f.serviceCgst, sgst: f.serviceSgst }],
    [onRestaurantBill ? 'RESTAURANT' : 'BAR', barSupply],
  ];
  const byStream = new Map();
  for (const [stream, values] of parts) {
    const next = line(stream, values);
    if (next.billed === 0 && next.cgst === 0 && next.sgst === 0) continue;
    const have = byStream.get(stream);
    if (!have) {
      byStream.set(stream, next);
      continue;
    }
    for (const key of ['taxable', 'cgst', 'sgst', 'nonGst', 'nonGstTax', 'billed', 'netRevenue']) {
      have[key] = round2(have[key] + next[key]);
    }
  }
  return [...byStream.values()];
}

// A bar counter bill (dbo.bar_bills). food_subtotal is before discount and the
// discount was shared by drinks and dishes in proportion; the taxes stored are
// already on the discounted amounts.
function barBillFigures(row) {
  const total = Number(row.total ?? 0);
  const subtotal = Number(row.subtotal ?? 0);
  const foodNet = subtotal > 0 ? round2((Number(row.food_subtotal ?? 0) * total) / subtotal) : 0;
  const foodTax = Number(row.food_tax_amount ?? 0);
  const cgst = round2(foodTax / 2);
  return {
    taxable: round2(foodNet - foodTax),
    cgst,
    sgst: round2(foodTax - cgst),
    nonGst: round2(total - foodNet),
    nonGstTax: Number(row.tax_amount ?? 0),
    total,
  };
}

const barBillLine = (row) => line('BAR', barBillFigures(row));

// How the sales figures lead to the P&L's "Sales": every step from the Sales
// ledger's total (bills and sale vouchers, tax and round off included) down.
function reconcileSales({ byStream, manualGross = 0, manualNet = 0, cancellationCharges = 0 }) {
  const lines = [
    ['Sales ledger total (bills and sale vouchers, with tax and round off)', round2(byStream.totalBilled + manualGross)],
    ['Less: GST on bills', -byStream.totals.gst],
    ['Less: bar tax on drinks', -byStream.totals.nonGstTax],
    ['Less: round off on bills', -byStream.roundOff],
    ['Less: tax on sale vouchers', -round2(manualGross - manualNet)],
    ['Add: cancellation charges kept (not on any bill)', cancellationCharges],
  ].map(([label, amount]) => ({ label, amount: round2(amount) + 0 }));
  const result = round2(lines.reduce((sum, l) => sum + l.amount, 0));
  return [...lines.filter((l, i) => i === 0 || l.amount !== 0), { label: 'Sales in Profit & Loss', amount: result }];
}

// Totals by section over documents shaped { lines, roundOff, total }. The rows
// add up to the totals, and totals.billed + roundOff = totalBilled, which is
// the sum of the bills' own totals.
function summariseStreams(documents) {
  const blank = (stream) => ({
    stream,
    label: STREAM_LABELS[stream] ?? stream,
    bills: 0, taxable: 0, cgst: 0, sgst: 0, gst: 0, nonGst: 0, nonGstTax: 0, billed: 0, netRevenue: 0,
  });
  const rows = new Map(STREAMS.map((s) => [s, blank(s)]));
  const totals = blank('TOTAL');
  let roundOff = 0;
  let totalBilled = 0;
  for (const doc of documents) {
    totals.bills += 1;
    roundOff = round2(roundOff + doc.roundOff);
    totalBilled = round2(totalBilled + doc.total);
    for (const l of doc.lines) {
      const row = rows.get(l.stream);
      row.bills += 1;
      for (const target of [row, totals]) {
        for (const key of ['taxable', 'cgst', 'sgst', 'nonGst', 'nonGstTax', 'billed', 'netRevenue']) {
          target[key] = round2(target[key] + l[key]);
        }
        target.gst = round2(target.cgst + target.sgst);
      }
    }
  }
  return { rows: [...rows.values()], totals, roundOff, totalBilled };
}

// Splits one stay bill's money between its sections. A stay is paid as one
// pot — except money paid at a room's own checkout (`settledCash`, part of
// `cash`), which is the room's. The advance then goes to the room first and any excess to restaurant, then
// bar; cash and then credit settle what is left, restaurant, bar, room. So a
// fully paid bill leaves exactly 0 due on the room, never a negative figure.
function allocateStayMoney({ advance, cash, credit, roomBilled, foodBilled, barBilled, settledCash = 0 }) {
  const take = (available, owed) => round2(Math.max(0, Math.min(available, owed)));
  const settled = take(cash, settledCash);
  const roomAdvance = take(advance, roomBilled - settled);
  let spare = round2(advance - roomAdvance);
  const foodAdvance = take(spare, foodBilled);
  spare = round2(spare - foodAdvance);
  const barAdvance = take(spare, barBilled);

  const foodCash = take(cash - settled, foodBilled - foodAdvance);
  const barCash = take(cash - settled - foodCash, barBilled - barAdvance);
  // Whatever cash is left is the room's, even beyond what it owed.
  const roomCash = round2(cash - foodCash - barCash);

  const foodCredit = take(credit, foodBilled - foodAdvance - foodCash);
  const barCredit = take(credit - foodCredit, barBilled - barAdvance - barCash);
  const roomCredit = round2(credit - foodCredit - barCredit);

  return {
    roomAdvance,
    // Advance held for this stay that paid for restaurant or bar.
    advanceToOthers: round2(foodAdvance + barAdvance),
    cash: { room: roomCash, food: foodCash, bar: barCash },
    credit: { room: roomCredit, food: foodCredit, bar: barCredit },
    roomDue: round2(roomBilled - roomAdvance - roomCash - roomCredit),
  };
}

// A room paid for at its own checkout is money received that day, but its
// payment lines are moved onto the final bill. Those lines were written first,
// so they are handed back out oldest-first to the settlements; what is left
// belongs to the bill itself.
function splitSettlements(lines, settlements, fallbackMethod) {
  const queue = lines.map((l) => ({ ...l, amount: Number(l.amount) }));
  const parts = settlements.map((s) => {
    let left = Number(s.collected);
    const tenders = [];
    while (left > 0 && queue.length) {
      const head = queue[0];
      const used = round2(Math.min(head.amount, left));
      tenders.push({ ...head, amount: used });
      head.amount = round2(head.amount - used);
      left = round2(left - used);
      if (head.amount <= 0) queue.shift();
    }
    if (left > 0) tenders.push({ method: fallbackMethod, amount: left, reference: null });
    return { ...s, tenders };
  });
  return { settlements: parts, remainingLines: queue };
}

// Every sales document of a period, by bill date (IST): issued invoices and bar
// counter bills, each already split into sections. `sql` is passed in so this
// module needs no database of its own.
async function loadSales(pool, sql, lodgeId, fromDate, toDate) {
  const request = () =>
    pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('fromDate', sql.Date, fromDate)
      .input('toDate', sql.Date, toDate);
  const [invoices, barBills] = await Promise.all([
    request().query(`
      SELECT ${INVOICE_COLUMNS}, ${istDate('i.created_at')} AS bill_day, e.event_type
      FROM dbo.invoices i
      LEFT JOIN dbo.event_bookings e ON e.id = i.event_booking_id
      WHERE i.lodge_id = @lodgeId AND i.status = 'ISSUED'
        AND ${istDate('i.created_at')} BETWEEN @fromDate AND @toDate
    `),
    request().query(`
      SELECT id, bill_date AS bill_day, subtotal, total, tax_amount, food_subtotal, food_tax_amount, credit_amount
      FROM dbo.bar_bills
      WHERE lodge_id = @lodgeId AND voided_at IS NULL AND bill_date BETWEEN @fromDate AND @toDate
    `),
  ]);
  const day = (d) => (typeof d === 'string' ? d.slice(0, 10) : d.toISOString().slice(0, 10));
  return [
    ...invoices.recordset.map((row) => ({
      kind: 'INVOICE',
      id: row.id,
      date: day(row.bill_day),
      row,
      lines: invoiceLines(row),
      roundOff: Number(row.round_off ?? 0),
      total: Number(row.total_amount ?? 0),
    })),
    ...barBills.recordset.map((row) => ({
      kind: 'BAR_BILL',
      id: row.id,
      date: day(row.bill_day),
      row,
      lines: [barBillLine(row)],
      roundOff: 0,
      total: Number(row.total ?? 0),
    })),
  ];
}

module.exports = {
  STREAMS,
  STREAM_LABELS,
  INVOICE_COLUMNS,
  istDate,
  todayIst,
  round2,
  billFigures,
  invoiceLines,
  barBillFigures,
  barBillLine,
  summariseStreams,
  reconcileSales,
  allocateStayMoney,
  splitSettlements,
  loadSales,
};
