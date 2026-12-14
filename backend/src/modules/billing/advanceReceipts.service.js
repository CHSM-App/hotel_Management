const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const { toClockTime } = require('../rooms/checkoutPolicy.service');
const {
  taxWithin,
  round2,
  getGstSlabs,
  ratePercentFor,
  nightlyAmounts,
  insertPaymentLines,
  readPaymentLines,
  roomChargeLines,
} = require('./billing.service');
const { paymentLinesOf } = require('../bookings/bookings.schema');
const eventsService = require('../events/events.service');
const books = require('../accounts/books');
const { logger } = require('../../config/logger');

// The receipt a guest is handed when they pay an advance at the time of
// booking. Under GST that document is a Receipt Voucher (Rule 50): money taken
// against a supply that has not been made yet, acknowledged now, with the tax
// invoice at checkout covering the whole stay as its own separate document.
//
// Why this sits beside billing rather than inside it: the two write different
// documents against the same stay and must not share a numbering series or a
// status. Billing's own filtered index enforces one ISSUED invoice per booking,
// which is exactly the rule an advance receipt must not obey — a booking can
// carry several, one per instalment, and still be billed once at the end.
//
// A function booked for a wedding or a birthday takes an advance far more
// often than a stay does, and usually in instalments. The same receipt serves
// it: the row hangs off event_booking_id instead of booking_id, the amount
// is held on the function the way it is held on the stay, and the tax inside
// the advance is taken at the hall-hire rate rather than a nightly band.

// What rate the advance is taxed at.
//
// GST bands accommodation on the *nightly tariff*, not on the size of the
// payment — so a ₹1,000 advance against a ₹5,000-a-night room is taxed in the
// ₹5,000 band, not the ₹1,000 one. Reading the slab off the advance itself is
// the obvious mistake here, and it understates the tax on every part payment.
//
// Nights can be banded differently from each other (a season uplift can push
// one night up a slab). The advance is not against any particular night, so it
// takes the rate of the highest-banded night the stay contains: that is the
// rate the supply is capable of attracting, and under-declaring on an advance
// is the direction that costs the property at assessment.
//
// A function has no nights: hall hire is one flat rate, carried on the subject
// row by loadEventForReceipt.
function advanceRatePercent(booking, slabs) {
  if (booking.flat_rate_percent != null) return Number(booking.flat_rate_percent);
  const nights = nightlyAmounts(booking);
  if (nights.length === 0) return 0;
  return nights.reduce((highest, night) => Math.max(highest, ratePercentFor(night, slabs)), 0);
}

// The tax already sitting inside the money the guest handed over.
//
// Every price in this system is GST-inclusive, and an advance is a payment of
// one of those prices — so the receipt declares the tax *within* the amount
// rather than adding any to it. This is what keeps the final bill's arithmetic
// untouched: billing subtracts the same inclusive advance from an inclusive
// total, and the guest is never charged tax twice on the same rupee.
//
// Halved into CGST and SGST with each half rounded independently, matching the
// accommodation rule in billing.service.js that exists to keep GSTR-1
// reconciliation clean.
function taxOnAdvance(amount, ratePercent) {
  const cgstAmount = round2(taxWithin(amount, ratePercent) / 2);
  const sgstAmount = round2(taxWithin(amount, ratePercent) / 2);
  return { cgstAmount, sgstAmount };
}

const LODGE_COLUMNS = `
             l.is_gst_registered, l.gstin, l.checkin_mode, l.check_out_time,
             l.name AS lodge_name, l.phone AS lodge_phone, l.address AS lodge_address,
             l.name_mr AS lodge_name_mr, l.address_mr AS lodge_address_mr,
             l.city AS lodge_city, l.state AS lodge_state,
             l.logo_path AS lodge_logo_path, l.show_logo_on_receipt`;

// The stay, the property, and everything the printed receipt puts in its head.
// One query, because the document is rendered straight off this row.
async function loadBookingForReceipt(request, lodgeId, bookingId) {
  const result = await request
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('bookingId', sql.BigInt, bookingId)
    .query(`
      SELECT b.*, COALESCE((SELECT STRING_AGG(rr.room_number, ', ') WITHIN GROUP (ORDER BY brm.id)
                       FROM dbo.booking_rooms brm JOIN dbo.rooms rr ON rr.id = brm.room_id
                       WHERE brm.booking_id = b.id AND brm.status <> 'CANCELLED'), r.room_number) AS room_number, r.is_dormitory, c.name AS category_name, ${LODGE_COLUMNS},
             -- Every bed this booking holds, comma-joined in bed order — same
             -- aggregate billing.service.js uses for the printed bill.
             (SELECT STRING_AGG(all_db.bed_label, ', ') WITHIN GROUP (ORDER BY all_db.id)
              FROM (
                SELECT db.id, db.bed_label FROM dbo.dormitory_beds db WHERE db.id = b.bed_id
                UNION ALL
                SELECT bed.id, bed.bed_label FROM dbo.booking_beds bb
                JOIN dbo.dormitory_beds bed ON bed.id = bb.bed_id
                WHERE bb.booking_id = b.id
              ) all_db) AS bed_labels
      FROM dbo.bookings b
      JOIN dbo.rooms r ON r.id = b.room_id
      JOIN dbo.room_categories c ON c.id = r.category_id
      JOIN dbo.lodges l ON l.id = b.lodge_id
      WHERE b.id = @bookingId AND b.lodge_id = @lodgeId
    `);
  const booking = result.recordset[0];
  if (!booking) throw new ApiError('Booking not found.', 404);

  return booking;
}

