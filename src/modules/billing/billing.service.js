const { getPool, sql } = require('../../config/connection');
const { customerKey, customerKeySql } = require('../orders/customerTag');
const seriesService = require('./series.service');
const { ApiError } = require('../../middleware/errorHandler');
const { toClockTime } = require('../rooms/checkoutPolicy.service');
const lateCheckout = require('../bookings/lateCheckout');
// The one normaliser turning 'however this request expressed its payment' into
// the list of lines to store. Lives with the other payment rules in bookings.
const { paymentLinesOf } = require('../bookings/bookings.schema');
const creditService = require('../credit/credit.service');
const { checkCreditSplit } = require('../credit/credit.logic');
const books = require('../accounts/books');

function round2(n) {
  return Math.round(n * 100) / 100;
}

// How a document was tendered, always as a list.
//
// A document written before dbo.payment_lines existed has no rows there, and
// neither does one paid by a single method through a client that still sends
// the old flat fields. Both are read as a one-line split built from the
// document's own summary columns, so every consumer — the printed bill, the
// receipt, the screen — has exactly one shape to handle instead of two.
function readPaymentLines(json, fallbackMethod, fallbackAmount, fallbackReference) {
  if (json) {
    try {
      const rows = JSON.parse(json);
      if (Array.isArray(rows) && rows.length > 0) {
        return rows.map((r) => ({
          method: r.method,
          amount: Number(r.amount),
          reference: r.reference ?? null,
        }));
      }
    } catch {
      // A malformed payload must not take the bill down with it: the summary
      // columns below still describe the payment well enough to print.
    }
  }
  if (!fallbackMethod || !(Number(fallbackAmount) > 0)) return [];
  return [{ method: fallbackMethod, amount: Number(fallbackAmount), reference: fallbackReference ?? null }];
}

// Every price in this system is what the guest hands over — GST is already
// inside it, not added on top of it. So tax is extracted from an amount rather
// than applied to one:
//
//     tax = inclusive x rate / (100 + rate)
//
// The forward form (amount x rate / 100) would answer a different question —
// what to *add* to a tax-exclusive price — and using it on an inclusive one
// over-collects from the guest and over-reports to GSTR-1. At 12% on a Rs 5,000
// inclusive price this returns Rs 535.71, leaving Rs 4,464.29 taxable, and
// 4,464.29 x 12% = 535.71 back again. The forward form would have returned
// Rs 600 and made the guest pay Rs 5,600 for a Rs 5,000 room.
//
// Not rounded here. Both callers halve the result into CGST and SGST and round
// each half independently, and rounding twice would lose a paisa on the way.
function taxWithin(inclusiveAmount, ratePercent) {
  if (!ratePercent) return 0;
  return (inclusiveAmount * ratePercent) / (100 + ratePercent);
}

function nightCount(checkInDate, checkOutDate) {
  const start = new Date(`${checkInDate}T00:00:00Z`);
  const end = new Date(`${checkOutDate}T00:00:00Z`);
  return Math.round((end - start) / 86400000);
}

// Nightly rates behind a booking's total_price — from the frozen snapshot
// taken at booking time, or (for bookings created before that column
// existed) an even split of total_price across the stay.
function nightlyAmounts(booking) {
  if (booking.nightly_breakdown) {
    return JSON.parse(booking.nightly_breakdown).map((n) => Number(n.total));
  }
  const nights = nightCount(booking.check_in_date, booking.check_out_date);
  const even = round2(Number(booking.total_price) / nights);
  return Array.from({ length: nights }, () => even);
}

// The labelled parts a room charge is made of — base rate, season uplift, each
// switched-on extra — summed across the nights each one applied to. Same shape
// the price simulator produces, so a bill reads back the way the stay was
// quoted instead of collapsing to one figure the guest can only dispute whole.
//
// Read from the booking's own snapshot rather than re-priced: a season edited
// after checkout must not change a bill. Comes back empty for stays booked
// before the lines were snapshotted, and for food bills, which have no room —
// callers fall back to the single "Room charges" line those already showed.
// Catering on an issued function bill, as one itemised plate line — read off
// the snapshot, and priced at what the bill actually carried so a reprint
// after a head-count edit still shows the figure that was issued.
function cateringItemsOf(row, invoice) {
  if (!(invoice.foodSubtotal > 0)) return [];
  try {
    const line = (JSON.parse(row.event_breakdown)?.lines ?? []).find((l) => l.side === 'FOOD');
    const quantity = line?.quantity || 1;
    return [{ name: 'Catering (per plate)', quantity, unitPrice: round2(invoice.foodSubtotal / quantity), lineTotal: invoice.foodSubtotal }];
  } catch {
    return [{ name: 'Catering', quantity: 1, unitPrice: invoice.foodSubtotal, lineTotal: invoice.foodSubtotal }];
  }
}

// The venue-side lines of a function's quote, read off the booking's own
// snapshot the way roomChargeLines reads a stay's. Catering is the food side
// and is itemised separately.
function eventChargeLinesOf(json) {
  try {
    const lines = JSON.parse(json)?.lines ?? [];
    return lines
      .filter((line) => line.side === 'VENUE')
      .map((line) => ({ label: line.quantity > 1 ? `${line.label} × ${line.quantity}` : line.label, amount: Number(line.amount), nights: 1 }));
  } catch {
    return [];
  }
}

function roomChargeLines(booking) {
  if (!booking.nightly_breakdown) return [];
  let nights;
  try {
    nights = JSON.parse(booking.nightly_breakdown);
  } catch {
    return [];
  }
  if (!Array.isArray(nights)) return [];

  const totals = new Map();
  for (const night of nights) {
    for (const line of night.lines ?? []) {
      const prev = totals.get(line.label) ?? { label: line.label, amount: 0, nights: 0 };
      prev.amount = round2(prev.amount + Number(line.amount));
      prev.nights += 1;
      // First and last night the line ran, so a room on its own dates can say
      // when it checked in and out.
      if (night.date) {
        prev.firstDate = prev.firstDate && prev.firstDate < night.date ? prev.firstDate : night.date;
        prev.lastDate = prev.lastDate && prev.lastDate > night.date ? prev.lastDate : night.date;
      }
      totals.set(line.label, prev);
    }
  }
  return Array.from(totals.values());
}

async function getGstSlabs(pool) {
  const result = await pool
    .request()
    .query(`
      SELECT max_amount, rate_percent, sac_code FROM dbo.gst_slabs
      WHERE is_active = 1 AND supply_type = 'ACCOMMODATION'
      ORDER BY CASE WHEN max_amount IS NULL THEN 1 ELSE 0 END, max_amount ASC
    `);
  return result.recordset.map((r) => ({
    maxAmount: r.max_amount == null ? null : Number(r.max_amount),
    ratePercent: Number(r.rate_percent),
    sacCode: r.sac_code,
  }));
}

// Food is a flat rate decided by the premises, not banded by the value of the
// meal: 18% with ITC inside specified premises, 5% without outside them. Rows
// rather than a constant for the same reason the accommodation slabs are rows —
// a rate change is an UPDATE, not a deploy.
async function getFoodRate(pool, isSpecifiedPremises) {
  const result = await pool
    .request()
    .input('specified', sql.Bit, isSpecifiedPremises ? 1 : 0)
    .query(`
      SELECT TOP 1 rate_percent, sac_code FROM dbo.gst_slabs
      WHERE is_active = 1 AND supply_type = 'FOOD'
        AND (applies_to_specified IS NULL OR applies_to_specified = @specified)
      ORDER BY CASE WHEN applies_to_specified IS NULL THEN 1 ELSE 0 END
    `);
  const row = result.recordset[0];
  if (!row) {
    throw new ApiError('No food GST rate is configured. Contact Vengurla Tech.', 500);
  }
  return { ratePercent: Number(row.rate_percent), sacCode: row.sac_code };
}

// One rate across the whole food subtotal, so unlike accommodation there's no
// per-line banding to walk. Halved into CGST/SGST and each half rounded
// independently, matching the accommodation rule that exists to keep GSTR-1
// reconciliation clean.
function computeFoodTax(subtotal, ratePercent) {
  const cgstAmount = round2(taxWithin(subtotal, ratePercent) / 2);
  const sgstAmount = round2(taxWithin(subtotal, ratePercent) / 2);
  return { cgstAmount, sgstAmount, taxable: ratePercent > 0 && subtotal > 0 };
}

// Food is never loaded onto a stay bill, so there is no by-booking loader here
// any more — every delivered, unbilled order reaches its bill through
// loadUnbilledTabOrders, keyed on the tab that owes for it.

function ratePercentFor(amount, slabs) {
  for (const slab of slabs) {
    if (slab.maxAmount == null || amount <= slab.maxAmount) return slab.ratePercent;
  }
  return 0;
}

// CGST/SGST computed per night on that night's actual rate (never the stay
// average), each half-rate rounded to 2dp before summing — computing total
// tax then halving produces paise mismatches that fail GSTR-1
// reconciliation. anyTaxable tracks whether any night is above the nil
// threshold, which decides tax invoice vs bill of supply.
function computeGstBreakdown(amounts, slabs) {
  let cgstAmount = 0;
  let sgstAmount = 0;
  let anyTaxable = false;
  for (const amount of amounts) {
    const ratePercent = ratePercentFor(amount, slabs);
    if (ratePercent > 0) anyTaxable = true;
    cgstAmount += round2(taxWithin(amount, ratePercent) / 2);
    sgstAmount += round2(taxWithin(amount, ratePercent) / 2);
  }
  return { cgstAmount: round2(cgstAmount), sgstAmount: round2(sgstAmount), anyTaxable };
}

// A late checkout charge is part of the accommodation supply, not a penalty
// standing beside it — so it rides on the same SAC as the room and is taxed,
// not added on tax-free after the fact.
//
// The rate is the one the room's *final* night fell in, rather than the band
// the charge itself would land in on its own. GST bands accommodation on the
// nightly tariff, and ₹800 of late checkout on a ₹4,000 room is still a ₹4,000
// room being occupied; billing it at the ₹800 band would understate the tax.
//
// `amount` and `amounts` are both post-discount: a bill-level discount reduces
// what was actually charged, and GST is due on that, not on the sticker price.
function lateChargeTax(amount, amounts, slabs, isGstSide) {
  if (amount <= 0 || !isGstSide) {
    return { cgstAmount: 0, sgstAmount: 0, taxable: false, ratePercent: 0 };
  }
  const ratePercent = ratePercentFor(amounts[amounts.length - 1] ?? 0, slabs);
  return {
    cgstAmount: round2(taxWithin(amount, ratePercent) / 2),
    sgstAmount: round2(taxWithin(amount, ratePercent) / 2),
    taxable: ratePercent > 0,
    ratePercent,
  };
}

// A discount is agreed on the whole bill, but tax isn't computed on the whole
// bill: a stay is banded night by night on its own rate and food is taxed flat
// on its own subtotal. So the reduction has to be pushed back down onto the
// parts before either is worked out — each part gives up its own share of the
// discount in proportion to its size.
//
// Pushing it down rather than subtracting it from the grand total is what
// makes the document defensible. GST is charged on the transaction value, so a
// night discounted below a slab boundary is genuinely taxed in the lower band
// and a discounted food line is genuinely taxed on less. Subtracting after tax
// would over-collect from the guest and over-report to GSTR-1.
//
// Rounding drift lands on the largest part, which is always big enough to
// absorb it — parking it on "the last one" would go negative on a bill whose
// last part is a ₹0 food side.
function netOfDiscount(amounts, discount, gross) {
  if (discount <= 0 || gross <= 0) return amounts.map(round2);

  const shares = amounts.map((amount) => round2((discount * amount) / gross));
  const drift = round2(discount - shares.reduce((sum, share) => sum + share, 0));
  if (drift !== 0) {
    let biggest = 0;
    amounts.forEach((amount, index) => {
      if (amount > amounts[biggest]) biggest = index;
    });
    shares[biggest] = round2(shares[biggest] + drift);
  }
  return amounts.map((amount, index) => round2(amount - shares[index]));
}

// What the desk asked to take off, held to what there is to take it off.
function cappedDiscount(requested, gross) {
  const amount = Number(requested);
  return round2(Math.min(Math.max(Number.isFinite(amount) ? amount : 0, 0), gross));
}

// Restaurant and bar discounts come off their own section first; the general
// (room-level) discount is then spread over what is left. `total` is everything
// taken off the document, which is what discount_amount stores.
function applyDiscounts([room, food, service, bar], { foodDiscount = 0, barDiscount = 0, general = 0 }) {
  const fD = cappedDiscount(foodDiscount, food);
  const bD = cappedDiscount(barDiscount, bar);
  const left = [room, round2(food - fD), service, round2(bar - bD)];
  const leftGross = round2(left.reduce((sum, a) => sum + a, 0));
  const g = cappedDiscount(general, leftGross);
  return { foodDiscount: fD, barDiscount: bD, general: g, total: round2(fD + bD + g), net: netOfDiscount(left, g, leftGross) };
}

// The desk decides what the guest hands over — "make it ₹1,500" — and this
// works out the discount that lands there.
//
// It has to be searched rather than calculated. GST bands accommodation per
// night, so taking money off can move a night into a lower slab and change its
// rate; and the GST-side total is rounded to whole rupees. `payable` is
// therefore a non-increasing STEP function of the discount, with no inverse to
// compute — only a boundary to find.
//
// Bisected over integer paise, which both avoids float drift and bounds the
// loop at ~log2(gross × 100) — under 25 turns for any bill this system will
// ever write. `payable` must be pure, or those turns are 25 round trips to the
// database; that is what the hoisted slabs and food rate are for.
//
// Lands at or *below* the target and reports what it actually reached, because
// the steps mean an exact figure often isn't available. Under-shooting is the
// right direction to miss in: the guest is asked for no more than the number
// they were promised.
function solveDiscountForTarget(target, grossSubtotal, payable) {
  const wanted = Math.max(Number(target) || 0, 0);
  const maxPaise = Math.round(grossSubtotal * 100);
  if (maxPaise <= 0) return { discount: 0, achieved: payable(0) };

  // Already at or under it — nothing to take off. Said explicitly so a target
  // above the bill doesn't bisect its way to a spurious paisa of discount.
  if (payable(0) <= wanted) return { discount: 0, achieved: payable(0) };

  // Even giving the whole bill away can't reach it (an advance larger than the
  // stay would do this). Hand back the most that can be given.
  const maxDiscount = round2(grossSubtotal);
  if (payable(maxDiscount) > wanted) {
    return { discount: maxDiscount, achieved: payable(maxDiscount) };
  }

  // Invariant: payable(lo) > wanted, payable(hi) <= wanted. Converges on the
  // smallest discount that gets there, which is the one to give.
  let lo = 0;
  let hi = maxPaise;
  while (hi - lo > 1) {
    const mid = Math.floor((lo + hi) / 2);
    if (payable(round2(mid / 100)) <= wanted) hi = mid;
    else lo = mid;
  }
  const discount = round2(hi / 100);
  return { discount, achieved: payable(discount) };
}

async function loadBookingForBilling(lodgeId, bookingId, db = null) {
  const pool = db ?? (await getPool());
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('bookingId', sql.BigInt, bookingId)
    .query(`
      SELECT b.*, COALESCE((SELECT STRING_AGG(rr.room_number, ', ') WITHIN GROUP (ORDER BY brm.id)
                       FROM dbo.booking_rooms brm JOIN dbo.rooms rr ON rr.id = brm.room_id
                       WHERE brm.booking_id = b.id AND brm.status <> 'CANCELLED'), r.room_number) AS room_number, r.is_dormitory, c.name AS category_name,
             db.bed_label,
             -- Every bed this booking holds, comma-joined in bed order — the
             -- same single bed_label for the common case, a list for a
             -- multi-bed booking, NULL for a whole-room or non-dormitory one.
             (SELECT STRING_AGG(all_db.bed_label, ', ') WITHIN GROUP (ORDER BY all_db.id)
              FROM (
                SELECT db.id, db.bed_label
                UNION ALL
                SELECT bed.id, bed.bed_label FROM dbo.booking_beds bb
                JOIN dbo.dormitory_beds bed ON bed.id = bb.bed_id
                WHERE bb.booking_id = b.id
              ) all_db) AS bed_labels,
             l.is_gst_registered, l.gstin, l.is_specified_premises, l.checkin_mode, l.check_out_time, l.check_in_time, l.early_arrival_from,
             l.late_grace_minutes,
             l.name AS lodge_name, l.phone AS lodge_phone, l.address AS lodge_address,
             l.name_mr AS lodge_name_mr, l.address_mr AS lodge_address_mr,
             l.city AS lodge_city, l.state AS lodge_state,
             l.logo_path AS lodge_logo_path, l.show_logo_on_receipt,
             (SELECT STRING_AGG(ar.receipt_number, ', ') WITHIN GROUP (ORDER BY ar.id)
              FROM dbo.advance_receipts ar
              WHERE ar.booking_id = b.id AND ar.status = 'ISSUED') AS advance_receipt_numbers
      FROM dbo.bookings b
      JOIN dbo.rooms r ON r.id = b.room_id
      JOIN dbo.room_categories c ON c.id = r.category_id
      JOIN dbo.lodges l ON l.id = b.lodge_id
      LEFT JOIN dbo.dormitory_beds db ON db.id = b.bed_id
      WHERE b.id = @bookingId AND b.lodge_id = @lodgeId
    `);
  const row = result.recordset[0];
  if (!row) {
    throw new ApiError('Booking not found.', 404);
  }
  return row;
}

async function findActiveEventInvoice(request, lodgeId, eventBookingId) {
  const result = await request
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('eventId', sql.BigInt, eventBookingId)
    .query("SELECT id FROM dbo.invoices WHERE lodge_id = @lodgeId AND event_booking_id = @eventId AND status = 'ISSUED'");
  return result.recordset[0] || null;
}

async function findActiveInvoice(request, bookingId) {
  const result = await request
    .input('bookingId', sql.BigInt, bookingId)
    .query("SELECT id FROM dbo.invoices WHERE booking_id = @bookingId AND status = 'ISSUED'");
  return result.recordset[0] || null;
}

// Reconstructs the rate that produced a tax amount, rather than threading a
// separate rate value through every call site — a stay can cross GST slabs
// night to night (season pricing), so there isn't always one true "the"
// rate. Backing it out of the amounts gives the correct blended rate in
// both the common single-slab case and the mixed one, and works identically
// for a live preview and a bill issued months ago, since it only needs
// numbers already being stored/returned anyway.
function ratePercentFromAmount(taxAmount, subtotal) {
  if (!subtotal) return 0;
  return round2((taxAmount / subtotal) * 100);
}

// A bill can carry two supplies at different rates and on different SACs:
// accommodation (996311, banded by nightly rate) and food (996331, flat by
// premises). They're kept apart all the way to the document because GSTR-1
// reports them separately — only the grand total merges them, and the rounding
// to whole rupees happens once, on that total.
//
// Both sides are reported at their *gross* — what was sold, matching the
// itemised lines printed above them — with the discount shown once as its own
// line. The tax handed in was already computed on the discounted amounts by
// the caller, so the document still adds up: gross room + gross food − discount
// + tax + round off = total. Deriving the printed tax rates needs the net,
// which is why the split is recomputed here rather than only in the caller.
//
// `food` is optional so every room-only caller keeps its old shape.
function buildBreakdown({ roomSubtotal, cgstAmount, sgstAmount, food = null, service = null, bar = null, discountAmount = 0, foodDiscount = 0, barDiscount = 0 }) {
  const foodSubtotal = food ? round2(food.subtotal) : 0;
  const foodCgst = food ? food.cgstAmount : 0;
  const foodSgst = food ? food.sgstAmount : 0;
  // Other services (laundry, pool ...) — a third supply, same shape as food.
  const serviceSubtotal = service ? round2(service.subtotal) : 0;
  const serviceCgst = service ? service.cgstAmount : 0;
  const serviceSgst = service ? service.sgstAmount : 0;

  // Bar orders posted to the room: drinks at the bar's own tax rate (not GST) and any
  // restaurant dishes at food GST. A fourth line, reported under Bar, never as food.
  const barDrinks = bar ? round2(bar.drinksSubtotal) : 0;
  const barFood = bar ? round2(bar.foodSubtotal) : 0;
  const barGross = round2(barDrinks + barFood);
  const barTax = bar ? bar.taxAmount : 0;
  const barFoodTax = bar ? bar.foodTaxAmount : 0;

  const grossSubtotal = round2(roomSubtotal + foodSubtotal + serviceSubtotal + barGross);
  const d = applyDiscounts([round2(roomSubtotal), foodSubtotal, serviceSubtotal, barGross], {
    foodDiscount,
    barDiscount,
    general: discountAmount,
  });
  const discount = d.total;
  const [roomGross, foodGross, serviceGross, barGrossNet] = d.net;

  // The taxable value of an inclusive amount is what is left once the tax
  // inside it comes out. Every figure below that a tax invoice has to state —
  // the per-SAC taxable value, and the rate derived from it — is computed
  // against these, not against the discounted gross. Printing the gross as the
  // taxable value would state a figure that doesn't reconcile: taxable x rate
  // would not come back to the tax charged.
  const roomNet = round2(roomGross - cgstAmount - sgstAmount);
  const foodNet = round2(foodGross - foodCgst - foodSgst);
  const serviceNet = round2(serviceGross - serviceCgst - serviceSgst);
  const barNet = round2(barGrossNet - barTax - barFoodTax);

  const subtotal = round2(grossSubtotal - discount);

  // The tax is already inside `subtotal` — it was extracted from these amounts,
  // not charged on top of them — so the total is the subtotal, full stop.
  // Adding totalCgst + totalSgst here is what the exclusive model did, and
  // doing it now would bill the guest the tax twice.
  //
  // Rounded to the whole rupee on both sides. It used to round only the GST
  // side, which left the cash receipt asking for paise nobody at a lodge desk
  // has, and — because the round off line prints only when it is non-zero —
  // left that receipt with no round off line at all while the tax invoice for
  // the same stay carried one: two documents off one booking, stating
  // different amounts and reconciling differently. The desk collects rupees,
  // so both documents are written in rupees, and both show the adjustment
  // that got them there.
  const preRound = subtotal;
  const totalAmount = Math.round(preRound);
  const roundOff = round2(totalAmount - preRound);

  return {
    // Accommodation side. Named `subtotal` rather than `roomSubtotal` because
    // every existing caller and the bill document already read it that way.
    subtotal: round2(roomSubtotal),
    cgstAmount,
    sgstAmount,
    // Off the discounted amount the tax was actually charged on, so a
    // discounted bill still prints "CGST (6%)" rather than a rate nobody's
    // schedule contains.
    cgstRatePercent: ratePercentFromAmount(cgstAmount, roomNet),
    sgstRatePercent: ratePercentFromAmount(sgstAmount, roomNet),
    // The taxable value per SAC — gross less that SAC's share of the discount.
    // Already computed above for the rates; published because a tax invoice has
    // to state what each rate was charged on, and the alternative is the
    // document re-deriving the apportionment and drifting from this one.
    roomTaxable: roomNet,

    // Food side, zeroed when there is none.
    foodSubtotal,
    foodCgstAmount: foodCgst,
    foodSgstAmount: foodSgst,
    foodCgstRatePercent: ratePercentFromAmount(foodCgst, foodNet),
    foodSgstRatePercent: ratePercentFromAmount(foodSgst, foodNet),
    foodTaxable: foodNet,
    foodSacCode: food?.sacCode ?? null,

    // Other-services side, zeroed when there is none. The rate is blended when
    // services at different GST rates share a bill.
    serviceSubtotal,
    serviceCgstAmount: serviceCgst,
    serviceSgstAmount: serviceSgst,
    serviceCgstRatePercent: ratePercentFromAmount(serviceCgst, serviceNet),
    serviceSgstRatePercent: ratePercentFromAmount(serviceSgst, serviceNet),
    serviceTaxable: serviceNet,

    // Bar side, zeroed when there is none.
    barSubtotal: barDrinks,
    barFoodSubtotal: barFood,
    barTaxAmount: barTax,
    barFoodTaxAmount: barFoodTax,
    barTaxPercent: bar ? bar.taxPercent : 0,
    barFoodTaxPercent: bar ? bar.foodRatePercent : 0,
    barTaxable: barNet,

    // What the desk took off this document, and what that came to as a
    // percentage of everything on it before tax — the two ways the same
    // decision gets described, both printed.
    // Total taken off; the restaurant and bar parts of it are also reported so
    // the bill can print them inside those sections.
    discountAmount: discount,
    foodDiscountAmount: d.foodDiscount,
    barDiscountAmount: d.barDiscount,
    discountPercent: grossSubtotal > 0 ? round2((discount / grossSubtotal) * 100) : 0,
    grossSubtotal,

    // What tax was charged on, after the discount. Kept under its old name
    // because that is what it has always meant.
    combinedSubtotal: subtotal,
    roundOff,
    totalAmount,
  };
}

