// Bookkeeping controls shared by every screen that writes money: the month lock
// and the trail kept for deleted records.
const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');

// A SQL DATE or a moment, as its India calendar day.
function dayOf(value) {
  if (value == null || value === '') return null;
  if (typeof value === 'string') return value.slice(0, 10);
  return new Date(value.getTime() + 5.5 * 3600 * 1000).toISOString().slice(0, 10);
}

// The latest day that is closed, or null when nothing is.
async function lockedUntil(lodgeId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT books_locked_until FROM dbo.lodges WHERE id = @lodgeId');
  return dayOf(result.recordset[0]?.books_locked_until ?? null);
}

function closedDate(lock, dates) {
  if (!lock) return null;
  return dates.map(dayOf).find((d) => d != null && d <= lock) ?? null;
}

// Refuses a change that would touch a closed day. Pass every date the change
// reads or writes: where the record was and where it is going.
async function assertOpen(lodgeId, ...dates) {
  const lock = await lockedUntil(lodgeId);
  const hit = closedDate(lock, dates);
  if (hit) {
    throw new ApiError(
      `The books are closed up to ${lock}, so an entry dated ${hit} cannot be added or changed. Record the correction with a later date.`,
      409
    );
  }
}

async function setLock(lodgeId, until) {
  const pool = await getPool();
  await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('until', sql.Date, until)
    .query('UPDATE dbo.lodges SET books_locked_until = @until WHERE id = @lodgeId');
  return { lockedUntil: until };
}

async function keepDeleted(lodgeId, kind, row) {
  const pool = await getPool();
  await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('kind', sql.NVarChar, kind)
    .input('recordId', sql.BigInt, row.id)
    .input('snapshot', sql.NVarChar(sql.MAX), JSON.stringify(row))
    .query('INSERT INTO dbo.acc_deleted_records (lodge_id, kind, record_id, snapshot) VALUES (@lodgeId, @kind, @recordId, @snapshot)');
}

module.exports = { dayOf, closedDate, lockedUntil, assertOpen, setLock, keepDeleted };
