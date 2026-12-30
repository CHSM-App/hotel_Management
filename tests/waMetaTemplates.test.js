// Meta WhatsApp: what each notifier builds matches its approved template, and
// the SMSala fallback only fires when it cannot send a message twice. No
// network and no database: https.request is faked.
process.env.WA_TOKEN = 'test-meta-token';
process.env.WA_PHONE_NUMBER_ID = '111';
process.env.WHATSAPP_API_TOKEN = 'test-smsala-token';

const test = require('node:test');
const assert = require('node:assert');
const https = require('https');
const { EventEmitter } = require('events');
const whatsapp = require('../src/config/whatsapp');

const booking = require('../src/modules/notifications/bookingConfirmation');
const checkin = require('../src/modules/notifications/checkinWelcome');
const cancel = require('../src/modules/notifications/cancellationNotice');
const stayReminder = require('../src/modules/notifications/stayReminder');
const checkout = require('../src/modules/notifications/checkoutNotice');
const eventBooked = require('../src/modules/notifications/eventConfirmation');
const reschedule = require('../src/modules/notifications/eventReschedule');
const eventReminder = require('../src/modules/notifications/eventReminder');
const eventCancel = require('../src/modules/notifications/eventCancellation');
const { billMeta } = require('../src/modules/billing/billShare.service');
const { receiptMeta } = require('../src/modules/billing/receiptShare.service');

const lodge = { name: 'Sea View', phone: '9876543210', address: 'Beach Road', city: 'Vengurla', checkin_mode: 'NIGHT_BASED', check_in_time: '12:00', check_out_time: '10:00' };
const stayRow = { guest_name: 'Asha', booking_number: 'BK1', room_numbers: '101', check_in_date: '2026-12-10', check_out_date: '2026-12-12', advance_amount: 500, total_price: 2000 };
const stay = { guestName: 'Asha', bookingNumber: 'BK1', roomNumbers: '101', checkInDate: '2026-12-10', checkOutDate: '2026-12-12', advanceAmount: 500, totalPrice: 2000, cancelReason: 'Change of plans' };
const event = { organiserName: 'Ravi', venueName: 'Hall', startAt: '2026-12-15T12:30:00Z', endAt: '2026-12-15T16:30:00Z', totalAmount: 25000, advanceAmount: 5000, cancelReason: 'Postponed' };
const receipt = { guest_name: 'Asha', lodge_name: 'Sea View', receipt_number: 'R1', amount_received: 500, payment_method: 'UPI' };
const link = 'https://example.com/public/x';
const stayInvoice = { guest_name: 'Asha', lodge_name: 'Sea View', invoice_number: 'INV1', booking_number: 'BK1', total_amount: 123456, check_in_date: '2026-12-10', check_out_date: '2026-12-12' };
const eventInvoice = { guest_name: 'Ravi', lodge_name: 'Sea View', invoice_number: 'EV1', total_amount: 25000, venue_name: 'Hall', event_start_at: event.startAt, event_end_at: event.endAt };

const built = [
  { name: 'hotel_booking_confirm_message', params: booking.stayParams(booking.buildStaySample(stayRow, lodge, null)) },
  { name: 'hotel_walkin_booking_confirmation', params: checkin.walkinParams(checkin.buildWalkinSample(stay, lodge, null, null)) },
  { name: 'hotel_checkin', params: checkin.checkinParams(checkin.buildCheckinSample(stay, lodge)) },
  { name: 'hotel_checkout_msg', params: checkout.checkoutParams({ guest_name: 'Asha', lodge_name: 'Sea View', phone: '9876543210', total_amount: 2000, checked_out_at: new Date('2026-12-12T04:00:00Z') }) },
  { name: 'booking_reminder', params: stayReminder.reminderParams(stayReminder.buildReminderSample(stay, lodge, 'ONE_DAY')) },
  { name: 'hotel_cancel_booking', params: cancel.cancellationParams(stay, lodge) },
  receiptMeta(receipt, link),
  receiptMeta({ ...receipt, event_booking_id: 7 }, link),
  billMeta(stayInvoice, link),
  billMeta(eventInvoice, link),
  { name: 'event_booking_confirmation', params: eventBooked.eventBookedParams(eventBooked.buildEventConfirmationSample(event, lodge)) },
  { name: 'event_reschedule', params: reschedule.rescheduleParams(reschedule.buildRescheduleSample(event, lodge)) },
  { name: 'event_reminder', params: eventReminder.eventReminderParams(eventReminder.buildReminderSample(event, lodge)) },
  { name: 'event_cancel', params: eventCancel.eventCancelParams(event, lodge) },
];
const byName = Object.fromEntries(built.map((m) => [m.name, m.params]));