async function listBillableBookings(lodgeId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`
      SELECT b.id, b.booking_number, b.guest_name, b.guest_phone, b.check_in_date, b.check_out_date,
             b.total_price, b.advance_amount, b.actual_check_out_at,
             (SELECT COALESCE(SUM(brl.late_checkout_charge), 0) FROM dbo.booking_rooms brl
              WHERE brl.booking_id = b.id AND brl.status <> 'CANCELLED') AS late_charge,
             -- Same set the stay details modal lists (everything unbilled that is not
             -- cancelled), so this row and the modal never disagree.
             (SELECT COALESCE(SUM(fo.subtotal), 0) FROM dbo.food_orders fo
              WHERE fo.booking_id = b.id
                AND fo.status <> 'CANCELLED' AND fo.invoice_id IS NULL AND fo.bar_order_id IS NULL) AS food_total,
             COALESCE((SELECT STRING_AGG(rr.room_number, ', ') WITHIN GROUP (ORDER BY brm.id)
                       FROM dbo.booking_rooms brm JOIN dbo.rooms rr ON rr.id = brm.room_id
                       WHERE brm.booking_id = b.id AND brm.status <> 'CANCELLED'), r.room_number) AS room_number, c.name AS category_name
      FROM dbo.bookings b
      JOIN dbo.rooms r ON r.id = b.room_id
      JOIN dbo.room_categories c ON c.id = r.category_id
      WHERE b.lodge_id = @lodgeId AND b.status = 'CHECKED_OUT'
        AND NOT EXISTS (SELECT 1 FROM dbo.invoices i WHERE i.booking_id = b.id AND i.status = 'ISSUED')
        -- Voiding puts a stay back in this queue on purpose, so a corrected
        -- bill can be reissued — but not when the desk chose to close
        -- billing instead, saying no bill follows this one.
        AND NOT EXISTS (SELECT 1 FROM dbo.invoices i WHERE i.booking_id = b.id AND i.closed_billing = 1)
      ORDER BY b.actual_check_out_at DESC
    `);
  return result.recordset.map((row) => ({
    id: row.id,
    bookingNumber: row.booking_number ?? null,
    guestName: row.guest_name,
    guestPhone: row.guest_phone,
    roomNumber: row.room_number,
    categoryName: row.category_name,
    checkInDate: row.check_in_date.toISOString().slice(0, 10),
    checkOutDate: row.check_out_date.toISOString().slice(0, 10),
    totalPrice: Number(row.total_price),
    foodTotal: Number(row.food_total),
    lateCheckoutCharge: Number(row.late_charge ?? 0),
    advanceAmount: row.advance_amount != null ? Number(row.advance_amount) : null,
    actualCheckOutAt: row.actual_check_out_at,
  }));
}

// Everything a stay bill is made of, priced twice — once as a GST document and
// once as a cash receipt — for whichever side the desk picks. Shared by the
// preview and the issue path so the bill that gets written is provably the one
// that was shown.
//
// The discount is re-derived here rather than adjusted client-side, for the
// same reason dropping the late charge is: taking money off can move a night
// into a lower GST band and change the round-off, so the whole document has to
// be recomputed, not patched.
// Pure. Everything it needs is already in memory — the loaded booking, the
// loaded orders, the GST slabs and the food rate — which is what lets
// solveDiscountForTarget call it twenty-odd times without touching the
// database. buildStayBill is the wrapper that fetches those two lookups.
// Free-text extras the desk adds at billing ("Extra 1 hour" ₹500). Untrusted
// input: keeps only named, positive amounts, at most 20.
function cleanExtraCharges(raw) {
  if (!Array.isArray(raw)) return [];
  return raw
    .map((c) => ({ label: String(c?.label ?? '').trim().slice(0, 100), amount: round2(Number(c?.amount)) }))
    .filter((c) => c.label && Number.isFinite(c.amount) && c.amount > 0)
    .slice(0, 20);
}

function priceStayBill(booking, foodOrders, { includeLateCheckout, discountAmount, slabs, foodRate, services = [], bars = [], extraCharges = [] }) {
  // What was sold, before anything comes off it.
  const grossNights = nightlyAmounts(booking);
  const nightsSubtotal = round2(grossNights.reduce((sum, n) => sum + n, 0));
  const grossLate = includeLateCheckout ? round2(Number(booking.late_checkout_charge) || 0) : 0;
  // Extra hours/beds are more of the accommodation supply, so they ride in the
  // late-charge slot: same SAC, taxed at the final night's rate.
  const grossExtra = round2(extraCharges.reduce((sum, c) => sum + c.amount, 0));
  const grossOverstay = round2(grossLate + grossExtra);
  const grossFood = foodSubtotalOf(foodOrders);
  const grossService = serviceSubtotalOf(services);
  const grossBar = barSubtotalOf(bars);
  const grossSubtotal = round2(nightsSubtotal + grossOverstay + grossFood + grossService + grossBar);

  // What it is actually being charged at, which is what GST is due on. The
  // nights, the overstay, the food and the services each give up their share of
  // the discount before any of them is banded or taxed.
  // Restaurant and bar discounts were given on their orders; the discount typed
  // on the bill is the general one, spread over what is left.
  const foodDiscount = cappedDiscount(orderDiscountOf(foodOrders), grossFood);
  const barDiscount = cappedDiscount(orderDiscountOf(bars), grossBar);
  const baseGross = round2(grossSubtotal - foodDiscount - barDiscount);
  const discount = cappedDiscount(discountAmount, baseGross);
  const net = netOfDiscount(
    [...grossNights, grossOverstay, round2(grossFood - foodDiscount), grossService, round2(grossBar - barDiscount)],
    discount,
    baseGross
  );
  const netNights = net.slice(0, grossNights.length);
  const netLate = net[grossNights.length];
  const netFood = net[grossNights.length + 1];
  const netService = net[grossNights.length + 2];
  const netBar = net[grossNights.length + 3];

  const { cgstAmount, sgstAmount, anyTaxable } = computeGstBreakdown(netNights, slabs);
  const late = lateChargeTax(netLate, netNights, slabs, true);
  const food = foodSideOf(foodOrders, netFood, foodRate);
  const service = serviceSideOf(services, netService);
  const bar = barSideOf(bars, netBar);

  // The room block on the document: the nights plus the overstay, gross. The
  // overstay is carried inside the accommodation subtotal so its SAC and its
  // tax stay correct, and shown as its own line so a guest can see it named.
  const roomSubtotal = round2(nightsSubtotal + grossOverstay);

  const gst = booking.is_gst_registered
    ? {
        // A stay under the nil threshold is a bill of supply — unless food was
        // served, which is taxable at 5% or 18% regardless of the room rate and
        // therefore makes the whole document a tax invoice.
        documentType:
          anyTaxable || late.taxable || food?.taxable || service?.taxable ? 'TAX_INVOICE' : 'BILL_OF_SUPPLY',
        ...buildBreakdown({
          roomSubtotal,
          cgstAmount: round2(cgstAmount + late.cgstAmount),
          sgstAmount: round2(sgstAmount + late.sgstAmount),
          food,
          service,
          bar,
          discountAmount: discount,
          foodDiscount,
          barDiscount,
        }),
      }
    : null;

  const nonGst = {
    documentType: 'CASH_RECEIPT',
    ...buildBreakdown({
      roomSubtotal,
      cgstAmount: 0,
      sgstAmount: 0,
      food: food ? { ...food, cgstAmount: 0, sgstAmount: 0 } : null,
      service: service ? { ...service, cgstAmount: 0, sgstAmount: 0 } : null,
      // Drinks tax is the bar's own and stays; food GST only applies on a registered lodge.
      bar: bar ? { ...bar, foodTaxAmount: 0, foodRatePercent: 0 } : null,
      discountAmount: discount,
      foodDiscount,
      barDiscount,
    }),
  };

  return { gst, nonGst, grossNights, nightsSubtotal, grossLate, grossExtra, extraCharges, grossSubtotal, discount, baseGross };
}

// The two lookups the pricing needs, then the pricing. Callers that price the
// same bill repeatedly fetch these once and call priceStayBill directly.
async function loadPricingContext(pool, booking, foodOrders) {
  return {
    slabs: await getGstSlabs(pool),
    foodRate: foodOrders.length ? await getFoodRate(pool, booking.is_specified_premises) : null,
  };
}

// How many nights a stay actually used, counted the way its mode counts a
// night: HOUR_24 in 24-hour blocks from arrival, CYCLE and NIGHT_BASED by the
// clock-time boundary they share (see checkoutDeadline), HYBRID by whichever of
// the two its guest's arrival time put them on.
function actualNightsOf(booking) {
  if (booking.checkin_mode === 'HOUR_24') {
    return lateCheckout.hourlyNights({
      actualCheckInAt: booking.actual_check_in_at,
      at: new Date(booking.actual_check_out_at),
      graceMinutes: booking.late_grace_minutes,
    });
  }
  if (booking.checkin_mode === 'HYBRID') {
    return lateCheckout.hybridNights({
      checkOutTime: toClockTime(booking.check_out_time),
      checkInTime: toClockTime(booking.check_in_time),
      earlyArrivalFrom: booking.early_arrival_from == null ? null : toClockTime(booking.early_arrival_from),
      actualCheckInAt: booking.actual_check_in_at,
      at: new Date(booking.actual_check_out_at),
      graceMinutes: booking.late_grace_minutes,
    });
  }
  return lateCheckout.cycleNights({
    checkOutTime: toClockTime(booking.check_out_time),
    actualCheckInAt: booking.actual_check_in_at,
    at: new Date(booking.actual_check_out_at),
    graceMinutes: booking.late_grace_minutes,
  });
}

// Whatever the mode, the bill still prices every booked night — that is what
// was sold — but a guest who left before they ran out is shown how much of
// the stay was never used, so the desk can take that off with the ordinary
// discount if the owner wants to. Null on a stay with no arrival or departure
// on record to count between, or one that ran its full length.
function earlyCheckoutOf(booking, grossNights) {
  if (!booking.actual_check_in_at || !booking.actual_check_out_at) return null;

  const plannedNights = grossNights.length;
  const actualNights = actualNightsOf(booking);
  const unusedNights = Math.max(0, plannedNights - actualNights);
  if (unusedNights === 0) return null;

  // The nights not slept in are the last ones, priced at what they were sold at.
  const unusedAmount = round2(grossNights.slice(plannedNights - unusedNights).reduce((sum, n) => sum + n, 0));
  return { plannedNights, actualNights, unusedNights, unusedAmount };
}

async function buildStayBill(pool, booking, foodOrders, opts) {
  const context = opts.slabs ? { slabs: opts.slabs, foodRate: opts.foodRate } : await loadPricingContext(pool, booking, foodOrders);
  return priceStayBill(booking, foodOrders, { ...opts, ...context });
}

// Checkout and payment are one step: a guest leaves only when what they owe is
// collected. So a stay is billed *before* the checkout is written, as if it
// happened now (`scope.settle`), and the checkout is committed in the same
// transaction as the payment. This decides what is being billed:
//
//   FINAL  everything still in house leaves; one invoice for the whole stay.
//   ROOM   one room of several leaves; it pays for itself now (room_settlements)
//          and the booking's single invoice follows when the last room leaves.
//
// No scope = the old way: a booking already CHECKED_OUT, billed from the queue.
//
// Returns the booking row to price (a copy, never written back) and the money
// already held against it. `advancePaid` is the figure the screen subtracts:
// advance + room payments for a final bill, the advance still unspent for a room.
async function scopeBooking(db, lodgeId, booking, scope = null) {
  const settled = (
    await db
      .request()
      .input('bookingId', sql.BigInt, booking.id)
      .query(`
        SELECT COALESCE(SUM(collected), 0) AS room_paid, COALESCE(SUM(advance_applied), 0) AS advance_used
        FROM dbo.room_settlements WHERE booking_id = @bookingId AND invoice_id IS NULL
      `)
  ).recordset[0];
  const roomPaid = round2(Number(settled.room_paid));
  // Money held against the bill: any advance the desk took, plus what the guest
  // already paid the OTA (never asked for again; not cash the lodge holds).
  const advanceOnly =
    (booking.advance_amount != null ? Number(booking.advance_amount) : 0) +
    (booking.ota_prepaid_amount != null ? Number(booking.ota_prepaid_amount) : 0);

  if (!scope?.settle) {
    if (booking.status !== 'CHECKED_OUT') {
      throw new ApiError('This booking must be checked out before it can be billed.', 409);
    }
    return {
      view: { ...booking, advance_amount: round2(advanceOnly + roomPaid) },
      mode: 'FINAL',
      roomId: null,
      advanceOnly,
      roomPaid,
      advancePaid: round2(advanceOnly + roomPaid),
    };
  }

  if (booking.status !== 'CHECKED_IN') {
    throw new ApiError('This booking is not checked in.', 409);
  }
  const rooms = (
    await db
      .request()
      .input('bookingId', sql.BigInt, booking.id)
      .query(`
        SELECT br.id, br.booking_id, br.room_id, r.room_number, br.status, br.check_in_date, br.check_out_date,
               br.actual_check_in_at, br.nightly_breakdown, br.total_price, br.base_price_override, br.rate_snapshot
        FROM dbo.booking_rooms br JOIN dbo.rooms r ON r.id = br.room_id
        WHERE br.booking_id = @bookingId AND br.status <> 'CANCELLED'
        ORDER BY br.id
      `)
  ).recordset;
  const inHouse = rooms.filter((r) => r.status === 'CHECKED_IN');
  if (inHouse.length === 0) throw new ApiError('Booking not found or not checked in.', 409);

  const lateCharge = round2(Number(scope.lateCharge) || 0);
  const at = new Date();
  const roomId = scope.roomId != null ? Number(scope.roomId) : null;
  const target = roomId != null ? inHouse.find((r) => Number(r.room_id) === roomId) : null;
  if (roomId != null && !target) throw new ApiError('That room is not checked in.', 409);

  const leaving = target ? [target] : inHouse;

  const staying = rooms.filter((r) => r.status !== 'CHECKED_OUT' && !leaving.includes(r));
  if (!target && staying.length > 0) {
    throw new ApiError('Some rooms on this booking have not checked in yet.', 409);
  }

  if (staying.length === 0) {
    return {
      view: {
        ...booking,
        status: 'CHECKED_OUT',
        actual_check_out_at: at,
        // Rooms already out carry theirs on the booking row; the room(s) leaving now add this one.
        late_checkout_charge: round2((Number(booking.late_checkout_charge) || 0) + lateCharge),
        advance_amount: round2(advanceOnly + roomPaid),
      },
      mode: 'FINAL',
      roomId: null,
      advanceOnly,
      roomPaid,
      advancePaid: round2(advanceOnly + roomPaid),
    };
  }

  // The room's own nights and late charge here; its own room service and
  // services are loaded by the caller. The advance still unspent is its credit.
  const credit = Math.max(0, round2(advanceOnly - Number(settled.advance_used)));
  return {
    view: {
      ...booking,
      status: 'CHECKED_OUT',
      room_number: target.room_number,
      check_in_date: target.check_in_date,
      check_out_date: target.check_out_date,
      nightly_breakdown: target.nightly_breakdown,
      total_price: target.total_price,
      late_checkout_charge: lateCharge,
      late_checkout_minutes: null,
      actual_check_in_at: target.actual_check_in_at,
      actual_check_out_at: at,
      advance_amount: credit,
    },
    mode: 'ROOM',
    roomId: target.room_id,
    bookingRoomId: target.id,
    advanceOnly,
    roomPaid: 0,
    advancePaid: credit,
  };
}

// Required at call time: bookings.service requires this module, so a top-level
// require here would be a cycle.
function lazyBookings() {
  return require('../bookings/bookings.service');
}

async function previewBill(
  lodgeId,
  bookingId,
  { includeLateCheckout = true, discountAmount = 0, targetTotal = 0, discountReason = null, settle = null, extraCharges: rawExtras = [] } = {}
) {
  const extraCharges = cleanExtraCharges(rawExtras);
  const pool = await getPool();
  const scoped = await scopeBooking(pool, lodgeId, await loadBookingForBilling(lodgeId, bookingId), settle);
  const booking = scoped.view;
  // A room leaving on its own is billed as it stands; any discount is for the
  // final bill, where it is taken off the whole stay.
  if (scoped.mode === 'ROOM') {
    discountAmount = 0;
    targetTotal = 0;
  }

  const active = settle ? null : await findActiveInvoice(pool.request(), bookingId);

  // Room service and any table food the desk moved onto this stay
  // (addTabToRoomBill) ride on the room bill.
  const foodOrders = await loadStayFoodOrders(pool.request(), lodgeId, bookingId, scoped.roomId);
  const foodItems = await loadFoodItemsForOrders(pool.request(), foodOrders.map((o) => o.id));
  // Services the desk moved onto this stay; they are their own items already.
  const services = (await loadStayServiceUsages(pool.request(), lodgeId, bookingId)).filter(
    (u) => scoped.roomId == null || Number(u.roomId) === Number(scoped.roomId)
  );

  // Bar orders the desk posted to this stay.
  const bars = await loadBarOrders(() => pool.request(), lodgeId, { bookingId, roomId: scoped.roomId });

  const advancePaid = scoped.advancePaid;

  // A target is the desk saying what the guest hands over; the discount that
  // produces it has to be searched for. Both DB reads the pricing needs are
  // hoisted out first, so the search costs no queries at all.
  let applied = discountAmount;
  let targetAchieved = null;
  let context = null;
  if (targetTotal > 0) {
    context = await loadPricingContext(pool, booking, foodOrders);
    const priced = (d) =>
      priceStayBill(booking, foodOrders, { includeLateCheckout, discountAmount: d, services, bars, extraCharges, ...context });
    const sideOf = (b) => b.gst ?? b.nonGst;
    // What the guest hands over, not the bill's own total — the advance is
    // already in the property's hands.
    const payable = (d) => round2(sideOf(priced(d)).totalAmount - advancePaid);
    const solved = solveDiscountForTarget(targetTotal, priced(0).baseGross, payable);
    applied = solved.discount;
    targetAchieved = solved.achieved;
  }

  const bill = await buildStayBill(pool, booking, foodOrders, {
    includeLateCheckout,
    discountAmount: applied,
    services,
    bars,
    extraCharges,
    ...(context ?? {}),
  });
  const { gst, nonGst, grossNights, nightsSubtotal } = bill;

  return {
    bookingId: booking.id,
    guestName: booking.guest_name,
    guestPhone: booking.guest_phone ?? null,
    roomNumber: booking.room_number,
    categoryName: booking.category_name,
    checkInDate: isoDate(booking.check_in_date),
    checkOutDate: isoDate(booking.check_out_date),
    nights: grossNights.length,
    // Split out of the accommodation subtotal so the bill can show what the
    // nights cost and what the overstay cost as two separate lines.
    nightsSubtotal,
    // What those nights were made of. Sums to nightsSubtotal, not to the
    // accommodation subtotal — the late charge is its own line beside it.
    roomCharges: roomChargeLines(booking),
    lateCheckoutCharge: bill.grossLate,
    extraCharges,
    // Everything on this bill before tax and before anything comes off it —
    // the figure a percentage discount is a percentage *of*, so the screen can
    // convert between "10%" and "₹520" without guessing at the base.
    discountBase: bill.baseGross,
    discountAmount: bill.discount,
    // What the guest was actually brought to, when a target was asked for.
    // Often not the exact figure typed: GST bands per night and the total
    // rounds to the rupee, so the screen has to be able to say so.
    targetAchieved,
    // What reception agreed at checkout, regardless of whether this preview is
    // carrying it. The desk needs the number visible to decide against it —
    // dropping the charge must not also hide what is being dropped.
    lateCheckoutAgreed: round2(Number(booking.late_checkout_charge) || 0),
    includeLateCheckout,
    lateCheckoutMinutes: booking.late_checkout_minutes ?? null,
    // Set only when a CYCLE guest left before the nights they booked ran out.
    earlyCheckout: earlyCheckoutOf(booking, grossNights),
    advancePaid,
    // How much of advancePaid the guest already paid an online platform, and which one.
    otaPrepaidAmount: booking.ota_prepaid_amount != null ? Number(booking.ota_prepaid_amount) : 0,
    otaChannel: booking.channel ?? null,
    // advancePaid above is everything already held against this bill; these two
    // say what it is made of, and which kind of checkout this bill belongs to.
    advanceOnly: scoped.advanceOnly,
    roomPaymentsPaid: scoped.roomPaid,
    settleMode: settle ? scoped.mode : null,
    advanceReceiptNumbers: booking.advance_receipt_numbers || null,
    isGstRegistered: !!booking.is_gst_registered,
    gstin: booking.gstin,
    foodOrders,
    foodItems,
    serviceItems: services,
    barItems: barLinesOf(bars),
    gst,
    nonGst,
    // The document itself, ready to render. Built for the side this property
    // actually issues on — a registered lodge writes tax invoices, an
    // unregistered one has nothing but the cash receipt.
    document: buildPreviewDocument({
      row: booking,
      side: gst ?? nonGst,
      billingSide: booking.is_gst_registered ? 'GST' : 'NON_GST',
      foodItems,
      serviceItems: services,
      barItems: barLinesOf(bars),
      lateCheckoutCharge: bill.grossLate,
      extraCharges,
      kind: 'STAY',
      discountReason: bill.discount > 0 ? discountReason : null,
    }),
    alreadyInvoiced: !!active,
  };
}

