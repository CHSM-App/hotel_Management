const path = require('path');
const fs = require('fs');
const {
  DATE_RE,
  roomsField,
  createBookingSchema,
  pastBookingExtrasSchema,
  istDateOf,
  checkInSchema,
  updateBookingSchema,
  checkOutSchema,
  cancelBookingSchema,
  bookingDraftSchema,
} = require('./bookings.schema');
const bookingsService = require('./bookings.service');
const { scanIds } = require('./idScan.service');
const draftsService = require('./drafts.service');
const pricingService = require('../pricing/pricing.service');
const { ApiError } = require('../../middleware/errorHandler');
const { parseClientTime } = require('./clientTime');
const { UPLOAD_DIR } = require('../../middleware/idProofUpload');

// One sentence for both doors, because they are the same requirement asked at
// different moments, and two wordings would read as two different rules.
const IDENTIFY_MSG = 'Upload the guest’s ID proof (image or PDF), or enter the ID number.';

// "3,5:2" — one of charge 3, two of charge 5. A bare id keeps meaning one,
// which is every link and bookmark that predates counts.
const parseChargeIds = pricingService.parseChargeSelections;

// A quote is a preview typed into live, so a half-entered or absent concession
// just prices the stay at full price rather than erroring at the guest-facing
// desk. The real validation happens in the schema when the booking is saved.
function parseDiscountAmount(raw) {
  if (raw == null || String(raw).trim() === '') return 0;
  const value = Number(raw);
  return Number.isFinite(value) && value > 0 ? value : 0;
}

// Read-only leftover: the rate a stay was booked at before concessions
// replaced the override. Nothing sets it any more, but the edit form of a
// booking that carries one has to quote against it, or the total on screen
// wouldn't be the total the save produces.
function parseBasePriceOverride(raw) {
  if (raw == null || String(raw).trim() === '') return null;
  const value = Number(raw);
  return Number.isFinite(value) && value > 0 ? value : null;
}

function parseDateRange(query) {
  const checkInDate = String(query.checkInDate || '');
  const checkOutDate = String(query.checkOutDate || '');
  if (!DATE_RE.test(checkInDate) || !DATE_RE.test(checkOutDate)) {
    throw new ApiError('Choose a valid date range.', 400);
  }
  if (checkOutDate <= checkInDate) {
    throw new ApiError('Check-out date must be after check-in date.', 400);
  }
  return { checkInDate, checkOutDate };
}

function parseFromToRange(query) {
  const fromDate = String(query.fromDate || '');
  const toDate = String(query.toDate || '');
  if (!DATE_RE.test(fromDate) || !DATE_RE.test(toDate) || toDate < fromDate) {
    throw new ApiError('Choose a valid date range.', 400);
  }
  return { fromDate, toDate };
}

async function listAvailableRoomsHandler(req, res, next) {
  try {
    const { checkInDate, checkOutDate } = parseDateRange(req.query);
    // Already { rooms, conflicts } — the service reports what is holding the
    // rooms it left out, not just which ones are free.
    const result = await bookingsService.listAvailableRooms(req.user.lodgeId, checkInDate, checkOutDate);
    res.json(result);
  } catch (err) {
    next(err);
  }
}

async function listAvailableRoomsForBookingHandler(req, res, next) {
  try {
    const checkOutDate = String(req.query.checkOutDate || '');
    if (!DATE_RE.test(checkOutDate)) {
      throw new ApiError('Choose a valid check-out date.', 400);
    }
    // Optional: an edit that is also moving the arrival asks against the range
    // it is proposing, not the one on file. Omitted keeps the stored date.
    const checkInDate = String(req.query.checkInDate || '');
    if (checkInDate && !DATE_RE.test(checkInDate)) {
      throw new ApiError('Choose a valid check-in date.', 400);
    }
    const result = await bookingsService.listAvailableRoomsForBooking(
      req.user.lodgeId,
      Number(req.params.id),
      checkOutDate,
      checkInDate || null
    );
    res.json(result);
  } catch (err) {
    next(err);
  }
}

async function listAvailableBedsHandler(req, res, next) {
  try {
    const roomId = Number(req.query.roomId);
    if (!roomId) {
      throw new ApiError('Choose a room.', 400);
    }
    const { checkInDate, checkOutDate } = parseDateRange(req.query);
    const excludeBookingId = req.query.bookingId ? Number(req.query.bookingId) : null;
    const result = await bookingsService.listAvailableBeds(
      req.user.lodgeId,
      roomId,
      checkInDate,
      checkOutDate,
      excludeBookingId
    );
    res.json(result);
  } catch (err) {
    next(err);
  }
}

