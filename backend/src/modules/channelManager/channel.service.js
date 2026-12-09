const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const { logger } = require('../../config/logger');
const bookingsService = require('../bookings/bookings.service');
const mapper = require('./channel.mapper');
const client = require('./aiosell.client');
const push = require('./channel.push');

// Inbound Aiosell reservations: book / modify / cancel arrive on one webhook
// and are applied through the same booking service the desk uses, so overlap
// locking, booking numbers and customer records behave identically.
//
// Business problems (unknown hotel, no mapping, no free room, a stay already
// checked in) are recorded in dbo.channel_events and answered as received:
// Aiosell would only retry them. Real faults (database down) throw, so the
// webhook answers 5xx and Aiosell's own retry (3 x 15 s) does its job.

const UNIQUE_VIOLATION = new Set([2601, 2627]);
const isDuplicateKey = (err) => UNIQUE_VIOLATION.has(err?.number) || UNIQUE_VIOLATION.has(err?.originalError?.number);

async function record(event) {
  const pool = await getPool();
  // Aiosell redelivers a failed booking three times; the desk needs one item, not four.
  if (event.status === 'NEEDS_ATTENTION' && event.lodgeId && event.externalBookingId) {
    const same = await pool
      .request()
      .input('lodgeId', sql.BigInt, event.lodgeId)
      .input('channel', sql.NVarChar(50), event.channel ?? null)
      .input('externalId', sql.NVarChar(100), event.externalBookingId)
      .input('action', sql.NVarChar(20), event.action ?? null)
      .input('message', sql.NVarChar(500), event.message ? String(event.message).slice(0, 500) : null)
      .query(`SELECT TOP 1 id FROM dbo.channel_events
              WHERE lodge_id = @lodgeId AND channel = @channel AND external_booking_id = @externalId
                AND action = @action AND message = @message AND status = 'NEEDS_ATTENTION'`);
    if (same.recordset[0]) return same.recordset[0].id;
  }
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, event.lodgeId ?? null)
    .input('hotelCode', sql.NVarChar(100), event.hotelCode ?? null)
    .input('channel', sql.NVarChar(50), event.channel ?? null)
    .input('externalId', sql.NVarChar(100), event.externalBookingId ?? null)
    .input('action', sql.NVarChar(20), event.action ?? null)
    .input('payload', sql.NVarChar(sql.MAX), event.payload ? JSON.stringify(mapper.stripCard(event.payload)) : null)
    .input('status', sql.NVarChar(20), event.status)
    .input('message', sql.NVarChar(500), event.message ? String(event.message).slice(0, 500) : null)
    .input('bookingId', sql.BigInt, event.bookingId ?? null)
    .query(`
      INSERT INTO dbo.channel_events
        (lodge_id, hotel_code, channel, external_booking_id, action, payload, status, message, booking_id)
      OUTPUT inserted.id
      VALUES (@lodgeId, @hotelCode, @channel, @externalId, @action, @payload, @status, @message, @bookingId)
    `);
  return result.recordset[0].id;
}

async function findConnection(hotelCode) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('hotelCode', sql.NVarChar(100), hotelCode.trim())
    .query(`SELECT c.lodge_id, CASE WHEN c.is_enabled = 1 AND ISNULL(ls.channel_manager, 0) = 1 THEN 1 ELSE 0 END AS is_enabled
       FROM dbo.channel_connections c LEFT JOIN dbo.lodge_settings ls ON ls.lodge_id = c.lodge_id
       WHERE c.hotel_code = @hotelCode`);
  const row = result.recordset[0];
  return row ? { lodgeId: Number(row.lodge_id), enabled: Boolean(row.is_enabled) } : null;
}

async function findBooking(lodgeId, channel, externalId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('channel', sql.NVarChar(50), channel)
    .input('externalId', sql.NVarChar(100), externalId)
    .query(`
      SELECT id, status FROM dbo.bookings
      WHERE lodge_id = @lodgeId AND channel = @channel AND external_booking_id = @externalId
    `);
  const row = result.recordset[0];
  return row ? { id: Number(row.id), status: row.status } : null;
}