// The dishes behind a food subtotal, collapsed for the printed bill: a table
// that ordered three thalis across three separate rounds should read as one
// "Fish thali  3 × 300" line, not three identical rows.
//
// Grouped by name *and* unit price, so if an item's price changed between two
// orders they stay on separate lines — each order line snapshots the price it
// was actually sold at, and the bill has to show what was charged.
function groupFoodItems(rows) {
  return rows.map((row) => ({
    name: row.item_name,
    unitPrice: Number(row.unit_price),
    quantity: Number(row.quantity),
    lineTotal: Number(row.line_total),
  }));
}

const FOOD_ITEM_COLUMNS = `
  fi.item_name, fi.unit_price,
  SUM(fi.quantity) AS quantity, SUM(fi.line_total) AS line_total
`;

// Delivered, unbilled food the desk added to a stay's room bill (room service or
// table food alike). Shaped like loadUnbilledTabOrders' rows.
async function loadStayFoodOrders(request, lodgeId, bookingId, roomId = null) {
  const result = await request
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('bookingId', sql.BigInt, bookingId)
    .input('roomId', sql.BigInt, roomId)
    .query(`
      SELECT id, order_number, subtotal, placed_at, discount_amount
      FROM dbo.food_orders
      WHERE lodge_id = @lodgeId AND booking_id = @bookingId AND on_room_bill = 1
        AND (@roomId IS NULL OR room_id = @roomId)
        AND status <> 'CANCELLED' AND invoice_id IS NULL AND bar_order_id IS NULL
      ORDER BY placed_at ASC
    `);
  return result.recordset.map((row) => ({
    id: row.id,
    orderNumber: row.order_number,
    subtotal: Number(row.subtotal),
    placedAt: row.placed_at,
    discount: Number(row.discount_amount) || 0,
  }));
}

// Items for orders about to be billed, before any invoice exists.
async function loadFoodItemsForOrders(request, orderIds) {
  if (orderIds.length === 0) return [];
  orderIds.forEach((id, i) => request.input(`fi${i}`, sql.BigInt, id));
  const result = await request.query(`
    SELECT ${FOOD_ITEM_COLUMNS}
    FROM dbo.food_order_items fi
    WHERE fi.order_id IN (${orderIds.map((_, i) => `@fi${i}`).join(', ')})
    GROUP BY fi.item_name, fi.unit_price
    ORDER BY fi.item_name ASC
  `);
  return groupFoodItems(result.recordset);
}

// Items for invoices already issued. Fetched for a whole page of invoices in
// one query rather than per row — the bills list renders the document straight
// from its own payload, so an N+1 here would be a query per bill on screen.
async function loadFoodItemsByInvoice(pool, invoiceIds) {
  if (invoiceIds.length === 0) return new Map();
  const request = pool.request();
  invoiceIds.forEach((id, i) => request.input(`inv${i}`, sql.BigInt, id));
  const result = await request.query(`
    -- COALESCE with voided_invoice_id: voiding a stay/event bill's room-service
    -- orders clears their invoice_id (to put them back in "foods to bill") but
    -- stamps voided_invoice_id with the bill they were released from, purely so
    -- that voided bill can still show what it billed instead of coming up
    -- empty — see 060_food_orders_voided_invoice and voidInvoice.
    SELECT COALESCE(o.invoice_id, o.voided_invoice_id) AS invoice_id, ${FOOD_ITEM_COLUMNS}
    FROM dbo.food_order_items fi
    JOIN dbo.food_orders o ON o.id = fi.order_id
    WHERE o.invoice_id IN (${invoiceIds.map((_, i) => `@inv${i}`).join(', ')})
       OR o.voided_invoice_id IN (${invoiceIds.map((_, i) => `@inv${i}`).join(', ')})
    GROUP BY COALESCE(o.invoice_id, o.voided_invoice_id), fi.item_name, fi.unit_price
    ORDER BY fi.item_name ASC
  `);

  const byInvoice = new Map();
  for (const row of result.recordset) {
    const key = String(row.invoice_id);
    const list = byInvoice.get(key) || [];
    list.push(...groupFoodItems([row]));
    byInvoice.set(key, list);
  }
  return byInvoice;
}

// What the food on a bill is worth before anything comes off it.
// What was already taken off these orders (restaurant or bar) before they
// reached the bill.
function orderDiscountOf(orders) {
  return round2(orders.reduce((sum, o) => sum + (Number(o.discount) || 0), 0));
}

function foodSubtotalOf(orders) {
  return round2(orders.reduce((sum, o) => sum + o.subtotal, 0));
}

// Turns a set of unbilled orders into the food side of a bill, or null when
// there's nothing to charge.
//
// `taxableSubtotal` is the food's share of the bill after any discount — what
// the tax is due on. The returned `subtotal` stays gross, because that is what
// the itemised lines above it on the document add up to; the discount is shown
// once, on its own line, for the bill as a whole.
// Pure once the rate is in hand — see priceStayBill for why that matters.
function foodSideOf(orders, taxableSubtotal, rate, extraTotal = 0) {
  if (orders.length === 0) return null;
  // Free-text extras on a restaurant bill are part of the food supply.
  const subtotal = round2(foodSubtotalOf(orders) + extraTotal);
  const taxedOn = taxableSubtotal == null ? subtotal : round2(taxableSubtotal);
  const tax = computeFoodTax(taxedOn, rate.ratePercent);
  return {
    subtotal,
    cgstAmount: tax.cgstAmount,
    sgstAmount: tax.sgstAmount,
    taxable: tax.taxable,
    ratePercent: rate.ratePercent,
    sacCode: rate.sacCode,
  };
}

async function buildFoodSide(pool, isSpecifiedPremises, orders, taxableSubtotal = null, rate = null) {
  if (orders.length === 0) return null;
  return foodSideOf(orders, taxableSubtotal, rate ?? (await getFoodRate(pool, isSpecifiedPremises)));
}

// ---------------------------------------------------------------------------
// Other services (laundry, pool, gaming ...) — a third supply beside room and
// food. Each use carries the GST rate it was sold at, so tax is worked per use
// on that use's share of the discounted total; a bill mixing rates therefore
// prints one blended rate (see buildBreakdown).
// ---------------------------------------------------------------------------

function serviceSubtotalOf(usages) {
  return round2(usages.reduce((sum, u) => sum + u.lineTotal, 0));
}

// Pure. `netSubtotal` is the services' share of the bill after any discount.
// ---- Bar orders posted to a stay's room bill. Kept apart from food and services:
// drinks carry the bar's plain inclusive tax %, dishes carry food GST, and the sale is
// reported under Bar. Each entry: { id, orderNumber, drinks, food, taxPercent,
// foodRatePercent, items }.
function barSubtotalOf(bars) {
  return round2(bars.reduce((sum, b) => sum + b.drinks + b.food, 0));
}

function barSideOf(bars, netTotal) {
  if (bars.length === 0) return null;
  const drinks = round2(bars.reduce((sum, b) => sum + b.drinks, 0));
  const food = round2(bars.reduce((sum, b) => sum + b.food, 0));
  const gross = round2(drinks + food);
  const net = netTotal == null ? gross : round2(netTotal);
  // The discount comes off drinks and dishes in proportion.
  const netFood = gross > 0 ? round2((net * food) / gross) : 0;
  const netDrinks = round2(net - netFood);
  const { taxPercent, foodRatePercent } = bars[0];
  const foodTax = computeFoodTax(netFood, foodRatePercent);
  return {
    drinksSubtotal: drinks,
    foodSubtotal: food,
    taxAmount: round2(taxWithin(netDrinks, taxPercent)),
    foodTaxAmount: round2(foodTax.cgstAmount + foodTax.sgstAmount),
    taxPercent,
    foodRatePercent,
    taxable: taxPercent > 0 || foodRatePercent > 0,
  };
}

// One query per request: callers hand in a way to make a request (pool, transaction or
// the revise helper), so this works inside whichever transaction the bill is in.
async function loadBarOrders(newRequest, lodgeId, { bookingId = null, roomId = null, invoiceId = null }) {
  const request = newRequest()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('bookingId', sql.BigInt, bookingId)
    .input('roomId', sql.BigInt, roomId)
    .input('invoiceId', sql.BigInt, invoiceId);
  const scope = invoiceId != null
    ? 'o.invoice_id = @invoiceId'
    : "o.booking_id = @bookingId AND o.on_room_bill = 1 AND o.invoice_id IS NULL AND o.status = 'OPEN' AND (@roomId IS NULL OR o.room_id = @roomId)";
  const orders = (
    await request.query(`
      SELECT o.id, o.order_number, o.discount_amount, l.bar_tax_percent, l.is_gst_registered, l.is_specified_premises,
             (SELECT ISNULL(SUM(i.line_total), 0) FROM dbo.bar_order_items i WHERE i.order_id = o.id AND i.is_cancelled = 0) AS drinks,
             (SELECT ISNULL(SUM(fi.line_total), 0) FROM dbo.food_orders fo JOIN dbo.food_order_items fi ON fi.order_id = fo.id
              WHERE fo.bar_order_id = o.id AND fo.lodge_id = @lodgeId AND fo.status <> 'CANCELLED') AS food
      FROM dbo.bar_orders o JOIN dbo.lodges l ON l.id = o.lodge_id
      WHERE o.lodge_id = @lodgeId AND ${scope}
      ORDER BY o.id
    `)
  ).recordset;
  if (orders.length === 0) return [];

  const lodge = orders[0];
  const foodRatePercent = lodge.is_gst_registered && orders.some((o) => Number(o.food) > 0)
    ? (await getFoodRate(await getPool(), lodge.is_specified_premises)).ratePercent
    : 0;
  const items = await loadBarItems(newRequest, lodgeId, orders.map((o) => o.id));
  return orders.map((o) => ({
    id: o.id,
    orderNumber: o.order_number,
    drinks: Number(o.drinks),
    food: Number(o.food),
    discount: Number(o.discount_amount) || 0,
    taxPercent: Number(o.bar_tax_percent),
    foodRatePercent,
    items: items.get(String(o.id)) || [],
  }));
}

// What was ordered, drinks then dishes, for the printed bill.
async function loadBarItems(newRequest, lodgeId, orderIds) {
  const byOrder = new Map();
  if (orderIds.length === 0) return byOrder;
  const list = orderIds.map((_, i) => `@b${i}`).join(', ');
  const bind = (r) => {
    r.input('lodgeId', sql.BigInt, lodgeId);
    orderIds.forEach((id, i) => r.input(`b${i}`, sql.BigInt, id));
    return r;
  };
  const drinks = (
    await bind(newRequest()).query(`
      SELECT i.order_id, i.item_name, i.size_label, i.unit_price, i.quantity, i.line_total
      FROM dbo.bar_order_items i JOIN dbo.bar_orders o ON o.id = i.order_id
      WHERE o.lodge_id = @lodgeId AND i.order_id IN (${list}) AND i.is_cancelled = 0 ORDER BY i.id`)
  ).recordset;
  const dishes = (
    await bind(newRequest()).query(`
      SELECT fo.bar_order_id AS order_id, fi.item_name, fi.portion_label, fi.unit_price, fi.quantity, fi.line_total
      FROM dbo.food_orders fo JOIN dbo.food_order_items fi ON fi.order_id = fo.id
      WHERE fo.lodge_id = @lodgeId AND fo.bar_order_id IN (${list}) AND fo.status <> 'CANCELLED' ORDER BY fi.id`)
  ).recordset;
  const push = (id, item) => byOrder.set(String(id), [...(byOrder.get(String(id)) || []), item]);
  for (const d of drinks) {
    push(d.order_id, { kind: 'DRINK', name: d.item_name, size: d.size_label, unitPrice: Number(d.unit_price), quantity: d.quantity, lineTotal: Number(d.line_total) });
  }
  for (const f of dishes) {
    push(f.order_id, { kind: 'FOOD', name: f.item_name, size: f.portion_label || '', unitPrice: Number(f.unit_price), quantity: f.quantity, lineTotal: Number(f.line_total) });
  }
  return byOrder;
}

// The lines for the printed bill, flattened across orders.
const barLinesOf = (bars) => bars.flatMap((b) => b.items.map((i) => ({ ...i, orderNumber: b.orderNumber })));

// Printed lines of bar orders on bills already issued, for a whole page at once.
async function loadBarItemsByInvoice(pool, invoiceIds) {
  const out = new Map();
  if (invoiceIds.length === 0) return out;
  const request = pool.request();
  invoiceIds.forEach((id, i) => request.input(`binv${i}`, sql.BigInt, id));
  const list = invoiceIds.map((_, i) => `@binv${i}`).join(', ');
  const rows = (
    await request.query(`
      SELECT COALESCE(invoice_id, voided_invoice_id) AS invoice_id, id, order_number
      FROM dbo.bar_orders WHERE invoice_id IN (${list}) OR voided_invoice_id IN (${list}) ORDER BY id`)
  ).recordset;
  if (rows.length === 0) return out;
  // lodge scope comes from the bar order's own lodge, via the invoice rows asked for
  const lodgeRow = (await pool.request().input('i', sql.BigInt, rows[0].id).query('SELECT lodge_id FROM dbo.bar_orders WHERE id = @i')).recordset[0];
  const items = await loadBarItems(() => pool.request(), lodgeRow.lodge_id, rows.map((r) => r.id));
  for (const r of rows) {
    const key = String(r.invoice_id);
    out.set(key, [...(out.get(key) || []), ...(items.get(String(r.id)) || []).map((i) => ({ ...i, orderNumber: r.order_number }))]);
  }
  return out;
}

// Marks bar orders as carried by a stay invoice. AND invoice_id IS NULL stops a second bill
// sweeping the same order.
async function stampBarOrders(transaction, lodgeId, invoiceId, bars) {
  if (bars.length === 0) return;
  const request = new sql.Request(transaction).input('lodgeId', sql.BigInt, lodgeId).input('invoiceId', sql.BigInt, invoiceId);
  bars.forEach((b, i) => request.input(`bo${i}`, sql.BigInt, b.id));
  await request.query(`
    UPDATE dbo.bar_orders SET invoice_id = @invoiceId, status = 'BILLED'
    WHERE lodge_id = @lodgeId AND invoice_id IS NULL AND id IN (${bars.map((_, i) => `@bo${i}`).join(', ')})
  `);
}

function serviceSideOf(usages, netSubtotal) {
  if (usages.length === 0) return null;
  const subtotal = serviceSubtotalOf(usages);
  const net = netSubtotal == null ? subtotal : round2(netSubtotal);
  let cgstAmount = 0;
  let sgstAmount = 0;
  for (const u of usages) {
    const share = subtotal > 0 ? round2((u.lineTotal * net) / subtotal) : 0;
    const half = round2(taxWithin(share, u.gstRatePercent) / 2);
    cgstAmount += half;
    sgstAmount += half;
  }
  return { subtotal, cgstAmount: round2(cgstAmount), sgstAmount: round2(sgstAmount), taxable: cgstAmount > 0 };
}

// A use on a stay's room bill is not billed on its own — unless that stay's bill
// was already issued, when it would otherwise be stranded (same rule as food).
const SERVICE_NOT_ON_STAY_BILL = `(on_room_bill = 0 OR EXISTS (
  SELECT 1 FROM dbo.invoices bi WHERE bi.booking_id = dbo.service_usages.booking_id AND bi.status = 'ISSUED'))`;

const SERVICE_COLUMNS = `id, service_name, unit_price, gst_rate_percent, quantity, headcount, line_total, guest_name, guest_phone, room_id, booking_id, laundry_order_id`;

function mapServiceUsage(row) {
  return {
    id: row.id,
    name: row.service_name,
    unitPrice: Number(row.unit_price),
    gstRatePercent: Number(row.gst_rate_percent),
    quantity: Number(row.quantity),
    headcount: Number(row.headcount),
    lineTotal: Number(row.line_total),
    guestName: row.guest_name ?? null,
    guestPhone: row.guest_phone ?? null,
    roomId: row.room_id ?? null,
    bookingId: row.booking_id ?? null,
    laundryOrderId: row.laundry_order_id ?? null,
  };
}

// Completed, unbilled services the desk put on a stay's room bill.
async function loadStayServiceUsages(request, lodgeId, bookingId) {
  const result = await request
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('bookingId', sql.BigInt, bookingId)
    .query(`
      SELECT ${SERVICE_COLUMNS} FROM dbo.service_usages
      WHERE lodge_id = @lodgeId AND booking_id = @bookingId AND on_room_bill = 1
        AND status = 'COMPLETED' AND invoice_id IS NULL
      ORDER BY started_at ASC
    `);
  return result.recordset.map(mapServiceUsage);
}

// The selected uses of a standalone service bill: completed, unbilled and not
// already parked on a room bill. Read inside the issuing transaction so two
// desks cannot bill the same use twice.
async function loadServiceUsagesByIds(request, lodgeId, usageIds) {
  request.input('lodgeId', sql.BigInt, lodgeId);
  usageIds.forEach((id, i) => request.input(`su${i}`, sql.BigInt, id));
  const result = await request.query(`
    SELECT ${SERVICE_COLUMNS} FROM dbo.service_usages
    WHERE lodge_id = @lodgeId AND status = 'COMPLETED' AND invoice_id IS NULL
      AND ${SERVICE_NOT_ON_STAY_BILL}
      AND id IN (${usageIds.map((_, i) => `@su${i}`).join(', ')})
    ORDER BY started_at ASC
  `);
  return result.recordset.map(mapServiceUsage);
}

// Items for bills already issued, fetched for a whole page in one query like
// loadFoodItemsByInvoice (COALESCE with voided_invoice_id for the same reason).
async function loadServiceItemsByInvoice(pool, invoiceIds) {
  if (invoiceIds.length === 0) return new Map();
  const request = pool.request();
  invoiceIds.forEach((id, i) => request.input(`sinv${i}`, sql.BigInt, id));
  const list = invoiceIds.map((_, i) => `@sinv${i}`).join(', ');
  const result = await request.query(`
    SELECT COALESCE(invoice_id, voided_invoice_id) AS invoice_id, ${SERVICE_COLUMNS}
    FROM dbo.service_usages
    WHERE invoice_id IN (${list}) OR voided_invoice_id IN (${list})
    ORDER BY id ASC
  `);
  const byInvoice = new Map();
  for (const row of result.recordset) {
    const key = String(row.invoice_id);
    byInvoice.set(key, [...(byInvoice.get(key) || []), mapServiceUsage(row)]);
  }
  return byInvoice;
}

// Marks uses as carried by an invoice. AND invoice_id IS NULL is the guard
// that stops a second bill sweeping the same use.
async function stampServiceUsages(transaction, invoiceId, usages) {
  if (usages.length === 0) return;
  const request = new sql.Request(transaction).input('invoiceId', sql.BigInt, invoiceId);
  usages.forEach((u, i) => request.input(`s${i}`, sql.BigInt, u.id));
  await request.query(`
    UPDATE dbo.service_usages SET invoice_id = @invoiceId
    WHERE id IN (${usages.map((_, i) => `@s${i}`).join(', ')}) AND invoice_id IS NULL
  `);
}

