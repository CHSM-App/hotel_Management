const { getPool, sql } = require('../../config/connection');
const { logger } = require('../../config/logger');
const pricingService = require('../pricing/pricing.service');
const client = require('./aiosell.client');
const push = require('./channel.push');

// Outbound: keeps Aiosell's stock and rates in step with this system.
//
// Anything that changes stock or price calls enqueueRange() (best effort,
// never throws, never blocks the booking that triggered it). A cron tick
// drains the queue, merges what is waiting per lodge into one window, computes
// stock and rates for it and pushes them. A nightly sweep re-queues a year
// ahead so a missed push heals itself.
//
// Required lazily by bookings.service.js, so this file must not require it.

const todayIst = () => new Date(Date.now() + 5.5 * 3600_000).toISOString().slice(0, 10);

async function enabledConnection(pool, lodgeId) {
  const r = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`SELECT c.hotel_code FROM dbo.channel_connections c JOIN dbo.lodge_settings ls ON ls.lodge_id = c.lodge_id AND ls.channel_manager = 1 WHERE c.lodge_id = @lodgeId AND c.is_enabled = 1`);
  return r.recordset[0]?.hotel_code ?? null;
}

// Cheap and safe to call from anywhere: does nothing for a lodge that has not
// connected a channel manager.
async function enqueueRange(lodgeId, from, to) {
  try {
    if (!from || !to || !client.configured()) return;
    const pool = await getPool();
    if (!(await enabledConnection(pool, lodgeId))) return;
    await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('from', sql.Date, from)
      .input('to', sql.Date, to)
      .query('INSERT INTO dbo.channel_push_queue (lodge_id, date_from, date_to) VALUES (@lodgeId, @from, @to)');
  } catch (err) {
    logger.warn({ err, lodgeId }, 'Could not queue an Aiosell push');
  }
}

// The nights a set of booking_rooms rows covers, for queuing after a change.
const rangeOf = (rows) => {
  const dates = rows.flatMap((r) => [r.checkInDate, r.checkOutDate]).filter(Boolean).map(String);
  return dates.length ? { from: dates.reduce((a, b) => (a < b ? a : b)), to: dates.reduce((a, b) => (a > b ? a : b)) } : null;
};

async function loadMaps(pool, lodgeId) {
  const r = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT aiosell_room_code, category_id, rateplan_codes FROM dbo.channel_room_maps WHERE lodge_id = @lodgeId');
  return r.recordset.map((m) => ({
    roomCode: m.aiosell_room_code,
    categoryId: Number(m.category_id),
    rateplanCodes: push.splitCodes(m.rateplan_codes),
  }));
}

// Map<categoryId, Map<date, free rooms>> for the window.
async function stockFor(pool, lodgeId, categoryIds, from, to) {
  const rooms = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`
      SELECT category_id, COUNT(*) AS n FROM dbo.rooms
      WHERE lodge_id = @lodgeId AND is_active = 1 AND is_dormitory = 0 GROUP BY category_id
    `);
  const counts = new Map(rooms.recordset.map((r) => [Number(r.category_id), Number(r.n)]));
  const stays = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('from', sql.Date, from)
    .input('to', sql.Date, to)
    .query(`
      SELECT r.category_id, CONVERT(char(10), br.check_in_date, 23) AS check_in, CONVERT(char(10), br.check_out_date, 23) AS check_out
      FROM dbo.booking_rooms br
      JOIN dbo.rooms r ON r.id = br.room_id
      WHERE r.lodge_id = @lodgeId AND r.is_dormitory = 0 AND br.status IN ('BOOKED', 'CHECKED_IN')
        AND br.check_in_date <= @to AND br.check_out_date > @from
    `);
  const out = new Map();
  for (const id of categoryIds) {
    const mine = stays.recordset
      .filter((s) => Number(s.category_id) === id)
      .map((s) => ({ checkIn: s.check_in, checkOut: s.check_out }));
    out.set(id, push.availability(counts.get(id) ?? 0, mine, from, to));
  }
  return out;
}

// Map<categoryId, Map<date, nightly rate>>: the rate card plus seasons, priced
// off the category's first active room.
async function pricesFor(pool, lodgeId, categoryIds, from, to) {
  const out = new Map();
  for (const id of categoryIds) {
    const room = await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('categoryId', sql.BigInt, id)
      .query(`
        SELECT TOP 1 id FROM dbo.rooms
        WHERE lodge_id = @lodgeId AND category_id = @categoryId AND is_active = 1 AND is_dormitory = 0
        ORDER BY room_number
      `);
    if (!room.recordset[0]) continue;
    const quote = await pricingService.simulateRange(lodgeId, Number(room.recordset[0].id), from, push.addDays(to, 1));
    out.set(id, new Map(quote.nights.map((n) => [n.date, n.total])));
  }
  return out;
}

