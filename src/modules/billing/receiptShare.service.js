const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const sharp = require('sharp');
const { getPool, sql } = require('../../config/connection');
const { logger } = require('../../config/logger');
const { ApiError } = require('../../middleware/errorHandler');
const { UPLOAD_DIR } = require('../../middleware/receiptShareUpload');
const whatsapp = require('../../config/whatsapp');
const { publicBaseUrl } = require('../../config/publicBaseUrl');
const advanceReceiptsService = require('./advanceReceipts.service');
const { renderReceiptPdf } = require('./receiptPdf.service');

// Handing an advance receipt to a guest on WhatsApp, from the server rather
// than from the desk's own phone. Same shape as billShare.service.js, and the
// same reasoning applies throughout — this file mirrors it deliberately
// rather than trying to generalise the two into one, because a receipt is not
// a bill: different template, different table, different guard on being
// voided later.

// The template's six variables, in order:
//
//   {{1}} name (guest)     {{4}} amt
//   {{2}} hotel_name       {{5}} payment_method
//   {{3}} receipt_number   {{6}} link to the PDF
//
// "Dear {{1}}, Thank you for choosing {{2}}! We've received your advance
//  payment. Receipt No: {{3}} / Amount: ₹{{4}} / Paid via: {{5}} / View /
//  Download Receipt: {{6}}. Thank you for choosing us!"
//
// Generic by design, unlike the bill template: no room number, no check-in/
// check-out, no venue — so one approved template covers an advance against
// either a room stay or an event booking, and loadReceipt below already
// reads whichever of the two a given receipt belongs to.
const RECEIPT_CAMPAIGN = 'receipt_share';

// Same TTL as a shared bill — a guest reopening a receipt from the same chat
// a few weeks later is the ordinary case this window is sized for.
const LINK_TTL_DAYS = 30;

// Same packing rule as billShare.service.js: the provider joins a template's
// variables with commas, so a comma inside a value shifts every later one
// along, and a blank variable is rejected outright.
function clean(value) {
  const text = String(value ?? '')
    .replace(/\s+/g, ' ')
    .replace(/\s*,\s*/g, ' - ')
    .trim();
  return text || '-';
}

function amountForTemplate(value) {
  return `Rs ${Number(value ?? 0).toFixed(2)}`;
}

const PAYMENT_METHOD_LABEL = { CASH: 'Cash', UPI: 'UPI', CARD: 'Card' };

function buildReceiptSample(receipt, link) {
  return [
    clean(receipt.guest_name || 'Guest'),
    clean(receipt.lodge_name),
    clean(receipt.receipt_number),
    // The template already prints the ₹ sign ("Amount: ₹{{4}}"), so digits only.
    clean(Number(receipt.amount_received ?? 0).toFixed(2)),
    clean(PAYMENT_METHOD_LABEL[receipt.payment_method] || receipt.payment_method),
    // Not cleaned: a URL has no commas and clean() would mangle one that did.
    link,
  ].join(',');
}

// Meta has separate templates for a stay's advance and a function's. The values
// are those of the SMSala sample (none can hold a comma, nor can the link).
function receiptMeta(receipt, link) {
  const [customer_name, lodgeName, receipt_number, amount_paid, payment_method, receipt_link] =
    buildReceiptSample(receipt, link).split(',');
  const params = { customer_name, receipt_number, amount_paid, payment_method, receipt_link };
  return receipt.event_booking_id
    ? { name: 'event_adv_bill', params: { ...params, business_name: lodgeName } }
    : { name: 'hotel_adv_receipt', params: { ...params, hotel_name: lodgeName } };
}

