// Pure helpers for the outbound side (stock and rates pushed to Aiosell).
// No I/O, so the date arithmetic and the run-merging can be tested directly.

const DAY = 86400000;

function addDays(iso, n) {
  return new Date(Date.parse(`${iso}T00:00:00Z`) + n * DAY).toISOString().slice(0, 10);
}

// Every date from..to inclusive.
function datesBetween(from, to) {
  const out = [];
  for (let d = from; d <= to; d = addDays(d, 1)) out.push(d);
  return out;
}

// Aiosell takes a startDate..endDate window per update, so consecutive dates
// that carry the same values go out as one window instead of one call-sized
// entry per night. `byDate` is Map<date, any[]>; the key decides "same".
function groupRuns(byDate) {
  const dates = [...byDate.keys()].sort();
  const runs = [];
  for (const date of dates) {
    const items = byDate.get(date);
    const key = JSON.stringify(items);
    const last = runs[runs.length - 1];
    if (last && last.key === key && addDays(last.endDate, 1) === date) last.endDate = date;
    else runs.push({ key, startDate: date, endDate: date, items });
  }
  return runs;
}

// Free rooms per date for one category: rooms it has, minus stays that cover
// that night (check-in <= night < check-out). Never below zero.
function availability(roomCount, stays, from, to) {
  const out = new Map();
  for (const date of datesBetween(from, to)) {
    const used = stays.filter((s) => s.checkIn <= date && s.checkOut > date).length;
    out.set(date, Math.max(0, roomCount - used));
  }
  return out;
}

// Body of POST /update/{pms}. `maps` is [{ roomCode, categoryId }],
// `stock` is Map<categoryId, Map<date, available>>.
function inventoryBody(hotelCode, maps, stock, from, to) {
  const byDate = new Map();
  for (const date of datesBetween(from, to)) {
    byDate.set(
      date,
      maps.map((m) => ({ roomCode: m.roomCode, available: stock.get(m.categoryId)?.get(date) ?? 0 }))
    );
  }
  return {
    hotelCode,
    updates: groupRuns(byDate).map((r) => ({ startDate: r.startDate, endDate: r.endDate, rooms: r.items })),
  };
}

// Body of POST /update-rates/{pms}. `prices` is Map<categoryId, Map<date, rate>>.
// A room type with no rate plan codes is skipped: Aiosell prices (room, plan).
// ponytail: one rate per category for every rate plan of it (single/double,
// room-only/breakfast all get the same figure); per-plan pricing when a lodge
// sells them at different prices.
function ratesBody(hotelCode, maps, prices, from, to) {
  const byDate = new Map();
  for (const date of datesBetween(from, to)) {
    const rates = [];
    for (const m of maps) {
      const rate = prices.get(m.categoryId)?.get(date);
      if (rate == null) continue;
      for (const rateplanCode of m.rateplanCodes) rates.push({ roomCode: m.roomCode, rateplanCode, rate });
    }
    byDate.set(date, rates);
  }
  return {
    hotelCode,
    updates: groupRuns(byDate)
      .filter((r) => r.items.length > 0)
      .map((r) => ({ startDate: r.startDate, endDate: r.endDate, rates: r.items })),
  };
}

// Several queued ranges become one: smallest start to largest end, held to a
// window Aiosell is useful for (today .. a year ahead) and never in the past.
function coalesce(ranges, today, horizonDays = 365) {
  if (ranges.length === 0) return null;
  const last = addDays(today, horizonDays);
  const from = ranges.map((r) => r.from).reduce((a, b) => (a < b ? a : b));
  const to = ranges.map((r) => r.to).reduce((a, b) => (a > b ? a : b));
  const start = from < today ? today : from;
  const end = to > last ? last : to;
  return start > end ? null : { from: start, to: end };
}

// "A, b ,," -> ['A','b']
function splitCodes(text) {
  return String(text || '')
    .split(',')
    .map((c) => c.trim())
    .filter(Boolean);
}

module.exports = { addDays, datesBetween, groupRuns, availability, inventoryBody, ratesBody, coalesce, splitCodes };
