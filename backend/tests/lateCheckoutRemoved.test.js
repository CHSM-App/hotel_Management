const test = require('node:test');
const assert = require('node:assert');

const lateCheckout = require('../src/modules/bookings/lateCheckout');
const { checkoutPolicySchema } = require('../src/modules/rooms/rooms.schema');
const { checkOutSchema } = require('../src/modules/bookings/bookings.schema');

// The late-checkout fee is gone: nothing suggests one, nothing accepts one.
// Old app versions may still send the old fields; those must be ignored, not
// rejected and not stored.

test('no fee-suggestion helpers are left on the lateCheckout module', () => {
  assert.equal(lateCheckout.suggestLateCharge, undefined);
  assert.equal(lateCheckout.suggestCycleCharge, undefined);
  // The night-count helpers pricing and the overstay alerts rely on are still here.
  for (const fn of ['checkoutDeadline', 'cycleNights', 'hourlyNights', 'hybridNights', 'nightsBetween', 'overdueMinutes']) {
    assert.equal(typeof lateCheckout[fn], 'function', fn);
  }
});

test('the checkout policy keeps the grace period and drops the late-fee percentages', () => {
  const parsed = checkoutPolicySchema.parse({
    checkOutTime: '11:00',
    lateGraceMinutes: 30,
    // sent by an app version from before the fee was removed
    lateHalfDayPercent: 50,
    lateFullDayAfterMinutes: 360,
    lateFullDayPercent: 100,
  });
  assert.equal(parsed.lateGraceMinutes, 30);
  assert.equal('lateHalfDayPercent' in parsed, false);
  assert.equal('lateFullDayAfterMinutes' in parsed, false);
  assert.equal('lateFullDayPercent' in parsed, false);
});

test('a checkout body carrying an old lateCharge is accepted and the charge dropped', () => {
  const parsed = checkOutSchema.parse({ roomId: 3, lateCharge: 800 });
  assert.equal(parsed.roomId, 3);
  assert.equal('lateCharge' in parsed, false);
});

// The overstay strip never grows into the next guest's booking, and a next
// guest arriving today or tomorrow (or overdue) is flagged as a clash.
const { overstayInfo } = require('../src/modules/bookings/bookings.service');
const stay = { status: 'CHECKED_IN', booking_room_id: 7, room_id: 5, check_in_date: '2026-12-01', check_out_date: '2026-12-03' };
const nextOn = (date) => new Map([[7, { check_in_date: date, guest_name: 'Next Guest' }]]);

test('overstay grows to today when nobody is booked in next', () => {
  const o = overstayInfo(stay, '2026-12-09', new Map());
  assert.equal(o.overstayNights, 6);
  assert.equal(o.overstayUntil, '2026-12-09');
  assert.equal(o.overstayConflict, null);
});

test('a next guest arriving tomorrow is flagged; the strip runs to today', () => {
  const o = overstayInfo(stay, '2026-12-09', nextOn('2026-12-10'));
  assert.equal(o.overstayUntil, '2026-12-09');
  assert.deepEqual(o.overstayConflict, { guestName: 'Next Guest', checkInDate: '2026-12-10' });
});

test('a next guest arriving today is flagged', () => {
  assert.ok(overstayInfo(stay, '2026-12-09', nextOn('2026-12-09')).overstayConflict);
});

test('a next guest further off is not flagged yet', () => {
  const o = overstayInfo(stay, '2026-12-09', nextOn('2026-12-14'));
  assert.equal(o.overstayConflict, null);
  assert.equal(o.overstayUntil, '2026-12-09');
});

test('once the next booking is reached the strip stops at its check-in', () => {
  const o = overstayInfo(stay, '2026-12-09', nextOn('2026-12-06'));
  assert.equal(o.overstayUntil, '2026-12-06');
  assert.equal(o.overstayNights, 6, 'the real night count is unchanged — the prompt and bill use it');
  assert.ok(o.overstayConflict);
});

test('a next guest arriving on the checkout date leaves no extra nights drawn', () => {
  assert.equal(overstayInfo(stay, '2026-12-09', nextOn('2026-12-03')).overstayUntil, '2026-12-03');
});

test('dormitory beds are never flagged', () => {
  assert.equal(overstayInfo({ ...stay, bed_ids: '1' }, '2026-12-09', nextOn('2026-12-10')).overstayConflict, null);
});