// The function, shaped like a stay for everything below: the same total,
// advance and masthead columns under the names the receipt maths reads, plus
// the flat hall-hire rate in place of nightly bands.
async function loadEventForReceipt(request, lodgeId, eventBookingId) {
  const result = await request
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('eventId', sql.BigInt, eventBookingId)
    .query(`
      SELECT e.*, e.total_amount AS total_price,
             e.organiser_name AS guest_name, e.organiser_phone AS guest_phone,
             e.title AS event_title, v.name AS venue_name,
             e.start_at AS event_start_at, e.end_at AS event_end_at,
             (SELECT TOP 1 rate_percent FROM dbo.gst_slabs
              WHERE is_active = 1 AND supply_type = 'VENUE' ORDER BY id) AS flat_rate_percent,
             ${LODGE_COLUMNS}
      FROM dbo.event_bookings e
      JOIN dbo.event_venues v ON v.id = e.venue_id
      JOIN dbo.lodges l ON l.id = e.lodge_id
      WHERE e.id = @eventId AND e.lodge_id = @lodgeId
    `);
  const row = result.recordset[0];
  if (!row) throw new ApiError('Event booking not found.', 404);
  return { ...row, event_booking_id: row.id, flat_rate_percent: row.flat_rate_percent ?? 0 };
}

function toIsoDate(value) {
  if (value == null) return null;
  return value instanceof Date ? value.toISOString().slice(0, 10) : String(value).slice(0, 10);
}

function toIsoInstant(value) {
  if (value == null) return null;
  return value instanceof Date ? value.toISOString() : new Date(value).toISOString();
}