async function issueInvoice(lodgeId, userId, bookingId, input, { settle = null } = {}) {
  const pool = await getPool();
  let booking = await loadBookingForBilling(lodgeId, bookingId);

  // With `settle` the guest is still checked in: the checkout is written inside
  // the transaction below, together with the bill and the payment, so there is
  // no state where the guest has left and nothing was collected.
  let prepared = null;
  if (settle) {
    const scoped = await scopeBooking(pool, lodgeId, booking, { ...settle, settle: true });
    if (scoped.mode !== 'FINAL') {
      throw new ApiError('Other rooms are still in house — settle this room on its own.', 409);
    }
    prepared = await lazyBookings().prepareCheckOut(lodgeId, bookingId, settle.roomId ?? null, settle.checkedOutAt ?? null);
  } else if (booking.status !== 'CHECKED_OUT') {
    throw new ApiError('This booking must be checked out before it can be billed.', 409);
  }

  // Whether the overstay charge lands on this document at all is the billing
  // desk's call, taken in the preview and posted back with the rest of the
  // bill. The charge itself is read off the booking, where reception's decision
  // was recorded at checkout — never recomputed from the policy here, or a
  // lodge that edited its late-fee percentages would silently restate bills
  // issued last month.
  const includeLateCheckout = input.includeLateCheckout !== false;

  // Resolved once, before anything is written: a body may describe its payment
  // as lines or as the older single method, and everything below wants the one
  // shape.
  const paymentLines = paymentLinesOf(input, input.collectedAmount ?? 0);

  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  try {
    // Reads that must see the checkout just written (and not wait on its locks)
    // go through the transaction.
    let db = pool;
    if (settle) {
      await lazyBookings().applyCheckOut(transaction, bookingId, prepared);
      db = { request: () => new sql.Request(transaction) };
      booking = await loadBookingForBilling(lodgeId, bookingId, db);
    }
    const billingSide = booking.is_gst_registered ? input.billingSide || 'GST' : 'NON_GST';
    const held = await scopeBooking(db, lodgeId, booking, null);
    const advancePaid = held.advanceOnly;
    const roomPaid = held.roomPaid;

    const existing = await findActiveInvoice(new sql.Request(transaction), bookingId);
    if (existing) {
      throw new ApiError('This booking already has an issued bill. Void it before reissuing.', 409);
    }

    // Read inside the transaction so the orders stamped below are exactly the
    // ones priced.
    const foodOrders = await loadStayFoodOrders(new sql.Request(transaction), lodgeId, bookingId);
    const services = await loadStayServiceUsages(new sql.Request(transaction), lodgeId, bookingId);
    const bars = await loadBarOrders(() => new sql.Request(transaction), lodgeId, { bookingId });

    // Priced by the same code the preview ran, so the document written here is
    // the one the desk agreed to on screen.
    const bill = await buildStayBill(db, booking, foodOrders, {
      services,
      bars,
      includeLateCheckout,
      discountAmount: input.discountAmount ?? 0,
      extraCharges: cleanExtraCharges(input.extraCharges),
    });
    const side = billingSide === 'GST' ? bill.gst : bill.nonGst;
    const { documentType, ...breakdown } = side;

    // The server's own word on "paid in full" — the screen checks the same sum,
    // but a bill that closes a stay cannot rest on a client-side check. Money
    // already held (advance, room payments) comes off; the rest must be exactly
    // what was collected. Over-collecting is as wrong as under-collecting: the
    // takings would no longer match the document.
    const owed = round2(breakdown.totalAmount - advancePaid - roomPaid);
    const due = Math.max(0, owed);
    const collected = round2(input.collectedAmount ?? 0);
    if (input.expectedDue != null && round2(input.expectedDue) !== due) {
      throw new ApiError(
        'This bill changed while you were settling it (an order or charge was added). Review the updated balance and try again.',
        409
      );
    }
    // Whatever the guest isn't paying now goes on credit; collected + credit must make up the balance.
    const creditAmount = input.credit
      ? checkCreditSplit({ owed: due, collected, creditAmount: input.credit.amount, offlineReplay: Boolean(input.offlineReplay) })
      : 0;
    const settledNow = round2(collected + creditAmount);
    if (settledNow !== due && input.offlineReplay) {
      // Offline-first: the desk already took this money; record it and flag the
      // difference (food/charges added elsewhere) instead of refusing the bill.
      input.warnings?.push(`Bill differs from what was collected offline: due ₹${due}, collected ₹${collected}.`);
    } else if (settledNow !== due) {
      throw new ApiError(
        settledNow < due
          ? `The full balance of ₹${due} must be collected — ₹${round2(due - collected)} is still unpaid.`
          : `The balance due is ₹${due}; ₹${round2(settledNow - due)} more than that was entered.`,
        409
      );
    }
    if (roomPaid > 0 && owed < 0) {
      throw new ApiError(
        `The bill is ₹${-owed} lower than what was already collected at room checkout. Reduce the discount.`,
        409
      );
    }

    // Money taken when earlier rooms left: its lines move onto this invoice below.
    const roomLines =
      roomPaid > 0
        ? (
            await new sql.Request(transaction).input('bookingId', sql.BigInt, bookingId).query(`
              SELECT pl.method, pl.reference
              FROM dbo.payment_lines pl JOIN dbo.room_settlements rs ON rs.id = pl.room_settlement_id
              WHERE rs.booking_id = @bookingId AND rs.invoice_id IS NULL ORDER BY pl.id
            `)
          ).recordset
        : [];

    const seriesType = billingSide;
    const seriesResult = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('seriesType', sql.NVarChar, seriesType)
      .query('SELECT id FROM dbo.invoice_series WHERE lodge_id = @lodgeId AND series_type = @seriesType');
    if (seriesResult.recordset.length === 0) {
      await new sql.Request(transaction)
        .input('lodgeId', sql.BigInt, lodgeId)
        .input('seriesType', sql.NVarChar, seriesType)
        .input('prefix', sql.NVarChar, '')
        .query('INSERT INTO dbo.invoice_series (lodge_id, series_type, prefix, next_number) VALUES (@lodgeId, @seriesType, @prefix, 1)');
    }

    const allocated = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('seriesType', sql.NVarChar, seriesType)
      .query(`
        UPDATE dbo.invoice_series
        SET next_number = next_number + 1
        OUTPUT deleted.next_number AS number, deleted.prefix AS prefix
        WHERE lodge_id = @lodgeId AND series_type = @seriesType
      `);
    const { number, prefix } = allocated.recordset[0];
    const invoiceNumber = `${prefix}${number}`;

    if (settle?.invoiceAt) await books.assertOpen(lodgeId, new Date(settle.invoiceAt));

    const inserted = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('bookingId', sql.BigInt, bookingId)
      .input('documentType', sql.NVarChar, documentType)
      .input('billingSide', sql.NVarChar, billingSide)
      .input('invoiceNumber', sql.NVarChar, invoiceNumber)
      .input('roomSubtotal', sql.Decimal(10, 2), breakdown.subtotal)
      .input('cgstAmount', sql.Decimal(10, 2), breakdown.cgstAmount)
      .input('sgstAmount', sql.Decimal(10, 2), breakdown.sgstAmount)
      .input('roundOff', sql.Decimal(10, 2), breakdown.roundOff)
      .input('totalAmount', sql.Decimal(10, 2), breakdown.totalAmount)
      .input('advancePaid', sql.Decimal(10, 2), advancePaid)
      .input('balanceCollected', sql.Decimal(10, 2), round2(collected + roomPaid))
      // A summary of the lines, not a rival to them: the first tender. Kept so
      // every existing reader — the register, the printed bill, the legacy
      // report path — keeps working untouched.
      .input('balancePaymentMethod', sql.NVarChar, (paymentLines[0] ?? roomLines[0])?.method ?? null)
      .input('balanceReference', sql.NVarChar, (paymentLines[0] ?? roomLines[0])?.reference ?? null)
      .input('foodSubtotal', sql.Decimal(10, 2), breakdown.foodSubtotal)
      .input('foodCgstAmount', sql.Decimal(10, 2), breakdown.foodCgstAmount)
      .input('foodSgstAmount', sql.Decimal(10, 2), breakdown.foodSgstAmount)
      .input('serviceSubtotal', sql.Decimal(10, 2), breakdown.serviceSubtotal)
      .input('serviceCgstAmount', sql.Decimal(10, 2), breakdown.serviceCgstAmount)
      .input('serviceSgstAmount', sql.Decimal(10, 2), breakdown.serviceSgstAmount)
      .input('barSubtotal', sql.Decimal(10, 2), breakdown.barSubtotal)
      .input('barFoodSubtotal', sql.Decimal(10, 2), breakdown.barFoodSubtotal)
      .input('barTaxAmount', sql.Decimal(10, 2), breakdown.barTaxAmount)
      .input('barFoodTaxAmount', sql.Decimal(10, 2), breakdown.barFoodTaxAmount)
      .input('lateCheckoutCharge', sql.Decimal(10, 2), bill.grossLate)
      .input('extraCharges', sql.NVarChar(sql.MAX), bill.extraCharges.length ? JSON.stringify(bill.extraCharges) : null)
      .input('discountAmount', sql.Decimal(10, 2), breakdown.discountAmount)
      .input('discountPercent', sql.Decimal(5, 2), breakdown.discountPercent)
      .input('foodDiscountAmount', sql.Decimal(10, 2), breakdown.foodDiscountAmount)
      .input('barDiscountAmount', sql.Decimal(10, 2), breakdown.barDiscountAmount)
      // Only kept when there is a discount for it to explain.
      .input('discountReason', sql.NVarChar(100), breakdown.discountAmount > 0 ? input.discountReason ?? null : null)
      .input('createdBy', sql.BigInt, userId ?? null)
      // A stay entered after the fact is dated the day it ended (settle.invoiceAt);
      // everything else is dated now, as the column's default would.
      .input('createdAt', sql.DateTimeOffset, settle?.invoiceAt ?? null)
      .query(`
        INSERT INTO dbo.invoices
          (lodge_id, booking_id, document_type, billing_side, invoice_number, room_subtotal,
           cgst_amount, sgst_amount, food_subtotal, food_cgst_amount, food_sgst_amount,
           service_subtotal, service_cgst_amount, service_sgst_amount,
           bar_subtotal, bar_food_subtotal, bar_tax_amount, bar_food_tax_amount,
           late_checkout_charge, extra_charges, discount_amount, discount_percent, discount_reason, food_discount_amount, bar_discount_amount, round_off, total_amount,
           advance_paid, balance_collected, balance_payment_method, balance_reference, created_by, created_at)
        OUTPUT inserted.id
        VALUES
          (@lodgeId, @bookingId, @documentType, @billingSide, @invoiceNumber, @roomSubtotal,
           @cgstAmount, @sgstAmount, @foodSubtotal, @foodCgstAmount, @foodSgstAmount,
           @serviceSubtotal, @serviceCgstAmount, @serviceSgstAmount,
           @barSubtotal, @barFoodSubtotal, @barTaxAmount, @barFoodTaxAmount,
           @lateCheckoutCharge, @extraCharges, @discountAmount, @discountPercent, @discountReason, @foodDiscountAmount, @barDiscountAmount, @roundOff, @totalAmount,
           @advancePaid, @balanceCollected, @balancePaymentMethod, @balanceReference, @createdBy,
           COALESCE(SWITCHOFFSET(@createdAt, '+05:30'), SYSDATETIMEOFFSET()))
      `);

    const invoiceId = inserted.recordset[0].id;
    await stampServiceUsages(transaction, invoiceId, services);
    await stampBarOrders(transaction, lodgeId, invoiceId, bars);

    await insertPaymentLines(transaction, lodgeId, { invoiceId }, paymentLines);
    if (creditAmount > 0) {
      await creditService.applyCreditTx(transaction, {
        lodgeId, userId, credit: { ...input.credit, amount: creditAmount }, sourceType: 'ROOM', invoiceId,
      });
    }

    if (roomPaid > 0) {
      // The room payments are now part of this document, tender by tender.
      await new sql.Request(transaction)
        .input('invoiceId', sql.BigInt, invoiceId)
        .input('bookingId', sql.BigInt, bookingId)
        .query(`
          UPDATE dbo.payment_lines SET invoice_id = @invoiceId, room_settlement_id = NULL
          WHERE room_settlement_id IN (
            SELECT id FROM dbo.room_settlements WHERE booking_id = @bookingId AND invoice_id IS NULL);
          UPDATE dbo.room_settlements SET invoice_id = @invoiceId
          WHERE booking_id = @bookingId AND invoice_id IS NULL;
        `);
    }

    // Stamping the orders is what stops them being billed twice — a later
    // "close table" or reissue skips anything already carrying an invoice_id.
    if (foodOrders.length > 0) {
      const stampRequest = new sql.Request(transaction).input('invoiceId', sql.BigInt, invoiceId);
      foodOrders.forEach((o, i) => stampRequest.input(`fo${i}`, sql.BigInt, o.id));
      await stampRequest.query(`
        UPDATE dbo.food_orders SET invoice_id = @invoiceId
        WHERE id IN (${foodOrders.map((_, i) => `@fo${i}`).join(', ')})
      `);
    }

    if (foodOrders.length > 0) {
      await require('../orders/orders.service').completeOrdersOnBilling(
        transaction, lodgeId, foodOrders.map((o) => o.id), userId ?? null
      );
    }

    await transaction.commit();
    // `settle` means the guest left with this bill. Billing someone already
    // checked out (or a past stay) sends nothing. Not awaited: never holds up
    // the desk, and the notifier doesn't throw.
    if (settle) void require('../notifications/checkoutNotice').notifyCheckedOut(lodgeId, invoiceId);
    return getInvoice(lodgeId, invoiceId);
  } catch (err) {
    await transaction.rollback();
    throw err;
  }
}

// One room of a multi-room booking leaves while others stay: it pays for itself
// now, and checks out in the same transaction. No invoice yet — the booking's
// single invoice is written when its last room leaves, and deducts this payment.
// If this turns out to be the last room, that bill is written instead.
async function settleRoomCheckout(lodgeId, userId, bookingId, roomId, input) {
  // No late-checkout fee is taken any more; an old client's input.lateCharge is ignored.
  const lateCharge = 0;
  const pool = await getPool();
  const first = await scopeBooking(pool, lodgeId, await loadBookingForBilling(lodgeId, bookingId), {
    settle: true,
    roomId,
    lateCharge,
  });
  if (first.mode !== 'ROOM') {
    const invoice = await issueInvoice(lodgeId, userId, bookingId, input, {
      settle: { roomId, lateCharge, checkedOutAt: input.checkedOutAt ?? null, invoiceAt: input.invoiceAt ?? null },
    });
    return { mode: 'FINAL', invoice };
  }
  // A single room leaving early is paid on the spot and writes no invoice, so there is no bill yet to
  // hang a receivable on. Credit is taken when the booking's final bill is written.
  if (input.credit) {
    throw new ApiError('Credit can be used when the last room is billed. Collect this room’s payment now.', 409, 'credit');
  }

  const prepared = await lazyBookings().prepareCheckOut(lodgeId, bookingId, roomId, input.checkedOutAt ?? null);
  const paymentLines = paymentLinesOf(input, input.collectedAmount ?? 0);

  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  try {
    const db = { request: () => new sql.Request(transaction) };
    // Priced before the checkout is written, from a copy of the booking made to
    // look as if the room had left now (see scopeBooking).
    const scoped = await scopeBooking(db, lodgeId, await loadBookingForBilling(lodgeId, bookingId, db), {
      settle: true,
      roomId,
      lateCharge,
    });
    if (scoped.mode !== 'ROOM') {
      throw new ApiError('The other rooms checked out meanwhile — reopen the bill.', 409);
    }
    const booking = scoped.view;
    const foodOrders = await loadStayFoodOrders(new sql.Request(transaction), lodgeId, bookingId, scoped.roomId);
    const services = (await loadStayServiceUsages(new sql.Request(transaction), lodgeId, bookingId)).filter(
      (u) => Number(u.roomId) === Number(scoped.roomId)
    );
    const bars = await loadBarOrders(() => new sql.Request(transaction), lodgeId, { bookingId, roomId: scoped.roomId });
    const bill = await buildStayBill(db, booking, foodOrders, { services, bars, includeLateCheckout: true, discountAmount: 0 });
    const side = booking.is_gst_registered && input.billingSide !== 'NON_GST' ? bill.gst : bill.nonGst;
    const roomTotal = side.totalAmount;
    const advanceApplied = round2(Math.min(scoped.advancePaid, roomTotal));
    const due = round2(roomTotal - advanceApplied);
    const collected = round2(input.collectedAmount ?? 0);
    if (input.expectedDue != null && round2(input.expectedDue) !== due) {
      throw new ApiError(
        'This room’s bill changed while you were settling it (an order or charge was added). Review the updated balance and try again.',
        409
      );
    }
    if (collected !== due) {
      throw new ApiError(
        collected < due
          ? `The full balance of ₹${due} must be collected — ₹${round2(due - collected)} is still unpaid.`
          : `The balance due is ₹${due}; ₹${round2(collected - due)} more than that was entered.`,
        409
      );
    }

    const inserted = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('bookingId', sql.BigInt, bookingId)
      .input('bookingRoomId', sql.BigInt, scoped.bookingRoomId)
      .input('roomTotal', sql.Decimal(10, 2), roomTotal)
      .input('advanceApplied', sql.Decimal(10, 2), advanceApplied)
      .input('collected', sql.Decimal(10, 2), collected)
      .input('lateCharge', sql.Decimal(10, 2), lateCharge)
      .input('createdBy', sql.BigInt, userId ?? null)
      .query(`
        INSERT INTO dbo.room_settlements
          (lodge_id, booking_id, booking_room_id, room_total, advance_applied, collected, late_charge, created_by)
        OUTPUT inserted.id
        VALUES (@lodgeId, @bookingId, @bookingRoomId, @roomTotal, @advanceApplied, @collected, @lateCharge, @createdBy)
      `);
    const settlementId = inserted.recordset[0].id;
    await insertPaymentLines(transaction, lodgeId, { roomSettlementId: settlementId }, paymentLines);
    await lazyBookings().applyCheckOut(transaction, bookingId, prepared);

    await transaction.commit();
    return {
      mode: 'ROOM',
      settlement: {
        id: settlementId,
        roomNumber: booking.room_number,
        roomTotal,
        advanceApplied,
        collected,
      },
    };
  } catch (err) {
    await transaction.rollback();
    throw err;
  }
}

// Writes how a settlement was tendered, one row per method.
//
// Takes the open transaction so the lines land with the document or not at all:
// a bill that exists while the record of how it was paid does not is worse than
// no bill, because the takings look settled and nothing says by what.
//
// A single-method payment gets one row, the same as a split gets two. That
// uniformity is the point — every reader then has one shape to handle, and the
// scalar columns on the document stay as a compatible summary rather than a
// second source of truth.
async function insertPaymentLines(transaction, lodgeId, parent, lines) {
  for (const line of lines) {
    await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('invoiceId', sql.BigInt, parent.invoiceId ?? null)
      .input('receiptId', sql.BigInt, parent.advanceReceiptId ?? null)
      .input('settlementId', sql.BigInt, parent.roomSettlementId ?? null)
      .input('method', sql.NVarChar, line.method)
      .input('amount', sql.Decimal(10, 2), line.amount)
      .input('reference', sql.NVarChar, line.reference ?? null)
      .query(`
        INSERT INTO dbo.payment_lines
          (lodge_id, invoice_id, advance_receipt_id, room_settlement_id, method, amount, reference)
        VALUES (@lodgeId, @invoiceId, @receiptId, @settlementId, @method, @amount, @reference)
      `);
  }
}

// Dates come back NULL on a food-only bill, so they're formatted defensively —
// the previous unconditional .toISOString() would have thrown on the first
// restaurant invoice ever listed.
function isoDate(value) {
  if (!value) return null;
  return typeof value === 'string' ? value.slice(0, 10) : value.toISOString().slice(0, 10);
}

function mapInvoice(row) {
  const roomSubtotal = Number(row.room_subtotal);
  let extraCharges = [];
  try {
    extraCharges = row.extra_charges ? cleanExtraCharges(JSON.parse(row.extra_charges)) : [];
  } catch {
    extraCharges = [];
  }
  const foodSubtotal = Number(row.food_subtotal ?? 0);
  const foodCgst = Number(row.food_cgst_amount ?? 0);
  const foodSgst = Number(row.food_sgst_amount ?? 0);

  // The stored subtotals are gross — what was sold, matching the itemised
  // lines on the document — and the discount is its own stored line. Tax was
  // charged on the discounted amounts, so the printed rate has to be backed
  // out of those, which means re-splitting the discount the way it was
  // apportioned when the bill was issued. Display only; the amounts themselves
  // are read straight off the row, never recomputed.
  const discountAmount = Number(row.discount_amount ?? 0);
  const serviceSubtotal = Number(row.service_subtotal ?? 0);
  const serviceCgst = Number(row.service_cgst_amount ?? 0);
  const serviceSgst = Number(row.service_sgst_amount ?? 0);
  const barSubtotal = Number(row.bar_subtotal ?? 0);
  const barFoodSubtotal = Number(row.bar_food_subtotal ?? 0);
  const barTaxAmount = Number(row.bar_tax_amount ?? 0);
  const barFoodTaxAmount = Number(row.bar_food_tax_amount ?? 0);
  const barGross = round2(barSubtotal + barFoodSubtotal);
  const foodDiscountAmount = Number(row.food_discount_amount ?? 0);
  const barDiscountAmount = Number(row.bar_discount_amount ?? 0);
  const [roomGross, foodGross, serviceGross, barGrossNet] = applyDiscounts(
    [roomSubtotal, foodSubtotal, serviceSubtotal, barGross],
    { foodDiscount: foodDiscountAmount, barDiscount: barDiscountAmount, general: round2(discountAmount - foodDiscountAmount - barDiscountAmount) }
  ).net;

  // ...and then the tax that was sitting inside those amounts comes out, the
  // same way it did when the bill was issued. Prices are GST-inclusive, so the
  // discounted gross is not the taxable value — subtracting the stored tax is
  // what makes taxable x rate come back to the tax printed beside it. Reading
  // the stored tax rather than recomputing it keeps a bill reprinted years
  // later identical to the one issued, even if the slabs have moved since.
  const roomNet = round2(roomGross - Number(row.cgst_amount) - Number(row.sgst_amount));
  const foodNet = round2(foodGross - foodCgst - foodSgst);
  const serviceNet = round2(serviceGross - serviceCgst - serviceSgst);
  const barNet = round2(barGrossNet - barTaxAmount - barFoodTaxAmount);

  return {
    id: row.id,
    bookingId: row.booking_id,
    // A bill is a food bill when no stay backs it. The screen and the printed
    // document both branch on this rather than sniffing at null fields. A
    // stay-less bill carrying only other services is a SERVICE bill.
    kind:
      row.event_booking_id != null
        ? 'EVENT'
        : row.booking_id == null
          ? serviceSubtotal > 0 && foodSubtotal === 0 && roomSubtotal === 0
            ? 'SERVICE'
            : 'FOOD'
          : 'STAY',
    // What the food bill was raised against, in the header's own words. A room
    // tab is a food bill with no stay behind it, so it names its room here, and
    // a takeaway — which has neither a table nor a room — names its order, so a
    // reprint says which walk-in it settled rather than just "the counter".
    tableLabel:
      row.table_label ??
      (row.tab_room_number != null ? `Room ${row.tab_room_number}` : null) ??
      (row.takeaway_order_number != null ? `${row.takeaway_is_parcel ? 'Parcel' : 'Takeaway'} #${row.takeaway_order_number}` : null),
    // The function behind an EVENT bill, for the document's register strip.
    eventBookingId: row.event_booking_id ?? null,
    eventTitle: row.event_title ?? null,
    eventType: row.event_type ?? null,
    venueName: row.venue_name ?? null,
    eventStartAt: row.event_start_at ?? null,
    eventEndAt: row.event_end_at ?? null,
    // guest_name/guest_phone come from COALESCE(b.guest_name, eb.organiser_name)
    // in the query that produced this row — always null for a food bill, which
    // has neither. customer_name/customer_phone are that bill's own columns,
    // set at issue time for a counter takeaway (see issueFoodInvoice) and null
    // for everything else, so preferring them here changes nothing for a stay
    // or event bill and fills in the one case that had nothing before.
    guestName: row.customer_name ?? row.guest_name,
    guestPhone: row.customer_phone ?? row.guest_phone,
    guestAddress: row.guest_address ?? null,
    numGuests: row.num_guests,
    // The stay's own number (SKR2610001) — null on food and event bills.
    bookingNumber: row.booking_number ?? null,
    // Of numGuests, how many are children — stays only; null on food and event
    // bills, which have no such split.
    childCount: row.child_count ?? null,
    roomNumber: row.room_number,
    categoryName: row.category_name,
    // Both getInvoice and listInvoices join dormitory_beds for this — the
    // bills list renders the printed document straight from its own payload
    // (see listInvoices), so it needs the same fields getInvoice does or a
    // bill opened from the list loses its bed line the moment the list is
    // the source that wins (see detailInvoice in Billing.jsx).
    isDormitory: !!row.is_dormitory,
    // bed_labels is the comma-joined list (every bed a multi-bed booking
    // holds); bed_label alone still covers the single-bed case, so it's the
    // fallback for a row that predates bed_labels being selected at all.
    bedLabel: row.bed_labels ?? row.bed_label ?? null,
    checkInDate: isoDate(row.check_in_date),
    checkOutDate: isoDate(row.check_out_date),
    bookingCreatedAt: row.booking_created_at ?? null,
    actualCheckInAt: row.actual_check_in_at,
    actualCheckOutAt: row.actual_check_out_at,
    documentType: row.document_type,
    billingSide: row.billing_side,
    invoiceNumber: row.invoice_number,
    roomSubtotal,
    // Carried inside roomSubtotal for tax purposes, but reported separately so
    // the printed bill can show the nights and the overstay as two lines.
    lateCheckoutCharge: Number(row.late_checkout_charge ?? 0),
    extraCharges,
    nightsSubtotal: round2(roomSubtotal - Number(row.late_checkout_charge ?? 0) - (row.booking_id != null ? extraCharges.reduce((n, c) => n + c.amount, 0) : 0)),
    // Aggregated here rather than shipping the raw per-night snapshot: the list
    // renders the printed document straight from this payload, and three
    // label/amount pairs per bill cost far less than every night's JSON.
    roomCharges: row.event_breakdown ? eventChargeLinesOf(row.event_breakdown) : roomChargeLines(row),
    lateCheckoutMinutes: row.late_checkout_minutes ?? null,
    cgstAmount: Number(row.cgst_amount),
    sgstAmount: Number(row.sgst_amount),
    cgstRatePercent: ratePercentFromAmount(Number(row.cgst_amount), roomNet),
    sgstRatePercent: ratePercentFromAmount(Number(row.sgst_amount), roomNet),
    // See buildBreakdown: the taxable value the rates above were charged on.
    // Re-derived from the stored columns by the same apportionment that
    // produced them, so a bill reprinted years later states the same figures
    // it was issued with.
    roomTaxable: roomNet,
    foodSubtotal,
    foodCgstAmount: foodCgst,
    foodSgstAmount: foodSgst,
    foodCgstRatePercent: ratePercentFromAmount(foodCgst, foodNet),
    foodSgstRatePercent: ratePercentFromAmount(foodSgst, foodNet),
    foodTaxable: foodNet,
    serviceSubtotal,
    serviceCgstAmount: serviceCgst,
    serviceSgstAmount: serviceSgst,
    serviceCgstRatePercent: ratePercentFromAmount(serviceCgst, serviceNet),
    serviceSgstRatePercent: ratePercentFromAmount(serviceSgst, serviceNet),
    serviceTaxable: serviceNet,
    // Bar orders posted to the room: drinks at the bar's own tax %, dishes at food GST.
    barSubtotal,
    barFoodSubtotal,
    barTaxAmount,
    barFoodTaxAmount,
    barTaxPercent: ratePercentFromAmount(barTaxAmount, round2((barGrossNet * barSubtotal) / (barGross || 1) - barTaxAmount)),
    barFoodTaxPercent: ratePercentFromAmount(barFoodTaxAmount, round2((barGrossNet * barFoodSubtotal) / (barGross || 1) - barFoodTaxAmount)),
    barTaxable: barNet,
    // What the desk took off this bill, and the percentage it was agreed as.
    // 0 on every bill written before discounts existed, which prints nothing.
    discountAmount,
    foodDiscountAmount,
    barDiscountAmount,
    discountPercent: Number(row.discount_percent ?? 0),
    discountReason: row.discount_reason ?? null,
    roundOff: Number(row.round_off),
    totalAmount: Number(row.total_amount),
    advancePaid: Number(row.advance_paid),
    otaPrepaidAmount: row.ota_prepaid_amount != null ? Number(row.ota_prepaid_amount) : 0,
    otaChannel: row.ota_channel ?? null,
    // The receipt(s) that advance was taken against, cited on the printed bill
    // so the deduction is traceable to paper the guest already holds.
    advanceReceiptNumbers: row.advance_receipt_numbers || null,
    balanceCollected: Number(row.balance_collected),
    // The part of the balance left to collect later, and from whom. Zero on an ordinary bill.
    creditAmount: Number(row.credit_amount ?? 0),
    creditPartyId: row.credit_party_id ? Number(row.credit_party_id) : null,
    creditPartyName: row.credit_party_name ?? null,
    balancePaymentMethod: row.balance_payment_method,
    // The UPI/card transaction number for what was collected. NULL on cash and
    // on every bill issued before this was recorded.
    balanceReference: row.balance_reference ?? null,
    // Every way the balance was tendered. One entry on a single-method bill,
    // several on a split — see readPaymentLines.
    paymentLines: readPaymentLines(
      row.payment_lines,
      row.balance_payment_method,
      row.balance_collected,
      row.balance_reference
    ),
    status: row.status,
    voidReason: row.void_reason,
    voidedAt: row.voided_at,
    // Set only when voiding also removed the booking from "Ready to bill" —
    // see voidInvoice. Distinguishes "voided, will be reissued" from "voided
    // for good" on a bill that otherwise looks the same either way.
    closedBilling: !!row.closed_billing,
    createdAt: row.created_at,
    gstin: row.gstin,
    isGstRegistered: !!row.is_gst_registered,
    lodgeName: row.lodge_name,
    lodgePhone: row.lodge_phone,
    lodgeAddress: row.lodge_address,
    // The Devanagari masthead, when the property stored one — the bill's
    // language toggle decides whether it prints; null means English only.
    lodgeNameMr: row.lodge_name_mr ?? null,
    lodgeAddressMr: row.lodge_address_mr ?? null,
    lodgeCity: row.lodge_city,
    lodgeState: row.lodge_state,
    // Printed only when the owner opted in — a logo uploaded for the
    // dashboard brand mark doesn't appear on a legal document until then.
    lodgeLogoUrl: row.show_logo_on_receipt && row.lodge_logo_path ? `/hotel-logos/${row.lodge_logo_path}` : null,
    // The property's own checkout rule, so the terms printed on the bill are
    // the terms it actually enforces rather than a fixed line of text.
    checkinMode: row.checkin_mode ?? null,
    checkOutTime: toClockTime(row.check_out_time),
  };
}

