const crypto = require('crypto');

// Pure translation between an Aiosell reservation payload and what this
// system's booking service takes. No I/O here, so it can be tested without a
// database. See aiosell-api-context.md (project root) for the payload.

const ACTIONS = new Set(['book', 'modify', 'cancel']);

// "Authorization: Basic base64(user:pass)" against the configured pair.
// Constant-time on a hash of each side, so neither a wrong length nor an early
// mismatch shows in the timing.
function credentialsMatch(header, user, pass) {
  if (!header || !/^Basic /i.test(header) || !user || !pass) return false;
  const decoded = Buffer.from(header.slice(6).trim(), 'base64').toString('utf8');
  const digest = (v) => crypto.createHash('sha256').update(v).digest();
  return crypto.timingSafeEqual(digest(decoded), digest(`${user}:${pass}`));
}

// The card block is never kept: not logged, not stored (PCI-DSS). Everything
// else is kept as the audit record of what Aiosell sent.
function stripCard(payload) {
  const { creditCard, ...rest } = payload || {};
  return rest;
}

// What a payload must have before anything is done with it.
function validate(payload) {
  if (!payload || typeof payload !== 'object') return 'Body must be a JSON object.';
  if (!ACTIONS.has(payload.action)) return 'action must be book, modify or cancel.';
  for (const key of ['hotelCode', 'channel', 'bookingId']) {
    if (typeof payload[key] !== 'string' || !payload[key].trim()) return `${key} is required.`;
    if (payload[key].trim().length > 100) return `${key} is too long.`;
  }
  if (payload.action !== 'cancel') {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(payload.checkin || '') || !/^\d{4}-\d{2}-\d{2}$/.test(payload.checkout || '')) {
      return 'checkin and checkout must be YYYY-MM-DD.';
    }
    if (payload.checkout <= payload.checkin) return 'checkout must be after checkin.';
    if (!Array.isArray(payload.rooms) || payload.rooms.length === 0) return 'rooms is required.';
    for (const r of payload.rooms) {
      if (!r || typeof r.roomCode !== 'string' || !r.roomCode.trim()) return 'Every room needs a roomCode.';
    }
  }
  return null;
}

// Channels are matched and stored lowercase: "Goibibo" and "goibibo" are one.
const channelKey = (channel) => String(channel).trim().toLowerCase();

const round2 = (n) => Math.round((Number(n) + Number.EPSILON) * 100) / 100;

// Untrusted JSON: a number or nothing, text cut to its column. A stray "abc" or
// object would otherwise fail the SQL parameter (a 500, so Aiosell retries).
const num = (v) => (v === null || v === '' || typeof v === 'object' || !Number.isFinite(Number(v)) ? null : Number(v));
const text = (v, max) => (v == null || typeof v === 'object' ? null : String(v).slice(0, max));

function datesBetween(checkin, checkout) {
  const out = [];
  for (let d = new Date(`${checkin}T00:00:00Z`); d < new Date(`${checkout}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + 1)) {
    out.push(d.toISOString().slice(0, 10));
  }
  return out;
}

// What the OTA charged for each night of one room. Uses the per-night
// sellRate Aiosell sends; if those are missing or don't cover the stay, falls
// back to splitting the booking amount evenly over the nights and rooms so the
// stored total still equals what the OTA reports.
function nightsOf(payload, room) {
  const dates = datesBetween(payload.checkin, payload.checkout);
  const prices = Array.isArray(room.prices) ? room.prices : [];
  const byDate = new Map(prices.map((p) => [p.date, Number(p.sellRate)]));
  if (dates.every((d) => Number.isFinite(byDate.get(d)))) {
    return dates.map((date) => ({ date, amount: round2(byDate.get(date)) }));
  }
  const total = num(payload.amount?.amountAfterTax) ?? num(payload.amount?.amountBeforeTax) ?? 0;
  const share = total / Math.max(1, payload.rooms.length) / dates.length;
  return dates.map((date) => ({ date, amount: round2(share) }));
}

function guestOf(payload) {
  const g = payload.guest || {};
  const name = [g.firstName, g.lastName].filter(Boolean).join(' ').trim() || payload.rooms?.[0]?.guestName || '';
  return {
    name: (name || `${payload.channel} guest`).slice(0, 200),
    // Often masked or withheld by the OTA; kept as sent, and ignored by the
    // customer record when it isn't a real number.
    phone: String(g.phone || '').trim().slice(0, 20),
  };
}

function partyOf(payload) {
  const adults = payload.rooms.reduce((n, r) => n + (Number(r.occupancy?.adults) || 0), 0);
  const children = payload.rooms.reduce((n, r) => n + (Number(r.occupancy?.children) || 0), 0);
  return { numGuests: Math.max(1, adults + children), numChildren: children };
}

// roomIds[i] is the room assigned to payload.rooms[i].
function buildBookingInput(payload, roomIds) {
  const guest = guestOf(payload);
  return {
    guestName: guest.name,
    guestPhone: guest.phone,
    ...partyOf(payload),
    checkInDate: payload.checkin,
    checkOutDate: payload.checkout,
    rooms: payload.rooms.map((r, i) => ({
      roomId: roomIds[i],
      checkInDate: payload.checkin,
      checkOutDate: payload.checkout,
      otaNights: nightsOf(payload, r),
    })),
    guests: [],
    vehicles: [],
    skipAdvanceReceipt: true,
    sendWhatsApp: false,
    ota: otaOf(payload),
  };
}

// 'executive-d-cp' -> 'CP'. The last part of a rate plan code is its meal plan
// (EP room only, CP breakfast, MAP half board, AP full board); anything else is unknown.
function mealPlanOf(payload) {
  const tail = String(payload.rooms?.[0]?.rateplanCode || '').split('-').pop().toUpperCase();
  return ['EP', 'CP', 'MAP', 'AP'].includes(tail) ? tail : null;
}

function addressOf(g) {
  const a = g?.address || {};
  return [a.line1, a.city, a.state, a.zipCode, a.country].filter(Boolean).join(', ') || null;
}

function otaOf(payload) {
  return {
    mealPlan: mealPlanOf(payload),
    guestEmail: text(payload.guest?.email, 200) || null,
    guestAddress: text(addressOf(payload.guest), 500),
    bookedOn: text(payload.bookedOn, 30),
    tax: num(payload.amount?.tax),
    tcs: num(payload.amount?.tcs),
    tds: num(payload.amount?.tds),
    channel: channelKey(payload.channel),
    externalBookingId: payload.bookingId.trim(),
    cmBookingId: text(payload.cmBookingId, 100),
    pah: payload.pah === true || payload.pah === 'true',
    commission: num(payload.amount?.commission),
    specialRequests: text(payload.specialRequests, 4000),
  };
}

module.exports = {
  credentialsMatch,
  stripCard,
  validate,
  channelKey,
  nightsOf,
  guestOf,
  partyOf,
  buildBookingInput,
  otaOf,
  mealPlanOf,
};
