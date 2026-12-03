'use strict';

// A checked-in guest moved to another room must keep the nights already spent
// priced in the old room (Standard 1000 + Deluxe 1500 = 2500, not 2 x 1500).
// updateBooking needs a live database, so this guards the schema and the shape
// of the split in source, like bookingCheckInDate.test.js does.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { updateBookingSchema } = require('../src/modules/bookings/bookings.schema');

test('a room in an edit may carry a moveDate', () => {
  const parsed = updateBookingSchema.safeParse({ rooms: [{ roomId: 2, bookingRoomId: 1, moveDate: '2026-12-03' }] });
  assert.equal(parsed.success, true);
  assert.equal(parsed.data.rooms[0].moveDate, '2026-12-03');
});

test('updateBooking splits a checked-in room swap into closed old row + new row', () => {
  const src = fs.readFileSync(path.join(__dirname, '../src/modules/bookings/bookings.service.js'), 'utf8');
  const body = src.slice(src.indexOf('async function updateBooking('));
  assert.match(body, /splitFrom: match && !sameRoom && match\.status === 'CHECKED_IN'/);
  assert.match(body, /closeNow: true/);
  assert.match(body, /afterMove: true/);
  assert.match(body, /startRoomStay\(transaction, lodgeId, newId\)/);
});