// The bill as it will print, before it exists. Deliberately the same field
// names mapInvoice produces from an issued row, so one component renders both
// — a preview that goes through its own code path is a preview that can lie
// about the document it is previewing.
//
// The number and the date are the two things a preview genuinely doesn't have.
// The series is allocated at issue time on purpose, so abandoned previews
// don't burn invoice numbers out of a sequence that has to be gapless.
function buildPreviewDocument({
  row,
  side,
  billingSide,
  foodItems,
  serviceItems = [],
  barItems = [],
  lateCheckoutCharge,
  extraCharges = [],
  kind,
  tableLabel,
  discountReason = null,
  // Only the food-bill call site passes these — `row` there is the lodge, not
  // a booking or a function, so it has no guest of its own to read. Undefined
  // everywhere else, which leaves row.guest_name (a stay) and the null the
  // event branch already prints (an event's preview doesn't call this) alone.
  guestName,
  guestPhone,
}) {
  const roomSubtotal = side.subtotal;
  return {
    kind,
    tableLabel: tableLabel ?? null,
    invoiceNumber: null,
    createdAt: null,
    status: 'PREVIEW',
    documentType: side.documentType,
    billingSide,

    lodgeName: row.lodge_name,
    lodgePhone: row.lodge_phone,
    lodgeAddress: row.lodge_address,
    // The Devanagari masthead, when the property stored one — the bill's
    // language toggle decides whether it prints; null means English only.
    lodgeNameMr: row.lodge_name_mr ?? null,
    lodgeAddressMr: row.lodge_address_mr ?? null,
    lodgeCity: row.lodge_city,
    lodgeState: row.lodge_state,
    lodgeLogoUrl: row.show_logo_on_receipt && row.lodge_logo_path ? `/hotel-logos/${row.lodge_logo_path}` : null,
    gstin: row.gstin,
    isGstRegistered: !!row.is_gst_registered,
    checkinMode: row.checkin_mode ?? null,
    checkOutTime: toClockTime(row.check_out_time),

    guestName: guestName ?? row.guest_name ?? null,
    guestPhone: guestPhone ?? row.guest_phone ?? null,
    // The preview reads b.*, so the OTA rule is applied here too.
    guestAddress: row.source === 'OTA' ? null : row.guest_address ?? null,
    numGuests: row.num_guests ?? null,
    bookingNumber: row.booking_number ?? null,
    childCount: row.num_children ?? null,
    roomNumber: row.room_number ?? null,
    categoryName: row.category_name ?? null,
    // A dormitory bill is for one or more beds, not the room — printed
    // alongside the room number so the guest and the desk both read it as
    // "your bed(s) in a shared room" rather than mistaking it for exclusive
    // use of the room. bedLabel is null on a whole-room buyout (bed_id IS
    // NULL), same as a dormitory room booked outright — that one still just
    // says "dormitory". bed_labels is the comma-joined list for a multi-bed
    // booking; bed_label alone still covers the single-bed case.
    isDormitory: !!row.is_dormitory,
    bedLabel: row.bed_labels ?? row.bed_label ?? null,
    checkInDate: isoDate(row.check_in_date),
    checkOutDate: isoDate(row.check_out_date),
    bookingCreatedAt: row.booking_created_at ?? null,
    actualCheckInAt: row.actual_check_in_at ?? null,
    actualCheckOutAt: row.actual_check_out_at ?? null,
    lateCheckoutMinutes: row.late_checkout_minutes ?? null,

    roomSubtotal,
    lateCheckoutCharge,
    extraCharges,
    nightsSubtotal: round2(roomSubtotal - lateCheckoutCharge - (kind === 'STAY' ? extraCharges.reduce((n, c) => n + c.amount, 0) : 0)),
    roomCharges: roomChargeLines(row),
    cgstAmount: side.cgstAmount,
    sgstAmount: side.sgstAmount,
    cgstRatePercent: side.cgstRatePercent,
    sgstRatePercent: side.sgstRatePercent,
    roomTaxable: side.roomTaxable,

    foodSubtotal: side.foodSubtotal,
    foodCgstAmount: side.foodCgstAmount,
    foodSgstAmount: side.foodSgstAmount,
    foodCgstRatePercent: side.foodCgstRatePercent,
    foodSgstRatePercent: side.foodSgstRatePercent,
    foodTaxable: side.foodTaxable,
    foodItems,

    serviceSubtotal: side.serviceSubtotal ?? 0,
    serviceCgstAmount: side.serviceCgstAmount ?? 0,
    serviceSgstAmount: side.serviceSgstAmount ?? 0,
    serviceCgstRatePercent: side.serviceCgstRatePercent ?? 0,
    serviceSgstRatePercent: side.serviceSgstRatePercent ?? 0,
    serviceTaxable: side.serviceTaxable ?? 0,
    serviceItems,

    barSubtotal: side.barSubtotal ?? 0,
    barFoodSubtotal: side.barFoodSubtotal ?? 0,
    barTaxAmount: side.barTaxAmount ?? 0,
    barFoodTaxAmount: side.barFoodTaxAmount ?? 0,
    barTaxPercent: side.barTaxPercent ?? 0,
    barFoodTaxPercent: side.barFoodTaxPercent ?? 0,
    barTaxable: side.barTaxable ?? 0,
    barItems,

    discountAmount: side.discountAmount,
    foodDiscountAmount: side.foodDiscountAmount ?? 0,
    barDiscountAmount: side.barDiscountAmount ?? 0,
    discountPercent: side.discountPercent,
    discountReason,
    roundOff: side.roundOff,
    totalAmount: side.totalAmount,

    advancePaid: row.advance_amount != null ? Number(row.advance_amount) : 0,
    otaPrepaidAmount: row.ota_prepaid_amount != null ? Number(row.ota_prepaid_amount) : 0,
    otaChannel: row.channel ?? row.ota_channel ?? null,
    // Not known yet — the desk types it in the modal, and the screen overlays
    // what it has typed onto this before rendering.
    balanceCollected: 0,
    balancePaymentMethod: null,
    balanceReference: null,
    // Mirrors the issued shape so one component renders preview and bill alike.
    // Empty rather than absent: the screen overlays what the desk has typed.
    paymentLines: [],
    voidReason: null,
  };
}

async function getInvoice(lodgeId, invoiceId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('invoiceId', sql.BigInt, invoiceId)
    .query(`
      SELECT i.*, (SELECT cp.name FROM dbo.credit_parties cp WHERE cp.id = i.credit_party_id) AS credit_party_name, dt.label AS table_label, fr.room_number AS tab_room_number, tko.order_number AS takeaway_order_number, tko.is_parcel AS takeaway_is_parcel,
             COALESCE(b.guest_name, eb.organiser_name, rb.guest_name, fo.guest_name) AS guest_name,
             COALESCE(b.guest_phone, eb.organiser_phone, rb.guest_phone, fo.guest_phone) AS guest_phone,
             COALESCE(b.num_guests, CASE WHEN eb.id IS NULL THEN NULL
                 ELSE (SELECT MAX(x) FROM (VALUES (ISNULL(eb.final_pax, eb.expected_pax)), (eb.guaranteed_pax)) AS t(x)) END, rb.num_guests) AS num_guests,
             b.num_children AS child_count, b.booking_number,
             b.ota_prepaid_amount, b.channel AS ota_channel,
             CASE WHEN ISNULL(b.source, '') <> 'OTA' THEN b.guest_address END AS guest_address,
             b.check_in_date, b.check_out_date,
             eb.title AS event_title, eb.event_type, ev.name AS venue_name,
             eb.start_at AS event_start_at, eb.end_at AS event_end_at, eb.pricing_breakdown AS event_breakdown,
             b.created_at AS booking_created_at, b.actual_check_in_at, b.actual_check_out_at, b.late_checkout_minutes,
             b.nightly_breakdown,
             COALESCE((SELECT STRING_AGG(rr.room_number, ', ') WITHIN GROUP (ORDER BY brm.id)
                       FROM dbo.booking_rooms brm JOIN dbo.rooms rr ON rr.id = brm.room_id
                       WHERE brm.booking_id = b.id AND brm.status <> 'CANCELLED'), r.room_number) AS room_number, r.is_dormitory, c.name AS category_name,
             db.bed_label,
             -- Every bed this booking holds, comma-joined in bed order — same
             -- aggregate as loadBookingForBilling.
             (SELECT STRING_AGG(all_db.bed_label, ', ') WITHIN GROUP (ORDER BY all_db.id)
              FROM (
                SELECT db.id, db.bed_label WHERE db.id IS NOT NULL
                UNION ALL
                SELECT bed.id, bed.bed_label FROM dbo.booking_beds bb
                JOIN dbo.dormitory_beds bed ON bed.id = bb.bed_id
                WHERE bb.booking_id = b.id
              ) all_db) AS bed_labels,
             l.gstin, l.is_gst_registered, l.checkin_mode, l.check_out_time, l.name AS lodge_name,
             l.phone AS lodge_phone, l.address AS lodge_address, l.city AS lodge_city, l.state AS lodge_state,
             l.name_mr AS lodge_name_mr, l.address_mr AS lodge_address_mr,
             l.logo_path AS lodge_logo_path, l.show_logo_on_receipt,
             (SELECT STRING_AGG(ar.receipt_number, ', ') WITHIN GROUP (ORDER BY ar.id)
              FROM dbo.advance_receipts ar
              WHERE (ar.booking_id = i.booking_id OR ar.event_booking_id = i.event_booking_id)
                AND ar.status = 'ISSUED') AS advance_receipt_numbers,
             (SELECT pl.method, pl.amount, pl.reference
              FROM dbo.payment_lines pl
              WHERE pl.invoice_id = i.id
              ORDER BY pl.id
              FOR JSON PATH) AS payment_lines
      FROM dbo.invoices i
      -- LEFT, because a restaurant bill has no stay behind it. An inner join
      -- here silently hid every food-only invoice from the list and the detail.
      LEFT JOIN dbo.bookings b ON b.id = i.booking_id
      LEFT JOIN dbo.rooms r ON r.id = b.room_id
      LEFT JOIN dbo.room_categories c ON c.id = r.category_id
      LEFT JOIN dbo.dormitory_beds db ON db.id = b.bed_id
      LEFT JOIN dbo.dining_tables dt ON dt.id = i.table_id
      -- LEFT for the same reason: a function's bill has no stay and no table.
      LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
      LEFT JOIN dbo.event_venues ev ON ev.id = eb.venue_id
      -- The room a food-only bill was raised against, which is not b.room_id:
      -- such a bill has no booking behind it at all.
      LEFT JOIN dbo.rooms fr ON fr.id = i.room_id
      -- Room service is charged to whoever was actually staying there: the stay
      -- on that room whose actual window covers when this bill was cut, or —
      -- failing that (a reprint pulled while the guest was still mid-stay, with
      -- no checkout timestamp yet) the most recent one checked in by then. A
      -- food-only invoice carries no booking_id of its own, so without this a
      -- room-service bill named nobody at all.
      OUTER APPLY (
        SELECT TOP 1 rb2.guest_name, rb2.guest_phone, rb2.num_guests
        FROM dbo.bookings rb2
        WHERE rb2.room_id = i.room_id AND rb2.actual_check_in_at IS NOT NULL
          AND rb2.actual_check_in_at <= i.created_at
          AND (rb2.actual_check_out_at IS NULL OR rb2.actual_check_out_at >= i.created_at)
        ORDER BY rb2.actual_check_in_at DESC
      ) rb
      -- A takeaway bill has neither a table nor a room to name it, so it is
      -- named by the one order it settled, reached through the back-link the
      -- invoice writes onto that order. The same order also carries whatever
      -- name and phone staff typed in at the till, which is the only record of
      -- a walk-in's identity that exists anywhere.
      OUTER APPLY (
        -- Matched on voided_invoice_id too: a void clears the order's own
        -- invoice_id (see voidInvoice), so without this a voided takeaway
        -- bill lost the only order it named itself after.
        SELECT TOP 1 fo.order_number, fo.is_parcel, fo.guest_name, fo.guest_phone
        FROM dbo.food_orders fo
        WHERE COALESCE(fo.invoice_id, fo.voided_invoice_id) = i.id AND fo.source = 'COUNTER'
        ORDER BY fo.id
      ) tko
      OUTER APPLY (
        SELECT TOP 1 fo2.guest_name, fo2.guest_phone
        FROM dbo.food_orders fo2
        WHERE COALESCE(fo2.invoice_id, fo2.voided_invoice_id) = i.id AND fo2.guest_name IS NOT NULL
        ORDER BY fo2.id
      ) fo
      JOIN dbo.lodges l ON l.id = i.lodge_id
      WHERE i.id = @invoiceId AND i.lodge_id = @lodgeId
    `);
  const row = result.recordset[0];
  if (!row) {
    throw new ApiError('Bill not found.', 404);
  }
  const items = await loadFoodItemsByInvoice(pool, [invoiceId]);
  const serviceItems = await loadServiceItemsByInvoice(pool, [invoiceId]);
  const barItems = await loadBarItemsByInvoice(pool, [invoiceId]);
  const invoice = mapInvoice(row);
  return {
    ...invoice,
    foodItems: invoice.kind === 'EVENT' ? cateringItemsOf(row, invoice) : items.get(String(invoiceId)) || [],
    serviceItems: serviceItems.get(String(invoiceId)) || [],
    barItems: barItems.get(String(invoiceId)) || [],
  };
}

// stream 'restaurant' limits the list to restaurant bills (no stay, no event, not a
// services-only bill), so the 200-row cap is spent on them alone. Food added to a
// stay's room bill is part of the stay invoice and never appears here.
// With from and to (India dates) every bill of those days is returned; without
// them, the latest 200 for the billing screen's own history.
// Bills for other services alone, and those of them that are guest laundry.
// Filtered here rather than in the apps, so the 200-row cap is applied to each
// list on its own and old service bills are not crowded out by room bills.
const SERVICE_ONLY_BILL =
  'i.booking_id IS NULL AND i.event_booking_id IS NULL AND ISNULL(i.service_subtotal, 0) > 0 AND i.food_subtotal = 0 AND i.room_subtotal = 0';
// voided_invoice_id too: a void releases the uses, and the bill stays listed.
const HAS_LAUNDRY_LINE = `EXISTS (SELECT 1 FROM dbo.service_usages su
  WHERE su.lodge_id = i.lodge_id AND su.laundry_order_id IS NOT NULL
    AND (su.invoice_id = i.id OR su.voided_invoice_id = i.id))`;
const INVOICE_STREAMS = {
  restaurant:
    'AND i.booking_id IS NULL AND i.event_booking_id IS NULL AND NOT (ISNULL(i.service_subtotal, 0) > 0 AND i.food_subtotal = 0 AND i.room_subtotal = 0)',
  services: `AND ${SERVICE_ONLY_BILL} AND NOT ${HAS_LAUNDRY_LINE}`,
  laundry: `AND ${SERVICE_ONLY_BILL} AND ${HAS_LAUNDRY_LINE}`,
};

