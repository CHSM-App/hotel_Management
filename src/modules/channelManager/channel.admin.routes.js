const { Router } = require('express');
const { z } = require('zod');
const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const { authenticate, requirePermission } = require('../../middleware/authenticate');
const { getSettings } = require('../../config/lodgeSettings');
const client = require('./aiosell.client');
const sync = require('./channel.sync');
const service = require('./channel.service');
const push = require('./channel.push');

// The desk's side of the channel manager: which Aiosell hotel this lodge is,
// how each Aiosell room type maps to a room category, and what needs a look.
// The lodge always comes from the signed-in user, never from the request.

const router = Router();
// The online-bookings add-on is switched on per property by Vengurla Tech
// (lodge_settings.channel_manager). With it off every route here is refused,
// whatever the caller's role, so hiding the tab is not the only lock.
async function requireChannelManager(req, res, next) {
  try {
    if (!(await getSettings(req.user.lodgeId)).channelManager) {
      return next(new ApiError('Online bookings are not switched on for this property. Ask Vengurla Tech.', 403));
    }
    next();
  } catch (err) {
    next(err);
  }
}

const guard = [authenticate, requirePermission('rooms.manage'), requireChannelManager];

const connectionSchema = z.object({
  isEnabled: z.boolean(),
});

const mapsSchema = z.object({
  maps: z
    .array(
      z.object({
        roomCode: z.string().trim().min(1).max(100),
        categoryId: z.number().int().positive(),
        rateplanCodes: z.string().trim().max(500).default(''),
      })
    )
    .max(100),
});

async function state(lodgeId) {
  const pool = await getPool();
  const req = () => pool.request().input('lodgeId', sql.BigInt, lodgeId);
  const [connection, maps, categories, events] = await Promise.all([
    req().query('SELECT hotel_code, is_enabled, last_sync_at, last_error, last_error_at, error_count FROM dbo.channel_connections WHERE lodge_id = @lodgeId'),
    req().query('SELECT aiosell_room_code, category_id, rateplan_codes FROM dbo.channel_room_maps WHERE lodge_id = @lodgeId ORDER BY aiosell_room_code'),
    req().query('SELECT id, name FROM dbo.room_categories WHERE lodge_id = @lodgeId AND is_active = 1 ORDER BY name'),
    req().query(`
      SELECT TOP 50 id, channel, external_booking_id, action, status, message, booking_id, received_at
      FROM dbo.channel_events WHERE lodge_id = @lodgeId AND status = 'NEEDS_ATTENTION'
      ORDER BY id DESC
    `),
  ]);
  const c = connection.recordset[0];
  return {
    configured: client.configured(),
    connection: c
      ? {
          hotelCode: c.hotel_code,
          isEnabled: Boolean(c.is_enabled),
          lastSyncAt: c.last_sync_at,
          lastError: c.last_error ?? null,
          lastErrorAt: c.last_error_at ?? null,
          errorCount: Number(c.error_count ?? 0),
        }
      : null,
    maps: maps.recordset.map((m) => ({
      roomCode: m.aiosell_room_code,
      categoryId: Number(m.category_id),
      rateplanCodes: m.rateplan_codes || '',
    })),
    categories: categories.recordset.map((r) => ({ id: Number(r.id), name: r.name })),
    attention: events.recordset.map((e) => ({
      id: Number(e.id),
      channel: e.channel,
      bookingId: e.external_booking_id,
      action: e.action,
      status: e.status,
      message: e.message,
      linkedBookingId: e.booking_id == null ? null : Number(e.booking_id),
      receivedAt: e.received_at,
    })),
  };
}

router.get('/', ...guard, async (req, res, next) => {
  try {
    res.json(await state(req.user.lodgeId));
  } catch (err) {
    next(err);
  }
});

// The owner can pause or resume online bookings. The Aiosell hotel code itself
// is set by Vengurla Tech from the lodge edit screen.
router.put('/connection', ...guard, async (req, res, next) => {
  try {
    const parsed = connectionSchema.safeParse(req.body);
    if (!parsed.success) throw new ApiError(parsed.error.issues[0].message, 400);
    const pool = await getPool();
    const result = await pool
      .request()
      .input('lodgeId', sql.BigInt, req.user.lodgeId)
      .input('enabled', sql.Bit, parsed.data.isEnabled ? 1 : 0)
      .query('UPDATE dbo.channel_connections SET is_enabled = @enabled WHERE lodge_id = @lodgeId');
    if (!result.rowsAffected[0]) throw new ApiError('Vengurla Tech has not set your online booking hotel code yet.', 409);
    res.json(await state(req.user.lodgeId));
  } catch (err) {
    next(err);
  }
});

