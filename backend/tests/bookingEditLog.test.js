const test = require('node:test');
const assert = require('node:assert');
const { bookingIdOf, kindOf } = require('../src/middleware/bookingEditLog');

test('each logged route reads as what it did', () => {
  for (const [action, kind] of [
    ['PATCH /bookings/:id', 'EDIT'],
    ['PATCH /bookings/:id/cancel', 'CANCEL'],
    ['PATCH /bookings/:id/rooms/:roomId/check-in', 'CHECK_IN'],
    ['PATCH /bookings/:id/rooms/:roomId/extend-overstay', 'OVERSTAY'],
    ['POST /billing/bookings/:bookingId/settle-checkout', 'CHECK_OUT'],
    ['POST /billing/bookings/:bookingId/invoice', 'BILL'],
    ['POST /billing/invoices/:id/void', 'BILL_VOID'],
    ['POST /billing/bookings/:bookingId/advance-receipt', 'ADVANCE'],
    ['POST /billing/bookings/:bookingId/advance-receipt/held', 'ADVANCE'],
  ]) assert.equal(kindOf(action), kind, action);
});

test('the booking is never guessed from a bill id', () => {
  const id = (params, locals = {}) => bookingIdOf({ params }, { locals }, null);
  assert.equal(id({ bookingId: '7', roomId: '2' }), 7);
  assert.equal(id({ id: '8' }), 8);
  assert.equal(id({ id: '99' }, { bookingId: 7 }), 7);
  assert.equal(id({ id: '99' }, { bookingId: null }), null);
});
