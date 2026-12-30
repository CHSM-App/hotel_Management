// What an online platform paid the property for stays the guest paid online.
const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const books = require('./books');

// All or nothing: one transfer covering several bookings is one entry to the desk.
async function record(lodgeId, input) {
  await books.assertOpen(lodgeId, input.date);
  const transaction = new sql.Transaction(await getPool());
  await transaction.begin();
  try {
    for (const item of input.items) {
      // Only a stay paid online, not yet paid out, and never more than the guest paid.
      const result = await new sql.Request(transaction)
        .input('lodgeId', sql.BigInt, lodgeId)
        .input('bookingId', sql.BigInt, item.bookingId)
        .input('amount', sql.Decimal(10, 2), item.amount)
        .input('date', sql.Date, input.date)
        .input('method', sql.NVarChar(20), input.paymentMethod)
        .input('reference', sql.NVarChar(80), input.referenceNumber || null)
        .query(`UPDATE dbo.bookings
                SET ota_payout_amount = @amount, ota_payout_date = @date, ota_payout_method = @method,
                    ota_payout_reference = @reference
                WHERE id = @bookingId AND lodge_id = @lodgeId AND source = 'OTA'
                  AND ota_payout_date IS NULL AND ota_prepaid_amount >= @amount`);
      if (result.rowsAffected[0] !== 1) {
        throw new ApiError(
          'A payout could not be recorded: the booking must be one paid online and not yet paid out, and the amount no more than the guest paid.',
          409
        );
      }
    }
    await transaction.commit();
  } catch (err) {
    await transaction.rollback();
    throw err;
  }
  return { recorded: input.items.length };
}

async function undo(lodgeId, bookingId) {
  const pool = await getPool();
  const request = () => pool.request().input('lodgeId', sql.BigInt, lodgeId).input('bookingId', sql.BigInt, bookingId);
  const row = (
    await request().query('SELECT ota_payout_date FROM dbo.bookings WHERE id = @bookingId AND lodge_id = @lodgeId')
  ).recordset[0];
  if (!row?.ota_payout_date) throw new ApiError('No payout is recorded for this booking.', 404);
  await books.assertOpen(lodgeId, row.ota_payout_date);
  await request().query(`UPDATE dbo.bookings
    SET ota_payout_amount = NULL, ota_payout_date = NULL, ota_payout_method = NULL, ota_payout_reference = NULL
    WHERE id = @bookingId AND lodge_id = @lodgeId`);
  return { undone: true };
}

module.exports = { record, undo };