async function listBookingsHandler(req, res, next) {
  try {
    const filter = req.query.fromDate || req.query.toDate ? parseFromToRange(req.query) : {};
    const bookings = await bookingsService.listBookings(req.user.lodgeId, filter);
    res.json({ bookings });
  } catch (err) {
    next(err);
  }
}

async function priceQuoteHandler(req, res, next) {
  try {
    // Several rooms at once: `rooms` is a JSON list of the same room objects a
    // booking is saved with. The single-room query below is unchanged.
    if (req.query.rooms) {
      const parsedRooms = roomsField().safeParse(parseJsonArrayField(req.query.rooms));
      if (!parsedRooms.success) {
        throw new ApiError(parsedRooms.error.issues[0].message, 400);
      }
      const { checkInDate, checkOutDate } = parseDateRange(req.query);
      const result = await bookingsService.quoteBooking(req.user.lodgeId, {
        rooms: parsedRooms.data,
        checkInDate,
        checkOutDate,
        discountAmount: parseDiscountAmount(req.query.discountAmount),
      });
      return res.json(result);
    }
    const roomId = Number(req.query.roomId);
    if (!roomId) {
      throw new ApiError('Choose a room.', 400);
    }
    const { checkInDate, checkOutDate } = parseDateRange(req.query);
    const chargeIds = parseChargeIds(req.query.chargeIds);
    const bedId = req.query.bedId ? Number(req.query.bedId) : null;
    // "3,5" — several beds picked at once. Comma-separated to match every
    // other multi-value query param on this endpoint (chargeIds).
    const bedIds = req.query.bedIds
      ? String(req.query.bedIds)
          .split(',')
          .map(Number)
          .filter((n) => Number.isInteger(n) && n > 0)
      : null;
    const result = await bookingsService.priceStay(
      req.user.lodgeId,
      roomId,
      checkInDate,
      checkOutDate,
      chargeIds,
      parseBasePriceOverride(req.query.basePriceOverride),
      parseDiscountAmount(req.query.discountAmount),
      bedId,
      bedIds
    );
    res.json(result);
  } catch (err) {
    next(err);
  }
}

async function getTapeChartHandler(req, res, next) {
  try {
    const startDate = String(req.query.startDate || '');
    const endDate = String(req.query.endDate || '');
    if (!DATE_RE.test(startDate) || !DATE_RE.test(endDate) || endDate <= startDate) {
      throw new ApiError('Choose a valid date range.', 400);
    }
    const result = await bookingsService.getTapeChart(req.user.lodgeId, startDate, endDate);
    res.json(result);
  } catch (err) {
    next(err);
  }
}

// Guests this property has had before, matched on a partly-typed name. Runs
// per keystroke from the booking form, so a query too short to narrow anything
// down comes back empty rather than with the first eight names on file.
async function searchGuestsHandler(req, res, next) {
  try {
    const guests = await bookingsService.searchGuests(req.user.lodgeId, req.query.q);
    res.json({ guests });
  } catch (err) {
    next(err);
  }
}

// Photos in, guests out. Nothing is stored or logged from the images.
async function scanIdsHandler(req, res, next) {
  try {
    res.json(await scanIds({ lodgeId: req.user.lodgeId, userId: req.user.sub, files: req.files || [] }));
  } catch (err) {
    next(err);
  }
}

async function getPastWindowHandler(req, res, next) {
  try {
    const side = req.query.billingSide === 'NON_GST' ? 'NON_GST' : 'GST';
    res.json({ window: await bookingsService.getPastWindow(req.user.lodgeId, side) });
  } catch (err) {
    next(err);
  }
}

async function getEditWindowHandler(req, res, next) {
  try {
    const window = await bookingsService.getEditWindow(req.user.lodgeId, Number(req.params.id));
    res.json({ window });
  } catch (err) {
    next(err);
  }
}

async function getBookingHandler(req, res, next) {
  try {
    const booking = await bookingsService.getBooking(req.user.lodgeId, Number(req.params.id));
    res.json({ booking });
  } catch (err) {
    next(err);
  }
}

