const { describe, test, before, after } = require('node:test');
const assert = require('node:assert');
const express = require('express');
const request = require('supertest');

// Real-database tests for the Aiosell integration. They book, modify, cancel
// and push against a live SQL Server, so they are off unless asked for:
//
//   RUN_DB_TESTS=1 node --test tests/channelManager.db.test.js
//
// Everything runs inside a throwaway lodge ("ZZ test lodge") built in `before`
// and deleted in `after`; no existing lodge's rooms or bookings are touched.
// Each test uses its own year so no test can take a room another one needs.

const RUN = process.env.RUN_DB_TESTS === '1';

describe('Aiosell integration against the database', { skip: !RUN && 'set RUN_DB_TESTS=1 to run' }, () => {
  let pool;
  let service;
  let sync;
  let client;
  let lodgeId;
  let deluxeCat;
  let suiteCat;
  const hotelCode = `ZZ-TEST-${Date.now()}`;
  const stamp = String(Date.now()).slice(-6);
  let seq = 0;

  const q = (text, inputs = {}) => {
    const r = pool.request();
    for (const [k, v] of Object.entries(inputs)) r.input(k, v);
    return r.query(text);
  };

  // A fresh window per test: year 2030+n, 10th to 12th June.
  const window = (n, nights = 2) => {
    const y = 2030 + n;
    const day = (d) => `${y}-06-${String(d).padStart(2, '0')}`;
    return { checkin: day(10), checkout: day(10 + nights), nights: Array.from({ length: nights }, (_, i) => day(10 + i)) };
  };

  const booking = (n, over = {}) => {
    const w = window(n, over.nights ?? 2);
    return {
      action: 'book',
      hotelCode,
      channel: 'Goibibo',
      bookingId: `ZZ-${stamp}-${(seq += 1)}`,
      checkin: w.checkin,
      checkout: w.checkout,
      pah: false,
      specialRequests: 'late arrival',
      amount: { amountAfterTax: 1000 * w.nights.length, currency: 'INR', commission: 100 },
      guest: { firstName: 'Test', lastName: 'Guest' },
      creditCard: { cardNumber: 'abc123', cvv: 'def456' },
      rooms: [
        {
          roomCode: 'deluxe',
          rateplanCode: 'deluxe-d-ep',
          occupancy: { adults: 2, children: 0 },
          prices: w.nights.map((date) => ({ date, sellRate: 1000 })),
        },
      ],
      ...over,
    };
  };

  const find = async (b) =>
    (
      await q(
        `SELECT b.id, b.status, b.source, b.channel, b.total_price, b.guest_name, b.special_requests, b.pah,
                CONVERT(char(10), b.check_in_date, 23) AS check_in, CONVERT(char(10), b.check_out_date, 23) AS check_out,
                (SELECT COUNT(*) FROM dbo.booking_rooms WHERE booking_id = b.id AND status <> 'CANCELLED') AS rooms,
                (SELECT COUNT(DISTINCT room_id) FROM dbo.booking_rooms WHERE booking_id = b.id AND status <> 'CANCELLED') AS distinct_rooms
         FROM dbo.bookings b WHERE b.lodge_id = @l AND b.channel = @c AND b.external_booking_id = @e`,
        { l: lodgeId, c: b.channel.toLowerCase(), e: b.bookingId }
      )
    ).recordset[0];

  const lastEvent = async (b) =>
    (
      await q(
        `SELECT TOP 1 status, message FROM dbo.channel_events WHERE hotel_code = @h AND external_booking_id = @e ORDER BY id DESC`,
        { h: hotelCode, e: b.bookingId }
      )
    ).recordset[0];

  // A refused delivery (no room, duplicate, ...) comes back as { refused } instead
  // of throwing, so a test can assert on it; real faults still throw.
  const send = async (p) => {
    try {
      return await service.handleReservation(p);
    } catch (err) {
      if (err.statusCode && err.statusCode < 500) return { refused: err };
      throw err;
    }
  };

  // These tests book years ahead so each has its own free window; the webhook's
  // normal limit on how far ahead it accepts is lifted for them.
  const savedAdvance = process.env.AIOSELL_MAX_ADVANCE_DAYS;

  before(async () => {
    process.env.AIOSELL_MAX_ADVANCE_DAYS = '36500';
    require('dotenv').config({ path: require('path').join(__dirname, '..', '.env') });
    pool = await require('../src/config/connection').getPool();
    service = require('../src/modules/channelManager/channel.service');
    sync = require('../src/modules/channelManager/channel.sync');
    client = require('../src/modules/channelManager/aiosell.client');

    const code = Array.from({ length: 4 }, () => String.fromCharCode(65 + Math.floor(Math.random() * 26))).join('');
    lodgeId = Number(
      (
        await q(`INSERT INTO dbo.lodges (name, slug, booking_code) OUTPUT inserted.id VALUES (@n, @s, @c)`, {
          n: 'ZZ test lodge',
          s: `zz-test-${stamp}`,
          c: code,
        })
      ).recordset[0].id
    );
    const cat = async (name, price) =>
      Number(
        (
          await q(`INSERT INTO dbo.room_categories (lodge_id, name, base_price) OUTPUT inserted.id VALUES (@l, @n, @p)`, {
            l: lodgeId,
            n: name,
            p: price,
          })
        ).recordset[0].id
      );
    deluxeCat = await cat('Deluxe', 1000);
    suiteCat = await cat('Suite', 2500);
    for (const [number, category] of [['101', deluxeCat], ['102', deluxeCat], ['201', suiteCat]]) {
      await q(`INSERT INTO dbo.rooms (lodge_id, room_number, category_id) VALUES (@l, @n, @c)`, { l: lodgeId, n: number, c: category });
    }
    await q(`INSERT INTO dbo.lodge_settings (lodge_id, channel_manager) VALUES (@l, 1)`, { l: lodgeId });
    await q(`INSERT INTO dbo.channel_connections (lodge_id, hotel_code, is_enabled) VALUES (@l, @h, 1)`, { l: lodgeId, h: hotelCode });
    await q(
      `INSERT INTO dbo.channel_room_maps (lodge_id, aiosell_room_code, category_id, rateplan_codes)
       VALUES (@l, 'deluxe', @d, 'deluxe-d-ep, deluxe-s-ep'), (@l, 'suite', @s, 'suite-d-ep')`,
      { l: lodgeId, d: deluxeCat, s: suiteCat }
    );
  });

  after(async () => {
    if (savedAdvance === undefined) delete process.env.AIOSELL_MAX_ADVANCE_DAYS;
    else process.env.AIOSELL_MAX_ADVANCE_DAYS = savedAdvance;
    if (!pool || !lodgeId) return;
    const l = { l: lodgeId };
    const steps = [
      `DELETE FROM dbo.booking_room_switchable_charges WHERE booking_room_id IN (SELECT br.id FROM dbo.booking_rooms br JOIN dbo.bookings b ON b.id = br.booking_id WHERE b.lodge_id = @l)`,
      `DELETE FROM dbo.booking_rooms WHERE booking_id IN (SELECT id FROM dbo.bookings WHERE lodge_id = @l)`,
      `DELETE FROM dbo.channel_events WHERE lodge_id = @l`,
      `DELETE FROM dbo.channel_push_queue WHERE lodge_id = @l`,
      `DELETE FROM dbo.channel_room_maps WHERE lodge_id = @l`,
      `DELETE FROM dbo.channel_connections WHERE lodge_id = @l`,
      `DELETE FROM dbo.bookings WHERE lodge_id = @l`,
      `DELETE FROM dbo.booking_sequences WHERE lodge_id = @l`,
      `DELETE FROM dbo.lodge_settings WHERE lodge_id = @l`,
      `DELETE FROM dbo.customers WHERE lodge_id = @l`,
      `DELETE FROM dbo.rooms WHERE lodge_id = @l`,
      `DELETE FROM dbo.room_categories WHERE lodge_id = @l`,
      `DELETE FROM dbo.lodges WHERE id = @l`,
    ];
    for (const s of steps) await q(s, l);
    await pool.close();
  });

  test('a booking is created: OTA source, lowercase channel, the OTA price, one room', async () => {
    const b = booking(1);
    await send(b);
    const row = await find(b);
    assert.strictEqual(row.status, 'BOOKED');
    assert.strictEqual(row.source, 'OTA');
    assert.strictEqual(row.channel, 'goibibo');
    assert.strictEqual(Number(row.total_price), 2000);
    assert.strictEqual(Number(row.rooms), 1);
    assert.strictEqual(row.special_requests, 'late arrival');
    assert.strictEqual((await lastEvent(b)).status, 'APPLIED');
  });

  test('the platform’s own booking id comes back on the booking, the list and the chart; a desk booking has none', async () => {
    const bookings = require('../src/modules/bookings/bookings.service');
    const b = booking(17, { cmBookingId: 'CM-ITIN-1' });
    await send(b);
    const row = await find(b);
    const detail = await bookings.getBooking(lodgeId, Number(row.id));
    assert.strictEqual(detail.externalBookingId, b.bookingId);
    assert.strictEqual(detail.cmBookingId, 'CM-ITIN-1');
    const w = window(17);
    const listed = (await bookings.listBookings(lodgeId, { fromDate: w.checkin, toDate: w.checkout })).find((x) => x.id === detail.id);
    assert.strictEqual(listed.externalBookingId, b.bookingId);
    const chart = await bookings.getTapeChart(lodgeId, w.checkin, w.checkout);
    assert.strictEqual(chart.bookings.find((x) => String(x.id) === String(detail.id)).externalBookingId, b.bookingId);

    // A desk booking carries neither.
    const [room] = (await q('SELECT TOP 1 id FROM dbo.rooms WHERE lodge_id = @l ORDER BY id', { l: lodgeId })).recordset;
    const desk = await bookings.createBooking(lodgeId, null, { guestName: 'Desk Guest', guestPhone: '9876543210', numGuests: 1, checkInDate: '2050-01-10', checkOutDate: '2050-01-12', rooms: [{ roomId: Number(room.id) }], guests: [], vehicles: [], skipAdvanceReceipt: true, sendWhatsApp: false });
    const deskDetail = await bookings.getBooking(lodgeId, Number(desk.id));
    assert.strictEqual(deskDetail.externalBookingId, null);
    assert.strictEqual(deskDetail.source, 'DIRECT');
  });

  test('a second delivery of the same booking changes nothing', async () => {
    const b = booking(2);
    await send(b);
    const again = await send(b);
    assert.strictEqual(again.refused.code, 'DUPLICATE');
    assert.strictEqual(again.refused.statusCode, 409);
    const count = (await q(`SELECT COUNT(*) n FROM dbo.bookings WHERE lodge_id = @l AND external_booking_id = @e`, { l: lodgeId, e: b.bookingId })).recordset[0].n;
    assert.strictEqual(count, 1);
    assert.strictEqual((await lastEvent(b)).status, 'IGNORED');
  });

  test('two bookings land in different rooms; a third finds none free and needs attention', async () => {
    const [a, b, c] = [booking(3), booking(3), booking(3)];
    await send(a);
    await send(b);
    const rooms = (
      await q(
        `SELECT DISTINCT br.room_id FROM dbo.booking_rooms br JOIN dbo.bookings x ON x.id = br.booking_id
         WHERE x.lodge_id = @l AND x.external_booking_id IN (@a, @b)`,
        { l: lodgeId, a: a.bookingId, b: b.bookingId }
      )
    ).recordset;
    assert.strictEqual(rooms.length, 2, 'the two bookings share a room');

    const third = await send(c);
    assert.strictEqual(third.refused.code, 'NO_ROOM');
    assert.strictEqual(third.refused.statusCode, 409);
    assert.strictEqual(await find(c), undefined, 'a third booking was created with no room free');
    const event = await lastEvent(c);
    assert.strictEqual(event.status, 'NEEDS_ATTENTION');
    assert.match(event.message, /No free room/);
  });

  test('one booking with three rooms holds three different rooms and sums the price', async () => {
    const w = window(4);
    const room = (roomCode, rate) => ({
      roomCode,
      occupancy: { adults: 2, children: 0 },
      prices: w.nights.map((date) => ({ date, sellRate: rate })),
    });
    const b = booking(4, { rooms: [room('deluxe', 1000), room('deluxe', 1100), room('suite', 3000)] });
    await send(b);
    const row = await find(b);
    assert.strictEqual(Number(row.rooms), 3);
    assert.strictEqual(Number(row.distinct_rooms), 3);
    assert.strictEqual(Number(row.total_price), 2 * (1000 + 1100 + 3000));
  });

  test('a modify replaces the dates and price and keeps the room', async () => {
    const b = booking(5);
    await send(b);
    const before = await find(b);
    const roomBefore = (await q(`SELECT room_id FROM dbo.booking_rooms WHERE booking_id = @b`, { b: before.id })).recordset[0].room_id;

    const w = window(5, 3);
    const m = {
      ...b,
      action: 'modify',
      checkout: w.checkout,
      rooms: [{ ...b.rooms[0], prices: w.nights.map((date) => ({ date, sellRate: 1200 })) }],
    };
    await send(m);
    const after = await find(b);
    assert.strictEqual(after.check_out, w.checkout);
    assert.strictEqual(Number(after.total_price), 3600);
    const roomAfter = (await q(`SELECT room_id FROM dbo.booking_rooms WHERE booking_id = @b AND status <> 'CANCELLED'`, { b: before.id })).recordset[0].room_id;
    assert.strictEqual(String(roomAfter), String(roomBefore));
    assert.strictEqual((await lastEvent(b)).status, 'APPLIED');
  });

  test('a modify into a room that is taken is refused and the booking is left as it was', async () => {
    // One suite only. X holds nights 10-12, Y holds 12-14; X then asks to stay to 14.
    const w = window(6, 4);
    const suite = (nights, rate) => [{ roomCode: 'suite', occupancy: { adults: 2, children: 0 }, prices: nights.map((date) => ({ date, sellRate: rate })) }];
    const x = booking(6, { rooms: suite(w.nights.slice(0, 2), 3000), checkin: w.nights[0], checkout: '2036-06-12', amount: { amountAfterTax: 6000 } });
    const y = booking(6, { rooms: suite(w.nights.slice(2), 3000), checkin: '2036-06-12', checkout: w.checkout, amount: { amountAfterTax: 6000 } });
    await send(x);
    await send(y);
    assert.ok(await find(x) && (await find(y)), 'setup bookings were not created');

    await send({ ...x, action: 'modify', checkout: w.checkout, rooms: suite(w.nights, 3000) });
    const row = await find(x);
    assert.strictEqual(row.check_out, '2036-06-12', 'the booking moved into a taken room');
    assert.strictEqual((await lastEvent(x)).status, 'NEEDS_ATTENTION');
  });

  test('a stay already checked in is not rewritten by a modify', async () => {
    const b = booking(7);
    await send(b);
    const row = await find(b);
    await q(`UPDATE dbo.booking_rooms SET status = 'CHECKED_IN' WHERE booking_id = @b`, { b: row.id });
    await q(`UPDATE dbo.bookings SET status = 'CHECKED_IN' WHERE id = @b`, { b: row.id });

    await send({ ...b, action: 'modify', checkout: window(7, 4).checkout });
    assert.strictEqual((await find(b)).check_out, b.checkout);
    const event = await lastEvent(b);
    assert.strictEqual(event.status, 'NEEDS_ATTENTION');
    assert.match(event.message, /CHECKED_IN/);
  });

  test('a cancel frees the room for the next booking', async () => {
    const w = window(8);
    const suite = [{ roomCode: 'suite', occupancy: { adults: 2, children: 0 }, prices: w.nights.map((date) => ({ date, sellRate: 3000 })) }];
    const first = booking(8, { rooms: suite });
    const second = booking(8, { rooms: suite });
    await send(first);
    await send(second);
    assert.strictEqual(await find(second), undefined, 'the only suite should have been taken');

    await send({ action: 'cancel', hotelCode, channel: 'Goibibo', bookingId: first.bookingId });
    assert.strictEqual((await find(first)).status, 'CANCELLED');

    await send({ ...second, bookingId: `${second.bookingId}-retry` });
    assert.ok(await find({ ...second, bookingId: `${second.bookingId}-retry` }), 'the freed suite was not given to the next booking');
  });

  test('cancelling twice, or something never received, is refused with the reason and logged as ignored', async () => {
    const b = booking(9);
    await send(b);
    const cancel = { action: 'cancel', hotelCode, channel: 'Goibibo', bookingId: b.bookingId };
    assert.strictEqual((await send(cancel)).status, 'APPLIED');
    assert.strictEqual((await send(cancel)).refused.code, 'ALREADY_CANCELLED');
    assert.strictEqual((await lastEvent(b)).status, 'IGNORED');
    assert.strictEqual((await send({ ...cancel, bookingId: 'never-seen' })).refused.code, 'NOT_FOUND');
    assert.strictEqual((await lastEvent({ bookingId: 'never-seen' })).status, 'IGNORED');
  });

  test('a lodge that has switched the channel off, or an unknown hotel code, books nothing', async () => {
    await q(`UPDATE dbo.channel_connections SET is_enabled = 0 WHERE lodge_id = @l`, { l: lodgeId });
    try {
      const off = booking(10);
      assert.strictEqual((await send(off)).refused.code, 'SWITCHED_OFF');
      assert.strictEqual(await find(off), undefined);
      assert.strictEqual((await lastEvent(off)).status, 'IGNORED');
    } finally {
      await q(`UPDATE dbo.channel_connections SET is_enabled = 1 WHERE lodge_id = @l`, { l: lodgeId });
    }
    const stranger = booking(10, { hotelCode: 'NO-SUCH-HOTEL' });
    assert.strictEqual((await send(stranger)).refused.code, 'UNKNOWN_HOTEL');
    assert.strictEqual(await find(stranger), undefined);
  });

  test('an unmapped room type needs attention and creates nothing', async () => {
    const b = booking(11, { rooms: [{ ...booking(11).rooms[0], roomCode: 'penthouse' }] });
    assert.strictEqual((await send(b)).refused.code, 'NO_MAPPING');
    assert.strictEqual(await find(b), undefined);
    const event = await lastEvent(b);
    assert.strictEqual(event.status, 'NEEDS_ATTENTION');
    assert.match(event.message, /penthouse/);
    // Aiosell redelivers a refused booking; the desk still sees one item, not several.
    await send(b);
    await send(b);
    const items = (await q("SELECT COUNT(*) n FROM dbo.channel_events WHERE hotel_code = @h AND external_booking_id = @e AND status = 'NEEDS_ATTENTION'", { h: hotelCode, e: b.bookingId })).recordset[0].n;
    assert.strictEqual(items, 1);
  });

  test('a guest the OTA withholds still gets a booking; the card is never stored', async () => {
    const b = booking(12, { channel: 'Agoda', guest: null });
    await send(b);
    assert.strictEqual((await find(b)).guest_name, 'Agoda guest');
    const kept = (await q(`SELECT COUNT(*) n FROM dbo.channel_events WHERE hotel_code = @h AND (payload LIKE '%creditCard%' OR payload LIKE '%abc123%')`, { h: hotelCode })).recordset[0].n;
    assert.strictEqual(kept, 0);
  });

  test('the same OTA booking id on two channels is two bookings', async () => {
    const a = booking(13, { channel: 'Agoda', bookingId: `ZZ-${stamp}-same` });
    const g = booking(13, { channel: 'Goibibo', bookingId: `ZZ-${stamp}-same` });
    await send(a);
    await send(g);
    assert.ok((await find(a)).id !== (await find(g)).id);
  });

  test('outbound: stock drops on booked nights and rates cover every rate plan', async () => {
    const b = booking(14);
    await send(b);
    const y = 2044;
    const calls = [];
    const saved = [client.pushInventory, client.pushRates];
    const env = [process.env.AIOSELL_API_USER, process.env.AIOSELL_API_PASS, process.env.AIOSELL_PARTNER_ID];
    process.env.AIOSELL_API_USER = 'u';
    process.env.AIOSELL_API_PASS = 'p';
    process.env.AIOSELL_PARTNER_ID = 'sample-pms';
    client.pushInventory = async (h, body) => (calls.push(['inv', body]), { success: true });
    client.pushRates = async (h, body) => (calls.push(['rates', body]), { success: true });
    try {
      await sync.pushWindow(lodgeId, `${y}-06-09`, `${y}-06-13`);
    } finally {
      [client.pushInventory, client.pushRates] = saved;
      [process.env.AIOSELL_API_USER, process.env.AIOSELL_API_PASS, process.env.AIOSELL_PARTNER_ID] = env;
    }
    const inv = calls.find((c) => c[0] === 'inv')[1];
    const deluxeOn = (date) => {
      const u = inv.updates.find((x) => x.startDate <= date && x.endDate >= date);
      return u.rooms.find((r) => r.roomCode === 'deluxe').available;
    };
    assert.strictEqual(deluxeOn(b.checkin), 1, 'two deluxe rooms, one booked');
    assert.strictEqual(deluxeOn(`${y}-06-11`), 1);
    assert.strictEqual(deluxeOn(b.checkout), 2, 'the check-out night is free again');
    const rates = calls.find((c) => c[0] === 'rates')[1];
    const plans = rates.updates[0].rates.filter((r) => r.roomCode === 'deluxe').map((r) => r.rateplanCode).sort();
    assert.deepStrictEqual(plans, ['deluxe-d-ep', 'deluxe-s-ep']);
    assert.strictEqual(rates.updates[0].rates.find((r) => r.roomCode === 'suite').rate, 2500);
  });

  test('outbound: a booking queues a push for its nights when Aiosell is configured', async () => {
    const env = [process.env.AIOSELL_API_USER, process.env.AIOSELL_API_PASS, process.env.AIOSELL_PARTNER_ID];
    process.env.AIOSELL_API_USER = 'u';
    process.env.AIOSELL_API_PASS = 'p';
    process.env.AIOSELL_PARTNER_ID = 'sample-pms';
    try {
      const b = booking(15);
      await send(b);
      const w = window(15);
      let rows = [];
      for (let i = 0; i < 20 && rows.length === 0; i += 1) {
        await new Promise((r) => setTimeout(r, 250));
        rows = (await q(`SELECT CONVERT(char(10), date_from, 23) f, CONVERT(char(10), date_to, 23) t FROM dbo.channel_push_queue WHERE lodge_id = @l AND date_from = @f`, { l: lodgeId, f: w.checkin })).recordset;
      }
      assert.ok(rows.length > 0, 'nothing was queued');
      assert.strictEqual(rows[0].t, w.checkout);
    } finally {
      [process.env.AIOSELL_API_USER, process.env.AIOSELL_API_PASS, process.env.AIOSELL_PARTNER_ID] = env;
    }
  });

  test('a prepaid booking is billed as already paid, a pay-at-hotel one is not', async () => {
    const billing = require('../src/modules/billing/billing.service');
    const prepaid = booking(18);
    const atHotel = booking(19, { pah: true });
    await send(prepaid);
    await send(atHotel);
    for (const b of [prepaid, atHotel]) {
      const row = await find(b);
      await q("UPDATE dbo.booking_rooms SET status = 'CHECKED_OUT' WHERE booking_id = @b", { b: row.id });
      await q("UPDATE dbo.bookings SET status = 'CHECKED_OUT', actual_check_out_at = SYSDATETIMEOFFSET() WHERE id = @b", { b: row.id });
    }
    const paid = await billing.previewBill(lodgeId, Number((await find(prepaid)).id), {});
    const owing = await billing.previewBill(lodgeId, Number((await find(atHotel)).id), {});
    assert.strictEqual(paid.otaPrepaidAmount, 2000);
    assert.strictEqual(paid.advancePaid, 2000, 'the prepaid amount is not counted as held against the bill');
    assert.strictEqual(owing.advancePaid, 0);
    assert.strictEqual(owing.otaPrepaidAmount, 0);
  });

  test('a price change queues a push for the whole sellable window', async () => {
    const env = [process.env.AIOSELL_API_USER, process.env.AIOSELL_API_PASS, process.env.AIOSELL_PARTNER_ID];
    process.env.AIOSELL_API_USER = 'u';
    process.env.AIOSELL_API_PASS = 'p';
    process.env.AIOSELL_PARTNER_ID = 'sample-pms';
    try {
      await q('DELETE FROM dbo.channel_push_queue WHERE lodge_id = @l', { l: lodgeId });
      const seasons = require('../src/modules/seasons/seasons.service');
      const created = await seasons.createSeason(lodgeId, { name: 'ZZ test season', startDate: '2040-01-01', endDate: '2040-01-05', adjustmentPercent: 10 });
      let rows = [];
      for (let i = 0; i < 20 && rows.length === 0; i += 1) {
        await new Promise((r) => setTimeout(r, 250));
        rows = (await q('SELECT id FROM dbo.channel_push_queue WHERE lodge_id = @l', { l: lodgeId })).recordset;
      }
      assert.ok(rows.length > 0, 'a season change queued nothing');
      if (created?.id) await seasons.deleteSeason(lodgeId, Number(created.id));
    } finally {
      [process.env.AIOSELL_API_USER, process.env.AIOSELL_API_PASS, process.env.AIOSELL_PARTNER_ID] = env;
    }
  });

  test('catching up restores a missed booking once and leaves existing ones alone', async () => {
    const env = [process.env.AIOSELL_API_USER, process.env.AIOSELL_API_PASS, process.env.AIOSELL_PARTNER_ID];
    process.env.AIOSELL_API_USER = 'u';
    process.env.AIOSELL_API_PASS = 'p';
    process.env.AIOSELL_PARTNER_ID = 'sample-pms';
    const saved = client.fetchReservations;
    try {
      // Near-future dates: the catch-up only looks 90 days ahead.
      const near = (n) => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
      const missed = booking(20, { checkin: near(30), checkout: near(32), rooms: booking(20).rooms.map((r) => ({ ...r, prices: [{ date: near(30), sellRate: 1000 }, { date: near(31), sellRate: 1000 }] })) });
      client.fetchReservations = async () => [missed];
      let counts = await service.reconcileLodge(lodgeId, hotelCode);
      assert.strictEqual(counts.added, 1);
      assert.ok(await find(missed));
      counts = await service.reconcileLodge(lodgeId, hotelCode);
      assert.strictEqual(counts.added, 0, 'the same booking was added twice');
      const n = (await q('SELECT COUNT(*) n FROM dbo.bookings WHERE lodge_id = @l AND external_booking_id = @e', { l: lodgeId, e: missed.bookingId })).recordset[0].n;
      assert.strictEqual(n, 1);
    } finally {
      client.fetchReservations = saved;
      [process.env.AIOSELL_API_USER, process.env.AIOSELL_API_PASS, process.env.AIOSELL_PARTNER_ID] = env;
    }
  });

  test('an item that could not be placed is placed once a room is free', async () => {
    const w = window(21);
    const suite = [{ roomCode: 'suite', occupancy: { adults: 2, children: 0 }, prices: w.nights.map((date) => ({ date, sellRate: 3000 })) }];
    const first = booking(21, { rooms: suite });
    const second = booking(21, { rooms: suite });
    await send(first);
    await send(second);
    assert.strictEqual(await find(second), undefined, 'the only suite should have been taken');
    await send({ action: 'cancel', hotelCode, channel: 'Goibibo', bookingId: first.bookingId });
    // What "Try placing again" does: replay the saved payload.
    const saved = (await q("SELECT TOP 1 payload FROM dbo.channel_events WHERE hotel_code = @h AND external_booking_id = @e AND status = 'NEEDS_ATTENTION'", { h: hotelCode, e: second.bookingId })).recordset[0];
    const outcome = await service.handleReservation(JSON.parse(saved.payload));
    assert.strictEqual(outcome.status, 'APPLIED');
    assert.ok(await find(second));
  });

  test('with the add-on switched off nothing is booked, queued or fetched; switched on again it resumes', async () => {
    const env = [process.env.AIOSELL_API_USER, process.env.AIOSELL_API_PASS, process.env.AIOSELL_PARTNER_ID];
    process.env.AIOSELL_API_USER = 'u';
    process.env.AIOSELL_API_PASS = 'p';
    process.env.AIOSELL_PARTNER_ID = 'sample-pms';
    const saved = client.fetchReservations;
    let fetched = 0;
    // Other properties that are switched on are visited too; count only this one.
    client.fetchReservations = async (code) => ((fetched += code === hotelCode ? 1 : 0), []);
    await q('UPDATE dbo.lodge_settings SET channel_manager = 0 WHERE lodge_id = @l', { l: lodgeId });
    try {
      const off = booking(22);
      await send(off);
      assert.strictEqual(await find(off), undefined, 'booked while the add-on was off');
      assert.strictEqual((await lastEvent(off)).status, 'IGNORED');

      await q('DELETE FROM dbo.channel_push_queue WHERE lodge_id = @l', { l: lodgeId });
      await sync.enqueueRange(lodgeId, '2041-01-01', '2041-01-03');
      const queued = (await q('SELECT COUNT(*) n FROM dbo.channel_push_queue WHERE lodge_id = @l', { l: lodgeId })).recordset[0].n;
      assert.strictEqual(queued, 0, 'queued a push while the add-on was off');

      await service.reconcileAll();
      assert.strictEqual(fetched, 0, 'asked Aiosell for bookings while the add-on was off');
    } finally {
      await q('UPDATE dbo.lodge_settings SET channel_manager = 1 WHERE lodge_id = @l', { l: lodgeId });
      client.fetchReservations = saved;
      [process.env.AIOSELL_API_USER, process.env.AIOSELL_API_PASS, process.env.AIOSELL_PARTNER_ID] = env;
    }
    const on = booking(22);
    await send(on);
    assert.ok(await find(on), 'did not resume once switched back on');
  });

  test('a hotel code can be set, changed and cleared, and is never shared between two properties', async () => {
    const { setHotelCode, getHotelCode } = require('../src/modules/channelManager/channel.connection');
    const other = Number(
      (await q(`INSERT INTO dbo.lodges (name, slug, booking_code) OUTPUT inserted.id VALUES ('ZZ second', @s, 'ZZQQ')`, { s: `zz-second-${stamp}` })).recordset[0].id
    );
    try {
      await setHotelCode(other, `${hotelCode}-B`);
      assert.strictEqual(await getHotelCode(other), `${hotelCode}-B`);
      await assert.rejects(setHotelCode(other, hotelCode), /already connected/);
      await setHotelCode(other, '');
      assert.strictEqual(await getHotelCode(other), null);
    } finally {
      await q('DELETE FROM dbo.channel_connections WHERE lodge_id = @l', { l: other });
      await q('DELETE FROM dbo.lodges WHERE id = @l', { l: other });
    }
  });

  test('over HTTP: the right login books, the wrong one is refused and books nothing', async () => {
    process.env.AIOSELL_WEBHOOK_USER = 'aio';
    process.env.AIOSELL_WEBHOOK_PASS = 'secret';
    const { errorHandler } = require('../src/middleware/errorHandler');
    const app = express();
    app.use(express.json());
    app.use('/integrations/aiosell', require('../src/modules/channelManager/channel.routes'));
    app.use(errorHandler);

    const good = booking(16);
    const ok = await request(app).post('/integrations/aiosell/reservation').auth('aio', 'secret').send(good);
    assert.strictEqual(ok.status, 200);
    assert.deepStrictEqual(ok.body, { success: true, message: 'Reservation Updated Successfully' });
    assert.ok(await find(good));

    const bad = booking(16);
    const refused = await request(app).post('/integrations/aiosell/reservation').auth('aio', 'nope').send(bad);
    assert.strictEqual(refused.status, 401);
    assert.strictEqual(await find(bad), undefined);
  });
});
