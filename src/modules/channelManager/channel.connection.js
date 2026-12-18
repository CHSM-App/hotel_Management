const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');

// A lodge's Aiosell hotel code. Only Vengurla Tech sets it (from the lodge edit
// screen), because it ties the property to an Aiosell account. Light on
// purpose: the lodges module requires this file, so it must not pull in the
// bookings, billing or sync code.
const isDuplicate = (err) => [2601, 2627].includes(err?.number) || [2601, 2627].includes(err?.originalError?.number);

// An empty code clears it (the row stays, switched off, so the room map survives).
async function setHotelCode(lodgeId, code) {
  const pool = await getPool();
  const hotelCode = String(code ?? '').trim();
  try {
    if (!hotelCode) {
      await pool.request().input('lodgeId', sql.BigInt, lodgeId).query('DELETE FROM dbo.channel_connections WHERE lodge_id = @lodgeId');
      return;
    }
    await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('hotelCode', sql.NVarChar(100), hotelCode)
      .query(`
        MERGE dbo.channel_connections AS t
        USING (SELECT @lodgeId AS lodge_id) AS s ON t.lodge_id = s.lodge_id
        WHEN MATCHED THEN UPDATE SET hotel_code = @hotelCode
        WHEN NOT MATCHED THEN INSERT (lodge_id, hotel_code, is_enabled) VALUES (@lodgeId, @hotelCode, 1);
      `);
  } catch (err) {
    if (isDuplicate(err)) throw new ApiError('That Aiosell hotel code is already connected to another property.', 409, 'aiosellHotelCode');
    throw err;
  }
}

async function getHotelCode(lodgeId) {
  const pool = await getPool();
  const r = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT hotel_code FROM dbo.channel_connections WHERE lodge_id = @lodgeId');
  return r.recordset[0]?.hotel_code ?? null;
}

module.exports = { setHotelCode, getHotelCode };