async function listBookingEditsHandler(req, res, next) {
  try {
    res.json({ edits: await bookingsService.listBookingEdits(req.user.lodgeId, Number(req.params.id)) });
  } catch (err) {
    next(err);
  }
}

// The platform details ride in the multipart form as a JSON object. Anything
// unreadable is left for the schema to refuse.
function parseOtaField(body) {
  if (typeof body.ota !== 'string') return;
  try {
    body.ota = JSON.parse(body.ota);
  } catch {
    /* the schema says what is wrong */
  }
}

function parseJsonArrayField(value) {
  if (typeof value !== 'string') return [];
  try {
    const parsed = JSON.parse(value);
    return Array.isArray(parsed) ? parsed : [];
  } catch {
    return [];
  }
}

// Each additional guest's file arrives as "guestIdProofDocument_<index>",
// matching the position of that guest in the parsed `guests` array.
function attachGuestFiles(guests, files) {
  const guestFileByIndex = new Map();
  for (const file of files) {
    const match = /^guestIdProofDocument_(\d+)$/.exec(file.fieldname);
    if (match) guestFileByIndex.set(Number(match[1]), file.filename);
  }
  return guests.map((guest, index) => ({
    // Only an edit carries one, where it says which existing row this guest
    // is; create leaves it undefined and every guest is an insert.
    id: guest.id,
    name: guest.name,
    phone: guest.phone || null,
    idProofType: guest.idProofType || null,
    idProofNumber: guest.idProofNumber || null,
    address: guest.address?.trim() || null,
    idProofDocument: guestFileByIndex.get(index) || null,
    isChild: Boolean(guest.isChild),
  }));
}

// The one rule for ID documents on a new stay, primary and additional guests
// alike: a file uploaded now wins (reception attaching one is them saying this
// card is the one to keep); otherwise a returning guest's document is copied
// from the stay their suggestion was read off; otherwise none. Every copy is
// pushed onto `carried` so a failed save can delete it — multer never saw
// those, so they are not in req.files.
async function resolveIdProofs(lodgeId, data, files, carried) {
  const primaryFile = files.find((file) => file.fieldname === 'idProofDocument');
  let primary = primaryFile ? primaryFile.filename : null;
  if (!primary && data.idProofFromBookingId) {
    primary = await bookingsService.copyIdProofFromBooking(lodgeId, data.idProofFromBookingId);
    // The carry-over was asked for and couldn't be honoured: the stay's
    // document has gone from disk since the suggestion was drawn. Said as its
    // own error, because "upload the ID proof" in answer to a form that just
    // showed one on file reads as the form having lost track of itself.
    if (!primary) {
      throw new ApiError('That guest’s ID proof is no longer on file — please upload it again.', 400);
    }
    carried.push(primary);
  }

  const guests = attachGuestFiles(data.guests, files);
  for (let i = 0; i < guests.length; i++) {
    const from = data.guests[i].idProofFromBookingId;
    if (guests[i].idProofDocument || !from) continue;
    // An additional guest's ID is optional, so a copy that can't be made just
    // leaves the row without one rather than failing the booking.
    const copy = await bookingsService.copyIdProofFromBooking(lodgeId, from);
    if (copy) {
      guests[i].idProofDocument = copy;
      carried.push(copy);
    }
  }
  return { primary, guests };
}

// Changing a price while booking takes the same access as the rate card.
const pricesLocked = (req) => !req.permissions.includes('rooms.manage');