// The receipt as the document will print it. Deliberately the same field names
// the bill document already reads, so the two share a masthead and a money
// column rather than each inventing their own.
//
// `row` carries the receipt's own columns joined onto the stay and the lodge —
// which is why the receipt fields are read explicitly rather than spread: a
// booking and a receipt both have an `id` and a `status`, and spreading would
// let the stay quietly win.
function mapReceipt(row) {
  const amountReceived = Number(row.amount_received);
  const cgstAmount = Number(row.cgst_amount);
  const sgstAmount = Number(row.sgst_amount);
  // A live receipt states the stay at today's price, so a reprint after an edit
  // shows what the guest now owes. A void or cancelled one keeps the figures it
  // was issued with, as does a preview (which has no subject_total). The money
  // received never changes.
  const live = row.status === 'ISSUED' && row.subject_status !== 'CANCELLED' && row.subject_total != null;
  const stayTotal = live ? Math.round(Number(row.subject_total)) : Number(row.stay_total);
  const roundOff = live ? round2(stayTotal - Number(row.subject_total)) : Number(row.round_off ?? 0);
  // Services the desk put on the room bill and has not billed yet: the guest
  // owes these on top of the stay.
  const settled = row.subject_status === 'CANCELLED' || row.subject_invoiced;
  const servicesTotal = live && !settled ? Number(row.services_total ?? 0) : 0;
  return {
    id: row.id,
    bookingId: row.booking_id ?? null,
    // Against a stay or against a function. The document branches on this
    // for its register strip; nothing about the money changes.
    kind: row.event_booking_id != null ? 'EVENT' : 'STAY',
    eventBookingId: row.event_booking_id ?? null,
    eventTitle: row.event_title ?? null,
    eventType: row.event_type ?? null,
    venueName: row.venue_name ?? null,
    eventStartAt: toIsoInstant(row.event_start_at),
    eventEndAt: toIsoInstant(row.event_end_at),
    receiptNumber: row.receipt_number,
    documentType: row.document_type,
    billingSide: row.billing_side,
    // What the guest handed over, tax inside.
    amountReceived,
    cgstAmount,
    sgstAmount,
    // The rate each half was taken at — half the slab rate, because the slab is
    // split between the two. The document prints them as "CGST 6 %".
    cgstRatePercent: round2(Number(row.rate_percent) / 2),
    sgstRatePercent: round2(Number(row.rate_percent) / 2),
    // The taxable value the rates were charged on: the advance less the tax
    // inside it. Stated because a receipt voucher has to say what was taxed,
    // and because taxable × rate has to come back to the tax charged.
    taxableValue: round2(amountReceived - cgstAmount - sgstAmount),
    // The stay's total and what is left on it — see `live` above.
    stayTotal,
    // Base rate and each extra (AC, extra bed…) the stay total is made of, the
    // same lines the final bill itemises. Empty for a function.
    roomCharges: roomChargeLines(row),
    // The rounding that took the stay to the whole rupee the bill will ask
    // for. Printed as its own line so the receipt and the invoice agree on
    // the page, rather than differing by paise with nothing to explain it.
    roundOff,
    // Nothing is left for this receipt to still be owed once either the
    // subject is cancelled (the refund or the kept charge below closes the
    // question) or the stay/function has been billed for real — the final
    // tax invoice is what actually collects whatever the advance didn't
    // cover, so a receipt sitting beside an ISSUED invoice is not a debt,
    // it is a payment the bill already accounted for.
    servicesTotal,
    balanceDue: settled ? 0 : Math.max(0, round2(stayTotal + servicesTotal - amountReceived)),
    paymentMethod: row.payment_method,
    paymentReference: row.payment_reference ?? null,
    // Every way this advance was handed over. A receipt taken before split
    // payments existed reads as a single line built from the two fields above,
    // so the printed receipt has one shape to render rather than two.
    paymentLines: readPaymentLines(
      row.payment_lines,
      row.payment_method,
      row.amount_received,
      row.payment_reference
    ),
    status: row.status,
    voidReason: row.void_reason ?? null,
    voidedAt: row.voided_at ?? null,
    createdAt: row.created_at ?? null,

    // Whether the stay or function this receipt is against was later called
    // off, and how that was settled — the refund paid back or the charge
    // the house kept. Independent of `status` above: the receipt stays
    // ISSUED, because the money really was taken. Read-only, same as
    // everything else here — cancelling never writes anything onto this row.
    cancelled: row.subject_status === 'CANCELLED',
    cancelReason: row.subject_cancel_reason ?? null,
    refundAmount: row.subject_refund_amount != null ? Number(row.subject_refund_amount) : null,
    refundPaymentMethod: row.subject_refund_payment_method ?? null,
    cancellationCharge:
      row.subject_cancellation_charge != null ? Number(row.subject_cancellation_charge) : null,
    cancellationChargePaymentMethod: row.subject_cancellation_charge_payment_method ?? null,
    cancelledAt: row.subject_cancelled_at ?? null,

    // The stay this is against, for the register strip on the document.
    guestName: row.guest_name,
    guestPhone: row.guest_phone,
    // The preview reads b.*, so the OTA rule is applied here as well as in RECEIPT_SELECT.
    guestAddress: row.source === 'OTA' ? null : row.guest_address ?? null,
    // The stay's own number (SKR2610001); null on an event receipt.
    bookingNumber: row.booking_number ?? null,
    numGuests: row.num_guests ?? null,
    // child_count on a stored receipt's row, num_children on a preview built off
    // the raw booking row.
    childCount: row.child_count ?? row.num_children ?? null,
    roomNumber: row.room_number ?? null,
    // Same fields the printed bill reads (BillDocument.jsx), so the advance
    // receipt says just as plainly that this stay is a dormitory booking —
    // bedLabel null means a whole-room buyout, same as the bill.
    isDormitory: !!row.is_dormitory,
    bedLabel: row.bed_labels ?? null,
    categoryName: row.category_name ?? null,
    checkInDate: toIsoDate(row.check_in_date),
    checkOutDate: toIsoDate(row.check_out_date),

    // The masthead — same fields, same names the bill document already reads.
    gstin: row.gstin,
    isGstRegistered: !!row.is_gst_registered,
    lodgeName: row.lodge_name,
    lodgePhone: row.lodge_phone,
    lodgeAddress: row.lodge_address,
    lodgeNameMr: row.lodge_name_mr ?? null,
    lodgeAddressMr: row.lodge_address_mr ?? null,
    lodgeCity: row.lodge_city,
    lodgeState: row.lodge_state,
    lodgeLogoUrl: row.show_logo_on_receipt && row.lodge_logo_path ? `/hotel-logos/${row.lodge_logo_path}` : null,
    checkinMode: row.checkin_mode ?? null,
    checkOutTime: toClockTime(row.check_out_time),
  };
}

