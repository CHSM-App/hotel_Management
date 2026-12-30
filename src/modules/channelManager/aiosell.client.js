// HTTP client for Aiosell's API (PMS -> Aiosell). Basic auth, JSON both ways,
// at most 40 calls a minute per hotel (the limit is per hotel code, across
// every endpoint).

const BASE = (process.env.AIOSELL_BASE_URL || 'https://live.aiosell.com/api/v2/cm').replace(/\/$/, '');
const LIMIT = 40;
const WINDOW_MS = 60_000;

// Timestamps of this process's recent calls per hotel.
// ponytail: in-process only, so two server instances would each think they own
// the 40/min; move to a shared counter if the backend is ever scaled out.
const recent = new Map();

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function configured() {
  return Boolean(process.env.AIOSELL_API_USER && process.env.AIOSELL_API_PASS && process.env.AIOSELL_PARTNER_ID);
}

async function waitForSlot(hotelCode) {
  for (;;) {
    const now = Date.now();
    const calls = (recent.get(hotelCode) || []).filter((t) => now - t < WINDOW_MS);
    if (calls.length < LIMIT) {
      calls.push(now);
      recent.set(hotelCode, calls);
      return;
    }
    await sleep(WINDOW_MS - (now - calls[0]) + 50);
  }
}

class AiosellError extends Error {
  constructor(message, status, body) {
    super(message);
    this.status = status;
    this.body = body;
  }
}

// `path` is relative to the base, with {pms} already filled by the caller.
async function request(hotelCode, method, path, body, { retries = 2 } = {}) {
  if (!configured()) throw new AiosellError('Online booking API credentials are not set.', 503, null);
  const auth = Buffer.from(`${process.env.AIOSELL_API_USER}:${process.env.AIOSELL_API_PASS}`).toString('base64');
  for (let attempt = 0; ; attempt += 1) {
    await waitForSlot(hotelCode);
    const res = await fetch(`${BASE}${path}`, {
      method,
      headers: { Authorization: `Basic ${auth}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
    // Over the limit: back off and try again, a bounded number of times.
    if (res.status === 429 && attempt < retries) {
      await sleep(WINDOW_MS / 2);
      continue;
    }
    const text = await res.text();
    let parsed = null;
    try {
      parsed = text ? JSON.parse(text) : null;
    } catch {
      parsed = text;
    }
    // Surface the body: Aiosell says what it rejected, in success:false too.
    if (!res.ok || (parsed && typeof parsed === 'object' && parsed.success === false)) {
      throw new AiosellError(`Booking service ${method} ${path} failed (${res.status}).`, res.status, parsed);
    }
    return parsed;
  }
}

const pms = () => encodeURIComponent(process.env.AIOSELL_PARTNER_ID || '');

module.exports = {
  AiosellError,
  configured,
  propertyDetails: (hotelCode) =>
    request(hotelCode, 'GET', `/property_details/${encodeURIComponent(hotelCode)}?partnerId=${pms()}`),
  pushInventory: (hotelCode, body) => request(hotelCode, 'POST', `/update/${pms()}`, body),
  pushRates: (hotelCode, body) => request(hotelCode, 'POST', `/update-rates/${pms()}`, body),
  fetchReservations: (hotelCode, startDate, endDate) =>
    request(hotelCode, 'POST', `/data/${pms()}`, { type: 'reservation', hotelCode, startDate, endDate }),
};