// The receipt being shared, with only the fields the message needs. Read back
// rather than trusted from the request, same as a shared bill.
async function loadReceipt(lodgeId, receiptId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('receiptId', sql.BigInt, receiptId)
    .query(`
      SELECT ar.id, ar.receipt_number, ar.amount_received, ar.payment_method, ar.status, ar.event_booking_id,
             COALESCE(b.guest_name, eb.organiser_name) AS guest_name,
             COALESCE(b.guest_phone, eb.organiser_phone) AS guest_phone,
             l.name AS lodge_name
      FROM dbo.advance_receipts ar
      LEFT JOIN dbo.bookings b ON b.id = ar.booking_id
      LEFT JOIN dbo.event_bookings eb ON eb.id = ar.event_booking_id
      JOIN dbo.lodges l ON l.id = ar.lodge_id
      WHERE ar.id = @receiptId AND ar.lodge_id = @lodgeId
    `);
  const row = result.recordset[0];
  if (!row) throw new ApiError('Receipt not found.', 404);
  return row;
}

async function recordShare({ lodgeId, receiptId, token, filename, phone, channel, status, error, campaignId, userId }) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('receiptId', sql.BigInt, receiptId)
    .input('token', sql.NVarChar(64), token)
    .input('filename', sql.NVarChar(120), filename)
    .input('phone', sql.NVarChar(20), phone)
    .input('channel', sql.NVarChar(20), channel)
    .input('status', sql.NVarChar(20), status)
    .input('error', sql.NVarChar(400), error ? String(error).slice(0, 400) : null)
    .input('campaignId', sql.NVarChar(100), campaignId ? String(campaignId).slice(0, 100) : null)
    .input('sentBy', sql.BigInt, userId ?? null)
    .query(`
      INSERT INTO dbo.receipt_shares
        (lodge_id, receipt_id, token, filename, phone, channel, status, error, campaign_id, sent_by)
      OUTPUT INSERTED.id, INSERTED.created_at
      VALUES
        (@lodgeId, @receiptId, @token, @filename, @phone, @channel, @status, @error, @campaignId, @sentBy)
    `);
  return result.recordset[0];
}

function discard(filename) {
  if (!filename) return;
  fs.unlink(path.join(UPLOAD_DIR, filename), () => {});
}