// Push one lodge's stock and rates for a window.
async function pushWindow(lodgeId, from, to) {
  const pool = await getPool();
  const hotelCode = await enabledConnection(pool, lodgeId);
  if (!hotelCode) return { skipped: true };
  const maps = await loadMaps(pool, lodgeId);
  if (maps.length === 0) return { skipped: true };
  const categoryIds = [...new Set(maps.map((m) => m.categoryId))];

  const stock = await stockFor(pool, lodgeId, categoryIds, from, to);
  await client.pushInventory(hotelCode, push.inventoryBody(hotelCode, maps, stock, from, to));

  const prices = await pricesFor(pool, lodgeId, categoryIds, from, to);
  const rates = push.ratesBody(hotelCode, maps, prices, from, to);
  if (rates.updates.length > 0) await client.pushRates(hotelCode, rates);
  return { from, to };
}

// One pass over the queue. Each lodge's waiting rows become one window; rows
// are deleted only after their push worked, so a failure is retried next tick.
async function drainQueue({ force = false, lodgeId: only = null } = {}) {
  if (!client.configured()) return;
  const pool = await getPool();
  const rows = (
    await pool.request().query('SELECT id, lodge_id, CONVERT(char(10), date_from, 23) AS f, CONVERT(char(10), date_to, 23) AS t FROM dbo.channel_push_queue ORDER BY id')
  ).recordset;
  const byLodge = new Map();
  for (const r of rows) {
    if (only != null && Number(r.lodge_id) !== only) continue;
    const list = byLodge.get(Number(r.lodge_id)) ?? [];
    list.push(r);
    byLodge.set(Number(r.lodge_id), list);
  }
  for (const [lodgeId, list] of byLodge) {
    try {
      // A lodge whose last push failed waits a little longer each time (1, 2, 4
      // ... up to 30 minutes) instead of failing again every minute. Retry now
      // skips the wait.
      const health = (
        await pool
          .request()
          .input('lodgeId', sql.BigInt, lodgeId)
          .query('SELECT error_count, last_error_at FROM dbo.channel_connections WHERE lodge_id = @lodgeId')
      ).recordset[0];
      if (!force && health?.error_count > 0 && health.last_error_at) {
        const waitMs = Math.min(2 ** (health.error_count - 1), 30) * 60_000;
        if (Date.now() - new Date(health.last_error_at).getTime() < waitMs) continue;
      }
      const window = push.coalesce(list.map((r) => ({ from: r.f, to: r.t })), todayIst());
      try {
        if (window) await pushWindow(lodgeId, window.from, window.to);
        // ids are integers read from our own table, so the list is safe to inline.
        await pool
          .request()
          .input('lodgeId', sql.BigInt, lodgeId)
          .query(`DELETE FROM dbo.channel_push_queue WHERE lodge_id = @lodgeId AND id IN (${list.map((r) => Number(r.id)).join(',')})`);
        await pool
          .request()
          .input('lodgeId', sql.BigInt, lodgeId)
          .query('UPDATE dbo.channel_connections SET last_sync_at = SYSDATETIMEOFFSET(), last_error = NULL, last_error_at = NULL, error_count = 0 WHERE lodge_id = @lodgeId');
      } catch (err) {
        logger.error({ err, lodgeId, body: err.body }, 'Aiosell push failed; will retry');
        const why = String(err?.body?.message || err?.message || 'Push failed').slice(0, 300);
        await pool
          .request()
          .input('lodgeId', sql.BigInt, lodgeId)
          .input('why', sql.NVarChar(500), why)
          .query('UPDATE dbo.channel_connections SET last_error = @why, last_error_at = SYSDATETIMEOFFSET(), error_count = error_count + 1 WHERE lodge_id = @lodgeId');
      }
    } catch (err) {
      logger.error({ err, lodgeId }, 'Aiosell push sweep could not run for a lodge');
    }
  }
}

// Re-queue today .. a year ahead for every connected lodge.
async function queueFullResync() {
  const pool = await getPool();
  const lodges = await pool.request().query(`SELECT c.lodge_id FROM dbo.channel_connections c JOIN dbo.lodge_settings ls ON ls.lodge_id = c.lodge_id AND ls.channel_manager = 1 WHERE c.is_enabled = 1`);
  const from = todayIst();
  for (const l of lodges.recordset) await enqueueRange(Number(l.lodge_id), from, push.addDays(from, 365));
}

// The whole sellable window (today to a year ahead): for changes that can touch
// any night, like a price, a season or a room.
async function queueFullRange(lodgeId) {
  const from = todayIst();
  await enqueueRange(lodgeId, from, push.addDays(from, 365));
}

module.exports = { enqueueRange, queueFullRange, rangeOf, pushWindow, drainQueue, queueFullResync, todayIst };
