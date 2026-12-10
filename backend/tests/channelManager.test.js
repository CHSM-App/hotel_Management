const test = require('node:test');
const assert = require('node:assert');
const express = require('express');
const request = require('supertest');
const { ApiError, errorHandler } = require('../src/middleware/errorHandler');
const mapper = require('../src/modules/channelManager/channel.mapper');

// Sample from the Aiosell docs (Reservation: Book), trimmed.
const book = () => ({
  action: 'book',
  hotelCode: 'sandbox-pms',
  channel: 'Goibibo',
  bookingId: '111222333',
  cmBookingId: 'AAABBBCCC',
  checkin: '2026-12-10',
  checkout: '2026-12-12',
  pah: false,
  specialRequests: 'Airport taxi',
  amount: { amountAfterTax: 1204, amountBeforeTax: 1075, tax: 129, currency: 'INR', commission: 215 },
  guest: { firstName: 'Akshay', lastName: 'Kumar', phone: '9988776655' },
  rooms: [
    {
      roomCode: 'executive',
      rateplanCode: 'executive-s-ep',
      occupancy: { adults: 2, children: 1 },
      prices: [
        { date: '2026-12-10', sellRate: 500 },
        { date: '2026-12-11', sellRate: 704 },
      ],
    },
  ],
  creditCard: { cardNumber: 'deadbeef' },
});

test('Basic auth: right pair passes, wrong or missing fails', () => {
  const header = 'Basic ' + Buffer.from('aio:secret').toString('base64');
  assert.ok(mapper.credentialsMatch(header, 'aio', 'secret'));
  assert.ok(!mapper.credentialsMatch(header, 'aio', 'other'));
  assert.ok(!mapper.credentialsMatch(undefined, 'aio', 'secret'));
  assert.ok(!mapper.credentialsMatch('Bearer x', 'aio', 'secret'));
  assert.ok(!mapper.credentialsMatch(header, '', ''));
});

test('validate rejects what cannot be applied', () => {
  assert.strictEqual(mapper.validate(book()), null);
  assert.match(mapper.validate({ ...book(), action: 'nope' }), /action/);
  assert.match(mapper.validate({ ...book(), checkout: '2026-12-10' }), /after/);
  assert.match(mapper.validate({ ...book(), rooms: [] }), /rooms/);
  // A cancel carries only the identifiers.
  assert.strictEqual(mapper.validate({ action: 'cancel', hotelCode: 'h', channel: 'Goibibo', bookingId: '1' }), null);
});

test('the card block is never kept', () => {
  assert.ok(!('creditCard' in mapper.stripCard(book())));
  assert.strictEqual(mapper.stripCard(book()).bookingId, '111222333');
});

test('booking input: lowercase channel, party, per-night OTA amounts, no WhatsApp', () => {
  const input = mapper.buildBookingInput(book(), [42]);
  assert.strictEqual(input.ota.channel, 'goibibo');
  assert.strictEqual(input.guestName, 'Akshay Kumar');
  assert.strictEqual(input.numGuests, 3);
  assert.strictEqual(input.numChildren, 1);
  assert.strictEqual(input.sendWhatsApp, false);
  assert.strictEqual(input.rooms[0].roomId, 42);
  assert.deepStrictEqual(input.rooms[0].otaNights, [
    { date: '2026-12-10', amount: 500 },
    { date: '2026-12-11', amount: 704 },
  ]);
});

test('a guest the OTA withholds still gets a booking', () => {
  const p = book();
  p.guest = null;
  const input = mapper.buildBookingInput(p, [1]);
  assert.strictEqual(input.guestName, 'Goibibo guest');
  assert.strictEqual(input.guestPhone, '');
});

test('missing nightly prices fall back to the booking amount, split evenly', () => {
  const p = book();
  p.rooms[0].prices = [];
  const nights = mapper.nightsOf(p, p.rooms[0]);
  assert.deepStrictEqual(nights.map((n) => n.amount), [602, 602]);
});

// ---- the webhook door (no database reached) --------------------------------

function app() {
  const a = express();
  a.use(express.json());
  a.use('/integrations/aiosell', require('../src/modules/channelManager/channel.routes'));
  a.use(errorHandler);
  return a;
}