const RECEIPT_SELECT = `
  SELECT ar.id, ar.booking_id, ar.event_booking_id, ar.receipt_number, ar.document_type, ar.billing_side,
         ar.amount_received, ar.cgst_amount, ar.sgst_amount, ar.rate_percent, ar.stay_total, ar.round_off,
         ar.payment_method, ar.payment_reference, ar.status, ar.void_reason, ar.voided_at,
         ar.created_at,
         (SELECT pl.method, pl.amount, pl.reference
          FROM dbo.payment_lines pl
          WHERE pl.advance_receipt_id = ar.id
          ORDER BY pl.id
          FOR JSON PATH) AS payment_lines,
         COALESCE(b.guest_name, eb.organiser_name) AS guest_name,
         COALESCE(b.guest_phone, eb.organiser_phone) AS guest_phone,
         CASE WHEN ISNULL(b.source, '') <> 'OTA' THEN b.guest_address END AS guest_address,
         b.booking_number, b.num_guests, b.num_children AS child_count, b.check_in_date, b.check_out_date, b.nightly_breakdown,
         COALESCE((SELECT STRING_AGG(rr.room_number, ', ') WITHIN GROUP (ORDER BY brm.id)
                       FROM dbo.booking_rooms brm JOIN dbo.rooms rr ON rr.id = brm.room_id
                       WHERE brm.booking_id = b.id AND brm.status <> 'CANCELLED'), r.room_number) AS room_number, r.is_dormitory, c.name AS category_name,
         -- Every bed this booking holds, comma-joined in bed order — same
         -- aggregate billing.service.js uses for the printed bill. NULL (and
         -- the LEFT JOINs above making b.id NULL) on an event receipt, where
         -- there is no stay or bed at all.
         (SELECT STRING_AGG(all_db.bed_label, ', ') WITHIN GROUP (ORDER BY all_db.id)
          FROM (
            SELECT db.id, db.bed_label WHERE db.id IS NOT NULL
            UNION ALL
            SELECT bed.id, bed.bed_label FROM dbo.booking_beds bb
            JOIN dbo.dormitory_beds bed ON bed.id = bb.bed_id
            WHERE bb.booking_id = b.id
          ) all_db) AS bed_labels,
         eb.title AS event_title, eb.event_type, ev.name AS venue_name,
         eb.start_at AS event_start_at, eb.end_at AS event_end_at,
         -- Whatever happened to the stay/function this receipt was taken
         -- against, read fresh each time rather than ever written back onto
         -- the receipt itself — the receipt stays exactly what was issued.
         -- subject_-prefixed so these can never collide with ar.status or
         -- with the raw booking/event row buildReceiptPreview spreads in
         -- below (that path has its own status/cancel_reason columns, not
         -- these aliases, so it reads them all as NULL and is unaffected).
         COALESCE(b.status, eb.status) AS subject_status,
         COALESCE(b.total_price, eb.total_amount) AS subject_total,
         COALESCE(b.cancel_reason, eb.cancel_reason) AS subject_cancel_reason,
         COALESCE(b.refund_amount, eb.refund_amount) AS subject_refund_amount,
         COALESCE(b.refund_payment_method, eb.refund_payment_method) AS subject_refund_payment_method,
         COALESCE(b.cancellation_charge, eb.cancellation_charge) AS subject_cancellation_charge,
         -- event_bookings has no column of its own for this — a charge kept
         -- from an advance has no tender of its own either way, and only
         -- bookings ever collects one on the spot.
         b.cancellation_charge_payment_method AS subject_cancellation_charge_payment_method,
         COALESCE(b.cancelled_at, eb.cancelled_at) AS subject_cancelled_at,
         -- Whether the stay/function this receipt was taken against has
         -- since been billed — the final tax invoice is what actually
         -- collects whatever the advance didn't cover, so once one is
         -- ISSUED there is nothing left for this receipt to still be owed.
         -- Only one side of the OR can ever match: a receipt's booking_id
         -- and event_booking_id are never both set, so whichever one is
         -- NULL here makes that half of the join produce nothing to match.
         CASE WHEN EXISTS (
           SELECT 1 FROM dbo.invoices i
           WHERE i.status = 'ISSUED' AND (i.booking_id = b.id OR i.event_booking_id = eb.id)
         ) THEN 1 ELSE 0 END AS subject_invoiced,
         (SELECT SUM(su.line_total) FROM dbo.service_usages su
           WHERE su.booking_id = b.id AND su.lodge_id = b.lodge_id AND su.status = 'COMPLETED'
             AND su.on_room_bill = 1 AND su.invoice_id IS NULL) AS services_total,
         ${LODGE_COLUMNS}
  FROM dbo.advance_receipts ar
  -- LEFT on both parents: a receipt is against a stay or against a function.
  LEFT JOIN dbo.bookings b ON b.id = ar.booking_id
  LEFT JOIN dbo.rooms r ON r.id = b.room_id
  LEFT JOIN dbo.room_categories c ON c.id = r.category_id
  LEFT JOIN dbo.dormitory_beds db ON db.id = b.bed_id
  LEFT JOIN dbo.event_bookings eb ON eb.id = ar.event_booking_id
  LEFT JOIN dbo.event_venues ev ON ev.id = eb.venue_id
  JOIN dbo.lodges l ON l.id = ar.lodge_id
`;

async function getAdvanceReceipt(lodgeId, receiptId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('receiptId', sql.BigInt, receiptId)
    .query(`${RECEIPT_SELECT} WHERE ar.id = @receiptId AND ar.lodge_id = @lodgeId`);
  const row = result.recordset[0];
  if (!row) throw new ApiError('Receipt not found.', 404);
  return mapReceipt(row);
}