async function listInvoices(lodgeId, { stream = null, from = null, to = null } = {}) {
  const ranged = Boolean(from && to);
  const inRange = ranged ? "AND CAST(SWITCHOFFSET(i.created_at, '+05:30') AS DATE) BETWEEN @fromDate AND @toDate" : '';
  const pool = await getPool();
  const streamFilter = INVOICE_STREAMS[stream] ?? '';
  const request = pool.request().input('lodgeId', sql.BigInt, lodgeId);
  if (ranged) request.input('fromDate', sql.Date, from).input('toDate', sql.Date, to);
  const result = await request
    .query(`
      SELECT ${ranged ? '' : 'TOP 200'} i.*, (SELECT cp.name FROM dbo.credit_parties cp WHERE cp.id = i.credit_party_id) AS credit_party_name, dt.label AS table_label, fr.room_number AS tab_room_number, tko.order_number AS takeaway_order_number, tko.is_parcel AS takeaway_is_parcel,
             COALESCE(b.guest_name, eb.organiser_name, rb.guest_name, fo.guest_name) AS guest_name,
             COALESCE(b.guest_phone, eb.organiser_phone, rb.guest_phone, fo.guest_phone) AS guest_phone,
             COALESCE(b.num_guests, CASE WHEN eb.id IS NULL THEN NULL
                 ELSE (SELECT MAX(x) FROM (VALUES (ISNULL(eb.final_pax, eb.expected_pax)), (eb.guaranteed_pax)) AS t(x)) END, rb.num_guests) AS num_guests,
             b.num_children AS child_count, b.booking_number,
             b.ota_prepaid_amount, b.channel AS ota_channel,
             CASE WHEN ISNULL(b.source, '') <> 'OTA' THEN b.guest_address END AS guest_address,
             b.check_in_date, b.check_out_date,
             eb.title AS event_title, eb.event_type, ev.name AS venue_name,
             eb.start_at AS event_start_at, eb.end_at AS event_end_at, eb.pricing_breakdown AS event_breakdown,
             b.created_at AS booking_created_at, b.actual_check_in_at, b.actual_check_out_at, b.late_checkout_minutes,
             b.nightly_breakdown,
             COALESCE((SELECT STRING_AGG(rr.room_number, ', ') WITHIN GROUP (ORDER BY brm.id)
                       FROM dbo.booking_rooms brm JOIN dbo.rooms rr ON rr.id = brm.room_id
                       WHERE brm.booking_id = b.id AND brm.status <> 'CANCELLED'), r.room_number) AS room_number, r.is_dormitory, c.name AS category_name,
             db.bed_label,
             -- Every bed this booking holds, comma-joined in bed order — same
             -- aggregate as loadBookingForBilling and getInvoice.
             (SELECT STRING_AGG(all_db.bed_label, ', ') WITHIN GROUP (ORDER BY all_db.id)
              FROM (
                SELECT db.id, db.bed_label WHERE db.id IS NOT NULL
                UNION ALL
                SELECT bed.id, bed.bed_label FROM dbo.booking_beds bb
                JOIN dbo.dormitory_beds bed ON bed.id = bb.bed_id
                WHERE bb.booking_id = b.id
              ) all_db) AS bed_labels,
             l.gstin, l.is_gst_registered, l.checkin_mode, l.check_out_time, l.name AS lodge_name,
             l.phone AS lodge_phone, l.address AS lodge_address, l.city AS lodge_city, l.state AS lodge_state,
             l.name_mr AS lodge_name_mr, l.address_mr AS lodge_address_mr,
             l.logo_path AS lodge_logo_path, l.show_logo_on_receipt,
             (SELECT STRING_AGG(ar.receipt_number, ', ') WITHIN GROUP (ORDER BY ar.id)
              FROM dbo.advance_receipts ar
              WHERE (ar.booking_id = i.booking_id OR ar.event_booking_id = i.event_booking_id)
                AND ar.status = 'ISSUED') AS advance_receipt_numbers,
             (SELECT pl.method, pl.amount, pl.reference
              FROM dbo.payment_lines pl
              WHERE pl.invoice_id = i.id
              ORDER BY pl.id
              FOR JSON PATH) AS payment_lines
      FROM dbo.invoices i
      -- LEFT, because a restaurant bill has no stay behind it. An inner join
      -- here silently hid every food-only invoice from the list and the detail.
      LEFT JOIN dbo.bookings b ON b.id = i.booking_id
      LEFT JOIN dbo.rooms r ON r.id = b.room_id
      LEFT JOIN dbo.room_categories c ON c.id = r.category_id
      LEFT JOIN dbo.dormitory_beds db ON db.id = b.bed_id
      LEFT JOIN dbo.dining_tables dt ON dt.id = i.table_id
      -- LEFT for the same reason: a function's bill has no stay and no table.
      LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
      LEFT JOIN dbo.event_venues ev ON ev.id = eb.venue_id
      -- The room a food-only bill was raised against, which is not b.room_id:
      -- such a bill has no booking behind it at all.
      LEFT JOIN dbo.rooms fr ON fr.id = i.room_id
      -- Room service is charged to whoever was actually staying there — see the
      -- matching OUTER APPLY in getInvoice() for why this can't just be b.
      OUTER APPLY (
        SELECT TOP 1 rb2.guest_name, rb2.guest_phone, rb2.num_guests
        FROM dbo.bookings rb2
        WHERE rb2.room_id = i.room_id AND rb2.actual_check_in_at IS NOT NULL
          AND rb2.actual_check_in_at <= i.created_at
          AND (rb2.actual_check_out_at IS NULL OR rb2.actual_check_out_at >= i.created_at)
        ORDER BY rb2.actual_check_in_at DESC
      ) rb
      -- A takeaway bill has neither a table nor a room to name it, so it is
      -- named by the one order it settled, reached through the back-link the
      -- invoice writes onto that order. The same order also carries whatever
      -- name and phone staff typed in at the till — see getInvoice().
      OUTER APPLY (
        -- Matched on voided_invoice_id too: a void clears the order's own
        -- invoice_id (see voidInvoice), so without this a voided takeaway
        -- bill lost the only order it named itself after.
        SELECT TOP 1 fo.order_number, fo.is_parcel, fo.guest_name, fo.guest_phone
        FROM dbo.food_orders fo
        WHERE COALESCE(fo.invoice_id, fo.voided_invoice_id) = i.id AND fo.source = 'COUNTER'
        ORDER BY fo.id
      ) tko
      OUTER APPLY (
        SELECT TOP 1 fo2.guest_name, fo2.guest_phone
        FROM dbo.food_orders fo2
        WHERE COALESCE(fo2.invoice_id, fo2.voided_invoice_id) = i.id AND fo2.guest_name IS NOT NULL
        ORDER BY fo2.id
      ) fo
      JOIN dbo.lodges l ON l.id = i.lodge_id
      WHERE i.lodge_id = @lodgeId ${streamFilter} ${inRange}
      ORDER BY i.created_at DESC
    `);

  // The bills list renders the printed document straight from this payload, so
  // the item lines have to travel with it — fetched for the whole page in one
  // query rather than one per bill.
  const invoices = result.recordset.map(mapInvoice);
  const items = await loadFoodItemsByInvoice(pool, invoices.filter((i) => i.foodSubtotal > 0).map((i) => i.id));
  const serviceItems = await loadServiceItemsByInvoice(pool, invoices.filter((i) => i.serviceSubtotal > 0).map((i) => i.id));
  const barItems = await loadBarItemsByInvoice(pool, invoices.filter((i) => i.barSubtotal + i.barFoodSubtotal > 0).map((i) => i.id));
  return invoices.map((invoice, index) => ({
    ...invoice,
    foodItems: invoice.kind === 'EVENT' ? cateringItemsOf(result.recordset[index], invoice) : items.get(String(invoice.id)) || [],
    serviceItems: serviceItems.get(String(invoice.id)) || [],
    barItems: barItems.get(String(invoice.id)) || [],
  }));
}

async function voidInvoice(lodgeId, invoiceId, reason) {
  const pool = await getPool();
  const dated = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('invoiceId', sql.BigInt, invoiceId)
    .query('SELECT created_at AS bill_created_at FROM dbo.invoices WHERE id = @invoiceId AND lodge_id = @lodgeId');
  // Voiding changes that day's sales and tax, so a closed month refuses it.
  if (dated.recordset[0]?.bill_created_at) await books.assertOpen(lodgeId, dated.recordset[0].bill_created_at);
  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  try {
    const result = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('invoiceId', sql.BigInt, invoiceId)
      .input('reason', sql.NVarChar, reason)
      .query(`
        UPDATE dbo.invoices
        -- track_balance: payments on this bill stay in the money books, and
        -- whatever was taken shows as owed back until a refund is recorded.
        SET status = 'VOID', void_reason = @reason, voided_at = SYSDATETIMEOFFSET(), closed_billing = 1, track_balance = 1
        OUTPUT inserted.id, inserted.booking_id, inserted.event_booking_id
        WHERE id = @invoiceId AND lodge_id = @lodgeId AND status = 'ISSUED'
      `);
    if (result.recordset.length === 0) {
      throw new ApiError('Bill not found or already void.', 409);
    }
    // Same kind check mapInvoice uses: no booking and no event behind it means
    // this is a dedicated food/table/counter bill rather than room service
    // riding on a stay or function invoice.
    const { booking_id: bookingId, event_booking_id: eventBookingId } = result.recordset[0];
    // Cancels the receivable too — refused if money was already received against it.
    await creditService.voidEntryForBillTx(transaction, lodgeId, { invoiceId });
    const isFoodBill = bookingId == null && eventBookingId == null;

    if (isFoodBill) {
      // A dedicated food bill's orders stay voided for good: voiding is a
      // correction to a document already issued, not a way to put the food
      // back up for sale. voided_invoice_id keeps the link so the voided bill
      // still shows what it billed instead of coming up empty.
      await new sql.Request(transaction)
        .input('invoiceId', sql.BigInt, invoiceId)
        .query(`UPDATE dbo.food_orders SET voided_invoice_id = @invoiceId WHERE invoice_id = @invoiceId;
                UPDATE dbo.bar_orders SET voided_invoice_id = @invoiceId WHERE invoice_id = @invoiceId;
                UPDATE dbo.service_usages SET voided_invoice_id = @invoiceId WHERE invoice_id = @invoiceId`);
    } else {
      // Room service riding on a stay or function bill: release it back to
      // unbilled. A void that left it stamped would silently destroy the
      // charge — a food tab reopened elsewhere wouldn't pick it up and the
      // guest would never be asked to pay for what they ate. The invoice row
      // itself stays put — issued documents are voided in place, never
      // deleted.
      await new sql.Request(transaction)
        .input('invoiceId', sql.BigInt, invoiceId)
        .query(`UPDATE dbo.food_orders SET invoice_id = NULL, voided_invoice_id = @invoiceId WHERE invoice_id = @invoiceId;
                UPDATE dbo.service_usages SET invoice_id = NULL, voided_invoice_id = @invoiceId WHERE invoice_id = @invoiceId;
                UPDATE dbo.bar_orders SET invoice_id = NULL, voided_invoice_id = @invoiceId, status = 'OPEN' WHERE invoice_id = @invoiceId`);
    }

    // Voiding used to send a settled function back to CONFIRMED so a fresh
    // bill could be issued for it — closed_billing above now says the
    // opposite on purpose: a void is a correction to a document already
    // issued, not an undo of the stay or function it billed. It no longer
    // reopens the function for a new invoice.

    await transaction.commit();
  } catch (err) {
    await transaction.rollback();
    throw err;
  }

  return getInvoice(lodgeId, invoiceId);
}

// ---------------------------------------------------------------------------
// Food bills — a closed table, or counter orders with no stay behind them
// ---------------------------------------------------------------------------

// Every table (and the counter) currently holding delivered, unbilled food.
// This is the restaurant's equivalent of the checked-out-and-unbilled queue:
// what's waiting to be paid for.
// Food charged to a stay rides on that stay's bill, so it is not restaurant
// billing — unless the stay's bill was already issued, when the food would
// otherwise be stranded with nowhere to be collected.
// Food ordered on a bar order (bar_order_id set) is billed on the bar bill, so it
// is never part of restaurant billing.
const NOT_ON_STAY_BILL = `((o.on_room_bill = 0 OR EXISTS (
  SELECT 1 FROM dbo.invoices bi WHERE bi.booking_id = o.booking_id AND bi.status = 'ISSUED')) AND o.bar_order_id IS NULL)`;

// Bar drinks ordered on a restaurant order (a bar order whose restaurant_order_id is that order)
// that have not been billed yet; they are billed on the restaurant bill.
const COMPANION_DRINKS_SQL = `ISNULL((SELECT SUM(bi.line_total) FROM dbo.bar_orders bo
  JOIN dbo.bar_order_items bi ON bi.order_id = bo.id AND bi.is_cancelled = 0
  WHERE bo.restaurant_order_id = o.id AND bo.status = 'OPEN' AND bo.invoice_id IS NULL), 0)`;

// The grouping column for a table's customers; other sources have no customers.
const CUSTOMER_KEY = customerKeySql('o.customer_tag');

async function listOpenFoodTabs(lodgeId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`
      SELECT o.source, o.table_id, o.room_id, t.label AS table_label, r.room_number,
             -- A counter order pays for itself, so it groups alone: the id is
             -- part of its key, and null for the two tabs that do accumulate.
             CASE WHEN o.source = 'COUNTER' THEN o.id END AS order_id,
             CASE WHEN o.source = 'ROOM' THEN o.booking_id END AS booking_id,
             CASE WHEN o.source = 'TABLE' THEN ${CUSTOMER_KEY} END AS customer_key,
             MAX(CASE WHEN o.source = 'TABLE' THEN o.customer_tag END) AS customer_label,
             MAX(o.order_number) AS order_number,
             COUNT(*) AS order_count,
             -- plus the bar drinks ordered on these restaurant orders (billed on this bill)
             SUM(o.subtotal + cd.drinks) AS subtotal,
             CASE WHEN o.source = 'COUNTER' THEN o.is_parcel END AS is_parcel,
             MIN(o.placed_at) AS opened_at, MAX(o.delivered_at) AS last_delivered_at,
             -- Who a room tab is actually running for — the same guest the bill
             -- itself will name. Looked up by the order's own booking_id, not
             -- by "whoever is checked into the room right now": a room is
             -- reused by every guest who stays in it, and a later guest's
             -- name must never be attached to an earlier guest's unpaid tab
             -- (they're already split into separate tabs by booking_id — see
             -- tabIdentity — but this name lookup has to follow that split
             -- too, or the label alone would misname the payer). A table tab
             -- has nobody behind it. A counter tab is always exactly one
             -- order (see tabIdentity), so MAX here is just that order's own
             -- guest_name/guest_phone, typed in at the till.
             COALESCE(rb.guest_name, MAX(o.guest_name)) AS guest_name,
             COALESCE(rb.guest_phone, MAX(o.guest_phone)) AS guest_phone
      FROM dbo.food_orders o
      LEFT JOIN dbo.dining_tables t ON t.id = o.table_id
      LEFT JOIN dbo.rooms r ON r.id = o.room_id
      OUTER APPLY (
        SELECT TOP 1 b.guest_name, b.guest_phone
        FROM dbo.bookings b
        WHERE o.source = 'ROOM' AND b.id = o.booking_id
      ) rb
      -- SQL Server will not SUM a subquery directly, so the drinks are computed per order here.
      OUTER APPLY (SELECT ${COMPANION_DRINKS_SQL} AS drinks) cd
      WHERE o.lodge_id = @lodgeId AND o.status <> 'CANCELLED' AND o.invoice_id IS NULL
        AND ${NOT_ON_STAY_BILL}
        -- booking_id is grouped for room orders so two stays in the same room —
        -- one already billed with an unpaid order, one just checked in and
        -- ordering now — group into two rows, not one shared tab.
      GROUP BY o.source, o.table_id, o.room_id, t.label, r.room_number,
               CASE WHEN o.source = 'ROOM' THEN o.booking_id END,
               CASE WHEN o.source = 'COUNTER' THEN o.id END,
               CASE WHEN o.source = 'COUNTER' THEN o.is_parcel END,
               CASE WHEN o.source = 'TABLE' THEN ${CUSTOMER_KEY} END,
               rb.guest_name, rb.guest_phone
      -- Newest activity first: a fresh order on a table that already has an
      -- open tab is what the desk needs to see next, so the row has to jump
      -- to the top on that order rather than stay pinned to when the tab was
      -- first opened.
      ORDER BY MAX(o.placed_at) DESC
    `);

  return result.recordset.map((row) => ({
    ...tabIdentity(row),
    // A table tab is one customer's: named by their tag when they have one.
    guestName: row.source === 'TABLE' ? row.customer_label ?? null : row.guest_name ?? null,
    guestPhone: row.guest_phone ?? null,
    customerLabel: row.source === 'TABLE' ? row.customer_label ?? null : null,
    orderCount: row.order_count,
    subtotal: Number(row.subtotal),
    openedAt: row.opened_at,
    lastDeliveredAt: row.last_delivered_at,
    customerName: row.source === 'COUNTER' ? row.guest_name : row.source === 'TABLE' ? row.customer_label ?? null : null,
    customerPhone: row.source === 'COUNTER' ? row.guest_phone : null,
  }));
}

async function loadLodgeForBilling(pool, lodgeId) {
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`
      SELECT is_gst_registered, gstin, is_specified_premises,
             name AS lodge_name, phone AS lodge_phone, address AS lodge_address,
             name_mr AS lodge_name_mr, address_mr AS lodge_address_mr,
             city AS lodge_city, state AS lodge_state,
             logo_path AS lodge_logo_path, show_logo_on_receipt
      FROM dbo.lodges WHERE id = @lodgeId
    `);
  const row = result.recordset[0];
  if (!row) throw new ApiError('Lodge not found.', 404);
  return row;
}

// A tab is one payer's running total, so the three ways food reaches someone
// who has no stay to charge it to are three separate tabs: a dining table, a
// room being served with nobody checked into it, and the counter. Merging any
// two of them would put one customer's food on another's bill.
//
// `source` is the discriminator, not a null table_id: the check constraint on
// food_orders guarantees it, and a room order has a null table_id too — which
// is exactly how room service used to end up inside the counter tab.
//
// A table and a room accumulate: the party sits there ordering more, and one
// bill closes the whole visit. The counter does not. Each takeaway is a
// stranger who pays and leaves, so it is a tab of exactly one order, keyed on
// that order's id — otherwise a day of walk-ins piles into a single 'counter'
// tab and the first person to be billed pays for all of them.
function tabIdentity(row) {
  if (row.source === 'TABLE') {
    // With a customer_key (the tab list) a table is one tab per customer, '~' alone being
    // the untagged group. Without one (a single order row) it stays the bare table tab.
    const suffix = row.customer_key === undefined || row.customer_key === null ? '' : `~${encodeURIComponent(row.customer_key)}`;
    return { tab: `table-${row.table_id}${suffix}`, tableId: row.table_id, roomId: null, tableLabel: row.table_label };
  }
  if (row.source === 'ROOM') {
    // Keyed on the stay, not the room. A room is reused by every guest who
    // ever checks into it, and its orders carry the booking_id of whichever
    // stay placed them (see 028_food_orders.sql). Keying on room_id alone
    // means an earlier guest's unpaid order and the current guest's order
    // are indistinguishable — the room's next occupant would inherit the
    // last one's unpaid food. booking_id splits them back into one tab per
    // stay; only food served before anyone had checked in (booking_id NULL)
    // still keys on the room itself.
    return {
      tab: row.booking_id != null ? `room-booking-${row.booking_id}` : `room-${row.room_id}`,
      tableId: null,
      roomId: row.room_id,
      tableLabel: `Room ${row.room_number}`,
    };
  }
  // `id` is what the per-order loader selects, `order_id` what the grouped tab
  // list aliases it to; either identifies the one order this tab bills.
  const orderId = row.order_id ?? row.id ?? null;
  const orderNumber = row.order_number ?? null;
  return {
    tab: orderId == null ? 'counter' : `counter-${orderId}`,
    tableId: null,
    roomId: null,
    tableLabel: orderNumber == null ? 'Counter / takeaway' : `${row.is_parcel ? 'Parcel' : 'Takeaway'} #${orderNumber}`,
  };
}

// Turns the :tab path segment back into the SQL selecting exactly that tab's
// orders. Anything that isn't one of the three shapes is a bad request, not a
// server fault — rejected here rather than reaching the driver as a NaN bound
// to a BigInt, which is what surfaced as a 500.
function tabScope(request, tab) {
  const match = /^(table|room|room-booking|counter)-(\d+)(?:~(.*))?$/.exec(String(tab ?? ''));
  const id = match ? Number(match[2]) : NaN;
  if (!match || !Number.isSafeInteger(id) || id <= 0 || (match[3] !== undefined && match[1] !== 'table')) {
    throw new ApiError('Unknown tab.', 400);
  }

  if (match[1] === 'table') {
    request.input('tableId', sql.BigInt, id);
    if (match[3] === undefined) return "AND o.source = 'TABLE' AND o.table_id = @tableId"; // the whole table
    let key;
    try {
      key = customerKey(decodeURIComponent(match[3]));
    } catch {
      throw new ApiError('Unknown tab.', 400);
    }
    request.input('customerKey', sql.NVarChar, key);
    return `AND o.source = 'TABLE' AND o.table_id = @tableId AND ${CUSTOMER_KEY} = @customerKey`;
  }
  if (match[1] === 'room-booking') {
    // One stay, one tab — see tabIdentity. Pinned to the booking rather than
    // the room, so a later guest in the same room never sweeps up an earlier
    // guest's unpaid order, and an earlier guest's order stays reachable
    // (and billable) under their own stay after they've checked out.
    request.input('bookingId', sql.BigInt, id);
    return "AND o.source = 'ROOM' AND o.booking_id = @bookingId";
  }
  if (match[1] === 'room') {
    // Food served to a room with nobody checked in has no stay to key on, so
    // it still keys on the room itself. booking_id IS NULL keeps this tab
    // from also picking up a booked stay's orders (those key on
    // room-booking-<id> instead — see tabIdentity).
    request.input('roomId', sql.BigInt, id);
    return "AND o.source = 'ROOM' AND o.room_id = @roomId AND o.booking_id IS NULL";
  }
  // One takeaway, one bill. Pinned to the order id rather than to
  // source='COUNTER', which would sweep every other walk-in still unbilled.
  request.input('orderId', sql.BigInt, id);
  return "AND o.source = 'COUNTER' AND o.id = @orderId";
}

async function loadUnbilledTabOrders(request, lodgeId, tab) {
  request.input('lodgeId', sql.BigInt, lodgeId);
  const scope = tabScope(request, tab);

  const result = await request.query(`
    SELECT o.id, o.order_number, o.subtotal, o.placed_at, o.source,
           o.table_id, o.room_id, t.label AS table_label, r.room_number,
           o.guest_name, o.guest_phone, o.customer_tag, o.is_parcel
    FROM dbo.food_orders o
    LEFT JOIN dbo.dining_tables t ON t.id = o.table_id
    LEFT JOIN dbo.rooms r ON r.id = o.room_id
    WHERE o.lodge_id = @lodgeId AND o.status <> 'CANCELLED' AND o.invoice_id IS NULL
      AND ${NOT_ON_STAY_BILL}
      ${scope}
    ORDER BY o.placed_at ASC
  `);

  return result.recordset.map((row) => ({
    id: row.id,
    orderNumber: row.order_number,
    subtotal: Number(row.subtotal),
    placedAt: row.placed_at,
    tableLabel: tabIdentity(row).tableLabel,
    // Carried through so issueFoodInvoice can stamp the invoice with the
    // table/room the orders actually came from, without re-parsing the tab
    // string — which stopped being a reliable source once a room tab could
    // read room-booking-<id> as well as room-<id>.
    tableId: row.table_id ?? null,
    roomId: row.room_id ?? null,
    // Only a counter/takeaway order carries its own name and phone — typed in
    // at the till because there is no booking or table to name it instead.
    guestName: row.guest_name ?? null,
    guestPhone: row.guest_phone ?? null,
    // Counter-only aliases. The tab-level name above is now also set for a
    // room tab (from its booking), but the invoice's customer_name column is
    // specifically "who this takeaway was for" -- a room bill already reads its
    // name through the booking, so only a COUNTER order fills these.
    customerName: row.source === 'COUNTER' ? row.guest_name : row.source === 'TABLE' ? row.customer_tag ?? null : null,
    customerPhone: row.source === 'COUNTER' ? row.guest_phone : null,
  }));
}

// The drinks ridden on these restaurant orders, shaped like the bar orders a stay bill carries
// (see barSideOf): drinks only, at the lodge's bar tax %. Empty when there are none.
async function loadCompanionDrinks(newRequest, lodgeId, foodOrderIds) {
  if (foodOrderIds.length === 0) return [];
  const request = newRequest().input('lodgeId', sql.BigInt, lodgeId);
  foodOrderIds.forEach((id, i) => request.input(`co${i}`, sql.BigInt, id));
  const rows = (
    await request.query(`
      SELECT bo.id, bo.order_number, l.bar_tax_percent,
             (SELECT ISNULL(SUM(i.line_total), 0) FROM dbo.bar_order_items i WHERE i.order_id = bo.id AND i.is_cancelled = 0) AS drinks
      FROM dbo.bar_orders bo JOIN dbo.lodges l ON l.id = bo.lodge_id
      WHERE bo.lodge_id = @lodgeId AND bo.status = 'OPEN' AND bo.invoice_id IS NULL
        AND bo.restaurant_order_id IN (${foodOrderIds.map((_, i) => `@co${i}`).join(', ')})
      ORDER BY bo.id`)
  ).recordset.filter((r) => Number(r.drinks) > 0);
  if (rows.length === 0) return [];
  const items = await loadBarItems(newRequest, lodgeId, rows.map((r) => r.id));
  return rows.map((r) => ({
    id: r.id,
    orderNumber: r.order_number,
    drinks: Number(r.drinks),
    food: 0,
    discount: 0,
    taxPercent: Number(r.bar_tax_percent),
    foodRatePercent: 0,
    items: items.get(String(r.id)) || [],
  }));
}

