const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { getPool, sql } = require('../../config/connection');
const { logger } = require('../../config/logger');
const { ApiError } = require('../../middleware/errorHandler');
const { UPLOAD_DIR } = require('../../middleware/billShareUpload');
const whatsapp = require('../../config/whatsapp');
const { publicBaseUrl } = require('../../config/publicBaseUrl');

// Handing a bill to a guest on WhatsApp, from the server rather than from the
// desk's own phone.
//
// The screen used to do this by downloading the PDF and opening wa.me with a
// message typed into it: the desk then attached the file by hand, in WhatsApp,
// having switched apps. Every step after the download was the operator's to
// remember, and nothing came back to say the guest had been sent anything. So
// "was this bill sent?" had no answer but asking whoever was on the counter.
//
// This route answers it. The browser posts the PDF it has already built, the
// file is stored under a random token, and an approved template goes out
// carrying the link to it. What comes back is the provider's verdict, which is
// what the screen reports.
//
// The honest limit of that verdict, and it is worth being plain about it: the
// provider accepting a message is not the guest reading it. SMSala reports
// acceptance, not delivery to the handset, so a send recorded here as SENT is
// "handed to the provider" — not "seen". Nothing in this file claims more.

// The stay template's seven variables, in order:
//
//   {{1}} name (guest)     {{5}} checkin_date
//   {{2}} hotel_name       {{6}} checkout_date
//   {{3}} booking_id       {{7}} link to the PDF
//   {{4}} amt
//
// "Dear {{1}}, [hotel_name] {{2}}, Thank you for staying with us! Your bill
//  for Booking No. {{3}} is ready. Total Amount: {{4}} / Stay: {{5}} to {{6}}
//  / View / Download Bill: {{7}}"
//
// An event booking's final bill gets its own template (EVENT_BILL_TEMPLATE_ID)
// rather than this one — venue and a single event date, not a check-in/
// check-out pair, same reasoning as the booking-confirmation split. Its own
// seven variables, in order, are built by buildEventBillSample below:
//
//   {{1}} name (organiser) {{5}} event_date
//   {{2}} hotel_name       {{6}} total_amount
//   {{3}} bill_no          {{7}} link to the PDF
//   {{4}} venue
//
// shareInvoiceOnWhatsApp picks between the two by what loadInvoice found on
// the invoice — an event_booking_id or a booking_id — not by anything the
// desk chooses on screen; the same "Share on WhatsApp" press works either way.
const BILL_CAMPAIGN = 'bill_share';
const EVENT_BILL_CAMPAIGN = 'event_bill_share';

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const IST_OFFSET_MS = 5.5 * 60 * 60 * 1000;

// A DATE column arrives from mssql as a Date at UTC midnight; the schemas
// hand over 'YYYY-MM-DD'. Either way the calendar date is the UTC fields —
// same convention as bookingConfirmation.js, kept in step with it.
function dateParts(value) {
  if (typeof value === 'string') {
    const [y, m, d] = value.slice(0, 10).split('-').map(Number);
    return { y, m, d };
  }
  return { y: value.getUTCFullYear(), m: value.getUTCMonth() + 1, d: value.getUTCDate() };
}

function formatDate(parts) {
  return `${parts.d} ${MONTHS[parts.m - 1]} ${parts.y}`;
}

// An instant, said in IST — every property on this system is in India, and a
// function's stay date must read as the IST calendar day, not the server's.
function formatInstantIST(value) {
  const shifted = new Date(new Date(value).getTime() + IST_OFFSET_MS);
  return formatDate({ y: shifted.getUTCFullYear(), m: shifted.getUTCMonth() + 1, d: shifted.getUTCDate() });
}

// A room bill has DATE columns; a function's bill has no stay dates of its
// own, so the event's start/end instants stand in for check-in/check-out.
function stayDates(invoice) {
  if (invoice.check_in_date && invoice.check_out_date) {
    return { checkIn: formatDate(dateParts(invoice.check_in_date)), checkOut: formatDate(dateParts(invoice.check_out_date)) };
  }
  if (invoice.event_start_at && invoice.event_end_at) {
    return { checkIn: formatInstantIST(invoice.event_start_at), checkOut: formatInstantIST(invoice.event_end_at) };
  }
  return { checkIn: '-', checkOut: '-' };
}

// How long a shared bill stays reachable. A guest who is sent a bill should be
// able to open it again a week later from the same chat; past that the link is
// a document sitting on the internet behind nothing but a token that has
// already served its purpose.
const LINK_TTL_DAYS = 30;