// Each Aiosell roomCode of the payload -> the lodge room category it is sold as.
async function categoriesFor(lodgeId, payload) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('SELECT aiosell_room_code, category_id FROM dbo.channel_room_maps WHERE lodge_id = @lodgeId');
  const byCode = new Map(result.recordset.map((r) => [r.aiosell_room_code.toLowerCase(), Number(r.category_id)]));
  const missing = [];
  const categories = payload.rooms.map((r) => {
    const id = byCode.get(r.roomCode.trim().toLowerCase());
    if (id == null) missing.push(r.roomCode);
    return id;
  });
  return { categories, missing };
}

// First free ordinary room of a category for the dates, skipping rooms already
// taken by this same booking. createBooking's own locked overlap check still
// decides the outcome if two deliveries race for the same room.
async function findFreeRoom(lodgeId, categoryId, checkin, checkout, skipRoomIds, ignoreBookingId = null) {
  const pool = await getPool();
  const skip = skipRoomIds.map(Number).filter(Number.isInteger);
  const request = pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('categoryId', sql.BigInt, categoryId)
    .input('checkin', sql.Date, checkin)
    .input('checkout', sql.Date, checkout);
  let ignore = '';
  if (ignoreBookingId) {
    request.input('ignoreBookingId', sql.BigInt, ignoreBookingId);
    ignore = 'AND br.booking_id <> @ignoreBookingId';
  }
  // skip holds validated integers only, so building the list by interpolation is safe.
  const result = await request.query(`
    SELECT TOP 1 r.id FROM dbo.rooms r
    WHERE r.lodge_id = @lodgeId AND r.category_id = @categoryId AND r.is_active = 1 AND r.is_dormitory = 0
      ${skip.length ? `AND r.id NOT IN (${skip.join(',')})` : ''}
      AND NOT EXISTS (
        SELECT 1 FROM dbo.booking_rooms br
        WHERE br.room_id = r.id AND br.status IN ('BOOKED', 'CHECKED_IN')
          AND br.check_in_date < @checkout AND br.check_out_date > @checkin ${ignore}
      )
    ORDER BY r.room_number
  `);
  return result.recordset[0] ? Number(result.recordset[0].id) : null;
}

// One free room per payload room, or the reason there isn't one.
async function assignRooms(lodgeId, payload, categories, reuse = []) {
  const taken = [];
  const roomIds = [];
  const unused = [...reuse];
  for (let i = 0; i < payload.rooms.length; i += 1) {
    const keep = unused.findIndex((c) => c.categoryId === categories[i]);
    if (keep >= 0) {
      const [current] = unused.splice(keep, 1);
      taken.push(current.roomId);
      roomIds.push(current.roomId);
      continue;
    }
    const id = await findFreeRoom(lodgeId, categories[i], payload.checkin, payload.checkout, taken, reuse.bookingId);
    if (id == null) return { error: `No free room for ${payload.rooms[i].roomCode} on ${payload.checkin} to ${payload.checkout}.` };
    taken.push(id);
    roomIds.push(id);
  }
  return { roomIds };
}

async function touch(lodgeId) {
  const pool = await getPool();
  await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query('UPDATE dbo.channel_connections SET last_sync_at = SYSDATETIMEOFFSET() WHERE lodge_id = @lodgeId');
}

