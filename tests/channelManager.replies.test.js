const test = require('node:test');
const assert = require('node:assert');
const express = require('express');
const request = require('supertest');

// What the webhook answers for each way a delivery can end. The database is a
// stand-in that answers by the SQL it is asked, so nothing real is touched.
// The stand-in is installed before the service is loaded, because the service
// takes getPool when it is first required.

const connection = require('../src/config/connection');
let answers = () => [];
connection.getPool = async () => ({
  request() {
    const r = { input: () => r, query: async (text) => ({ recordset: answers(text) }) };
    return r;
  },
});

const bookings = require('../src/modules/bookings/bookings.service');
const service = require('../src/modules/channelManager/channel.service');
const { ApiError, errorHandler } = require('../src/middleware/errorHandler');

// Relative to today: the service refuses a check-in in the past or over a year away.
const day = (n) => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
const [IN, NIGHT_2, OUT] = [day(30), day(31), day(32)];

const payload = (over = {}) => ({
  action: 'book',
  hotelCode: 'HRP',
  channel: 'Goibibo',
  bookingId: 'B-1',
  checkin: IN,
  checkout: OUT,
  pah: false,
  amount: { amountAfterTax: 3000, currency: 'INR' },
  guest: { firstName: 'Test', lastName: 'Guest', phone: '9999999999' },
  rooms: [{ roomCode: 'Deluxe', occupancy: { adults: 2, children: 0 }, prices: [{ date: IN, sellRate: 1500 }, { date: NIGHT_2, sellRate: 1500 }] }],
  ...over,
});

// A hotel that exists and is switched on, plus whatever the case needs.
const world = (more = () => undefined) => (text) => {
  if (text.includes('INSERT INTO dbo.channel_events')) return [{ id: 1 }];
  if (text.includes('SELECT TOP 1 id FROM dbo.channel_events')) return [];
  if (text.includes('channel_connections c LEFT JOIN')) return [{ lodge_id: 1, is_enabled: 1 }];
  return more(text) ?? [];
};

const refused = async (p, status, code, message) => {
  await assert.rejects(
    () => service.handleReservation(p),
    (err) => {
      assert.ok(err instanceof ApiError, `expected an ApiError, got ${err}`);
      assert.strictEqual(err.statusCode, status);
      assert.strictEqual(err.code, code);
      if (message) assert.match(err.message, message);
      return true;
    }
  );
};

const bookingRow = (status) => (text) => (text.includes('FROM dbo.bookings') && text.includes('external_booking_id') ? [{ id: 5, status }] : undefined);
const mapped = (text) => (text.includes('channel_room_maps') ? [{ aiosell_room_code: 'Deluxe', category_id: 7 }] : undefined);

test('an unknown hotel code is a 404 that names the code', async () => {
  answers = (text) => (text.includes('INSERT INTO dbo.channel_events') ? [{ id: 1 }] : []);
  await refused(payload(), 404, 'UNKNOWN_HOTEL', /Hotel code 'HRP' is not registered/);
});

test('a hotel with online bookings switched off is a 403', async () => {
  answers = (text) => (text.includes('INSERT INTO dbo.channel_events') ? [{ id: 1 }] : text.includes('channel_connections c LEFT JOIN') ? [{ lodge_id: 1, is_enabled: 0 }] : []);
  await refused(payload(), 403, 'SWITCHED_OFF', /switched off/);
});

test('book: a booking id that is already there is a 409 saying so', async () => {
  answers = world(bookingRow('BOOKED'));
  await refused(payload(), 409, 'DUPLICATE', /B-1 from goibibo already exists/);
});

test('book: a room code with no mapping is a 422 naming it', async () => {
  answers = world();
  await refused(payload(), 422, 'NO_MAPPING', /No room mapping for: Deluxe/);
});