// A stay that already happened: same fields as a new booking, plus when the guest
// really arrived and left and how the bill was paid. The stay dates come from the
// two timestamps, so the form only asks for each once.
async function createPastBookingHandler(req, res, next) {
  const files = req.files || [];
  const carried = [];
  const cleanupUploads = () => {
    for (const file of files) fs.unlink(file.path, () => {});
    for (const name of carried) fs.unlink(path.join(UPLOAD_DIR, name), () => {});
  };
  try {
    const body = { ...req.body };
    body.switchableCharges = parseJsonArrayField(body.switchableCharges ?? body.switchableChargeIds);
    body.vehicles = parseJsonArrayField(body.vehicles);
    body.guests = parseJsonArrayField(body.guests);
    body.advanceLines = parseJsonArrayField(body.advanceLines);
    body.paymentLines = parseJsonArrayField(body.paymentLines);
    body.roomTimes = parseJsonArrayField(body.roomTimes);
    if (typeof body.bedIds === 'string') body.bedIds = parseJsonArrayField(body.bedIds);
    if (typeof body.rooms === 'string') body.rooms = parseJsonArrayField(body.rooms);
    if (body.ota) throw new ApiError('A platform booking can’t be added as a past booking.', 400);

    const extras = pastBookingExtrasSchema.safeParse(body);
    if (!extras.success) throw new ApiError(extras.error.issues[0].message, 400);
    const { checkedInAt, checkedOutAt } = extras.data;

    const parsed = createBookingSchema.safeParse({
      ...body,
      checkInDate: istDateOf(checkedInAt),
      checkOutDate: istDateOf(checkedOutAt),
    });
    if (!parsed.success) throw new ApiError(parsed.error.issues[0].message, 400);

    const ids = await resolveIdProofs(req.user.lodgeId, parsed.data, files, carried);
    const result = await bookingsService.createPastBooking(req.user.lodgeId, req.user.sub, {
      ...parsed.data,
      ...extras.data,
      lockPrices: pricesLocked(req),
      idProofDocument: ids.primary,
      guests: ids.guests,
    });
    res.status(201).json(result);
  } catch (err) {
    cleanupUploads();
    next(err);
  }
}

async function createBookingHandler(req, res, next) {
  const files = req.files || [];
  // A booking that fails to save leaves nothing behind on disk — including the
  // copies taken of returning guests' documents (see resolveIdProofs).
  const carried = [];
  const cleanupUploads = () => {
    for (const file of files) fs.unlink(file.path, () => {});
    for (const name of carried) fs.unlink(path.join(UPLOAD_DIR, name), () => {});
  };
  try {
    const body = { ...req.body };
    body.switchableCharges = parseJsonArrayField(body.switchableCharges ?? body.switchableChargeIds);
    body.vehicles = parseJsonArrayField(body.vehicles);
    body.guests = parseJsonArrayField(body.guests);
    body.advanceLines = parseJsonArrayField(body.advanceLines);
    // bedIds arrives as a JSON array string (several beds picked at once);
    // a lone bedId (a plain field, not JSON) is the older single-bed shape
    // and is left alone for the schema to coerce as before.
    if (typeof body.bedIds === 'string') body.bedIds = parseJsonArrayField(body.bedIds);
    // The rooms list rides in the same multipart form, as a JSON array string.
    if (typeof body.rooms === 'string') body.rooms = parseJsonArrayField(body.rooms);
    parseOtaField(body);

    const parsed = createBookingSchema.safeParse(body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }

    // A past night can't be sold as a live booking: that skips the invoice
    // window the past-booking route (POST /bookings/past) checks. Checked here,
    // not in createBooking, since that route and the channel manager reuse it
    // with past dates on purpose. An offline replay records a real arrival.
    const offlineReplay = req.get('X-Offline-Replay') === '1';
    const earliest = [parsed.data.checkInDate, ...(parsed.data.rooms || []).map((r) => r.checkInDate)]
      .filter(Boolean)
      .sort()[0];
    if (!offlineReplay && earliest && earliest < bookingsService.earliestCheckInIST()) {
      throw new ApiError('That date has already passed. Past stays can only be added as a past booking.', 400);
    }

    const ids = await resolveIdProofs(req.user.lodgeId, parsed.data, files, carried);

    // A walk-in booking claims its ID proof type up front, so proof of it must
    // arrive with it: a document — uploaded now or carried from a previous stay
    // — or the number read off the card. Either satisfies this; the type on its
    // own does not, because "AADHAAR" with nothing after it records that staff
    // opened the dropdown, not that they saw an ID. A pre-reservation omits
    // idProofType entirely and defers all of it to check-in.
    if (parsed.data.idProofType && !ids.primary && !parsed.data.idProofNumber) {
      throw new ApiError(IDENTIFY_MSG, 400);
    }

    const warnings = [];
    const result = await bookingsService.createBooking(req.user.lodgeId, req.user.sub, {
      ...parsed.data,
      idProofDocument: ids.primary,
      guests: ids.guests,
      offlineReplay,
      warnings,
      lockPrices: pricesLocked(req),
    });
    res.status(201).json(warnings.length ? { ...result, warnings } : result);
  } catch (err) {
    cleanupUploads();
    next(err);
  }
}

