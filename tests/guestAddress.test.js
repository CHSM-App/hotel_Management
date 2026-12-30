const test = require('node:test');
const assert = require('node:assert');
const { createBookingSchema, updateBookingSchema, checkInSchema } = require('../src/modules/bookings/bookings.schema');
const { snapshotOf, diffBookingEdit } = require('../src/modules/bookings/editDiff');

const booking = { roomId: 1, checkInDate: '2026-12-20', checkOutDate: '2026-12-21', guestName: 'Asha', guestPhone: '9000000001' };

test('guest address is optional, trimmed and capped', () => {
  assert.equal(createBookingSchema.parse(booking).guestAddress, undefined);
  assert.equal(createBookingSchema.parse({ ...booking, guestAddress: '  Beach Road ' }).guestAddress, 'Beach Road');
  assert.equal(createBookingSchema.safeParse({ ...booking, guestAddress: 'x'.repeat(501) }).success, false);
  // Check-in and edit carry it too; on an edit '' is kept, which is what clears it.
  assert.equal(checkInSchema.parse({ guestAddress: 'Beach Road' }).guestAddress, 'Beach Road');
  assert.equal(updateBookingSchema.parse({ guestAddress: '' }).guestAddress, '');
  assert.equal(updateBookingSchema.parse({}).guestAddress, undefined);
});

test('an address change shows in the edit history', () => {
  const row = { guest_name: 'Asha', guest_address: null };
  const d = diffBookingEdit(snapshotOf(row, []), snapshotOf({ ...row, guest_address: 'Beach Road' }, []));
  assert.deepEqual(d, [{ field: 'Address', from: null, to: 'Beach Road' }]);
});
