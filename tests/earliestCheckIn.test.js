const test = require('node:test');
const assert = require('node:assert');
const { earliestCheckInIST } = require('../src/modules/bookings/bookings.service');

// A normal booking can't start on a night that has passed, except that until
// 06:00 IST a late-night arrival may still take yesterday's date.
test('after 06:00 IST the floor is today', () => {
  // 2026-12-11 10:00 IST = 04:30 UTC
  assert.strictEqual(earliestCheckInIST(Date.UTC(2026, 11, 11, 4, 30)), '2026-12-11');
});

test('before 06:00 IST the floor is yesterday', () => {
  // 2026-12-11 02:00 IST = 2026-12-10 20:30 UTC
  assert.strictEqual(earliestCheckInIST(Date.UTC(2026, 11, 10, 20, 30)), '2026-12-10');
});

test('exactly 06:00 IST is today', () => {
  // 2026-12-11 06:00 IST = 00:30 UTC
  assert.strictEqual(earliestCheckInIST(Date.UTC(2026, 11, 11, 0, 30)), '2026-12-11');
});