// The row says a document is on file and the disk disagrees. Worth its own
// sentence rather than a bare "Not found": the booking is fine, the guest is
// fine, and what reception has to do — ask for the card again — is not
// something "Not found" tells them.
//
// The likeliest cause is a deploy that replaced backend/ with UPLOAD_ROOT
// unset, which is what config/uploadRoot.js refuses to boot without in
// production. Left as a 404 because the file genuinely is not there.
const ID_PROOF_GONE = 'That ID proof is no longer on file — please ask the guest for it again.';

// sendFile's own error path is avoided rather than handled: it raises an
// http-errors 404 whose message is the raw ENOENT, absolute path included, and
// a route should not depend on the error handler to keep that off the screen.
async function sendIdProof(res, filename) {
  if (!(await bookingsService.idProofExists(filename))) {
    throw new ApiError(ID_PROOF_GONE, 404);
  }
  // basename, not the stored string: the filename comes out of the database,
  // and joining it unexamined is how "../.." reaches somewhere it should not.
  // The upload middleware writes UUID names, so this can only ever be a no-op
  // — which is the point of it being here anyway.
  //
  // Same Cross-Origin-Resource-Policy relaxation as expenses.controller.js —
  // otherwise a cross-origin fetch (e.g. a Flutter web build) is silently
  // blocked by the browser even though CORS allows the origin.
  res.setHeader('Cross-Origin-Resource-Policy', 'cross-origin');
  res.sendFile(path.join(UPLOAD_DIR, path.basename(filename)));
}

async function getIdProofHandler(req, res, next) {
  try {
    const filename = await bookingsService.getIdProofFilename(req.user.lodgeId, Number(req.params.id));
    await sendIdProof(res, filename);
  } catch (err) {
    next(err);
  }
}

async function getGuestIdProofHandler(req, res, next) {
  try {
    const filename = await bookingsService.getGuestIdProofFilename(
      req.user.lodgeId,
      Number(req.params.id),
      Number(req.params.guestId)
    );
    await sendIdProof(res, filename);
  } catch (err) {
    next(err);
  }
}

async function checkInHandler(req, res, next) {
  const files = req.files || [];
  const cleanupUploads = () => {
    for (const file of files) fs.unlink(file.path, () => {});
  };
  try {
    const body = { ...req.body };
    body.guests = parseJsonArrayField(body.guests);
    body.vehicles = parseJsonArrayField(body.vehicles);
    body.advanceLines = parseJsonArrayField(body.advanceLines);

    const parsed = checkInSchema.safeParse(body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }

    const primaryFile = files.find((file) => file.fieldname === 'idProofDocument');
    if (parsed.data.idProofType && !primaryFile && !parsed.data.idProofNumber) {
      throw new ApiError(IDENTIFY_MSG, 400);
    }

    // The moment the guest really arrived, when the desk recorded it offline.
    const checkedInAt = parseClientTime(parsed.data.checkedInAt, 'The check-in time');

    // /:id/rooms/:roomId/check-in brings one room in; /:id/check-in every room
    // whose date has come.
    // The desk app replaying something already done at the desk: the server
    // records it and reports oddities as warnings rather than refusing it.
    const warnings = [];
    const booking = await bookingsService.checkIn(req.user.lodgeId, Number(req.params.id), {
      ...parsed.data,
      checkedInAt,
      idProofDocument: primaryFile ? primaryFile.filename : null,
      guests: attachGuestFiles(parsed.data.guests, files),
    }, req.user.sub, {
      roomId: req.params.roomId ? Number(req.params.roomId) : null,
      offlineReplay: req.get('X-Offline-Replay') === '1',
      warnings,
    });
    const room = booking.rooms?.find((r) => String(r.roomId) === String(req.params.roomId));
    res.locals.editLog = {
      changes: [
        { field: 'Checked in', from: null, to: room ? `Room ${room.roomNumber}` : 'All rooms due' },
        ...(parsed.data.advanceAmount > 0
          ? [{ field: 'Advance collected', from: null, to: `₹${parsed.data.advanceAmount}` }]
          : []),
      ],
    };
    res.json({ booking, warnings });
  } catch (err) {
    cleanupUploads();
    next(err);
  }
}