// Sends the uploaded receipt to the guest and reports what the provider said.
// Throws, same as shareInvoiceOnWhatsApp and for the same reason: this is the
// action the desk asked for, not a message riding along with something else.
async function shareReceiptOnWhatsApp(lodgeId, userId, receiptId, { file, phone }) {
  if (!file) throw new ApiError('The receipt PDF is missing.', 400);

  try {
    if (!whatsapp.isReceiptTemplateConfigured()) {
      throw new ApiError('WhatsApp sending is not set up for this property yet.', 503);
    }

    const receipt = await loadReceipt(lodgeId, receiptId);
    // A voided receipt is not a receipt. Sending one would put a document the
    // property has cancelled into a guest's hands with nothing marking it.
    if (receipt.status !== 'ISSUED') {
      throw new ApiError('This receipt has been voided and cannot be shared.', 400);
    }

    const target = whatsapp.normalisePhone(phone || receipt.guest_phone);
    if (!target) {
      throw new ApiError('No WhatsApp number for this guest. Enter one to send the receipt.', 400);
    }

    const token = crypto.randomUUID().replace(/-/g, '');
    const link = `${publicBaseUrl()}/public/receipts/${token}`;

    const sample = buildReceiptSample(receipt, link);

    let sent;
    try {
      sent = await whatsapp.sendTemplateMessage(
        target,
        whatsapp.RECEIPT_TEMPLATE_ID,
        sample,
        RECEIPT_CAMPAIGN,
        receiptMeta(receipt, link)
      );
    } catch (err) {
      await recordShare({
        lodgeId,
        receiptId,
        token,
        filename: file.filename,
        phone: target,
        channel: 'WHATSAPP',
        status: 'FAILED',
        error: err.message,
        campaignId: null,
        userId,
      });
      logger.warn({ lodgeId, receiptId, phone: target, err }, 'Receipt could not be sent on WhatsApp');
      throw new ApiError(err.message || 'WhatsApp could not send the receipt.', 502);
    }

    const row = await recordShare({
      lodgeId,
      receiptId,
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
      { lodgeId, receiptId, phone: target, campaignId: sent.campaignId },
      'Receipt sent to guest on WhatsApp'
    );

    return {
      status: 'sent',
      phone: target,
      receiptNumber: receipt.receipt_number,
      sentAt: row.created_at,
    };
  } catch (err) {
    discard(file.filename);
    throw err;
  }
}

// A receipt link generated here, rather than by the desk uploading a PDF
// through shareReceiptOnWhatsApp above. The booking-confirmation message
// (bookingConfirmation.js) fires automatically right after the booking is
// saved — there is no desk click and no browser to render a PDF at that
// moment — so this renders one itself, off the same receipt row, and stores
// it under the same token scheme the manual share uses. The two paths end up
// at the same /public/receipts/:token route either way.
//
// Best-effort: returns null on any failure rather than throwing, since a
// receipt link that can't be built must not stop the booking confirmation it
// rides along with from going out.
async function createAutoReceiptLink({ lodgeId, receiptId, phone }) {
  if (!receiptId) return null;
  try {
    const receipt = await advanceReceiptsService.getAdvanceReceipt(lodgeId, receiptId);
    if (!receipt || receipt.status !== 'ISSUED') return null;

    const pdfBuffer = await renderReceiptPdf(receipt);
    const filename = `${crypto.randomUUID()}.pdf`;
    fs.writeFileSync(path.join(UPLOAD_DIR, filename), pdfBuffer);

    const token = crypto.randomUUID().replace(/-/g, '');
    await recordShare({
      lodgeId,
      receiptId,
      token,
      filename,
      phone: whatsapp.normalisePhone(phone) ?? null,
      channel: 'WHATSAPP',
      status: 'SENT',
      error: null,
      campaignId: null,
      userId: null,
    });

    return `${publicBaseUrl()}/public/receipts/${token}`;
  } catch (err) {
    logger.warn({ err, lodgeId, receiptId }, 'Could not prepare the advance receipt link for the booking confirmation');
    return null;
  }
}

// Sends template 748 for a freshly issued advance receipt with no desk click,
// for properties that switched "advance receipt" to automatic. Best-effort like
// createAutoReceiptLink: never throws, the booking stands either way.
async function sendReceiptAuto(lodgeId, receiptId) {
  try {
    if (!whatsapp.isReceiptTemplateConfigured()) return { status: 'skipped', reason: 'not configured' };
    const receipt = await loadReceipt(lodgeId, receiptId);
    const target = whatsapp.normalisePhone(receipt.guest_phone);
    if (!target) return { status: 'skipped', reason: 'no guest phone' };
    const link = await createAutoReceiptLink({ lodgeId, receiptId, phone: target });
    if (!link) return { status: 'skipped', reason: 'no receipt link' };
    const { campaignId } = await whatsapp.sendTemplateMessage(
      target,
      whatsapp.RECEIPT_TEMPLATE_ID,
      buildReceiptSample(receipt, link),
      RECEIPT_CAMPAIGN,
      receiptMeta(receipt, link)
    );
    return { status: 'sent', campaignId };
  } catch (err) {
    logger.warn({ err, lodgeId, receiptId }, 'Advance receipt could not be sent automatically on WhatsApp');
    return { status: 'failed', error: err.message };
  }
}

// The guest's end of the link. No authentication — the token is the whole of
// the credential, same as a shared bill.
async function readSharedReceipt(token) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('token', sql.NVarChar(64), token)
    .query(`
      SELECT s.filename, s.created_at, ar.receipt_number, ar.amount_received, l.name AS lodge_name
      FROM dbo.receipt_shares s
      JOIN dbo.advance_receipts ar ON ar.id = s.receipt_id
      JOIN dbo.lodges l ON l.id = ar.lodge_id
      -- A receipt voided after it was sent stops being downloadable, same
      -- reasoning as a voided bill.
      WHERE s.token = @token AND s.status = 'SENT' AND ar.status = 'ISSUED'
    `);
  const row = result.recordset[0];
  if (!row) throw new ApiError('This receipt link is no longer available.', 404);

  const age = Date.now() - new Date(row.created_at).getTime();
  if (age > LINK_TTL_DAYS * 24 * 60 * 60 * 1000) {
    throw new ApiError('This receipt link is no longer available.', 404);
  }

  const filePath = path.join(UPLOAD_DIR, row.filename);
  if (path.dirname(filePath) !== UPLOAD_DIR || !fs.existsSync(filePath)) {
    throw new ApiError('This receipt link is no longer available.', 404);
  }

  return {
    filePath,
    receiptNumber: row.receipt_number,
    lodgeName: row.lodge_name,
    amountReceived: Number(row.amount_received) || 0,
  };
}