test('webhook: 503 when not configured, 401 when the pair is wrong', async () => {
  delete process.env.AIOSELL_WEBHOOK_USER;
  delete process.env.AIOSELL_WEBHOOK_PASS;
  let res = await request(app()).post('/integrations/aiosell/reservation').send(book());
  assert.strictEqual(res.status, 503);

  process.env.AIOSELL_WEBHOOK_USER = 'aio';
  process.env.AIOSELL_WEBHOOK_PASS = 'secret';
  res = await request(app()).post('/integrations/aiosell/reservation').set('Authorization', 'Basic ' + Buffer.from('aio:wrong').toString('base64')).send(book());
  assert.strictEqual(res.status, 401);

  res = await request(app()).post('/integrations/aiosell/reservation').send(book());
  assert.strictEqual(res.status, 401);
});

test('webhook: a malformed body is a 400 before any lookup', async () => {
  process.env.AIOSELL_WEBHOOK_USER = 'aio';
  process.env.AIOSELL_WEBHOOK_PASS = 'secret';
  const res = await request(app())
    .post('/integrations/aiosell/reservation')
    .set('Authorization', 'Basic ' + Buffer.from('aio:secret').toString('base64'))
    .send({ action: 'book' });
  assert.strictEqual(res.status, 400);
  assert.ok(ApiError);
});

test('webhook: guessing the password is throttled after 20 failures', async () => {
  process.env.AIOSELL_WEBHOOK_USER = 'aio';
  process.env.AIOSELL_WEBHOOK_PASS = 'secret';
  const a = app();
  const bad = 'Basic ' + Buffer.from('aio:nope').toString('base64');
  let last;
  for (let i = 0; i < 25; i += 1) last = await request(a).post('/integrations/aiosell/reservation').set('Authorization', bad).send(book());
  assert.strictEqual(last.status, 429);
});

test('junk amounts and over-long ids cannot reach the database layer', () => {
  const p = book();
  p.amount = { tax: 'abc', tcs: {}, commission: '12.5' };
  p.specialRequests = { x: 1 };
  p.guest.email = 'a'.repeat(500);
  const ota = mapper.otaOf(p);
  assert.strictEqual(ota.tax, null);
  assert.strictEqual(ota.tcs, null);
  assert.strictEqual(ota.commission, 12.5);
  assert.strictEqual(ota.specialRequests, null);
  assert.strictEqual(ota.guestEmail.length, 200);
  assert.match(mapper.validate({ ...book(), bookingId: 'x'.repeat(101) }), /too long/);
  p.rooms[0].prices = [];
  assert.ok(Number.isFinite(mapper.nightsOf(p, p.rooms[0])[0].amount));
});

// ---- outbound helpers -------------------------------------------------------

const push = require('../src/modules/channelManager/channel.push');

test('consecutive nights with the same values go out as one window', () => {
  const byDate = new Map([
    ['2026-12-10', [{ roomCode: 'a', available: 2 }]],
    ['2026-12-11', [{ roomCode: 'a', available: 2 }]],
    ['2026-12-12', [{ roomCode: 'a', available: 1 }]],
    ['2026-12-14', [{ roomCode: 'a', available: 1 }]],
  ]);
  const runs = push.groupRuns(byDate).map((r) => [r.startDate, r.endDate]);
  // 12-14 is not next to 12-12, so it stays its own window.
  assert.deepStrictEqual(runs, [['2026-12-10', '2026-12-11'], ['2026-12-12', '2026-12-12'], ['2026-12-14', '2026-12-14']]);
});

test('free rooms per night: a stay covers check-in up to, not including, check-out', () => {
  const stock = push.availability(3, [{ checkIn: '2026-12-10', checkOut: '2026-12-12' }, { checkIn: '2026-12-11', checkOut: '2026-12-13' }], '2026-12-09', '2026-12-13');
  assert.deepStrictEqual([...stock.values()], [3, 2, 1, 2, 3]);
  // Overbooked never goes below zero.
  assert.strictEqual(push.availability(0, [{ checkIn: '2026-12-10', checkOut: '2026-12-11' }], '2026-12-10', '2026-12-10').get('2026-12-10'), 0);
});

test('inventory body: one entry per mapped room code, from its category', () => {
  const stock = new Map([[7, push.availability(2, [], '2026-12-10', '2026-12-11')]]);
  const body = push.inventoryBody('H1', [{ roomCode: 'executive', categoryId: 7 }], stock, '2026-12-10', '2026-12-11');
  assert.deepStrictEqual(body, {
    hotelCode: 'H1',
    updates: [{ startDate: '2026-12-10', endDate: '2026-12-11', rooms: [{ roomCode: 'executive', available: 2 }] }],
  });
});