// An edit carries the same shapes a booking is created with — the party, the
// vehicles, a replacement ID proof — so it arrives as multipart too, and the
// array fields arrive as JSON strings. Absent stays absent: a save that only
// changes the phone number must not read as "clear the guests", so the fields
// are only parsed when they were actually sent.
async function updateBookingHandler(req, res, next) {
  const files = req.files || [];
  const cleanupUploads = () => {
    for (const file of files) fs.unlink(file.path, () => {});
  };
  try {
    const body = { ...req.body };
    // A client still sending the pre-quantity field means one of each, and
    // must keep its three-way meaning: absent stays absent, [] still clears.
    if (body.switchableCharges === undefined && body.switchableChargeIds !== undefined) {
      body.switchableCharges = body.switchableChargeIds;
    }
    if (body.switchableCharges !== undefined && typeof body.switchableCharges === 'string') {
      body.switchableCharges = parseJsonArrayField(body.switchableCharges);
    }
    if (body.guests !== undefined) body.guests = parseJsonArrayField(body.guests);
    if (body.vehicles !== undefined) body.vehicles = parseJsonArrayField(body.vehicles);
    // Same JSON-array shape as create — a lone bedId (plain field) is still
    // the single-bed shape and reaches the schema untouched.
    if (typeof body.bedIds === 'string') body.bedIds = parseJsonArrayField(body.bedIds);
    if (typeof body.rooms === 'string') body.rooms = parseJsonArrayField(body.rooms);

    parseOtaField(body);
    const parsed = updateBookingSchema.safeParse(body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }

    const primaryFile = files.find((file) => file.fieldname === 'idProofDocument');
    const { editLog, ...booking } = await bookingsService.updateBooking(req.user.lodgeId, Number(req.params.id), {
      ...parsed.data,
      lockPrices: pricesLocked(req),
      idProofDocument: primaryFile ? primaryFile.filename : null,
      // Only when the party was sent at all — attachGuestFiles maps by
      // position, and mapping an absent list would turn it into an empty one.
      guests: parsed.data.guests && attachGuestFiles(parsed.data.guests, files),
    }, req.user.sub);
    res.locals.editLog = editLog; // read by middleware/bookingEditLog.js
    res.json({ booking });
  } catch (err) {
    cleanupUploads();
    next(err);
  }
}

// The rooms whose check-out is due soon or already past it, for the bell in
// the nav bar — the same deadline getOverstayHandler reads for one
// booking, swept across every room currently checked in.
async function listCheckoutAlertsHandler(req, res, next) {
  try {
    const alerts = await bookingsService.listCheckoutAlerts(req.user.lodgeId);
    res.json({ alerts });
  } catch (err) {
    next(err);
  }
}

// The check-in mirror of listCheckoutAlertsHandler — today's arrivals due
// soon or already overdue.
async function listCheckinAlertsHandler(req, res, next) {
  try {
    const alerts = await bookingsService.listCheckinAlerts(req.user.lodgeId);
    res.json({ alerts });
  } catch (err) {
    next(err);
  }
}

// Rooms where an overstaying guest clashes with the next booked guest (arriving
// today, tomorrow or overdue) — the popup shown to booking staff on login.
async function listOverstayConflictsHandler(req, res, next) {
  try {
    const conflicts = await bookingsService.listOverstayConflicts(req.user.lodgeId);
    res.json({ conflicts });
  } catch (err) {
    next(err);
  }
}

// Read before checkout: how overdue the stay is and whether it ran past its
// booked nights (the overstay prompt). The `lateCheckout` key is a deprecated
// alias kept so app versions installed before the late fee was removed still work.
async function getOverstayHandler(req, res, next) {
  try {
    const overstay = await bookingsService.getOverstay(
      req.user.lodgeId,
      Number(req.params.id),
      new Date(),
      req.params.roomId ? Number(req.params.roomId) : req.query.roomId ? Number(req.query.roomId) : null
    );
    res.json({ overstay, lateCheckout: overstay });
  } catch (err) {
    next(err);
  }
}

// Overstay checkout, "bill the extra nights": sets the room's check-out to the
// given date, or today when none is sent.
async function extendOverstayHandler(req, res, next) {
  try {
    const checkOutDate = req.body?.checkOutDate ?? null;
    if (checkOutDate !== null && !DATE_RE.test(checkOutDate)) {
      throw new ApiError('Enter the check-out date as YYYY-MM-DD.', 400);
    }
    const { editLog, ...booking } = await bookingsService.extendOverstayToToday(
      req.user.lodgeId,
      Number(req.params.id),
      Number(req.params.roomId),
      req.user.sub,
      checkOutDate
    );
    res.locals.editLog = editLog; // read by middleware/bookingEditLog.js
    res.json({ booking });
  } catch (err) {
    next(err);
  }
}

