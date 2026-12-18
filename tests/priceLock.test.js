const test = require('node:test');
const assert = require('node:assert');
const { assertNoTypedPrices, keepStoredPrices } = require('../src/modules/bookings/priceLock');

const refused = /Rooms & rates/;
const current = [{ id: 1, room_id: 10, base_price_override: 900, charges: [{ id: 5, quantity: 2, agreedAmount: 150 }] }];
const room = (extra = {}) => ({ bookingRoomId: 1, roomId: 10, ...extra });
const keep = (d, discount) => keepStoredPrices([d], current, discount, 100);

test('a new booking takes no typed rate, extra price or concession', () => {
  assertNoTypedPrices([{ switchableCharges: [{ id: 5, quantity: 1 }] }], 0);
  assert.throws(() => assertNoTypedPrices([{ basePriceOverride: 500 }]), refused);
  assert.throws(() => assertNoTypedPrices([{ switchableCharges: [{ id: 5, agreedAmount: 0 }] }]), refused);
  assert.throws(() => assertNoTypedPrices([{}], 50), refused);
});

test('an edit may send back what is stored, but nothing else', () => {
  keep(room({ basePriceOverride: 900, switchableCharges: [{ id: 5, quantity: 2, agreedAmount: 150 }] }), 100);
  assert.throws(() => keep(room({ basePriceOverride: 800 })), refused);
  assert.throws(() => keep(room({ basePriceOverride: null })), refused);
  assert.throws(() => keep(room(), 0), refused);
  assert.throws(() => keep(room({ switchableCharges: [{ id: 5, quantity: 2, agreedAmount: 1 }] })), refused);
  assert.throws(() => keep(room({ switchableCharges: [{ id: 5, quantity: 3, agreedAmount: 150 }] })), refused);
  assert.throws(() => keep({ roomId: 11, basePriceOverride: 900 }), refused);
});

test('a price left out keeps the stored one', () => {
  const [unchanged] = keep(room({ switchableCharges: [{ id: 5, quantity: 2 }] }));
  assert.equal(unchanged.switchableCharges[0].agreedAmount, 150);
  // A different count is priced at the list rate.
  const [more] = keep(room({ switchableCharges: [{ id: 5, quantity: 3 }] }));
  assert.equal(more.switchableCharges[0].agreedAmount, undefined);
  keep(room({ roomId: 11, basePriceOverride: null }));
});