// A table bill is the food side on its own — no room, no overstay — so the
// discount has nothing to share itself between and simply comes off the food.
// Pure, for the same reason priceStayBill is.
function priceFoodBill(lodge, orders, discountAmount, foodRate, extraCharges = [], bars = []) {
  const extraTotal = round2(extraCharges.reduce((sum, c) => sum + c.amount, 0));
  const foodGross = round2(foodSubtotalOf(orders) + extraTotal);
  // Bar drinks ordered on these orders ride on the bill as the bar line: the bar's own tax %,
  // reported under the restaurant. Nothing here changes when there are none.
  const drinksGross = barSubtotalOf(bars);
  const grossSubtotal = round2(foodGross + drinksGross);
  const discount = cappedDiscount(discountAmount, grossSubtotal);
  let food;
  let bar = null;
  if (bars.length > 0) {
    // The discount is shared between dishes and drinks in proportion, like a stay bill's.
    const net = applyDiscounts([0, foodGross, 0, drinksGross], { general: discount }).net;
    food = foodSideOf(orders, net[1], foodRate, extraTotal);
    bar = barSideOf(bars, net[3]);
  } else {
    food = foodSideOf(orders, round2(grossSubtotal - discount), foodRate, extraTotal);
  }

  const gst = lodge.is_gst_registered
    ? {
        // Food is always taxable, so a GST-registered restaurant always issues
        // a tax invoice — there's no nil band to fall through to a bill of
        // supply the way a cheap room night does.
        documentType: 'TAX_INVOICE',
        ...buildBreakdown({ roomSubtotal: 0, cgstAmount: 0, sgstAmount: 0, food, bar, discountAmount: discount }),
      }
    : null;
  const nonGst = {
    documentType: 'CASH_RECEIPT',
    ...buildBreakdown({
      roomSubtotal: 0,
      cgstAmount: 0,
      sgstAmount: 0,
      food: { ...food, cgstAmount: 0, sgstAmount: 0 },
      // Drinks tax is the bar's own and stays on a cash receipt.
      bar: bar ? { ...bar, foodTaxAmount: 0, foodRatePercent: 0 } : null,
      discountAmount: discount,
    }),
  };

  return { gst, nonGst, grossSubtotal, discount };
}

async function buildFoodBill(pool, lodge, orders, discountAmount, foodRate = null, extraCharges = [], bars = []) {
  return priceFoodBill(lodge, orders, discountAmount, foodRate ?? (await getFoodRate(pool, lodge.is_specified_premises)), extraCharges, bars);
}

async function previewFoodBill(lodgeId, tab, { discountAmount = 0, targetTotal = 0, extraCharges: rawExtras = [] } = {}) {
  const extraCharges = cleanExtraCharges(rawExtras);
  const pool = await getPool();
  const lodge = await loadLodgeForBilling(pool, lodgeId);
  const orders = await loadUnbilledTabOrders(pool.request(), lodgeId, tab);

  if (orders.length === 0) {
    throw new ApiError('Nothing to bill here — no orders are waiting.', 409);
  }

  // A room tab is food charged to whoever ran it up — the same guest the
  // stay bill would name — so the preview looks the guest up the same way
  // resolveRoomBooking() does for the order itself. A counter/takeaway tab
  // has no booking behind it, but staff typed a name and phone in at the
  // till when the order was placed, and that travels with the order itself.
  // A table tab has neither, and stays blank.
  const roomBookingMatch = /^room-booking-(\d+)$/.exec(String(tab ?? ''));
  const roomMatch = /^room-(\d+)$/.exec(String(tab ?? ''));
  let guest = null;
  if (roomBookingMatch) {
    // This tab is pinned to one stay (see tabIdentity/tabScope), which may
    // since have checked out — the food it ran up is still billed to that
    // guest, so the lookup is by booking id alone, not status = CHECKED_IN.
    const guestResult = await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('bookingId', sql.BigInt, Number(roomBookingMatch[1]))
      .query(`
        SELECT TOP 1 guest_name, guest_phone, num_guests
        FROM dbo.bookings
        WHERE lodge_id = @lodgeId AND id = @bookingId
      `);
    guest = guestResult.recordset[0] ?? null;
  } else if (roomMatch) {
    const guestResult = await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('roomId', sql.BigInt, Number(roomMatch[1]))
      .query(`
        SELECT TOP 1 b.guest_name, b.guest_phone, b.num_guests
        FROM dbo.booking_rooms br
        JOIN dbo.bookings b ON b.id = br.booking_id
        WHERE b.lodge_id = @lodgeId AND br.room_id = @roomId AND br.status = 'CHECKED_IN'
        ORDER BY br.actual_check_in_at DESC
      `);
    guest = guestResult.recordset[0] ?? null;
  } else if (orders[0].guestName || orders[0].guestPhone) {
    guest = { guest_name: orders[0].guestName, guest_phone: orders[0].guestPhone };
  }

  const foodItems = await loadFoodItemsForOrders(pool.request(), orders.map((o) => o.id));
  const bars = await loadCompanionDrinks(() => pool.request(), lodgeId, orders.map((o) => o.id));

  // No advance on a table tab, so what the customer hands over is the total.
  const foodRate = await getFoodRate(pool, lodge.is_specified_premises);
  let applied = discountAmount;
  let targetAchieved = null;
  if (targetTotal > 0) {
    const priced = (d) => priceFoodBill(lodge, orders, d, foodRate, extraCharges, bars);
    const sideOf = (b) => b.gst ?? b.nonGst;
    const solved = solveDiscountForTarget(
      targetTotal,
      sideOf(priced(0)).grossSubtotal,
      (d) => sideOf(priced(d)).totalAmount
    );
    applied = solved.discount;
    targetAchieved = solved.achieved;
  }

  const bill = await buildFoodBill(pool, lodge, orders, applied, foodRate, extraCharges, bars);

  return {
    tab,
    extraCharges,
    tableLabel: orders[0].tableLabel,
    // Every order on a tab carries the same customer fields (see
    // loadUnbilledTabOrders — null for a table or room tab, the counter
    // order's own guest for one of those), so the first is every one of them.
    customerName: orders[0].customerName,
    customerPhone: orders[0].customerPhone,
    orders,
    foodItems,
    isGstRegistered: !!lodge.is_gst_registered,
    gstin: lodge.gstin,
    // The base a percentage discount is a percentage of — see previewBill.
    discountBase: bill.grossSubtotal,
    discountAmount: bill.discount,
    targetAchieved,
    gst: bill.gst,
    nonGst: bill.nonGst,
    document: buildPreviewDocument({
      row: { ...lodge, ...guest },
      side: bill.gst ?? bill.nonGst,
      billingSide: lodge.is_gst_registered ? 'GST' : 'NON_GST',
      foodItems,
      barItems: barLinesOf(bars),
      lateCheckoutCharge: 0,
      extraCharges,
      kind: 'FOOD',
      tableLabel: orders[0].tableLabel,
      // A counter takeaway's own guest — null on a table or room tab (see
      // loadUnbilledTabOrders), which leaves this preview showing the table or
      // room exactly as before.
      guestName: orders[0].customerName,
      guestPhone: orders[0].customerPhone,
    }),
  };
}

// Closes one tab — a table, a room being served with no stay behind it, or the
// counter: sweeps every delivered, unbilled order on *that tab* into one
// document and stamps them so a second close can't bill them again. Scoped to
// the one tab, so the other two keep their own orders and get their own bills.
async function issueFoodInvoice(lodgeId, userId, tab, input) {
  const pool = await getPool();
  const lodge = await loadLodgeForBilling(pool, lodgeId);
  const billingSide = lodge.is_gst_registered ? input.billingSide || 'GST' : 'NON_GST';

  // Same resolution as the stay bill: a table settles part cash, part UPI just
  // as a room does.
  const paymentLines = paymentLinesOf(input, input.collectedAmount ?? 0);

  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  try {
    // Read inside the transaction: two staff closing the same table at once
    // must not produce two bills for the same food.
    const orders = await loadUnbilledTabOrders(new sql.Request(transaction), lodgeId, tab);
    if (orders.length === 0) {
      throw new ApiError('Nothing to bill here — no orders are waiting.', 409);
    }

    // Which of the three the tab is, so the document can name it. Read off
    // the orders actually swept rather than re-parsed from the tab string —
    // every order in the batch shares one table_id/room_id by construction
    // (tabScope selected exactly one tab), and this stays correct regardless
    // of the tab id's own shape (room-<id> vs room-booking-<id>).
    const tabTableId = orders[0].tableId;
    const tabRoomId = orders[0].roomId;

    const extraCharges = cleanExtraCharges(input.extraCharges);
    const bars = await loadCompanionDrinks(() => new sql.Request(transaction), lodgeId, orders.map((o) => o.id));
    const bill = await buildFoodBill(pool, lodge, orders, input.discountAmount ?? 0, null, extraCharges, bars);
    // Preview clamps while typing; the final bill must not silently do so.
    if (round2(input.discountAmount ?? 0) > bill.grossSubtotal) {
      throw new ApiError(`Discount can’t exceed the bill amount (₹${bill.grossSubtotal}).`, 400, 'discountAmount');
    }
    const { documentType, ...breakdown } = billingSide === 'GST' ? bill.gst : bill.nonGst;

    // Whatever isn't collected at the table is put on credit; the two must make up the bill.
    const creditAmount = checkCreditSplit({
      owed: breakdown.totalAmount,
      collected: input.collectedAmount ?? 0,
      creditAmount: input.credit?.amount,
    });

    // Restaurant bills run their own series, plain 1, 2, 3, apart from the room/stay run
    // (number_series 'FOOD' keeps the two runs' numbers from clashing). Rows are per lodge.
    const seriesType = 'FOOD';
    const seriesResult = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('seriesType', sql.NVarChar, seriesType)
      .query('SELECT id FROM dbo.invoice_series WHERE lodge_id = @lodgeId AND series_type = @seriesType');
    if (seriesResult.recordset.length === 0) {
      await new sql.Request(transaction)
        .input('lodgeId', sql.BigInt, lodgeId)
        .input('seriesType', sql.NVarChar, seriesType)
        .input('prefix', sql.NVarChar, '')
        .query('INSERT INTO dbo.invoice_series (lodge_id, series_type, prefix, next_number) VALUES (@lodgeId, @seriesType, @prefix, 1)');
    }

    const allocated = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('seriesType', sql.NVarChar, seriesType)
      .query(`
        UPDATE dbo.invoice_series
        SET next_number = next_number + 1
        OUTPUT deleted.next_number AS number, deleted.prefix AS prefix
        WHERE lodge_id = @lodgeId AND series_type = @seriesType
      `);
    const { number } = allocated.recordset[0];

    const inserted = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('tableId', sql.BigInt, tabTableId)
      .input('roomId', sql.BigInt, tabRoomId)
      .input('documentType', sql.NVarChar, documentType)
      .input('billingSide', sql.NVarChar, billingSide)
      .input('invoiceNumber', sql.NVarChar, String(number))
      .input('foodSubtotal', sql.Decimal(10, 2), breakdown.foodSubtotal)
      .input('foodCgstAmount', sql.Decimal(10, 2), breakdown.foodCgstAmount)
      .input('foodSgstAmount', sql.Decimal(10, 2), breakdown.foodSgstAmount)
      .input('barSubtotal', sql.Decimal(10, 2), breakdown.barSubtotal)
      .input('barTaxAmount', sql.Decimal(10, 2), breakdown.barTaxAmount)
      .input('roundOff', sql.Decimal(10, 2), breakdown.roundOff)
      .input('totalAmount', sql.Decimal(10, 2), breakdown.totalAmount)
      .input('balanceCollected', sql.Decimal(10, 2), input.collectedAmount ?? 0)
      // A summary of the lines, not a rival to them: the first tender. Kept so
      // every existing reader — the register, the printed bill, the legacy
      // report path — keeps working untouched.
      .input('balancePaymentMethod', sql.NVarChar, paymentLines[0]?.method ?? null)
      .input('balanceReference', sql.NVarChar, paymentLines[0]?.reference ?? null)
      .input('discountAmount', sql.Decimal(10, 2), breakdown.discountAmount)
      .input('discountPercent', sql.Decimal(5, 2), breakdown.discountPercent)
      .input('extraCharges', sql.NVarChar(sql.MAX), extraCharges.length ? JSON.stringify(extraCharges) : null)
      .input('createdBy', sql.BigInt, userId ?? null)
      // Every order on this tab agrees (see loadUnbilledTabOrders), so the
      // first one's is the tab's — null unless this is a counter takeaway,
      // which is the one food tab with a single named customer behind it.
      .input('customerName', sql.NVarChar, orders[0].customerName || null)
      .input('customerPhone', sql.NVarChar, orders[0].customerPhone || null)
      .query(`
        INSERT INTO dbo.invoices
          (lodge_id, booking_id, table_id, room_id, document_type, billing_side, invoice_number, number_series,
           room_subtotal, cgst_amount, sgst_amount,
           food_subtotal, food_cgst_amount, food_sgst_amount,
           bar_subtotal, bar_tax_amount,
           discount_amount, discount_percent, extra_charges,
           round_off, total_amount, advance_paid, balance_collected,
           balance_payment_method, balance_reference, created_by,
           customer_name, customer_phone)
        OUTPUT inserted.id
        VALUES
          (@lodgeId, NULL, @tableId, @roomId, @documentType, @billingSide, @invoiceNumber, 'FOOD',
           0, 0, 0,
           @foodSubtotal, @foodCgstAmount, @foodSgstAmount,
           @barSubtotal, @barTaxAmount,
           @discountAmount, @discountPercent, @extraCharges,
           @roundOff, @totalAmount, 0, @balanceCollected,
           @balancePaymentMethod, @balanceReference, @createdBy,
           @customerName, @customerPhone)
      `);

    const invoiceId = inserted.recordset[0].id;

    await insertPaymentLines(transaction, lodgeId, { invoiceId }, paymentLines);
    if (creditAmount > 0) {
      await creditService.applyCreditTx(transaction, {
        lodgeId, userId, credit: { ...input.credit, amount: creditAmount }, sourceType: 'FOOD', invoiceId,
      });
    }

    const stampRequest = new sql.Request(transaction).input('invoiceId', sql.BigInt, invoiceId);
    orders.forEach((o, i) => stampRequest.input(`fo${i}`, sql.BigInt, o.id));
    await stampRequest.query(`
      UPDATE dbo.food_orders SET invoice_id = @invoiceId
      WHERE id IN (${orders.map((_, i) => `@fo${i}`).join(', ')}) AND invoice_id IS NULL
    `);
    await require('../orders/orders.service').completeOrdersOnBilling(
      transaction, lodgeId, orders.map((o) => o.id), userId ?? null
    );
    // The drinks on these orders are carried by this bill now.
    await stampBarOrders(transaction, lodgeId, invoiceId, bars);

    await transaction.commit();
    return getInvoice(lodgeId, invoiceId);
  } catch (err) {
    await transaction.rollback();
    throw err;
  }
}

// The free-text extras this property has billed before (room, restaurant, event and
// bar), most-used first, each with the price it was last billed at — offered as
// one-tap suggestions so the desk doesn't retype 'Extra 1 hour' every time.
async function listExtraChargeSuggestions(lodgeId) {
  const pool = await getPool();
  const result = await pool.request().input('lodgeId', sql.BigInt, lodgeId).query(`
    WITH x AS (
      SELECT j.label, j.amount, i.created_at
      FROM dbo.invoices i CROSS APPLY OPENJSON(i.extra_charges)
        WITH (label NVARCHAR(100) '$.label', amount DECIMAL(10,2) '$.amount') j
      WHERE i.lodge_id = @lodgeId AND i.extra_charges IS NOT NULL AND ISJSON(i.extra_charges) = 1
      UNION ALL
      SELECT j.label, j.amount, b.created_at
      FROM dbo.bar_bills b CROSS APPLY OPENJSON(b.extra_charges)
        WITH (label NVARCHAR(100) '$.label', amount DECIMAL(10,2) '$.amount') j
      WHERE b.lodge_id = @lodgeId AND b.extra_charges IS NOT NULL AND ISJSON(b.extra_charges) = 1
    ), r AS (
      SELECT label, amount, created_at,
             ROW_NUMBER() OVER (PARTITION BY LOWER(label) ORDER BY created_at DESC) AS rn,
             COUNT(*) OVER (PARTITION BY LOWER(label)) AS uses
      FROM x
    )
    SELECT TOP 12 label, amount, uses FROM r WHERE rn = 1 ORDER BY uses DESC, created_at DESC
  `);
  return result.recordset.map((r) => ({ label: r.label, amount: Number(r.amount), uses: r.uses }));
}

// Guests staying right now, for "add to room bill" on a table tab.
async function listInHouseGuests(lodgeId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`
      SELECT b.id, b.guest_name, COALESCE((SELECT STRING_AGG(rr.room_number, ', ') WITHIN GROUP (ORDER BY brm.id)
                       FROM dbo.booking_rooms brm JOIN dbo.rooms rr ON rr.id = brm.room_id
                       WHERE brm.booking_id = b.id AND brm.status <> 'CANCELLED'), r.room_number) AS room_number
      FROM dbo.bookings b JOIN dbo.rooms r ON r.id = b.room_id
      WHERE b.lodge_id = @lodgeId AND b.status = 'CHECKED_IN'
      ORDER BY r.room_number
    `);
  return result.recordset.map((r) => ({ bookingId: r.id, guestName: r.guest_name, roomNumber: r.room_number }));
}

// A room guest who ate at a table: charge that tab's delivered food to their
// stay, or a room-QR tab (already tied to its stay) moved off the restaurant
// bill onto that stay's bill.
async function addTabToRoomBill(lodgeId, tab, bookingId, discountAmount = 0) {
  const roomStay = /^room-booking-(\d+)$/.exec(String(tab));
  if (!roomStay && !/^(table|counter)-\d+$/.test(String(tab))) {
    throw new ApiError('Only a table, takeaway or room-order tab can be added to a room bill.', 400);
  }
  // A room tab can only go on its own stay's bill.
  if (roomStay) bookingId = Number(roomStay[1]);
  const pool = await getPool();
  const booking = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('bookingId', sql.BigInt, bookingId)
    .query(`SELECT id FROM dbo.bookings
            WHERE id = @bookingId AND lodge_id = @lodgeId
              AND (status = 'CHECKED_IN' OR (status = 'CHECKED_OUT' AND NOT EXISTS (
                SELECT 1 FROM dbo.invoices bi WHERE bi.booking_id = @bookingId AND bi.status = 'ISSUED')))`);
  if (booking.recordset.length === 0) {
    throw new ApiError('That guest is not checked in.', 409);
  }
  // Named stayId: the room-booking tab scope declares @bookingId itself.
  const request = pool.request().input('lodgeId', sql.BigInt, lodgeId).input('stayId', sql.BigInt, bookingId);
  const scope = tabScope(request, tab);
  const result = await request.query(`
    DECLARE @moved TABLE (id BIGINT, subtotal DECIMAL(10,2));
    -- Adding to the stay is the desk's own deliberate act, so a room order does not
    -- need to have been marked ready to bill first; table and takeaway food does.
    UPDATE o SET o.booking_id = @stayId, o.on_room_bill = 1, o.discount_amount = 0,
                 o.ready_to_bill_at = COALESCE(o.ready_to_bill_at, SYSDATETIMEOFFSET())
    OUTPUT inserted.id, inserted.subtotal INTO @moved
    FROM dbo.food_orders o
    WHERE o.lodge_id = @lodgeId AND o.status <> 'CANCELLED' AND o.invoice_id IS NULL
      AND o.on_room_bill = 0 AND o.bar_order_id IS NULL ${scope};
    SELECT id, subtotal FROM @moved ORDER BY id;
  `);
  if (result.recordset.length === 0) {
    throw new ApiError('Nothing to add — no orders are waiting on this tab.', 409);
  }
  // Drinks ordered on these restaurant orders go on the stay with them (the stay bill carries
  // them as its bar line, so they are reported under Bar from there).
  {
    const carry = pool.request().input('lodgeId', sql.BigInt, lodgeId).input('stayId', sql.BigInt, bookingId);
    result.recordset.forEach((r, i) => carry.input(`mv${i}`, sql.BigInt, r.id));
    await carry.query(`UPDATE dbo.bar_orders SET booking_id = @stayId, on_room_bill = 1
      WHERE lodge_id = @lodgeId AND status = 'OPEN' AND invoice_id IS NULL
        AND restaurant_order_id IN (${result.recordset.map((_, i) => `@mv${i}`).join(', ')})`);
  }
  // With no kitchen to finish them, an order handed to the room bill is done.
  const settleTx = new sql.Transaction(pool);
  await settleTx.begin();
  try {
    await require('../orders/orders.service').completeOrdersOnBilling(
      settleTx, lodgeId, result.recordset.map((r) => r.id), null
    );
    await settleTx.commit();
  } catch (err) {
    await settleTx.rollback();
    throw err;
  }
  // The discount given on this tab rides on its first order, capped at what the
  // tab came to; the room bill shows it under Restaurant.
  const tabTotal = round2(result.recordset.reduce((sum, r) => sum + Number(r.subtotal), 0));
  const off = cappedDiscount(discountAmount, tabTotal);
  if (off > 0) {
    await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('id', sql.BigInt, result.recordset[0].id)
      .input('off', sql.Decimal(10, 2), off)
      .query('UPDATE dbo.food_orders SET discount_amount = @off WHERE id = @id AND lodge_id = @lodgeId');
  }
  return { added: result.recordset.length };
}

// ---------------------------------------------------------------------------
// Service bills — completed services with no stay bill to ride on
// ---------------------------------------------------------------------------

// Only services, so the discount has nothing to share itself between.
// Pure, like priceFoodBill.
function priceServiceBill(lodge, usages, discountAmount) {
  const grossSubtotal = serviceSubtotalOf(usages);
  const discount = cappedDiscount(discountAmount, grossSubtotal);
  const service = serviceSideOf(usages, round2(grossSubtotal - discount));
  const none = { roomSubtotal: 0, cgstAmount: 0, sgstAmount: 0 };

  const gst = lodge.is_gst_registered
    ? {
        documentType: service.taxable ? 'TAX_INVOICE' : 'BILL_OF_SUPPLY',
        ...buildBreakdown({ ...none, service, discountAmount: discount }),
      }
    : null;
  const nonGst = {
    documentType: 'CASH_RECEIPT',
    ...buildBreakdown({ ...none, service: { ...service, cgstAmount: 0, sgstAmount: 0 }, discountAmount: discount }),
  };
  return { gst, nonGst, grossSubtotal, discount };
}

async function roomLabelOf(pool, lodgeId, roomId) {
  if (roomId == null) return null;
  const r = await pool
    .request()
    .input('id', sql.BigInt, roomId)
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT room_number FROM dbo.rooms WHERE id = @id AND lodge_id = @lodgeId');
  return r.recordset[0] ? `Room ${r.recordset[0].room_number}` : null;
}