async function checkOutHandler(req, res, next) {
  try {
    // A guest no longer leaves on their own: checkout happens together with the
    // bill and its payment (POST /billing/bookings/:id/settle-checkout), so a
    // stay can never read "checked out" with nothing collected.
    throw new ApiError('Check-out now happens with the bill — open the bill from the booking and collect the balance.', 409);
  } catch (err) {
    next(err);
  }
}

async function cancelBookingHandler(req, res, next) {
  try {
    const parsed = cancelBookingSchema.safeParse(req.body ?? {});
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const booking = await bookingsService.cancelBooking(req.user.lodgeId, Number(req.params.id), parsed.data);
    res.locals.editLog = {
      changes: [
        ['Booking', 'Cancelled'],
        ['Reason', parsed.data.reason],
        ['Refund', parsed.data.refundAmount],
        ['Cancellation charge', parsed.data.cancellationCharge],
      ]
        .filter(([, to]) => to != null)
        .map(([field, to]) => ({ field, from: null, to })),
    };
    res.json({ booking });
  } catch (err) {
    next(err);
  }
}

async function sendBookingWhatsAppHandler(req, res, next) {
  try {
    const whatsapp = await bookingsService.sendBookingWhatsApp(
      req.user.lodgeId,
      Number(req.params.id),
      ['booking', 'welcome', 'cancellation'].includes(req.body?.kind) ? req.body.kind : 'booking'
    );
    res.json({ whatsapp });
  } catch (err) {
    next(err);
  }
}

// ---------------------------------------------------------------------------
// Parked bookings
// ---------------------------------------------------------------------------

function parseDraftBody(body) {
  const parsed = bookingDraftSchema.safeParse(body);
  if (!parsed.success) {
    throw new ApiError(parsed.error.issues[0].message, 400);
  }
  return parsed.data.form;
}

async function listDraftsHandler(req, res, next) {
  try {
    const drafts = await draftsService.listDrafts(req.user.lodgeId);
    res.json({ drafts });
  } catch (err) {
    next(err);
  }
}

async function getDraftHandler(req, res, next) {
  try {
    const draft = await draftsService.getDraft(req.user.lodgeId, Number(req.params.id));
    res.json({ draft });
  } catch (err) {
    next(err);
  }
}

async function createDraftHandler(req, res, next) {
  try {
    const draft = await draftsService.createDraft(req.user.lodgeId, req.user.sub, parseDraftBody(req.body));
    res.status(201).json({ draft });
  } catch (err) {
    next(err);
  }
}

async function updateDraftHandler(req, res, next) {
  try {
    const draft = await draftsService.updateDraft(
      req.user.lodgeId,
      Number(req.params.id),
      parseDraftBody(req.body)
    );
    res.json({ draft });
  } catch (err) {
    next(err);
  }
}

async function deleteDraftHandler(req, res, next) {
  try {
    await draftsService.deleteDraft(req.user.lodgeId, Number(req.params.id));
    res.status(204).end();
  } catch (err) {
    next(err);
  }
}

module.exports = {
  getPastWindowHandler,
  createPastBookingHandler,
  getEditWindowHandler,
  listDraftsHandler,
  getDraftHandler,
  createDraftHandler,
  updateDraftHandler,
  deleteDraftHandler,
  listAvailableRoomsHandler,
  listAvailableRoomsForBookingHandler,
  listAvailableBedsHandler,
  listBookingsHandler,
  searchGuestsHandler,
  priceQuoteHandler,
  getTapeChartHandler,
  getBookingHandler,
  listBookingEditsHandler,
  getIdProofHandler,
  getGuestIdProofHandler,
  createBookingHandler,
  scanIdsHandler,
  checkInHandler,
  updateBookingHandler,
  getOverstayHandler,
  extendOverstayHandler,
  listCheckoutAlertsHandler,
  listCheckinAlertsHandler,
  listOverstayConflictsHandler,
  checkOutHandler,
  cancelBookingHandler,
  sendBookingWhatsAppHandler,
};