// The og:image WhatsApp (and every other link-unfurler) puts in the chat's
// link-preview card. Without one, WhatsApp falls back to screenshotting the
// landing page itself — a JS-rendered pdf.js canvas a crawler that doesn't
// run JavaScript never sees fill in, so the card it shows instead is some
// placeholder grabbed before anything rendered, soft and uninformative.
// A plain, purpose-drawn card side-steps that: no PDF rendering involved, so
// nothing here depends on a crawler executing JavaScript or on this process
// being able to rasterise a PDF page (sharp's prebuilt binary on this host
// has no PDF input support — see the empty `sharp.format.pdf.input` — so
// reusing the real receipt's own pixels was never an option anyway).
// 1200×630 is the size every major unfurler (WhatsApp included) expects for
// a link-preview image; anything else gets cropped oddly rather than shown
// whole.
// A private copy of public.controller.js's escapeHtml — XML escaping is the
// same five characters either way, and pulling in the controller module here
// just for one function would be the tail wagging the dog.
function escapeXml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  }[ch]));
}

async function buildReceiptPreviewImage({ lodgeName, receiptNumber, amountReceived }) {
  const amount = Number(amountReceived || 0).toLocaleString('en-IN', {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });
  const svg = `
    <svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630">
      <rect width="1200" height="630" fill="#f4f5f7"/>
      <rect x="40" y="40" width="1120" height="550" rx="20" fill="#ffffff" stroke="#e5e7eb" stroke-width="2"/>
      <text x="100" y="180" font-family="Arial, sans-serif" font-size="28" letter-spacing="3" fill="#6b7280">ADVANCE RECEIPT</text>
      <text x="100" y="260" font-family="Georgia, 'Times New Roman', serif" font-weight="bold" font-size="56" fill="#111827">${escapeXml(lodgeName || '')}</text>
      <text x="100" y="340" font-family="Arial, sans-serif" font-size="30" fill="#374151">Receipt No. ${escapeXml(receiptNumber || '-')}</text>
      <text x="100" y="470" font-family="Arial, sans-serif" font-weight="bold" font-size="72" fill="#111827">₹ ${escapeXml(amount)}</text>
    </svg>`;
  return sharp(Buffer.from(svg)).png().toBuffer();
}

// What has been sent for one receipt, newest first.
async function listShares(lodgeId, receiptId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('receiptId', sql.BigInt, receiptId)
    .query(`
      SELECT id, phone, channel, status, error, created_at
      FROM dbo.receipt_shares
      WHERE lodge_id = @lodgeId AND receipt_id = @receiptId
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

function whatsAppAvailable() {
  return whatsapp.isReceiptTemplateConfigured() && Boolean((process.env.PUBLIC_BASE_URL || '').trim());
}

module.exports = {
  shareReceiptOnWhatsApp,
  createAutoReceiptLink,
  sendReceiptAuto,
  readSharedReceipt,
  listShares,
  whatsAppAvailable,
  buildReceiptSample,
  receiptMeta,
  buildReceiptPreviewImage,
  clean,
  amountForTemplate,
  LINK_TTL_DAYS,
};