async function applyBook(ctx) {
  const { lodgeId, payload, base } = ctx;
  const existing = await findBooking(lodgeId, base.channel, base.externalBookingId);
  if (existing) {
    return { status: 'IGNORED', code: 'DUPLICATE', message: `Booking ${base.externalBookingId} from ${base.channel} already exists.`, bookingId: existing.id };
  }

  const { categories, missing } = await categoriesFor(lodgeId, payload);
  if (missing.length) return { status: 'NEEDS_ATTENTION', code: 'NO_MAPPING', message: `No room mapping for: ${missing.join(', ')}.` };

  const assigned = await assignRooms(lodgeId, payload, categories);
  if (assigned.error) return { status: 'NEEDS_ATTENTION', code: 'NO_ROOM', message: assigned.error };

  try {
    const created = await bookingsService.createBooking(lodgeId, null, mapper.buildBookingInput(payload, assigned.roomIds));
    return { status: 'APPLIED', message: `Booking ${created.bookingNumber} created.`, bookingId: created.id };
  } catch (err) {
    // Two deliveries of the same booking at once: the unique index let one in.
    if (isDuplicateKey(err)) return { status: 'IGNORED', code: 'DUPLICATE', message: `Booking ${base.externalBookingId} from ${base.channel} already exists.` };
    // The room was taken between the lookup and the locked check.
    if (err instanceof ApiError && err.statusCode === 409) return { status: 'NEEDS_ATTENTION', code: 'CONFLICT', message: err.message };
    throw err;
  }
}

async function applyModify(ctx) {
  const { lodgeId, payload, base } = ctx;
  const existing = await findBooking(lodgeId, base.channel, base.externalBookingId);
  // A change for a booking we never saw (the book delivery was lost) is just a booking.
  if (!existing) {
    const created = await applyBook(ctx);
    if (created.status === 'APPLIED') created.message = created.message.replace(/\.$/, ' (it was not on file).');
    return created;
  }
  if (existing.status !== 'BOOKED') {
    return {
      status: 'NEEDS_ATTENTION',
      code: 'STAY_STATE',
      message: `Changed on the OTA but the stay is ${existing.status}; update it by hand.`,
      bookingId: existing.id,
    };
  }

  const { categories, missing } = await categoriesFor(lodgeId, payload);
  if (missing.length) return { status: 'NEEDS_ATTENTION', code: 'NO_MAPPING', message: `No room mapping for: ${missing.join(', ')}.`, bookingId: existing.id };

  const pool = await getPool();
  const current = (
    await pool
      .request()
      .input('bookingId', sql.BigInt, existing.id)
      .query(`
        SELECT br.id, br.room_id, r.category_id FROM dbo.booking_rooms br
        JOIN dbo.rooms r ON r.id = br.room_id
        WHERE br.booking_id = @bookingId AND br.status <> 'CANCELLED' ORDER BY br.id
      `)
  ).recordset.map((r) => ({ bookingRoomId: Number(r.id), roomId: Number(r.room_id), categoryId: Number(r.category_id) }));
  const reuse = Object.assign([...current], { bookingId: existing.id });

  const assigned = await assignRooms(lodgeId, payload, categories, reuse);
  if (assigned.error) return { status: 'NEEDS_ATTENTION', code: 'NO_ROOM', message: assigned.error, bookingId: existing.id };

  const input = mapper.buildBookingInput(payload, assigned.roomIds);
  const byRoom = new Map(current.map((c) => [c.roomId, c.bookingRoomId]));
  input.rooms.forEach((r) => {
    if (byRoom.has(r.roomId)) r.bookingRoomId = byRoom.get(r.roomId);
  });
  delete input.ota;
  delete input.skipAdvanceReceipt;
  delete input.sendWhatsApp;
  if (!input.guestPhone) delete input.guestPhone;

  try {
    await bookingsService.updateBooking(lodgeId, existing.id, input, null);
  } catch (err) {
    if (err instanceof ApiError && err.statusCode < 500) {
      return { status: 'NEEDS_ATTENTION', code: 'CONFLICT', message: err.message, bookingId: existing.id };
    }
    throw err;
  }
  const ota = mapper.otaOf(payload);
  await pool
    .request()
    .input('id', sql.BigInt, existing.id)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('pah', sql.Bit, ota.pah ? 1 : 0)
    .input('commission', sql.Decimal(10, 2), ota.commission)
    .input('requests', sql.NVarChar(sql.MAX), ota.specialRequests)
    .input('mealPlan', sql.NVarChar(10), ota.mealPlan)
    .input('email', sql.NVarChar(200), ota.guestEmail)
    .input('address', sql.NVarChar(500), ota.guestAddress)
    .input('tax', sql.Decimal(10, 2), ota.tax)
    .input('tcs', sql.Decimal(10, 2), ota.tcs)
    .input('tds', sql.Decimal(10, 2), ota.tds)
    .query(
      `UPDATE dbo.bookings
       SET pah = @pah, ota_commission = @commission, special_requests = @requests,
           meal_plan = @mealPlan, guest_email = @email, guest_address = @address, ota_tax = @tax, ota_tcs = @tcs, ota_tds = @tds,
           ota_prepaid_amount = CASE WHEN @pah = 1 THEN NULL ELSE total_price END
       WHERE id = @id AND lodge_id = @lodgeId`
    );
  return { status: 'APPLIED', message: 'Booking updated.', bookingId: existing.id };
}

