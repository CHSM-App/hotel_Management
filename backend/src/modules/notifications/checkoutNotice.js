const { getPool, sql } = require('../../config/connection');
const { logger } = require('../../config/logger');
const whatsapp = require('../../config/whatsapp');
const lateCheckout = require('../bookings/lateCheckout');

// The thank-you a guest gets once their final bill is written and they have
// checked out. Meta's hotel_checkout_msg only: SMSala has no template for it.
// Best-effort like the other notifiers, so it never throws.

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

// `row` is loadCheckout's. The date is the actual departure, in IST.
function checkoutParams(row) {
  const [y, m, d] = lateCheckout.isoDateInLodgeZone(row.checked_out_at ?? new Date()).slice(0, 10).split('-').map(Number);
  return {
    customer_name: row.guest_name,
    hotel_name: row.lodge_name,
    checkout_date: `${d} ${MONTHS[m - 1]} ${y}`,
    total_bill: Number(row.total_amount || 0).toFixed(2),
    contact_number: row.phone || row.whatsapp_number || '-',
  };
}

async function loadCheckout(lodgeId, invoiceId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('invoiceId', sql.BigInt, invoiceId)
    .query(`
      SELECT b.guest_name, b.guest_phone, b.actual_check_out_at AS checked_out_at, i.total_amount,
             l.name AS lodge_name, l.phone, l.whatsapp_number
      FROM dbo.invoices i
      JOIN dbo.bookings b ON b.id = i.booking_id
      JOIN dbo.lodges l ON l.id = i.lodge_id
      WHERE i.id = @invoiceId AND i.lodge_id = @lodgeId
    `);
  return result.recordset[0] ?? null;
}

async function notifyCheckedOut(lodgeId, invoiceId) {
  if (!whatsapp.isMetaConfigured()) return { status: 'skipped', reason: 'not configured' };
  try {
    const row = await loadCheckout(lodgeId, invoiceId);
    if (!row?.guest_phone) return { status: 'skipped', reason: 'no guest phone' };
    const { campaignId } = await whatsapp.sendTemplateMessage(row.guest_phone, '', '', 'checkout_notice', {
      name: 'hotel_checkout_msg',
      params: checkoutParams(row),
    });
    return { status: 'sent', campaignId };
  } catch (err) {
    logger.warn({ invoiceId, lodgeId, err }, 'Check-out message could not be sent on WhatsApp');
    return { status: 'failed', error: err.message };
  }
}

module.exports = { notifyCheckedOut, checkoutParams };
