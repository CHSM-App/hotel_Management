const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');

// The check-out date is required again (migration 189 reverses migration 177).
const read = (rel) => fs.readFileSync(path.join(__dirname, '..', rel), 'utf8');
const { createBookingSchema } = require('../src/modules/bookings/bookings.schema');
const { normalizeRoomInputs } = require('../src/modules/bookings/bookings.service');

const base = { roomId: 1, checkInDate: '2026-11-25', guestName: 'A Guest', guestPhone: '9876543210', numGuests: 1 };

test('a booking without a check-out date is refused', () => {
  assert.ok(!createBookingSchema.safeParse(base).success);
  assert.ok(!createBookingSchema.safeParse({ ...base, checkOutDate: '' }).success);
  assert.throws(() => normalizeRoomInputs(base), /Check-out date is required/);
});

test('a check-out date must be after check-in', () => {
  assert.ok(!createBookingSchema.safeParse({ ...base, checkOutDate: '2026-11-25' }).success);
  assert.ok(createBookingSchema.safeParse({ ...base, checkOutDate: '2026-11-26' }).success);
  assert.throws(() => normalizeRoomInputs({ ...base, checkOutDate: '2026-11-24' }), /after check-in/);
});

test('migration 189 and schema.sql make check_out_date NOT NULL', () => {
  assert.match(read('migrations/189_mandatory_checkout_date.sql'), /ALTER COLUMN check_out_date DATE NOT NULL/);
  assert.match(read('src/config/schema.sql'), /check_out_date\s+DATE NOT NULL,\s+total_price/);
});