test('every template is built with exactly its approved variables, none empty', () => {
  assert.deepStrictEqual(built.map((m) => m.name).sort(), Object.keys(whatsapp.META_TEMPLATES).sort());
  for (const { name, params } of built) {
    assert.deepStrictEqual(Object.keys(params).sort(), [...whatsapp.META_TEMPLATES[name]].sort(), name);
    for (const [key, value] of Object.entries(params)) assert.ok(String(value ?? '').trim(), `${name}.${key}`);
  }
});

test('values land in the right variables', () => {
  assert.strictEqual(byName.hotel_booking_confirm_message.additional_message, 'Please carry a valid ID proof.');
  assert.match(byName.hotel_booking_confirm_message.room_number, /101 \| Booking ID: BK1/);
  assert.strictEqual(byName.hotel_walkin_booking_confirmation.booking_id, 'BK1');
  assert.strictEqual(byName.hotel_walkin_booking_confirmation.contact_number, '9876543210');
  assert.strictEqual(byName.hotel_walkin_booking_confirmation.additional_message, 'Enjoy your stay.');
  assert.strictEqual(byName.hotel_cancel_booking.cancellation_reason, 'Change of plans');
  assert.strictEqual(byName.hotel_cancel_booking.booking_id, 'BK1');
  assert.strictEqual(byName.event_cancel.cancellation_reason, 'Postponed');
  assert.strictEqual(byName.hotel_checkout_msg.checkout_date, '12 Dec 2026');
  // The templates print the rupee sign themselves.
  assert.strictEqual(byName.hotel_bill.total_amount, '123456.00');
  assert.strictEqual(byName.event_adv_bill.business_name, 'Sea View');
  const linked = booking.stayParams(booking.buildStaySample(stayRow, lodge, link));
  assert.strictEqual(linked.additional_message, `Download your advance receipt here: ${link}`);
});

test('Meta payload is named, single-line and never blank', () => {
  const { template } = whatsapp.metaPayload('919876543210', {
    name: 'hotel_checkin',
    params: { customer_name: 'A,\n  B', hotel_name: '' },
  });
  const [first, second] = template.components[0].parameters;
  assert.deepStrictEqual(first, { type: 'text', parameter_name: 'customer_name', text: 'A, B' });
  assert.strictEqual(second.text, '-');
  assert.strictEqual(template.language.code, 'en');
});

// Answers each host with [status, body], or 'timeout'. Returns the hosts called.
function fakeHttps(t, replies) {
  const hosts = [];
  t.mock.method(https, 'request', (options, onResponse) => {
    hosts.push(options.hostname);
    const req = new EventEmitter();
    req.write = () => {};
    req.destroy = (err) => req.emit('error', err);
    req.end = () =>
      process.nextTick(() => {
        const reply = replies[options.hostname];
        if (reply === 'timeout') return req.emit('timeout');
        const res = new EventEmitter();
        res.statusCode = reply[0];
        onResponse(res);
        res.emit('data', JSON.stringify(reply[1]));
        res.emit('end');
      });
    return req;
  });
  return hosts;
}

const META = 'graph.facebook.com';
const SMSALA = 'api2.smsala.com';
const send = () =>
  whatsapp.sendTemplateMessage('9876543210', '123', 'a,b', 'test', { name: 'hotel_checkin', params: byName.hotel_checkin });

test('Meta accepting the message does not touch SMSala', async (t) => {
  const hosts = fakeHttps(t, { [META]: [200, { messages: [{ id: 'wamid.1' }] }] });
  assert.deepStrictEqual(await send(), { campaignId: 'wamid.1' });
  assert.deepStrictEqual(hosts, [META]);
});

test('Meta refusing the message falls back to SMSala', async (t) => {
  const hosts = fakeHttps(t, {
    [META]: [400, { error: { message: 'bad template' } }],
    [SMSALA]: [200, { IsSuccess: true, ReturnData: 'S1' }],
  });
  assert.deepStrictEqual(await send(), { campaignId: 'S1' });
  assert.deepStrictEqual(hosts, [META, SMSALA]);
});

test('a refusal with no SMSala template reports Meta\'s reason', async (t) => {
  const hosts = fakeHttps(t, { [META]: [400, { error: { message: 'bad template' } }] });
  await assert.rejects(
    whatsapp.sendTemplateMessage('9876543210', '', '', 'test', { name: 'hotel_checkin', params: {} }),
    /bad template/
  );
  assert.deepStrictEqual(hosts, [META]);
});

test('a timeout or server error is not resent through SMSala', async (t) => {
  for (const reply of ['timeout', [500, { error: { message: 'down' } }]]) {
    const hosts = fakeHttps(t, { [META]: reply });
    await assert.rejects(send());
    assert.deepStrictEqual(hosts, [META]);
    t.mock.restoreAll();
  }
});

test('a message without a Meta template stays on SMSala', async (t) => {
  const hosts = fakeHttps(t, { [SMSALA]: [200, { IsSuccess: true, ReturnData: 'S2' }] });
  await whatsapp.sendTemplateMessage('9876543210', '123', 'a,b', 'feedback');
  assert.deepStrictEqual(hosts, [SMSALA]);
});
