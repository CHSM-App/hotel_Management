const crypto = require('crypto');
const push = require('./channel.push');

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

const MAX_ROOMS = 10;
const AMOUNT_KEYS = ['amountAfterTax', 'amountBeforeTax', 'tax', 'tcs', 'tds', 'commission'];

// A real calendar date: "2026-02-31" has the right shape but is not one (it
// would silently roll over to 3 March).
function isRealDate(s) {
  if (typeof s !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
}

// A number or a numeric string, else null (so 0 stays 0 and '' or {} are not numbers).
const toNumber = (v) => {
  if (typeof v === 'number') return Number.isFinite(v) ? v : null;
  if (typeof v === 'string' && v.trim() !== '' && Number.isFinite(Number(v))) return Number(v);
  return null;
};
const absent = (v) => v === undefined || v === null || v === '';

function roomProblems(r, i, p, datesOk, out) {
  const at = `rooms[${i}]`;
  if (!r || typeof r !== 'object' || Array.isArray(r)) return out.push(`${at} must be an object.`);
  if (typeof r.roomCode !== 'string' || !r.roomCode.trim()) out.push(`${at}.roomCode is required.`);
  else if (r.roomCode.trim().length > 100) out.push(`${at}.roomCode is too long.`);

  if (!absent(r.occupancy)) {
    if (typeof r.occupancy !== 'object' || Array.isArray(r.occupancy)) out.push(`${at}.occupancy must be an object.`);
    else {
      const { adults, children } = r.occupancy;
      if (!absent(adults) && !(Number.isInteger(toNumber(adults)) && toNumber(adults) >= 1)) out.push(`${at}.occupancy.adults must be a whole number, 1 or more.`);
      if (!absent(children) && !(Number.isInteger(toNumber(children)) && toNumber(children) >= 0)) out.push(`${at}.occupancy.children must be a whole number, 0 or more.`);
    }
  }

  if (!absent(r.prices)) {
    if (!Array.isArray(r.prices)) return out.push(`${at}.prices must be a list.`);
    const seen = new Set();
    r.prices.forEach((x, j) => {
      const pa = `${at}.prices[${j}]`;
      if (!x || typeof x !== 'object') return out.push(`${pa} must be an object.`);
      if (!isRealDate(x.date)) out.push(`${pa}.date must be a real date in YYYY-MM-DD format.`);
      else if (seen.has(x.date)) out.push(`${at}.prices has ${x.date} twice; send one price for each night.`);
      else {
        seen.add(x.date);
        if (datesOk && (x.date < p.checkin || x.date >= p.checkout)) out.push(`${at}.prices has ${x.date}, which is not a night of the stay.`);
      }
      const rate = toNumber(x.sellRate);
      if (rate === null || rate < 0) out.push(`${pa}.sellRate must be a number, 0 or more.`);
    });
  }
}

// Everything wrong with a payload, all at once, so the sender can fix it in one
// go. `opts` adds the rules that depend on today's date (the catch-up from
// Aiosell passes none: a stay that is already under way is fine there).
function problems(payload, opts = {}) {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) return ['Body must be a JSON object.'];
  const out = [];
  if (!ACTIONS.has(payload.action)) out.push('action must be book, modify or cancel.');
  for (const key of ['hotelCode', 'channel', 'bookingId']) {
    if (typeof payload[key] !== 'string' || !payload[key].trim()) out.push(`${key} is required.`);
    else if (payload[key].trim().length > 100) out.push(`${key} is too long.`);
  }
  // A cancel carries only the identifiers.
  if (payload.action !== 'book' && payload.action !== 'modify') return out;

  const ok = ['checkin', 'checkout'].map((k) => {
    const good = isRealDate(payload[k]);
    if (!good) out.push(`${k} must be a real date in YYYY-MM-DD format.`);
    return good;
  });
  const datesOk = ok[0] && ok[1];
  if (datesOk) {
    if (payload.checkout <= payload.checkin) out.push('checkout must be after checkin.');
    else if (opts.maxNights) {
      const nights = (Date.parse(payload.checkout) - Date.parse(payload.checkin)) / 86400000;
      if (nights > opts.maxNights) out.push(`The stay is ${nights} nights; the most accepted is ${opts.maxNights}.`);
    }
  }
  if (ok[0] && opts.today) {
    // A day of slack: a booking taken after midnight can carry yesterday's date.
    if (payload.action === 'book' && payload.checkin < push.addDays(opts.today, -1)) out.push('checkin is in the past.');
    if (opts.maxAdvanceDays && payload.checkin > push.addDays(opts.today, opts.maxAdvanceDays)) {
      out.push(`checkin is more than ${opts.maxAdvanceDays} days away.`);
    }
  }

  if (!Array.isArray(payload.rooms) || payload.rooms.length === 0) out.push('rooms is required.');
  else if (payload.rooms.length > MAX_ROOMS) out.push(`rooms has ${payload.rooms.length} entries; the most accepted is ${MAX_ROOMS}.`);
  else payload.rooms.forEach((r, i) => roomProblems(r, i, payload, datesOk && payload.checkout > payload.checkin, out));

  if (!absent(payload.amount)) {
    const a = payload.amount;
    if (typeof a !== 'object' || Array.isArray(a)) out.push('amount must be an object.');
    else {
      for (const k of AMOUNT_KEYS) {
        if (absent(a[k])) continue;
        const n = toNumber(a[k]);
        if (n === null || n < 0) out.push(`amount.${k} must be a number, 0 or more.`);
      }
      if (!absent(a.currency) && String(a.currency).trim().toUpperCase() !== 'INR') out.push('amount.currency must be INR.');
    }
  }
  return out;
}

// The problems as one sentence, or null when there are none.
function validate(payload, opts) {
  const list = problems(payload, opts);
  return list.length ? list.join(' ') : null;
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
  problems,
  validate,
  channelKey,
  nightsOf,
  guestOf,
  partyOf,
  buildBookingInput,
  otaOf,
  mealPlanOf,
};