// The link the guest taps — see config/publicBaseUrl.js for why it's
// configured rather than derived from the request. Shared with
// feedbackRequests.service.js now, so there's exactly one PUBLIC_BASE_URL
// check in the codebase, not one per feature that needs a guest-facing link.

// The provider packs template variables into one comma-separated string, so a
// comma inside a value shifts every later variable along by one — the amount
// landing in the property-name slot. Same rule, and the same fix, as the
// booking confirmation: commas become a dash, and an empty value becomes a
// dash because the provider rejects a blank variable outright.
function clean(value) {
  const text = String(value ?? '')
    .replace(/\s+/g, ' ')
    .replace(/\s*,\s*/g, ' - ')
    .trim();
  return text || '-';
}

// ₹1,23,456.00 has commas in it and would break the packing above, so the
// amount goes out in plain digits with the rupee word spelled out. A guest
// reading "Rs 12500.00" is in no doubt; a guest reading a bill whose property
// name is "00" because the thousands separator shifted it is.
function amountForTemplate(value) {
  return `Rs ${Number(value ?? 0).toFixed(2)}`;
}

function buildBillSample(invoice, link) {
  const dates = stayDates(invoice);
  return [
    clean(invoice.guest_name || 'Guest'),
    clean(invoice.lodge_name),
    clean(invoice.booking_number || invoice.invoice_number),
    clean(amountForTemplate(invoice.total_amount)),
    clean(dates.checkIn),
    clean(dates.checkOut),
    // Not cleaned: a URL has no commas and clean() would mangle one that did.
    link,
  ].join(',');
}

// An invoice is for an event rather than a room stay when loadInvoice found
// an event_booking_id behind it — event_start_at is only ever populated by
// that LEFT JOIN, never by the room-stay one.
function isEventInvoice(invoice) {
  return invoice.event_start_at != null;
}

// The same seven slots as buildBillSample, in the event template's own
// order — venue and a single event date rather than a check-in/check-out
// pair. See the header comment above for the full variable list.
function buildEventBillSample(invoice, link) {
  return [
    clean(invoice.guest_name || 'Guest'),
    clean(invoice.lodge_name),
    clean(invoice.invoice_number),
    clean(invoice.venue_name),
    clean(formatInstantIST(invoice.event_start_at)),
    clean(amountForTemplate(invoice.total_amount)),
    link,
  ].join(',');
}

// Meta's hotel_bill / event_bill. Both print the rupee sign themselves, so the
// amount is digits only.
function billMeta(invoice, link) {
  const shared = {
    customer_name: invoice.guest_name || 'Guest',
    total_amount: Number(invoice.total_amount ?? 0).toFixed(2),
    bill_link: link,
  };
  if (isEventInvoice(invoice)) {
    return {
      name: 'event_bill',
      params: {
        ...shared,
        business_name: invoice.lodge_name,
        bill_number: invoice.invoice_number,
        event_venue: invoice.venue_name,
        event_date: formatInstantIST(invoice.event_start_at),
      },
    };
  }
  const dates = stayDates(invoice);
  return {
    name: 'hotel_bill',
    params: {
      ...shared,
      hotel_name: invoice.lodge_name,
      booking_number: invoice.booking_number || invoice.invoice_number,
      checkin_date: dates.checkIn,
      checkout_date: dates.checkOut,
    },
  };
}

// The bill being shared, with only the fields the message needs. Read back
// rather than trusted from the request: what the guest is told the bill says
// must be what the database says it says.
async function loadInvoice(lodgeId, invoiceId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('invoiceId', sql.BigInt, invoiceId)
    .query(`
      SELECT i.id, i.invoice_number, i.total_amount, i.status,
             -- A counter food bill has neither a booking nor an event behind
             -- it, only the name/phone the desk typed onto the invoice
             -- itself — same fallback order as billing.service.js's own
             -- mapper, so this agrees with what the bills list shows.
             COALESCE(b.guest_name, eb.organiser_name, i.customer_name) AS guest_name,
             COALESCE(b.guest_phone, eb.organiser_phone, i.customer_phone) AS guest_phone,
             l.name AS lodge_name,
             b.check_in_date, b.check_out_date, b.booking_number,
             eb.start_at AS event_start_at, eb.end_at AS event_end_at,
             v.name AS venue_name
      FROM dbo.invoices i
      -- LEFT on both, as everywhere else: a restaurant bill has no stay and a
      -- function's bill has no room.
      LEFT JOIN dbo.bookings b ON b.id = i.booking_id
      LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
      LEFT JOIN dbo.event_venues v ON v.id = eb.venue_id
      JOIN dbo.lodges l ON l.id = i.lodge_id
      WHERE i.id = @invoiceId AND i.lodge_id = @lodgeId
    `);
  const row = result.recordset[0];
  if (!row) throw new ApiError('Bill not found.', 404);
  return row;
}

