const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');

const { createBookingSchema } = require('../src/modules/bookings/bookings.schema');

const src = fs.readFileSync(path.join(__dirname, '..', 'src', 'modules', 'bookings', 'bookings.service.js'), 'utf8');

test('the booking type survives parsing, so a walk-in can be recognised', () => {
  const parsed = createBookingSchema.safeParse({
    roomId: 1, checkInDate: '2026-12-07', checkOutDate: '2026-12-08',
    guestName: 'A Guest', guestPhone: '9876543210', bookingType: 'WALK_IN',
  });
  assert.ok(parsed.success, JSON.stringify(parsed.error?.issues));
  assert.equal(parsed.data.bookingType, 'WALK_IN');
});

// Static: the service needs a live SQL Server to run.
test('a walk-in into an occupied room is refused before the booking is written', () => {
  const body = src.slice(src.indexOf('async function createBooking('));
  const guard = body.indexOf('occupiedRoomMessage(');
  assert.ok(guard >= 0 && guard < body.indexOf('INSERT INTO dbo.bookings'));
});
