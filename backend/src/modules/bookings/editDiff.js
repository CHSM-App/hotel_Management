// What a booking edit changed, as [{field, from, to}]. Pure: takes two
// snapshots of the same shape (see snapshotOf) and lists only what differs.
const FIELDS = [
  ['guestName', 'Guest name'],
  ['guestPhone', 'Phone'],
  ['guestAddress', 'Address'],
  ['numGuests', 'Guests'],
  ['numChildren', 'Children'],
  ['discount', 'Discount'],
  ['advance', 'Advance'],
  ['totalPrice', 'Total price'],
];

const norm = (v) => (v == null ? '' : String(v).trim());
const day = (d) => (d instanceof Date ? d.toISOString().slice(0, 10) : norm(d).slice(0, 10));

// Rows from bookings (+ booking_rooms joined to rooms) in either the "before"
// shape (snake_case rows already loaded by updateBooking) or re-read after.
// `roomRows` has one row per room per extra (or one for a room with none).
function roomsOf(roomRows) {
  const rooms = new Map();
  for (const r of roomRows) {
    const key = r.id ?? r.room_number;
    const room = rooms.get(key) ?? {
      roomNumber: r.room_number,
      checkIn: day(r.check_in_date),
      checkOut: day(r.check_out_date),
      rate: r.base_price_override == null ? '' : `₹${Number(r.base_price_override)}`,
      extras: [],
    };
    if (r.extra_name) {
      const agreed = r.agreed_amount == null ? '' : ` at ₹${Number(r.agreed_amount)}`;
      room.extras.push(`${r.extra_name} ×${r.quantity}${agreed}`);
    }
    rooms.set(key, room);
  }
  return [...rooms.values()];
}

function snapshotOf(b, rooms) {
  return {
    guestName: b.guest_name,
    guestPhone: b.guest_phone,
    guestAddress: b.guest_address,
    numGuests: b.num_guests,
    numChildren: b.num_children,
    discount: Number(b.discount_amount) || 0,
    advance: Number(b.advance_amount) || 0,
    totalPrice: Number(b.total_price) || 0,
    rooms: roomsOf(rooms),
  };
}

function diffBookingEdit(before, after) {
  const out = [];
  for (const [key, label] of FIELDS) {
    if (norm(before[key]) !== norm(after[key])) out.push({ field: label, from: before[key] ?? null, to: after[key] ?? null });
  }
  const show = (r) => `${r.roomNumber}: ${r.checkIn} → ${r.checkOut}`;
  const a = before.rooms.map(show);
  const b = after.rooms.map(show);
  if (a.join('|') !== b.join('|')) out.push({ field: 'Rooms & dates', from: a.join('; '), to: b.join('; ') });
  const each = (rooms, value) => rooms.map((r) => `${r.roomNumber}: ${value(r)}`).join('; ');
  for (const [field, value] of [
    ['Agreed room rate', (r) => r.rate || 'list price'],
    ['Extras', (r) => r.extras.join(', ') || 'none'],
  ]) {
    const from = each(before.rooms, value);
    const to = each(after.rooms, value);
    if (from !== to) out.push({ field, from, to });
  }
  return out;
}

module.exports = { snapshotOf, diffBookingEdit };
