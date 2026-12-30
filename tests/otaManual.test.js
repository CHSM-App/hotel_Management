const { test } = require('node:test');
const assert = require('node:assert');
const { spreadOtaAmount, keptOtaNights, otaStay } = require('../src/modules/bookings/otaStay');
const { createBookingSchema } = require('../src/modules/bookings/bookings.schema');

const sum = (nights) => Math.round(nights.reduce((s, n) => s + n.amount, 0) * 100) / 100;

test('the platform amount is split over every room-night to the paisa', () => {
  const rooms = spreadOtaAmount(
    [
      { checkInDate: '2027-01-30', checkOutDate: '2027-02-02' },
      { checkInDate: '2027-01-30', checkOutDate: '2027-01-31' },
    ],
    1000
  );
  assert.deepStrictEqual(rooms.map((r) => r.otaNights.length), [3, 1]);
  assert.strictEqual(sum(rooms.flatMap((r) => r.otaNights)), 1000);
});

test('an edit keeps what each night was sold for; a new night takes the average', () => {
  const stored = JSON.stringify(otaStay([{ date: '2027-01-10', amount: 900 }, { date: '2027-01-11', amount: 1100 }]).nights);
  assert.deepStrictEqual(
    keptOtaNights(stored, '2027-01-10', '2027-01-13').map((n) => n.amount),
    [900, 1100, 1000]
  );
  assert.deepStrictEqual(keptOtaNights(stored, '2027-01-11', '2027-01-12'), [{ date: '2027-01-11', amount: 1100 }]);
  assert.strictEqual(keptOtaNights(null, '2027-01-10', '2027-01-11'), null);
});

test('extras the desk adds are charged on top, once', () => {
  const extras = {
    nights: [{ date: '2027-01-10', lines: [{ label: 'Rate', amount: 5000, isBase: true }, { label: 'Extra bed', amount: 300, chargeId: 7 }] }],
    charges: [{ label: 'Rate', amount: 5000, isBase: true }, { label: 'Extra bed', amount: 300, chargeId: 7 }],
  };
  const quote = otaStay([{ date: '2027-01-10', amount: 1000 }], extras);
  assert.strictEqual(quote.totalPrice, 1300);
  // Carried through another edit, only the room rate is read back.
  assert.deepStrictEqual(keptOtaNights(JSON.stringify(quote.nights), '2027-01-10', '2027-01-11'), [{ date: '2027-01-10', amount: 1000 }]);
});

const booking = (over) => ({
  roomId: 1,
  checkInDate: '2027-01-10',
  checkOutDate: '2027-01-11',
  guestName: 'Asha',
  ota: { channel: 'Booking.com', externalBookingId: 'BK1', amount: 2000, pah: false },
  ...over,
});
const problem = (over) => createBookingSchema.safeParse(booking(over)).error?.issues[0].message;

test('a platform booking needs no phone, and its channel is stored lowercase', () => {
  const parsed = createBookingSchema.safeParse(booking());
  assert.ok(parsed.success, parsed.error?.issues[0].message);
  assert.strictEqual(parsed.data.ota.channel, 'booking.com');
});

test('a direct booking still needs a phone', () => {
  assert.strictEqual(problem({ ota: undefined }), 'Enter the guest phone number.');
});

test('a platform booking takes no rate, concession or advance paid twice', () => {
  assert.match(problem({ discountAmount: 100 }), /priced by the platform/);
  assert.match(problem({ basePriceOverride: 900 }), /priced by the platform/);
  assert.match(problem({ advanceAmount: 500, advancePaymentMethod: 'CASH' }), /No advance/);
  assert.strictEqual(
    problem({ advanceAmount: 500, advancePaymentMethod: 'CASH', ota: { ...booking().ota, pah: true } }),
    undefined
  );
});