async function recordShare({ lodgeId, invoiceId, token, filename, phone, channel, status, error, campaignId, userId }) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('invoiceId', sql.BigInt, invoiceId)
    .input('token', sql.NVarChar(64), token)
    .input('filename', sql.NVarChar(120), filename)
    .input('phone', sql.NVarChar(20), phone)
    .input('channel', sql.NVarChar(20), channel)
    .input('status', sql.NVarChar(20), status)
    // Truncated to the column: a provider that answers with a wall of text
    // must not fail the insert that is recording its own failure.
    .input('error', sql.NVarChar(400), error ? String(error).slice(0, 400) : null)
    .input('campaignId', sql.NVarChar(100), campaignId ? String(campaignId).slice(0, 100) : null)
    .input('sentBy', sql.BigInt, userId ?? null)
    .query(`
      INSERT INTO dbo.bill_shares
        (lodge_id, invoice_id, token, filename, phone, channel, status, error, campaign_id, sent_by)
      OUTPUT INSERTED.id, INSERTED.created_at
      VALUES
        (@lodgeId, @invoiceId, @token, @filename, @phone, @channel, @status, @error, @campaignId, @sentBy)
    `);
  return result.recordset[0];
}

// Best-effort cleanup of a file whose send never happened. The row is what
// makes a file reachable, so a file with no row is unreachable either way —
// this only stops the disk filling with them.
function discard(filename) {
  if (!filename) return;
  fs.unlink(path.join(UPLOAD_DIR, filename), () => {});
}

// Sends the uploaded bill to the guest and reports what the provider said.
//
// Throws, unlike the booking confirmation, and the difference is deliberate: a
// confirmation rides along with a booking that has already succeeded and must
// not fail it, whereas this IS the action the desk asked for. Someone standing
// at the counter having pressed "WhatsApp" needs to be told it did not go, in
// the words the provider used, while the guest is still in front of them.
async function shareInvoiceOnWhatsApp(lodgeId, userId, invoiceId, { file, phone }) {
  if (!file) throw new ApiError('The bill PDF is missing.', 400);

  try {
    const invoice = await loadInvoice(lodgeId, invoiceId);
    // A voided bill is not a bill. Sending one would put a document the
    // property has cancelled into a guest's hands with nothing marking it.
    if (invoice.status !== 'ISSUED') {
      throw new ApiError('This bill has been voided and cannot be shared.', 400);
    }

    // Which template this invoice goes out under is decided here, from the
    // invoice itself — the desk presses the same "Share on WhatsApp" button
    // either way. Checked only now, not before loadInvoice, because which of
    // the two templates even applies isn't known until the invoice is read.
    const isEvent = isEventInvoice(invoice);
    const templateConfigured = isEvent ? whatsapp.isEventBillTemplateConfigured() : whatsapp.isBillTemplateConfigured();
    if (!templateConfigured) {
      throw new ApiError('WhatsApp sending is not set up for this property yet.', 503);
    }

    // The number the desk typed wins over the one on file — a guest asking for
    // the bill on a different phone is the ordinary case, not an exception.
    const target = whatsapp.normalisePhone(phone || invoice.guest_phone);
    if (!target) {
      throw new ApiError('No WhatsApp number for this guest. Enter one to send the bill.', 400);
    }

    // The token is generated here rather than taken from the filename so the
    // two are independent: knowing one tells you nothing about the other.
    const token = crypto.randomUUID().replace(/-/g, '');
    // /public is where the guest-facing router is mounted (app.js), and the
    // path has to be the real one: this link is what goes out to the guest, and
    // a 404 in a WhatsApp message is not something the desk can correct after
    // the fact.
    const link = `${publicBaseUrl()}/public/bills/${token}`;

    // The row is written before the send, so a bill that goes out is always
    // reachable at the link it was sent with. Writing it after would leave a
    // window where the guest taps a link the database has never heard of.
    const sample = isEvent ? buildEventBillSample(invoice, link) : buildBillSample(invoice, link);
    const templateId = isEvent ? whatsapp.EVENT_BILL_TEMPLATE_ID : whatsapp.BILL_TEMPLATE_ID;
    const campaign = isEvent ? EVENT_BILL_CAMPAIGN : BILL_CAMPAIGN;

    let sent;
    try {
      sent = await whatsapp.sendTemplateMessage(target, templateId, sample, campaign, billMeta(invoice, link));
    } catch (err) {
      // Recorded as an attempt, not swallowed. The desk is told, and the log
      // and the table both keep the provider's reason.
      await recordShare({
        lodgeId,
        invoiceId,
        token,
        filename: file.filename,
        phone: target,
        channel: 'WHATSAPP',
        status: 'FAILED',
        error: err.message,
        campaignId: null,
        userId,
      });
      logger.warn({ lodgeId, invoiceId, phone: target, err }, 'Bill could not be sent on WhatsApp');
      throw new ApiError(err.message || 'WhatsApp could not send the bill.', 502);
    }

    const row = await recordShare({
      lodgeId,
      invoiceId,
      token,
      filename: file.filename,
      phone: target,
      channel: 'WHATSAPP',
      status: 'SENT',
      error: null,
      campaignId: sent.campaignId,
      userId,
    });

    logger.info(
      { lodgeId, invoiceId, phone: target, campaignId: sent.campaignId },
      'Bill sent to guest on WhatsApp'
    );

    return {
      status: 'sent',
      // Echoed back so the screen can say which number it went to. A desk that
      // sent a bill to the wrong guest finds out here, not next week.
      phone: target,
      invoiceNumber: invoice.invoice_number,
      sentAt: row.created_at,
    };
  } catch (err) {
    // Anything that stopped the send leaves a file nobody can reach.
    discard(file.filename);
    throw err;
  }
}