// Every receipt this property has written, newest first. The bills list shows
// these alongside invoices: an advance receipt is money taken and reported, so
// a month's takings that omitted them would understate what the property
// actually collected.
//
// Capped at the same 200 the invoice list is, and for the same reason — this
// feeds a screen, not a return.
async function listAdvanceReceipts(lodgeId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`${RECEIPT_SELECT} WHERE ar.lodge_id = @lodgeId
            ORDER BY ar.created_at DESC
            OFFSET 0 ROWS FETCH NEXT 200 ROWS ONLY`);
  return result.recordset.map(mapReceipt);
}

// Every receipt written against one booking, newest first. The booking detail
// screen shows these so the desk reprints what it already handed over instead
// of issuing a second receipt for the same money.
async function listAdvanceReceiptsForBooking(lodgeId, bookingId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('bookingId', sql.BigInt, bookingId)
    .query(`${RECEIPT_SELECT} WHERE ar.booking_id = @bookingId AND ar.lodge_id = @lodgeId
            ORDER BY ar.id DESC`);
  return result.recordset.map(mapReceipt);
}

async function listAdvanceReceiptsForEvent(lodgeId, eventBookingId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('eventId', sql.BigInt, eventBookingId)
    .query(`${RECEIPT_SELECT} WHERE ar.event_booking_id = @eventId AND ar.lodge_id = @lodgeId
            ORDER BY ar.id DESC`);
  return result.recordset.map(mapReceipt);
}

// Pure, given the booking and the slabs — so the preview and the issue path
// compute the document exactly once between them, and what gets written is
// provably what was shown.
// What the booking held before the advance this receipt is for.
//
// On the automatic path the booking's own INSERT/UPDATE has already recorded
// the money, so the row's advance_amount *includes* this amount; counting it as
// "already held" and then adding the amount again doubled every advance at the
// guard. Anything over half the stay was refused a receipt it was entitled to,
// and a stay paid in full — exactly the case a guest most wants paper for —
// was refused every time. The booking survived by design, so the failure was a
// log line and a desk with nothing to print.
function heldBefore(booking, amount, alreadyOnBooking) {
  const onRow = round2(Number(booking.advance_amount) || 0);
  return alreadyOnBooking ? Math.max(0, round2(onRow - amount)) : onRow;
}

function buildReceiptPreview(booking, slabs, input, { alreadyOnBooking = false } = {}) {
  const amount = round2(Number(input.amountReceived));
  if (!(amount > 0)) {
    throw new ApiError('An advance receipt needs an amount.', 400);
  }

  const isEvent = booking.event_booking_id != null;
  const noun = isEvent ? 'function' : 'stay';
  // Rounded to the whole rupee, because that is what the final bill will ask
  // for. The stay total printed here and the balance the guest is told to
  // bring have to be the figures the invoice lands on, or the receipt sends
  // them away expecting paise the bill will never charge. buildBreakdown
  // rounds the invoice the same way; this is that same rupee, stated early.
  const stayTotal = Math.round(Number(booking.total_price));
  const roundOff = round2(stayTotal - Number(booking.total_price));
  // Held to the stay it is against. Taking more than the stay costs is a
  // data-entry slip, and one that would print a negative balance due on a
  // document handed to a guest.
  const alreadyHeld = heldBefore(booking, amount, alreadyOnBooking);
  // The booking itself accepts an advance up to the unrounded total (₹111.11 on
  // a ₹111 bill), so the receipt must too — else a stay paid in full at booking
  // is left holding money with no receipt.
  const cap = Math.max(stayTotal, round2(Number(booking.total_price)));
  if (round2(alreadyHeld + amount) > cap) {
    throw new ApiError(
      alreadyHeld > 0
        ? `That would take the advance past the ${noun} total of ₹${stayTotal} — ₹${alreadyHeld} is already held.`
        : `An advance can’t be more than the ${noun} total of ₹${stayTotal}.`,
      400
    );
  }

  const billingSide = booking.is_gst_registered ? 'GST' : 'NON_GST';
  const ratePercent = billingSide === 'GST' ? advanceRatePercent(booking, slabs) : 0;
  const { cgstAmount, sgstAmount } =
    ratePercent > 0 ? taxOnAdvance(amount, ratePercent) : { cgstAmount: 0, sgstAmount: 0 };

  // A receipt voucher is a taxable document. Where there is no tax to state —
  // an unregistered property, or a stay banded below the nil threshold — the
  // document is a plain acknowledgement instead, and says so in its title.
  const documentType = ratePercent > 0 ? 'RECEIPT_VOUCHER' : 'ADVANCE_RECEIPT';

  return mapReceipt({
    ...booking,
    // After the spread, so the receipt's own identity wins over the booking's.
    // The number and the date are blank on purpose: both are allocated at issue
    // to keep the series gapless, and a preview that filled them in would show
    // the desk a number the receipt will not actually carry.
    id: null,
    booking_id: isEvent ? null : booking.id,
    event_booking_id: isEvent ? booking.event_booking_id : null,
    receipt_number: null,
    document_type: documentType,
    billing_side: billingSide,
    amount_received: amount,
    cgst_amount: cgstAmount,
    sgst_amount: sgstAmount,
    rate_percent: ratePercent,
    stay_total: stayTotal,
    round_off: roundOff,
    payment_method: input.paymentMethod,
    payment_reference: input.paymentReference ?? null,
    status: 'PREVIEW',
    void_reason: null,
    voided_at: null,
    created_at: null,
  });
}