test('rates body: each rate plan gets the category rate; no plans, no rate', () => {
  const prices = new Map([[7, new Map([['2026-12-10', 1500]])]]);
  const maps = [
    { roomCode: 'executive', categoryId: 7, rateplanCodes: ['executive-s-ep', 'executive-d-cp'] },
    { roomCode: 'suite', categoryId: 7, rateplanCodes: [] },
  ];
  const body = push.ratesBody('H1', maps, prices, '2026-12-10', '2026-12-10');
  assert.deepStrictEqual(body.updates[0].rates, [
    { roomCode: 'executive', rateplanCode: 'executive-s-ep', rate: 1500 },
    { roomCode: 'executive', rateplanCode: 'executive-d-cp', rate: 1500 },
  ]);
});

test('queued ranges merge, stay in the future and inside a year', () => {
  const w = push.coalesce(
    [{ from: '2026-11-01', to: '2026-12-05' }, { from: '2026-12-20', to: '2028-01-01' }],
    '2026-12-02'
  );
  assert.deepStrictEqual(w, { from: '2026-12-02', to: '2027-12-02' });
  assert.strictEqual(push.coalesce([{ from: '2026-01-01', to: '2026-02-01' }], '2026-12-02'), null);
  assert.strictEqual(push.coalesce([], '2026-12-02'), null);
});

test('rate plan codes are split and trimmed', () => {
  assert.deepStrictEqual(push.splitCodes(' a, b ,,c '), ['a', 'b', 'c']);
  assert.deepStrictEqual(push.splitCodes(null), []);
});

test('the meal plan is read from the end of the rate plan code', () => {
  const p = (code) => ({ rooms: [{ rateplanCode: code }] });
  assert.strictEqual(mapper.mealPlanOf(p('executive-d-cp')), 'CP');
  assert.strictEqual(mapper.mealPlanOf(p('suite-s-ep')), 'EP');
  assert.strictEqual(mapper.mealPlanOf(p('suite-d-MAP')), 'MAP');
  assert.strictEqual(mapper.mealPlanOf(p('990000801753')), null);
  assert.strictEqual(mapper.mealPlanOf({ rooms: [] }), null);
});

test('guest address is joined from what the OTA shared; nothing shared means null', () => {
  const ota = mapper.otaOf({ ...book(), guest: { email: 'a@b.c', address: { line1: '12 MG Road', city: 'Pune', zipCode: '411001' } } });
  assert.strictEqual(ota.guestEmail, 'a@b.c');
  assert.strictEqual(ota.guestAddress, '12 MG Road, Pune, 411001');
  assert.strictEqual(mapper.otaOf({ ...book(), guest: null }).guestAddress, null);
});

// ---- validation: every problem, said once, with the field named -------------

const rules = { today: '2026-12-09', maxAdvanceDays: 365, maxNights: 90 };
const withRoom = (patch) => ({ ...book(), rooms: [{ ...book().rooms[0], ...patch }] });

test('validate: a good booking has no problems, with or without the date rules', () => {
  assert.deepStrictEqual(mapper.problems(book(), rules), []);
  assert.deepStrictEqual(mapper.problems(book()), []);
});

test('validate: body must be an object; malformed shapes are named', () => {
  assert.deepStrictEqual(mapper.problems(null), ['Body must be a JSON object.']);
  assert.deepStrictEqual(mapper.problems([1]), ['Body must be a JSON object.']);
  assert.deepStrictEqual(mapper.problems('x'), ['Body must be a JSON object.']);
});

test('validate: an impossible calendar date is refused, not rolled over', () => {
  assert.match(mapper.validate({ ...book(), checkin: '2026-02-31' }), /checkin must be a real date/);
  assert.match(mapper.validate({ ...book(), checkout: '2026-13-01' }), /checkout must be a real date/);
  assert.match(mapper.validate({ ...book(), checkin: '10-12-2026' }), /checkin must be a real date/);
});

test('validate: past, far-off and over-long stays', () => {
  assert.match(mapper.validate({ ...book(), checkin: '2026-12-01', checkout: '2026-12-03' }, rules), /in the past/);
  // A day of slack: a booking taken after midnight can carry yesterday's date.
  assert.strictEqual(mapper.validate({ ...book(), checkin: '2026-12-08', checkout: '2026-12-10', rooms: [{ roomCode: 'executive' }] }, rules), null);
  assert.match(mapper.validate({ ...book(), checkin: '2028-01-01', checkout: '2028-01-03' }, rules), /more than 365 days away/);
  assert.match(mapper.validate({ ...book(), checkout: '2027-06-01' }, rules), /nights; the most accepted is 90/);
  // A modify of a stay already under way is not "in the past".
  assert.strictEqual(mapper.validate({ ...withRoom({ prices: [] }), action: 'modify', checkin: '2026-12-01', checkout: '2026-12-12' }, rules), null);
});

