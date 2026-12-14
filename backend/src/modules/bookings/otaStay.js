// Pricing of a stay an online platform already sold: the platform's amounts are
// the price, so no rate card or season is applied on top. No I/O.

const round2 = (n) => Math.round((Number(n) + Number.EPSILON) * 100) / 100;

// Check-out is exclusive: the nights of the stay.
function nightDates(checkInDate, checkOutDate) {
  const out = [];
  for (const d = new Date(`${checkInDate}T00:00:00Z`); d < new Date(`${checkOutDate}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + 1)) {
    out.push(d.toISOString().slice(0, 10));
  }
  return out;
}

// Desk entry gives one figure for the whole booking: split it over every
// room-night to the paisa, the remainder on the last.
function spreadOtaAmount(rooms, amount) {
  const dates = rooms.map((r) => nightDates(r.checkInDate, r.checkOutDate));
  const count = dates.reduce((n, d) => n + d.length, 0);
  const paise = Math.round(Number(amount) * 100);
  const each = Math.floor(paise / count);
  let left = count;
  return rooms.map((r, i) => ({
    ...r,
    otaNights: dates[i].map((date) => {
      left -= 1;
      return { date, amount: (left ? each : paise - each * (count - 1)) / 100 };
    }),
  }));
}

// What a room on file was sold for, carried through a desk edit: a night still
// in the stay keeps its amount, a new one takes the average. Only the room rate
// is read back (extras and concessions are priced again). Null when there is
// nothing to read.
function keptOtaNights(storedBreakdown, checkInDate, checkOutDate) {
  let stored;
  try {
    stored = JSON.parse(storedBreakdown);
  } catch {
    return null;
  }
  if (!Array.isArray(stored) || stored.length === 0) return null;
  const rateOf = (night) => {
    const base = (night.lines ?? []).filter((l) => l.isBase);
    return round2(base.length ? base.reduce((sum, l) => sum + Number(l.amount), 0) : night.total);
  };
  const byDate = new Map(stored.map((n) => [n.date, rateOf(n)]));
  const average = round2([...byDate.values()].reduce((a, b) => a + b, 0) / byDate.size);
  return nightDates(checkInDate, checkOutDate).map((date) => ({ date, amount: byDate.get(date) ?? average }));
}

// The quote for one room in the shape priceStay returns. `extras` is that quote
// for the same room and dates, from which only the extras the desk added are
// taken (an extra's line carries a chargeId).
function otaStay(otaNights, extras = null) {
  const extraLines = new Map((extras?.nights ?? []).map((n) => [n.date, n.lines.filter((l) => l.chargeId != null)]));
  const nights = otaNights.map((n) => {
    const lines = [{ label: 'OTA rate', amount: round2(n.amount), isBase: true }, ...(extraLines.get(n.date) ?? [])];
    return { date: n.date, lines, total: round2(lines.reduce((sum, l) => sum + l.amount, 0)) };
  });
  const sold = round2(otaNights.reduce((sum, n) => sum + round2(n.amount), 0));
  const grossTotal = round2(nights.reduce((sum, n) => sum + n.total, 0));
  return {
    nights,
    charges: [{ label: 'OTA rate', amount: sold, isBase: true }, ...(extras?.charges ?? []).filter((c) => c.chargeId != null)],
    grossTotal,
    discountAmount: 0,
    totalPrice: grossTotal,
  };
}

module.exports = { nightDates, spreadOtaAmount, keptOtaNights, otaStay };