async function applyCancel(ctx) {
  const { lodgeId, base } = ctx;
  const existing = await findBooking(lodgeId, base.channel, base.externalBookingId);
  if (!existing) return { status: 'IGNORED', code: 'NOT_FOUND', message: `Booking ${base.externalBookingId} from ${base.channel} was not found.` };
  if (existing.status === 'CANCELLED') {
    return { status: 'IGNORED', code: 'ALREADY_CANCELLED', message: `Booking ${base.externalBookingId} from ${base.channel} is already cancelled.`, bookingId: existing.id };
  }
  if (existing.status !== 'BOOKED') {
    return {
      status: 'NEEDS_ATTENTION',
      code: 'STAY_STATE',
      message: `Cancelled on the OTA but the stay is ${existing.status}; settle it by hand.`,
      bookingId: existing.id,
    };
  }
  try {
    await bookingsService.cancelBooking(lodgeId, existing.id, { reason: `Cancelled by OTA (${base.channel})`, notify: false });
  } catch (err) {
    if (err instanceof ApiError && err.statusCode < 500) {
      return { status: 'NEEDS_ATTENTION', code: 'CONFLICT', message: err.message, bookingId: existing.id };
    }
    throw err;
  }
  return { status: 'APPLIED', message: 'Booking cancelled.', bookingId: existing.id };
}

const HANDLERS = { book: applyBook, modify: applyModify, cancel: applyCancel };

// What the sender is told for each way a delivery can fail. 409 is "your
// request is fine, but the state of our books does not allow it".
const HTTP_FOR = {
  DUPLICATE: 409,
  ALREADY_CANCELLED: 409,
  NOT_FOUND: 404,
  NO_MAPPING: 422,
  NO_ROOM: 409,
  STAY_STATE: 409,
  CONFLICT: 409,
};

const failure = (message, statusCode, code) => Object.assign(new ApiError(message, statusCode), { code });

// Rules that depend on today's date; the catch-up from Aiosell passes none.
const limits = () => ({ today: todayIst(), maxAdvanceDays: Number(process.env.AIOSELL_MAX_ADVANCE_DAYS) || 365, maxNights: 90 });