test('validate: rooms and occupancy', () => {
  assert.match(mapper.validate({ ...book(), rooms: Array.from({ length: 11 }, () => ({ roomCode: 'a' })) }), /most accepted is 10/);
  assert.match(mapper.validate(withRoom({ roomCode: '' })), /rooms\[0\]\.roomCode is required/);
  assert.match(mapper.validate(withRoom({ occupancy: { adults: 0, children: 0 } })), /occupancy\.adults must be a whole number, 1 or more/);
  assert.match(mapper.validate(withRoom({ occupancy: { adults: 2, children: -1 } })), /occupancy\.children/);
  assert.strictEqual(mapper.validate(withRoom({ occupancy: undefined })), null);
});

test('validate: a price for each night, once, inside the stay', () => {
  const dup = [{ date: '2026-12-10', sellRate: 500 }, { date: '2026-12-10', sellRate: 500 }];
  assert.match(mapper.validate(withRoom({ prices: dup })), /2026-12-10 twice/);
  assert.match(mapper.validate(withRoom({ prices: [{ date: '2026-12-12', sellRate: 500 }] })), /not a night of the stay/);
  assert.match(mapper.validate(withRoom({ prices: [{ date: '2026-12-10', sellRate: -5 }] })), /sellRate must be a number, 0 or more/);
  assert.match(mapper.validate(withRoom({ prices: [{ date: '2026-12-10', sellRate: 'abc' }] })), /sellRate/);
  assert.match(mapper.validate(withRoom({ prices: [{ date: 'x', sellRate: 5 }] })), /prices\[0\]\.date must be a real date/);
});

test('validate: amounts must be numbers, and in rupees', () => {
  assert.match(mapper.validate({ ...book(), amount: { tax: 'abc' } }), /amount\.tax must be a number/);
  assert.match(mapper.validate({ ...book(), amount: { amountAfterTax: -1 } }), /amount\.amountAfterTax/);
  assert.match(mapper.validate({ ...book(), amount: { currency: 'USD' } }), /currency must be INR/);
  // Left out, null or empty is fine: many sites do not report tcs, tds or commission.
  assert.strictEqual(mapper.validate({ ...book(), amount: { amountAfterTax: 1204, tcs: null, tds: '', commission: null } }), null);
});

test('validate: all the problems come back together', () => {
  const list = mapper.problems({ action: 'book', hotelCode: '', channel: 'G', bookingId: '1', checkin: 'x', checkout: '2026-12-12', rooms: [] });
  assert.ok(list.length >= 3, list.join(' | '));
  assert.ok(list.some((m) => /hotelCode/.test(m)) && list.some((m) => /checkin/.test(m)) && list.some((m) => /rooms/.test(m)));
});

test('validate: a cancel needs only the identifiers', () => {
  assert.deepStrictEqual(mapper.problems({ action: 'cancel', hotelCode: 'h', channel: 'c', bookingId: '1' }, rules), []);
  assert.ok(mapper.problems({ action: 'cancel', channel: 'c', bookingId: '1' }).some((m) => /hotelCode/.test(m)));
});

test('webhook: the reply lists every problem, with a code; bad JSON says so', async () => {
  process.env.AIOSELL_WEBHOOK_USER = 'aio';
  process.env.AIOSELL_WEBHOOK_PASS = 'secret';
  const auth = 'Basic ' + Buffer.from('aio:secret').toString('base64');
  // Its own client address: the throttle test above has used up the shared one.
  const a = app();
  a.set('trust proxy', true);
  const post = () => request(a).post('/integrations/aiosell/reservation').set('X-Forwarded-For', '10.9.9.9').set('Authorization', auth);

  let res = await post().send({ action: 'book', checkin: '2026-02-31' });
  assert.strictEqual(res.status, 400);
  assert.strictEqual(res.body.success, false);
  assert.strictEqual(res.body.code, 'INVALID_REQUEST');
  assert.equal(res.body.errors, undefined);

  res = await post().set('Content-Type', 'application/json').send('{"action": "book",');
  assert.strictEqual(res.status, 400);
  assert.strictEqual(res.body.error, 'Body must be valid JSON.');
});