// What the receipt would say, before it exists — so the desk sees the document
// it is about to hand over rather than discovering it after the number has been
// burned.
async function previewAdvanceReceipt(lodgeId, bookingId, input) {
  const pool = await getPool();
  const booking = await loadBookingForReceipt(pool.request(), lodgeId, bookingId);
  const slabs = await getGstSlabs(pool);
  return buildReceiptPreview(booking, slabs, input);
}

async function previewEventAdvanceReceipt(lodgeId, eventBookingId, input) {
  const pool = await getPool();
  const event = await loadEventForReceipt(pool.request(), lodgeId, eventBookingId);
  const slabs = await getGstSlabs(pool);
  return buildReceiptPreview(event, slabs, input);
}

// The advance series, created on first use the way the invoice series is.
// Its own run rather than sharing the bill series: an advance taken today
// and a bill cut next week must not interleave, or the tax-invoice
// numbering develops gaps an auditor will ask about. No prefix — the serial
// the owner set is the whole number (see billing/series.service.js).
//
// Atomic allocate-and-bump, never SELECT MAX()+1: two desks taking an
// advance at the same moment must not be handed the same number.
async function allocateReceiptNumber(transaction, lodgeId) {
  const seriesResult = await new sql.Request(transaction)
    .input('lodgeId', sql.BigInt, lodgeId)
    .query("SELECT id FROM dbo.invoice_series WHERE lodge_id = @lodgeId AND series_type = 'ADVANCE'");
  if (seriesResult.recordset.length === 0) {
    await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .query(`INSERT INTO dbo.invoice_series (lodge_id, series_type, prefix, next_number)
              VALUES (@lodgeId, 'ADVANCE', N'', 1)`);
  }
  const allocated = await new sql.Request(transaction)
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`
      UPDATE dbo.invoice_series
      SET next_number = next_number + 1
      OUTPUT deleted.next_number AS number, deleted.prefix AS prefix
      WHERE lodge_id = @lodgeId AND series_type = 'ADVANCE'
    `);
  const { number, prefix } = allocated.recordset[0];
  return `${prefix}${number}`;
}

async function insertReceipt(transaction, lodgeId, userId, parent, preview, paymentLines, input) {
  const receiptNumber = await allocateReceiptNumber(transaction, lodgeId);
  const inserted = await new sql.Request(transaction)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('bookingId', sql.BigInt, parent.bookingId ?? null)
    .input('eventId', sql.BigInt, parent.eventBookingId ?? null)
    .input('receiptNumber', sql.NVarChar, receiptNumber)
    .input('documentType', sql.NVarChar, preview.documentType)
    .input('billingSide', sql.NVarChar, preview.billingSide)
    .input('amountReceived', sql.Decimal(10, 2), preview.amountReceived)
    .input('cgstAmount', sql.Decimal(10, 2), preview.cgstAmount)
    .input('sgstAmount', sql.Decimal(10, 2), preview.sgstAmount)
    .input('ratePercent', sql.Decimal(5, 2), round2(preview.cgstRatePercent + preview.sgstRatePercent))
    .input('stayTotal', sql.Decimal(10, 2), preview.stayTotal)
    .input('roundOff', sql.Decimal(10, 2), preview.roundOff)
    // The receipt's own summary of its lines — the column is NOT NULL, so a
    // split still has to name one, and the first tender is the honest choice.
    .input('paymentMethod', sql.NVarChar, paymentLines[0]?.method ?? input.paymentMethod)
    .input('paymentReference', sql.NVarChar, input.paymentReference ?? null)
    .input('createdBy', sql.BigInt, userId ?? null)
    .query(`
      INSERT INTO dbo.advance_receipts
        (lodge_id, booking_id, event_booking_id, receipt_number, document_type, billing_side, amount_received,
         cgst_amount, sgst_amount, rate_percent, stay_total, round_off, payment_method, payment_reference,
         created_by)
      OUTPUT inserted.id
      VALUES
        (@lodgeId, @bookingId, @eventId, @receiptNumber, @documentType, @billingSide, @amountReceived,
         @cgstAmount, @sgstAmount, @ratePercent, @stayTotal, @roundOff, @paymentMethod, @paymentReference,
         @createdBy)
    `);
  const receiptId = inserted.recordset[0].id;
  await insertPaymentLines(transaction, lodgeId, { advanceReceiptId: receiptId }, paymentLines);
  return receiptId;
}