router.put('/room-maps', ...guard, async (req, res, next) => {
  try {
    const parsed = mapsSchema.safeParse(req.body);
    if (!parsed.success) throw new ApiError(parsed.error.issues[0].message, 400);
    const { maps } = parsed.data;
    const codes = new Set(maps.map((m) => m.roomCode.toLowerCase()));
    if (codes.size !== maps.length) throw new ApiError('Each online room code can be mapped once.', 400);
    const pool = await getPool();
    const owned = await pool
      .request()
      .input('lodgeId', sql.BigInt, req.user.lodgeId)
      .query('SELECT id FROM dbo.room_categories WHERE lodge_id = @lodgeId');
    const ids = new Set(owned.recordset.map((r) => Number(r.id)));
    if (maps.some((m) => !ids.has(m.categoryId))) throw new ApiError('Choose one of this property’s room categories.', 400);

    const tx = new sql.Transaction(pool);
    await tx.begin();
    try {
      await new sql.Request(tx).input('lodgeId', sql.BigInt, req.user.lodgeId).query('DELETE FROM dbo.channel_room_maps WHERE lodge_id = @lodgeId');
      for (const m of maps) {
        await new sql.Request(tx)
          .input('lodgeId', sql.BigInt, req.user.lodgeId)
          .input('code', sql.NVarChar(100), m.roomCode)
          .input('categoryId', sql.BigInt, m.categoryId)
          .input('plans', sql.NVarChar(500), push.splitCodes(m.rateplanCodes).join(',') || null)
          .query('INSERT INTO dbo.channel_room_maps (lodge_id, aiosell_room_code, category_id, rateplan_codes) VALUES (@lodgeId, @code, @categoryId, @plans)');
      }
      await tx.commit();
    } catch (err) {
      await tx.rollback();
      throw err;
    }
    res.json(await state(req.user.lodgeId));
  } catch (err) {
    next(err);
  }
});

// Room types and rate plans as Aiosell has them, to fill the map from.
router.get('/property-details', ...guard, async (req, res, next) => {
  try {
    if (!client.configured()) throw new ApiError('Online booking credentials are not set on this server.', 503);
    const pool = await getPool();
    const c = await pool
      .request()
      .input('lodgeId', sql.BigInt, req.user.lodgeId)
      .query('SELECT hotel_code FROM dbo.channel_connections WHERE lodge_id = @lodgeId');
    if (!c.recordset[0]) throw new ApiError('Save the online booking hotel code first.', 400);
    let details;
    try {
      details = await client.propertyDetails(c.recordset[0].hotel_code);
    } catch (err) {
      throw new ApiError('The booking service did not accept that hotel code. Ask Vengurla Tech to check it.', 502);
    }
    res.json({
      rooms: (details.rooms || []).map((r) => ({
        roomCode: r.room_id,
        name: r.room_name,
        rateplanCodes: (r.rateplans || []).map((p) => p.rateplan_id),
      })),
    });
  } catch (err) {
    next(err);
  }
});

// Push everything for the next year again, e.g. after setting the map up.
router.post('/resync', ...guard, async (req, res, next) => {
  try {
    const from = sync.todayIst();
    await sync.enqueueRange(req.user.lodgeId, from, push.addDays(from, 365));
    res.json({ queued: true });
  } catch (err) {
    next(err);
  }
});

// How many online bookings need the desk, and whether pushing to Aiosell is failing:
// feeds the badge on the Rooms & Rates menu.
router.get('/attention-count', ...guard, async (req, res, next) => {
  try {
    const pool = await getPool();
    const r = await pool
      .request()
      .input('lodgeId', sql.BigInt, req.user.lodgeId)
      .query(`
        SELECT (SELECT COUNT(*) FROM dbo.channel_events WHERE lodge_id = @lodgeId AND status = 'NEEDS_ATTENTION') AS n,
               (SELECT COUNT(*) FROM dbo.channel_connections WHERE lodge_id = @lodgeId AND error_count > 0) AS errors
      `);
    res.json({ count: Number(r.recordset[0].n), pushFailing: Number(r.recordset[0].errors) > 0 });
  } catch (err) {
    next(err);
  }
});

// Everything the OTA sent for one item, for the desk to read. The card block was
// already dropped when the event was stored, and the lodge always comes from the
// signed-in user.
router.get('/events/:id', ...guard, async (req, res, next) => {
  try {
    const id = Number(req.params.id);
    const pool = await getPool();
    const found = await pool
      .request()
      .input('id', sql.BigInt, Number.isInteger(id) ? id : 0)
      .input('lodgeId', sql.BigInt, req.user.lodgeId)
      .query('SELECT payload FROM dbo.channel_events WHERE id = @id AND lodge_id = @lodgeId');
    const row = found.recordset[0];
    if (!row?.payload) throw new ApiError('No details were kept for that item.', 404);
    res.json({ payload: JSON.parse(row.payload) });
  } catch (err) {
    next(err);
  }
});

