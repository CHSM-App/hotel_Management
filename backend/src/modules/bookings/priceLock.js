// What someone without "Rooms & rates" may not do while booking: name a room
// rate, price an extra or give a concession. Sending back what the booking
// already holds is not a change, and a price left out keeps the stored one.
const { ApiError } = require('../../middleware/errorHandler');

const refuse = () => {
  throw new ApiError('Only someone with Rooms & rates access can change prices.', 403);
};
const same = (a, b) => Number(a) === Number(b);

// A new booking: everything sells at the list price.
function assertNoTypedPrices(rooms, discountAmount) {
  if (Number(discountAmount) > 0) refuse();
  for (const room of rooms) {
    if (room.basePriceOverride != null) refuse();
    if ((room.switchableCharges ?? []).some((c) => c.agreedAmount != null)) refuse();
  }
}

// An edit. `requested` are the rooms as sent, `current` the booking's rooms with
// their stored charges. Returns `requested` with agreed extra prices carried
// over where the save left them out.
function keepStoredPrices(requested, current, discountAmount, storedDiscount) {
  if (discountAmount !== undefined && !same(discountAmount, storedDiscount ?? 0)) refuse();
  return requested.map((d) => {
    const match = current.find((r) =>
      d.bookingRoomId != null ? same(r.id, d.bookingRoomId) : same(r.room_id, d.roomId)
    );
    const rate = d.basePriceOverride;
    if (rate != null && !(match?.base_price_override != null && same(rate, match.base_price_override))) refuse();
    // Blank would put a negotiated stay back on the list price, which is a
    // change too — unless the guest is going to another room.
    const swapped = match && d.roomId != null && !same(match.room_id, d.roomId);
    if (rate === null && match?.base_price_override != null && !swapped) refuse();
    if (d.switchableCharges == null) return d;
    return {
      ...d,
      switchableCharges: d.switchableCharges.map((c) => {
        const charge = typeof c === 'object' ? c : { id: c };
        const stored = match?.charges.find((s) => same(s.id, charge.id));
        // The agreed figure is for the whole line, so it only still applies to
        // the same count.
        const kept = stored && same(stored.quantity, charge.quantity ?? 1) ? stored.agreedAmount : undefined;
        if (charge.agreedAmount != null) {
          if (kept === undefined || !same(charge.agreedAmount, kept)) refuse();
          return charge;
        }
        return kept === undefined ? charge : { ...charge, agreedAmount: kept };
      }),
    };
  });
}

module.exports = { assertNoTypedPrices, keepStoredPrices };