// Writes the receipt and burns a number for it in one transaction — the number
// and the row commit together or neither does, which is what keeps the series
// gapless.
// `alreadyOnBooking` is for the receipt that is raised automatically the
// moment an advance is taken, rather than from the billing screen afterwards.
// In that case the booking's own INSERT/UPDATE has already recorded the money,
// so adding it again here would double every advance the property ever takes —
// the update below accumulates rather than replaces, deliberately, because a
// second instalment is more money in and not a correction of the first.
async function issueAdvanceReceipt(lodgeId, userId, bookingId, input, { alreadyOnBooking = false } = {}) {
  const pool = await getPool();
  const slabs = await getGstSlabs(pool);

  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  try {
    const booking = await loadBookingForReceipt(new sql.Request(transaction), lodgeId, bookingId);
    // Nothing to acknowledge on a stay that was called off: the receipt would
    // state a balance due against a booking that no longer stands.
    if (booking.status === 'CANCELLED') {
      throw new ApiError('This booking was cancelled — no advance receipt can be issued against it.', 409);
    }

    const preview = buildReceiptPreview(booking, slabs, input, { alreadyOnBooking });

    // However the request described its payment, this is the list to store.
    const paymentLines = paymentLinesOf(input, preview.amountReceived);
    const isSplit = paymentLines.length > 1;
    // What the booking held before this receipt — net of this amount on the
    // automatic path, where the row already carries it.
    const heldBeforeThis = heldBefore(booking, preview.amountReceived, alreadyOnBooking);

    // The advance is money the property is now holding, so the booking has to
    // carry it too — that is the figure the final bill reads as "Less Advance",
    // and a receipt whose amount the bill never sees would hand the guest a
    // document for money the checkout desk then asks for again.
    //
    // Added to rather than replaced: a second instalment is more money in, not
    // a correction of the first.
    await new sql.Request(transaction)
      .input('bookingId', sql.BigInt, bookingId)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('amount', sql.Decimal(10, 2), preview.amountReceived)
      // NULL when this is a split landing on a booking that already held an
      // advance — and the COALESCE below then leaves the column alone.
      //
      // This is load-bearing, and the reason is not obvious. The collections
      // report attributes advance money by reading bookings.advance_amount and
      // apportioning it across this booking's payment lines, giving whatever is
      // left over to advance_payment_method. That remainder is money taken
      // before payment lines existed, and this column is the only record of how
      // it arrived. Overwriting it here would reattribute that older money to a
      // method it never used — and because the report dates advances by
      // bookings.created_at, it would do so inside a month somebody has already
      // reconciled.
      //
      // A split on a booking with nothing held before has no such remainder, so
      // the first line is a safe summary there.
      .input('method', sql.NVarChar, isSplit && heldBeforeThis > 0 ? null : paymentLines[0]?.method ?? null)
      .input('reference', sql.NVarChar, paymentLines[0]?.reference ?? null)
      .query(`
        UPDATE dbo.bookings
        SET ${alreadyOnBooking ? '' : 'advance_amount = ISNULL(advance_amount, 0) + @amount,'}
            advance_payment_method = COALESCE(@method, advance_payment_method),
            advance_reference = COALESCE(@reference, advance_reference)
        WHERE id = @bookingId AND lodge_id = @lodgeId
      `);

    const receiptId = await insertReceipt(transaction, lodgeId, userId, { bookingId }, preview, paymentLines, input);

    await transaction.commit();
    return getAdvanceReceipt(lodgeId, receiptId);
  } catch (err) {
    await transaction.rollback();
    throw err;
  }
}

// What the organiser is told once an advance is in. A draft this money just
// confirmed gets the booking confirmation (addAdvance flips the status itself,
// so confirmEventBooking never runs), and the receipt follows when the property
// sends receipts automatically. Best-effort: the money is already recorded.
// Required lazily: both modules lead back to this one.
async function announceEventAdvance(lodgeId, eventBookingId, receiptId, justConfirmed) {
  try {
    if (justConfirmed) {
      const event = await eventsService.getEventBooking(lodgeId, eventBookingId);
      await require('../notifications/eventConfirmation').notifyEventBooked(lodgeId, event);
    }
    if ((await require('../../config/lodgeSettings').getSettings(lodgeId)).waAutoReceipt) {
      await require('./receiptShare.service').sendReceiptAuto(lodgeId, receiptId);
    }
  } catch (err) {
    logger.warn({ err, lodgeId, eventBookingId }, 'Could not send the event advance messages');
  }
}