// The guest's end of the link. No authentication — the token is the whole of
// the credential, which is why it is random and long, never reused, and never
// derived from anything about the bill.
async function readSharedBill(token) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('token', sql.NVarChar(64), token)
    .query(`
      SELECT s.filename, s.created_at, i.invoice_number, l.name AS lodge_name
      FROM dbo.bill_shares s
      JOIN dbo.invoices i ON i.id = s.invoice_id
      JOIN dbo.lodges l ON l.id = i.lodge_id
      -- A bill voided after it was sent stops being downloadable. The guest is
      -- holding a document the property has cancelled, and continuing to serve
      -- it is how a cancelled bill ends up being presented as a valid one.
      WHERE s.token = @token AND s.status = 'SENT' AND i.status = 'ISSUED'
    `);
  const row = result.recordset[0];
  // One message for "no such token", "voided" and "expired" alike. Telling
  // them apart would confirm to anyone guessing tokens which guesses were
  // close, and none of the three is actionable by the guest anyway.
  if (!row) throw new ApiError('This bill link is no longer available.', 404);

  const age = Date.now() - new Date(row.created_at).getTime();
  if (age > LINK_TTL_DAYS * 24 * 60 * 60 * 1000) {
    throw new ApiError('This bill link is no longer available.', 404);
  }

  const filePath = path.join(UPLOAD_DIR, row.filename);
  // path.basename first: the filename comes from our own storage, but joining
  // an unchecked value onto a directory is the shape of a traversal bug and it
  // costs nothing to close it here rather than trust the whole write path.
  if (path.dirname(filePath) !== UPLOAD_DIR || !fs.existsSync(filePath)) {
    throw new ApiError('This bill link is no longer available.', 404);
  }

  return { filePath, invoiceNumber: row.invoice_number, lodgeName: row.lodge_name };
}

// What has been sent for one bill, newest first. The billing screen shows it
// so the desk can see a bill has already gone out and to which number, instead
// of sending it a second time because nobody could remember.
async function listShares(lodgeId, invoiceId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('invoiceId', sql.BigInt, invoiceId)
    .query(`
      SELECT id, phone, channel, status, error, created_at
      FROM dbo.bill_shares
      WHERE lodge_id = @lodgeId AND invoice_id = @invoiceId
      ORDER BY id DESC
    `);
  return result.recordset.map((row) => ({
    id: Number(row.id),
    phone: row.phone,
    channel: row.channel,
    status: row.status,
    error: row.error,
    sentAt: row.created_at,
  }));
}

// Whether the screen should offer WhatsApp at all. True if either the stay
// or the event bill template is approved — which one a given invoice
// actually needs isn't known until it's read, so this reports the general
// capability, not a per-invoice answer. Two separate reasons it might not
// work, and the desk can act on neither, so this reports only that it is
// unavailable — the operator reads the log or the env for why.
function whatsAppAvailable() {
  return (
    (whatsapp.isBillTemplateConfigured() || whatsapp.isEventBillTemplateConfigured()) &&
    Boolean((process.env.PUBLIC_BASE_URL || '').trim())
  );
}

module.exports = {
  shareInvoiceOnWhatsApp,
  readSharedBill,
  listShares,
  whatsAppAvailable,
  buildBillSample,
  buildEventBillSample,
  billMeta,
  isEventInvoice,
  clean,
  amountForTemplate,
  LINK_TTL_DAYS,
};