// Try an online booking again with what the OTA sent, e.g. after a room was freed
// or a room type was mapped. A booking that goes in clears the item.
router.post('/events/:id/retry', ...guard, async (req, res, next) => {
  try {
    const id = Number(req.params.id);
    const pool = await getPool();
    const found = await pool
      .request()
      .input('id', sql.BigInt, Number.isInteger(id) ? id : 0)
      .input('lodgeId', sql.BigInt, req.user.lodgeId)
      .query("SELECT payload FROM dbo.channel_events WHERE id = @id AND lodge_id = @lodgeId AND status = 'NEEDS_ATTENTION'");
    const row = found.recordset[0];
    if (!row?.payload) throw new ApiError('That item is already handled.', 404);
    const setStatus = (status) =>
      pool
        .request()
        .input('id', sql.BigInt, id)
        .input('lodgeId', sql.BigInt, req.user.lodgeId)
        .input('status', sql.NVarChar(20), status)
        .query('UPDATE dbo.channel_events SET status = @status WHERE id = @id AND lodge_id = @lodgeId');
    // Close the old item first: a replay that still cannot be placed logs a fresh
    // item for the same problem, which would otherwise be skipped as a repeat.
    await setStatus('RESOLVED');
    let placed = true;
    let message = null;
    try {
      message = (await service.handleReservation(JSON.parse(row.payload), { lenient: true })).detail ?? null;
    } catch (err) {
      if (!(err instanceof ApiError) || err.statusCode >= 500) {
        await setStatus('NEEDS_ATTENTION');
        throw err;
      }
      message = err.message;
      // Already there, already cancelled or never received: nothing left for the desk to do.
      placed = ['DUPLICATE', 'ALREADY_CANCELLED', 'NOT_FOUND'].includes(err.code);
      // Only these problems are logged as a fresh item; for any other refusal the
      // old item has to stay, or the booking would vanish from the list unplaced.
      if (!placed && !['NO_MAPPING', 'NO_ROOM', 'STAY_STATE', 'CONFLICT'].includes(err.code)) await setStatus('NEEDS_ATTENTION');
    }
    res.json({ placed, message, ...(await state(req.user.lodgeId)) });
  } catch (err) {
    next(err);
  }
});

// The desk dealt with it by hand (placed the guest elsewhere, called the OTA).
router.post('/events/:id/resolve', ...guard, async (req, res, next) => {
  try {
    const id = Number(req.params.id);
    const pool = await getPool();
    await pool
      .request()
      .input('id', sql.BigInt, Number.isInteger(id) ? id : 0)
      .input('lodgeId', sql.BigInt, req.user.lodgeId)
      .query("UPDATE dbo.channel_events SET status = 'RESOLVED' WHERE id = @id AND lodge_id = @lodgeId AND status = 'NEEDS_ATTENTION'");
    res.json(await state(req.user.lodgeId));
  } catch (err) {
    next(err);
  }
});

// Push to Aiosell now, skipping the wait after a failure.
router.post('/retry-push', ...guard, async (req, res, next) => {
  try {
    if (!client.configured()) throw new ApiError('Online booking credentials are not set on this server.', 503);
    await sync.queueFullRange(req.user.lodgeId);
    await sync.drainQueue({ force: true, lodgeId: req.user.lodgeId });
    res.json(await state(req.user.lodgeId));
  } catch (err) {
    next(err);
  }
});

// Ask Aiosell for bookings we may have missed, now instead of at the next sweep.
router.post('/reconcile', ...guard, async (req, res, next) => {
  try {
    if (!client.configured()) throw new ApiError('Online booking credentials are not set on this server.', 503);
    const pool = await getPool();
    const c = await pool
      .request()
      .input('lodgeId', sql.BigInt, req.user.lodgeId)
      .query('SELECT hotel_code FROM dbo.channel_connections WHERE lodge_id = @lodgeId AND is_enabled = 1');
    if (!c.recordset[0]) throw new ApiError('Save the online booking hotel code first.', 400);
    let counts;
    try {
      counts = await service.reconcileLodge(req.user.lodgeId, c.recordset[0].hotel_code);
    } catch {
      throw new ApiError('The booking service did not answer. Try again in a moment.', 502);
    }
    res.json({ counts, ...(await state(req.user.lodgeId)) });
  } catch (err) {
    next(err);
  }
});

module.exports = router;