// The same document against a function. Money in is what confirms a booking
// that was only held or enquired about, so the status moves with the receipt
// — see eventsService.addAdvance.
async function issueEventAdvanceReceipt(lodgeId, userId, eventBookingId, input) {
  const pool = await getPool();
  const slabs = await getGstSlabs(pool);

  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  try {
    const event = await loadEventForReceipt(new sql.Request(transaction), lodgeId, eventBookingId);
    if (event.status === 'CANCELLED') {
      throw new ApiError('This function was cancelled — no advance receipt can be issued against it.', 409);
    }
    if (event.status === 'SETTLED') {
      throw new ApiError('This function has already been billed — nothing more is due on it.', 409);
    }

    const preview = buildReceiptPreview(event, slabs, input);
    const paymentLines = paymentLinesOf(input, preview.amountReceived);

    await eventsService.addAdvance(
      transaction,
      lodgeId,
      eventBookingId,
      preview.amountReceived,
      paymentLines.length > 1 ? null : paymentLines[0]?.method ?? null,
      paymentLines[0]?.reference ?? null
    );

    const receiptId = await insertReceipt(transaction, lodgeId, userId, { eventBookingId }, preview, paymentLines, input);

    await transaction.commit();
    void announceEventAdvance(lodgeId, eventBookingId, receiptId, event.status === 'DRAFT');
    return getAdvanceReceipt(lodgeId, receiptId);
  } catch (err) {
    await transaction.rollback();
    throw err;
  }
}

// Voided in place, never deleted — an issued money document that vanishes is a
// gap in the series nobody can account for. The advance comes back off the
// booking with it, so the checkout desk asks for the full amount again.
async function voidAdvanceReceipt(lodgeId, receiptId, reason) {
  const pool = await getPool();
  const dated = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('receiptId', sql.BigInt, receiptId)
    .query('SELECT created_at AS receipt_created_at FROM dbo.advance_receipts WHERE id = @receiptId AND lodge_id = @lodgeId');
  if (dated.recordset[0]?.receipt_created_at) await books.assertOpen(lodgeId, dated.recordset[0].receipt_created_at);
  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  try {
    const result = await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('receiptId', sql.BigInt, receiptId)
      .input('reason', sql.NVarChar, reason)
      .query(`
        UPDATE dbo.advance_receipts
        SET status = 'VOID', void_reason = @reason, voided_at = SYSDATETIMEOFFSET()
        OUTPUT inserted.booking_id AS bookingId, inserted.event_booking_id AS eventBookingId,
               inserted.amount_received AS amountReceived
        WHERE id = @receiptId AND lodge_id = @lodgeId AND status = 'ISSUED'
      `);
    if (result.recordset.length === 0) {
      throw new ApiError('Receipt not found or already void.', 409);
    }
    const { bookingId, eventBookingId, amountReceived } = result.recordset[0];

    if (eventBookingId != null) {
      await eventsService.subtractAdvance(transaction, lodgeId, eventBookingId, amountReceived);
    } else {
      // Floored at zero rather than allowed to go negative: the booking's advance
      // may have been corrected by hand since, and a negative advance would print
      // on the final bill as money owed *to* the guest.
      await new sql.Request(transaction)
        .input('bookingId', sql.BigInt, bookingId)
        .input('lodgeId', sql.BigInt, lodgeId)
        .input('amount', sql.Decimal(10, 2), amountReceived)
        .query(`
          UPDATE dbo.bookings
          SET advance_amount =
                CASE WHEN ISNULL(advance_amount, 0) - @amount > 0
                     THEN ISNULL(advance_amount, 0) - @amount
                     ELSE NULL END
          WHERE id = @bookingId AND lodge_id = @lodgeId
        `);
    }

    await transaction.commit();
  } catch (err) {
    await transaction.rollback();
    throw err;
  }

  return getAdvanceReceipt(lodgeId, receiptId);
}

// A stay can hold an advance with no receipt behind it (taken before receipts
// were automatic, or refused at the time). This raises the receipt for the money
// already on the booking, without adding it again. Only when no live receipt
// covers it — a second one would be a duplicate for the same money.
async function issueReceiptForHeldAdvance(lodgeId, userId, bookingId) {
  const pool = await getPool();
  const booking = await loadBookingForReceipt(pool.request(), lodgeId, bookingId);
  const held = round2(Number(booking.advance_amount) || 0);
  if (!(held > 0)) throw new ApiError('No advance is held against this stay.', 409);
  const live = (await listAdvanceReceiptsForBooking(lodgeId, bookingId)).filter((r) => r.status !== 'VOID');
  if (live.length > 0) throw new ApiError('This advance already has a receipt.', 409);
  return issueAdvanceReceipt(
    lodgeId,
    userId,
    bookingId,
    {
      amountReceived: held,
      paymentMethod: booking.advance_payment_method || 'CASH',
      paymentReference: booking.advance_reference ?? undefined,
    },
    { alreadyOnBooking: true }
  );
}

module.exports = {
  mapReceipt,
  issueReceiptForHeldAdvance,
  previewAdvanceReceipt,
  issueAdvanceReceipt,
  previewEventAdvanceReceipt,
  issueEventAdvanceReceipt,
  getAdvanceReceipt,
  listAdvanceReceipts,
  listAdvanceReceiptsForBooking,
  listAdvanceReceiptsForEvent,
  voidAdvanceReceipt,
};