// Entry point. Resolves only when the booking really was created, changed or
// cancelled; every other outcome throws an ApiError with the reason (and a
// machine-readable `code`), so the webhook never reports success it did not
// achieve. Real faults (database down) throw too and come out as 5xx.
// `lenient` skips the rules about today's date, for replays (catch-up, "Try placing
// again") of a booking whose stay may already be under way.
async function handleReservation(payload, { lenient = false } = {}) {
  const list = mapper.problems(payload, lenient ? {} : limits());
  if (list.length) throw Object.assign(new ApiError(list.join(' '), 400), { errors: list, code: 'INVALID_REQUEST' });

  const base = {
    hotelCode: payload.hotelCode.trim(),
    channel: mapper.channelKey(payload.channel),
    externalBookingId: payload.bookingId.trim(),
    action: payload.action,
  };
  const connection = await findConnection(base.hotelCode);
  if (!connection || !connection.enabled) {
    const message = connection ? 'Online bookings are switched off for this hotel.' : `Hotel code '${base.hotelCode}' is not registered.`;
    await record({ ...base, lodgeId: connection?.lodgeId, payload, status: 'IGNORED', message });
    throw failure(message, connection ? 403 : 404, connection ? 'SWITCHED_OFF' : 'UNKNOWN_HOTEL');
  }

  const outcome = await HANDLERS[payload.action]({ lodgeId: connection.lodgeId, payload, base: { ...base, ...mapper.otaOf(payload) } });
  await record({ ...base, lodgeId: connection.lodgeId, payload, ...outcome });
  if (outcome.status === 'APPLIED') {
    await touch(connection.lodgeId);
    return {
      message: { book: 'Reservation Updated Successfully', modify: 'Reservation Modified Successfully', cancel: 'Reservation Cancelled Successfully' }[payload.action],
      status: outcome.status,
      detail: outcome.message,
    };
  }
  if (outcome.status === 'NEEDS_ATTENTION') {
    logger.warn({ lodgeId: connection.lodgeId, bookingId: base.externalBookingId, message: outcome.message }, 'OTA booking needs attention');
  }
  throw failure(outcome.message, HTTP_FOR[outcome.code] ?? 409, outcome.code);
}

// Catch up on what the webhook may have missed (our server was down for longer
// than Aiosell's three retries, say). Asks Aiosell for the reservations of the
// next 90 days and applies only what is wrong here: a booking we never
// received is added, a cancellation we never saw is applied. Nothing we
// already hold is rewritten, so running it often does no harm.
async function reconcileLodge(lodgeId, hotelCode) {
  const from = todayIst();
  const list = await client.fetchReservations(hotelCode, from, push.addDays(from, 90));
  const counts = { checked: 0, added: 0, cancelled: 0, failed: 0 };
  for (const r of Array.isArray(list) ? list : []) {
    counts.checked += 1;
    try {
      const payload = { ...r, hotelCode };
      if (mapper.validate(payload)) continue;
      const existing = await findBooking(lodgeId, mapper.channelKey(payload.channel), payload.bookingId.trim());
      if (payload.action === 'cancel') {
        if (existing && existing.status === 'BOOKED') {
          await handleReservation(payload, { lenient: true });
          counts.cancelled += 1;
        }
      } else if (!existing) {
        await handleReservation({ ...payload, action: 'book' }, { lenient: true });
        counts.added += 1;
      }
    } catch (err) {
      counts.failed += 1;
      logger.warn({ err, lodgeId }, 'Could not reconcile one Aiosell reservation');
    }
  }
  return counts;
}

async function reconcileAll() {
  if (!client.configured()) return;
  const pool = await getPool();
  const rows = (await pool.request().query(`SELECT c.lodge_id, c.hotel_code FROM dbo.channel_connections c JOIN dbo.lodge_settings ls ON ls.lodge_id = c.lodge_id AND ls.channel_manager = 1 WHERE c.is_enabled = 1`)).recordset;
  for (const row of rows) {
    try {
      const counts = await reconcileLodge(Number(row.lodge_id), row.hotel_code);
      if (counts.added || counts.cancelled) logger.info({ lodgeId: Number(row.lodge_id), ...counts }, 'Aiosell reconcile applied missed reservations');
    } catch (err) {
      logger.error({ err, lodgeId: Number(row.lodge_id), body: err.body }, 'Aiosell reconcile failed');
    }
  }
}

const todayIst = () => new Date(Date.now() + 5.5 * 3600_000).toISOString().slice(0, 10);

module.exports = { handleReservation, reconcileLodge, reconcileAll };