async function previewServiceBill(lodgeId, usageIds, { discountAmount = 0 } = {}) {
  const pool = await getPool();
  const lodge = await loadLodgeForBilling(pool, lodgeId);
  const usages = await loadServiceUsagesByIds(pool.request(), lodgeId, usageIds);
  if (usages.length === 0) {
    throw new ApiError('Nothing to bill here — the selected services are not ready.', 409);
  }

  const bill = priceServiceBill(lodge, usages, discountAmount);
  const tableLabel = await roomLabelOf(pool, lodgeId, usages[0].roomId);
  return {
    usages,
    serviceItems: usages,
    tableLabel,
    customerName: usages[0].guestName,
    customerPhone: usages[0].guestPhone,
    isGstRegistered: !!lodge.is_gst_registered,
    gstin: lodge.gstin,
    discountBase: bill.grossSubtotal,
    discountAmount: bill.discount,
    gst: bill.gst,
    nonGst: bill.nonGst,
    document: buildPreviewDocument({
      row: lodge,
      side: bill.gst ?? bill.nonGst,
      billingSide: lodge.is_gst_registered ? 'GST' : 'NON_GST',
      foodItems: [],
      serviceItems: usages,
      lateCheckoutCharge: 0,
      kind: 'SERVICE',
      tableLabel,
      guestName: usages[0].guestName,
      guestPhone: usages[0].guestPhone,
    }),
  };
}

// Which run a standalone bill of these uses is numbered in: guest laundry and
// other services each have their own. (A use added to a room bill is a line on
// that bill and takes the room bill's number.)
function serviceSeriesOf(usages) {
  const laundry = usages.filter((u) => u.laundryOrderId != null).length;
  if (laundry === 0) return 'SERVICE';
  if (laundry === usages.length) return 'LAUNDRY';
  throw new ApiError('Bill laundry separately from other services.', 400);
}

// Writes one invoice for the chosen uses and stamps them so a second bill
// cannot pick them up.
async function issueServiceInvoice(lodgeId, userId, usageIds, input) {
  const pool = await getPool();
  const lodge = await loadLodgeForBilling(pool, lodgeId);
  const billingSide = lodge.is_gst_registered ? input.billingSide || 'GST' : 'NON_GST';
  const paymentLines = paymentLinesOf(input, input.collectedAmount ?? 0);

  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  try {
    const usages = await loadServiceUsagesByIds(new sql.Request(transaction), lodgeId, usageIds);
    if (usages.length !== new Set(usageIds).size) {
      throw new ApiError('Some of the selected services are no longer ready to bill.', 409);
    }

    const bill = priceServiceBill(lodge, usages, input.discountAmount ?? 0);
    const { documentType, ...breakdown } = billingSide === 'GST' ? bill.gst : bill.nonGst;
    const creditAmount = checkCreditSplit({
      owed: breakdown.totalAmount,
      collected: input.collectedAmount ?? 0,
      creditAmount: input.credit?.amount,
    });

    // Plain 1, 2, 3 per run, like restaurant bills (number_series keeps the runs'
    // numbers from clashing). Atomic allocate-and-bump, never MAX()+1.
    const series = serviceSeriesOf(usages);
    const seriesRow = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('seriesType', sql.NVarChar, series)
      .query('SELECT id FROM dbo.invoice_series WHERE lodge_id = @lodgeId AND series_type = @seriesType');
    if (seriesRow.recordset.length === 0) {
      await new sql.Request(transaction)
        .input('lodgeId', sql.BigInt, lodgeId)
        .input('seriesType', sql.NVarChar, series)
        .query("INSERT INTO dbo.invoice_series (lodge_id, series_type, prefix, next_number) VALUES (@lodgeId, @seriesType, '', 1)");
    }
    const allocated = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('seriesType', sql.NVarChar, series)
      .query(`
        UPDATE dbo.invoice_series
        SET next_number = next_number + 1
        OUTPUT deleted.next_number AS number
        WHERE lodge_id = @lodgeId AND series_type = @seriesType
      `);
    const { number } = allocated.recordset[0];

    const inserted = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('roomId', sql.BigInt, usages[0].roomId)
      .input('documentType', sql.NVarChar, documentType)
      .input('billingSide', sql.NVarChar, billingSide)
      .input('invoiceNumber', sql.NVarChar, String(number))
      .input('numberSeries', sql.NVarChar, series)
      .input('serviceSubtotal', sql.Decimal(10, 2), breakdown.serviceSubtotal)
      .input('serviceCgst', sql.Decimal(10, 2), breakdown.serviceCgstAmount)
      .input('serviceSgst', sql.Decimal(10, 2), breakdown.serviceSgstAmount)
      .input('roundOff', sql.Decimal(10, 2), breakdown.roundOff)
      .input('totalAmount', sql.Decimal(10, 2), breakdown.totalAmount)
      .input('balanceCollected', sql.Decimal(10, 2), input.collectedAmount ?? 0)
      .input('balancePaymentMethod', sql.NVarChar, paymentLines[0]?.method ?? null)
      .input('balanceReference', sql.NVarChar, paymentLines[0]?.reference ?? null)
      .input('discountAmount', sql.Decimal(10, 2), breakdown.discountAmount)
      .input('discountPercent', sql.Decimal(5, 2), breakdown.discountPercent)
      .input('createdBy', sql.BigInt, userId ?? null)
      .input('customerName', sql.NVarChar, usages[0].guestName || null)
      .input('customerPhone', sql.NVarChar, usages[0].guestPhone || null)
      .query(`
        INSERT INTO dbo.invoices
          (lodge_id, booking_id, table_id, room_id, document_type, billing_side, invoice_number, number_series,
           room_subtotal, cgst_amount, sgst_amount,
           service_subtotal, service_cgst_amount, service_sgst_amount,
           discount_amount, discount_percent,
           round_off, total_amount, advance_paid, balance_collected,
           balance_payment_method, balance_reference, created_by,
           customer_name, customer_phone)
        OUTPUT inserted.id
        VALUES
          (@lodgeId, NULL, NULL, @roomId, @documentType, @billingSide, @invoiceNumber, @numberSeries,
           0, 0, 0,
           @serviceSubtotal, @serviceCgst, @serviceSgst,
           @discountAmount, @discountPercent,
           @roundOff, @totalAmount, 0, @balanceCollected,
           @balancePaymentMethod, @balanceReference, @createdBy,
           @customerName, @customerPhone)
      `);
    const invoiceId = inserted.recordset[0].id;

    await insertPaymentLines(transaction, lodgeId, { invoiceId }, paymentLines);
    if (creditAmount > 0) {
      await creditService.applyCreditTx(transaction, {
        lodgeId, userId, credit: { ...input.credit, amount: creditAmount }, sourceType: 'SERVICE', invoiceId,
      });
    }
    await stampServiceUsages(transaction, invoiceId, usages);

    await transaction.commit();
    return getInvoice(lodgeId, invoiceId);
  } catch (err) {
    await transaction.rollback();
    throw err;
  }
}

// Charges the chosen completed services to a guest's stay, so they print on
// that stay's bill instead of getting one of their own.
async function addServicesToRoomBill(lodgeId, usageIds, bookingId) {
  const pool = await getPool();
  const booking = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('bookingId', sql.BigInt, bookingId)
    .query(`SELECT id FROM dbo.bookings
            WHERE id = @bookingId AND lodge_id = @lodgeId
              AND (status = 'CHECKED_IN' OR (status = 'CHECKED_OUT' AND NOT EXISTS (
                SELECT 1 FROM dbo.invoices bi WHERE bi.booking_id = @bookingId AND bi.status = 'ISSUED')))`);
  if (booking.recordset.length === 0) {
    throw new ApiError('That guest is not checked in.', 409);
  }
  const request = pool.request().input('lodgeId', sql.BigInt, lodgeId).input('stayId', sql.BigInt, bookingId);
  usageIds.forEach((id, i) => request.input(`u${i}`, sql.BigInt, id));
  const result = await request.query(`
    UPDATE dbo.service_usages SET booking_id = @stayId, on_room_bill = 1
    WHERE lodge_id = @lodgeId AND status = 'COMPLETED' AND invoice_id IS NULL AND on_room_bill = 0
      AND id IN (${usageIds.map((_, i) => `@u${i}`).join(', ')})
  `);
  if (result.rowsAffected[0] === 0) {
    throw new ApiError('Nothing to add — the selected services are not ready to bill.', 409);
  }
  return { added: result.rowsAffected[0] };
}

// ── Editing a checked-out stay's invoice in place ───────────────────────────
// An invoice carries no period of its own, so "its period" is the stay on its
// booking. What bounds a correction is invoice order: the stay may only sit on
// days strictly after the previous invoice's date and strictly before the next
// one's (invoices 34/35/36 issued 12/13/15 Nov → booking 35 may use 13 and 14).
// Neighbours are the other ISSUED stay invoices of the same lodge and series,
// ordered by id (== number order: numbers are allocated as rows are inserted).
// VOID rows and food-only bills (no booking) are not neighbours.
function plusDays(iso, n) {
  const d = new Date(`${iso}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

// The day a stay ended, as an IST date, for an invoice aliased p: the latest
// departure of its rooms, else the day the invoice was cut. A past entry is billed
// today but its stay ended earlier, so the invoice date alone would misplace it.
const STAY_END_SQL = `COALESCE(
  (SELECT CAST(SWITCHOFFSET(MAX(r.actual_check_out_at), '+05:30') AS DATE)
     FROM dbo.booking_rooms r WHERE r.booking_id = p.booking_id),
  CAST(SWITCHOFFSET(p.created_at, '+05:30') AS DATE))`;

async function getInvoiceEditWindow(lodgeId, bookingId, db = null) {
  const pool = db ?? (await getPool());
  const row = (
    await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('bookingId', sql.BigInt, bookingId)
      .query(`
        SELECT cur.id, cur.invoice_number,
               prv.invoice_number AS prev_number, prv.stay_end AS prev_date,
               nxt.invoice_number AS next_number, nxt.stay_end AS next_date
        FROM dbo.invoices cur
        OUTER APPLY (SELECT TOP 1 p.invoice_number, ${STAY_END_SQL} AS stay_end FROM dbo.invoices p
                     WHERE p.lodge_id = cur.lodge_id AND p.billing_side = cur.billing_side
                       AND p.status = 'ISSUED' AND p.booking_id IS NOT NULL AND p.id < cur.id
                     ORDER BY p.id DESC) prv
        OUTER APPLY (SELECT TOP 1 p.invoice_number, ${STAY_END_SQL} AS stay_end FROM dbo.invoices p
                     WHERE p.lodge_id = cur.lodge_id AND p.billing_side = cur.billing_side
                       AND p.status = 'ISSUED' AND p.booking_id IS NOT NULL AND p.id > cur.id
                     ORDER BY p.id ASC) nxt
        WHERE cur.lodge_id = @lodgeId AND cur.booking_id = @bookingId AND cur.status = 'ISSUED'
      `)
  ).recordset[0];
  if (!row) return null;
  return {
    invoiceId: Number(row.id),
    invoiceNumber: row.invoice_number,
    prevNumber: row.prev_number ?? null,
    nextNumber: row.next_number ?? null,
    // null = open on that side.
    minDate: row.prev_date ? plusDays(isoDate(row.prev_date), 1) : null,
    maxDate: row.next_date ? plusDays(isoDate(row.next_date), -1) : null,
  };
}

// Where a forgotten stay may go: after the last issued stay invoice of the series
// it will be billed in, up to today. minDate null = no invoice yet, so no limit.
async function getPastBookingWindow(lodgeId, billingSide, db = null) {
  const pool = db ?? (await getPool());
  const row = (
    await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('side', sql.NVarChar, billingSide)
      .query(`
        SELECT TOP 1 p.invoice_number, ${STAY_END_SQL} AS stay_end
        FROM dbo.invoices p
        WHERE p.lodge_id = @lodgeId AND p.billing_side = @side
          AND p.status = 'ISSUED' AND p.booking_id IS NOT NULL
        ORDER BY p.id DESC
      `)
  ).recordset[0];
  const lastStayEnd = row ? isoDate(row.stay_end) : null;
  return {
    billingSide,
    lastNumber: row?.invoice_number ?? null,
    lastStayEnd,
    minDate: lastStayEnd ? plusDays(lastStayEnd, 1) : null,
  };
}

// Pure: the message when a past stay ends inside already-invoiced days, else null.
function pastWindowViolation(win, dates) {
  if (!win.minDate || dates.every((d) => d >= win.minDate)) return null;
  return `Invoice #${win.lastNumber} was the last one issued (stay ended ${win.lastStayEnd}). A past booking must end on or after ${win.minDate}.`;
}

// Pure: the message for a date outside the window, or null when it is fine.
// `current` dates are always accepted — an already-odd stay must stay editable.
function windowViolation(win, dates, current = []) {
  for (const d of dates) {
    if (current.includes(d)) continue;
    if ((win.minDate && d < win.minDate) || (win.maxDate && d > win.maxDate)) {
      const range = [win.minDate ?? 'any earlier day', win.maxDate ?? 'any later day'].join(' to ');
      const between = [win.prevNumber && `#${win.prevNumber}`, win.nextNumber && `#${win.nextNumber}`]
        .filter(Boolean)
        .join(' and ');
      return `Invoice #${win.invoiceNumber} can only cover ${range}${between ? ` — it sits next to invoice ${between}` : ''}.`;
    }
  }
  return null;
}

// Re-prices the booking's ISSUED invoice after its stay was changed, inside the
// caller's open transaction (the booking rows are already updated). The number,
// date and side never change, and neither does what was actually paid: if the
// bill goes up the difference is shown as still to collect, if it goes down as
// owed back to the guest, until each is recorded as its own dated entry (see
// accounts/guestMoney.js). A closed month cannot be re-priced.
async function reviseInvoice(
  transaction,
  lodgeId,
  userId,
  bookingId,
) {
  const tx = () => new sql.Request(transaction);
  const db = { request: tx };
  const old = (
    await tx()
      .input('bookingId', sql.BigInt, bookingId)
      .query("SELECT * FROM dbo.invoices WITH (UPDLOCK, HOLDLOCK) WHERE booking_id = @bookingId AND status = 'ISSUED'")
  ).recordset[0];
  if (!old) throw new ApiError('This booking has no issued invoice to update.', 409);
  if (Number(old.credit_amount) > 0) {
    throw new ApiError('This bill was put on credit, so the stay can’t be edited after billing.', 409);
  }
  await books.assertOpen(lodgeId, old.created_at);

  const booking = await loadBookingForBilling(lodgeId, bookingId, db);
  const foodOrders = (
    await tx()
      .input('invoiceId', sql.BigInt, old.id)
      .query('SELECT id, order_number, subtotal, placed_at, discount_amount FROM dbo.food_orders WHERE invoice_id = @invoiceId')
  ).recordset.map((r) => ({ id: r.id, orderNumber: r.order_number, subtotal: Number(r.subtotal), placedAt: r.placed_at, discount: Number(r.discount_amount) || 0 }));
  const services = (
    await tx()
      .input('invoiceId', sql.BigInt, old.id)
      .query(`SELECT ${SERVICE_COLUMNS} FROM dbo.service_usages WHERE invoice_id = @invoiceId`)
  ).recordset.map(mapServiceUsage);
  const bars = await loadBarOrders(tx, lodgeId, { invoiceId: old.id });

  const bill = await buildStayBill(db, booking, foodOrders, {
    services,
    bars,
    includeLateCheckout: Number(old.late_checkout_charge) > 0,
    extraCharges: (() => {
      try {
        return cleanExtraCharges(JSON.parse(old.extra_charges || '[]'));
      } catch {
        return [];
      }
    })(),
    // The general part only: the restaurant and bar parts come back off their orders.
    discountAmount: round2((Number(old.discount_amount) || 0) - (Number(old.food_discount_amount) || 0) - (Number(old.bar_discount_amount) || 0)),
  });
  const { documentType, ...b } = old.billing_side === 'GST' && bill.gst ? bill.gst : bill.nonGst;

  const paid = round2(Number(old.balance_collected));
  const newDue = Math.max(0, round2(b.totalAmount - Number(old.advance_paid)));
  const extra = Math.max(0, round2(newDue - paid));
  const refund = Math.max(0, round2(paid + Number(old.advance_paid) - b.totalAmount));
  const kept = paid;
  await tx()
    .input('id', sql.BigInt, old.id)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('documentType', sql.NVarChar, documentType)
    .input('roomSubtotal', sql.Decimal(10, 2), b.subtotal)
    .input('cgstAmount', sql.Decimal(10, 2), b.cgstAmount)
    .input('sgstAmount', sql.Decimal(10, 2), b.sgstAmount)
    .input('roundOff', sql.Decimal(10, 2), b.roundOff)
    .input('totalAmount', sql.Decimal(10, 2), b.totalAmount)
    .input('balanceCollected', sql.Decimal(10, 2), kept)
    .input('foodSubtotal', sql.Decimal(10, 2), b.foodSubtotal)
    .input('foodCgst', sql.Decimal(10, 2), b.foodCgstAmount)
    .input('foodSgst', sql.Decimal(10, 2), b.foodSgstAmount)
    .input('serviceSubtotal', sql.Decimal(10, 2), b.serviceSubtotal)
    .input('serviceCgst', sql.Decimal(10, 2), b.serviceCgstAmount)
    .input('serviceSgst', sql.Decimal(10, 2), b.serviceSgstAmount)
    .input('barSubtotal', sql.Decimal(10, 2), b.barSubtotal)
    .input('barFoodSubtotal', sql.Decimal(10, 2), b.barFoodSubtotal)
    .input('barTaxAmount', sql.Decimal(10, 2), b.barTaxAmount)
    .input('barFoodTaxAmount', sql.Decimal(10, 2), b.barFoodTaxAmount)
    .input('lateCharge', sql.Decimal(10, 2), bill.grossLate)
    .input('discountAmount', sql.Decimal(10, 2), b.discountAmount)
    .input('discountPercent', sql.Decimal(5, 2), b.discountPercent)
    .input('foodDiscountAmount', sql.Decimal(10, 2), b.foodDiscountAmount)
    .input('barDiscountAmount', sql.Decimal(10, 2), b.barDiscountAmount)
    .query(`
      UPDATE dbo.invoices SET document_type = @documentType, room_subtotal = @roomSubtotal,
        cgst_amount = @cgstAmount, sgst_amount = @sgstAmount, round_off = @roundOff, total_amount = @totalAmount,
        balance_collected = @balanceCollected,
        food_subtotal = @foodSubtotal, food_cgst_amount = @foodCgst, food_sgst_amount = @foodSgst,
        service_subtotal = @serviceSubtotal, service_cgst_amount = @serviceCgst, service_sgst_amount = @serviceSgst,
        bar_subtotal = @barSubtotal, bar_food_subtotal = @barFoodSubtotal, bar_tax_amount = @barTaxAmount, bar_food_tax_amount = @barFoodTaxAmount,
        late_checkout_charge = @lateCharge, discount_amount = @discountAmount, discount_percent = @discountPercent,
        food_discount_amount = @foodDiscountAmount, bar_discount_amount = @barDiscountAmount,
        -- From here the bill's money is reconciled against its new total.
        track_balance = 1
      WHERE id = @id AND lodge_id = @lodgeId
    `);

  const snap = (documentTypeNow, roomSubtotal, totalAmount, balanceCollected) =>
    JSON.stringify({ documentType: documentTypeNow, roomSubtotal: Number(roomSubtotal), totalAmount: Number(totalAmount), balanceCollected: Number(balanceCollected) });
  await tx()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('invoiceId', sql.BigInt, old.id)
    .input('reason', sql.NVarChar(200), 'Stay edited')
    .input('before', sql.NVarChar(sql.MAX), snap(old.document_type, old.room_subtotal, old.total_amount, old.balance_collected))
    .input('after', sql.NVarChar(sql.MAX), snap(documentType, b.subtotal, b.totalAmount, kept))
    .input('extra', sql.Decimal(10, 2), extra)
    .input('refund', sql.Decimal(10, 2), refund)
    .input('by', sql.BigInt, userId ?? null)
    .query(`INSERT INTO dbo.invoice_revisions (lodge_id, invoice_id, reason, before_json, after_json, extra_collected, refund_due, revised_by)
            VALUES (@lodgeId, @invoiceId, @reason, @before, @after, @extra, @refund, @by)`);

  return { invoiceId: Number(old.id), extra, refund };
}

const { pushAfter } = require('../channelManager/channel.hooks');

module.exports = {
  cleanExtraCharges,
  listExtraChargeSuggestions,
  priceStayBill,
  getInvoiceEditWindow,
  getPastBookingWindow,
  pastWindowViolation,
  windowViolation,
  reviseInvoice,
  // A check-out frees the rest of the room's nights, which the online platforms should see.
  settleRoomCheckout: pushAfter(settleRoomCheckout),
  scopeBooking,
  previewServiceBill,
  issueServiceInvoice,
  serviceSeriesOf,
  addServicesToRoomBill,
  serviceSideOf,
  listInHouseGuests,
  addTabToRoomBill,
  readPaymentLines,
  // Pure, and exported for the same reason tabIdentity is: a test can hand it
  // a row shape without a database and check what the screens actually render.
  mapInvoice,
  buildPreviewDocument,
  // Shared with eventBilling.service.js: a function's bill is the same
  // document as a stay's, built by the same arithmetic.
  buildBreakdown,
  cappedDiscount,
  computeFoodTax,
  getFoodRate,
  solveDiscountForTarget,
  findActiveEventInvoice,
  earlyCheckoutOf,
  // Shared with advanceReceipts.service.js: a receipt records how it was
  // tendered exactly as a bill does.
  insertPaymentLines,
  // Exported so the guest register and the booking detail can itemise a stay
  // with the same labels and the same aggregation the bill will use. A stay
  // that reads one way on the booking screen and another on its invoice is a
  // dispute waiting to happen.
  roomChargeLines,
  // The tax primitives, exported for the advance-receipt module. A receipt
  // voucher states the tax inside an advance, and it has to be the same tax the
  // final bill will report on the same money — computed by the same code, from
  // the same slabs, or the two documents disagree about a single stay.
  taxWithin,
  round2,
  // Shared with reports.service.js so the booking report states a bill's taxable
  // value by the same apportionment the bill itself was printed with.
  netOfDiscount,
  applyDiscounts,
  getGstSlabs,
  ratePercentFor,
  nightlyAmounts,
  listBillableBookings,
  previewBill,
  issueInvoice: pushAfter(issueInvoice),
  getInvoice,
  listInvoices,
  voidInvoice,
  listOpenFoodTabs,
  previewFoodBill,
  issueFoodInvoice,
  // Exported for the tab-separation tests: which tab an order belongs to, and
  // which orders a tab selects, are the two halves of "one payer, one bill".
  tabIdentity,
  tabScope,
};