test('book: no free room is a 409', async () => {
  answers = world(mapped);
  await refused(payload(), 409, 'NO_ROOM', new RegExp(`No free room for Deluxe on ${IN} to ${OUT}`));
});

test('book: success only when the booking was made, and it names the booking', async () => {
  const saved = bookings.createBooking;
  bookings.createBooking = async () => ({ id: 9, bookingNumber: 'BK-77' });
  answers = world((text) => mapped(text) ?? (text.includes('SELECT TOP 1 r.id') ? [{ id: 3 }] : undefined));
  try {
    const ok = await service.handleReservation(payload());
    assert.strictEqual(ok.message, 'Reservation Updated Successfully');
    assert.strictEqual(ok.status, 'APPLIED');
    assert.match(ok.detail, /BK-77 created/);
  } finally {
    bookings.createBooking = saved;
  }
});

test('modify: a stay already checked in is a 409; a booking never received is created', async () => {
  answers = world(bookingRow('CHECKED_IN'));
  await refused(payload({ action: 'modify' }), 409, 'STAY_STATE', /CHECKED_IN/);

  const saved = bookings.createBooking;
  bookings.createBooking = async () => ({ id: 9, bookingNumber: 'BK-78' });
  answers = world((text) => mapped(text) ?? (text.includes('SELECT TOP 1 r.id') ? [{ id: 3 }] : undefined));
  try {
    const ok = await service.handleReservation(payload({ action: 'modify' }));
    assert.match(ok.detail, /BK-78 created \(it was not on file/);
  } finally {
    bookings.createBooking = saved;
  }
});

test('cancel: unknown booking is a 404, an already cancelled one a 409, a checked-in stay a 409', async () => {
  const cancel = { action: 'cancel', hotelCode: 'HRP', channel: 'Goibibo', bookingId: 'B-1' };
  answers = world();
  await refused(cancel, 404, 'NOT_FOUND', /B-1 from goibibo was not found/);
  answers = world(bookingRow('CANCELLED'));
  await refused(cancel, 409, 'ALREADY_CANCELLED', /already cancelled/);
  answers = world(bookingRow('CHECKED_IN'));
  await refused(cancel, 409, 'STAY_STATE', /CHECKED_IN/);
});

test('cancel: success only when it was cancelled', async () => {
  const saved = bookings.cancelBooking;
  bookings.cancelBooking = async () => ({});
  answers = world(bookingRow('BOOKED'));
  try {
    const ok = await service.handleReservation({ action: 'cancel', hotelCode: 'HRP', channel: 'Goibibo', bookingId: 'B-1' });
    assert.strictEqual(ok.message, 'Reservation Cancelled Successfully');
    assert.strictEqual(ok.detail, 'Booking cancelled.');
  } finally {
    bookings.cancelBooking = saved;
  }
});

test('an invalid request is refused before the database is asked anything', async () => {
  let asked = 0;
  answers = () => (asked += 1, []);
  await assert.rejects(() => service.handleReservation(payload({ checkin: '2099-02-31' })), (err) => err.statusCode === 400 && err.code === 'INVALID_REQUEST' && err.errors.length === 1);
  assert.strictEqual(asked, 0);
});

test('the HTTP reply carries success:false, the reason and its code', async () => {
  process.env.AIOSELL_WEBHOOK_USER = 'aio';
  process.env.AIOSELL_WEBHOOK_PASS = 'secret';
  answers = world(bookingRow('BOOKED'));
  const a = express();
  a.use(express.json());
  a.use('/integrations/aiosell', require('../src/modules/channelManager/channel.routes'));
  a.use(errorHandler);
  const res = await request(a)
    .post('/integrations/aiosell/reservation')
    .set('Authorization', 'Basic ' + Buffer.from('aio:secret').toString('base64'))
    .send(payload());
  assert.strictEqual(res.status, 409);
  assert.deepStrictEqual(res.body, { success: false, error: 'Booking B-1 from goibibo already exists.', code: 'DUPLICATE' });
});
