const test = require('node:test');
const assert = require('node:assert');
const { mapReceipt } = require('../src/modules/billing/advanceReceipts.service');

// Issued against a 1,300 stay that has since been edited up to 1,400.
const row = {
  amount_received: 1300, cgst_amount: 0, sgst_amount: 0, rate_percent: 0,
  stay_total: 1300, round_off: 0, subject_total: 1400, subject_status: 'CHECKED_IN',
  status: 'ISSUED', payment_method: 'CASH',
};

test('a live receipt shows the current price; the money received stays put', () => {
  const r = mapReceipt(row);
  assert.strictEqual(r.stayTotal, 1400);
  assert.strictEqual(r.balanceDue, 100);
  assert.strictEqual(r.amountReceived, 1300);
});

test('a price cut never prints a negative balance', () => {
  assert.strictEqual(mapReceipt({ ...row, subject_total: 1000 }).balanceDue, 0);
});

test('a void or cancelled receipt keeps the issued total', () => {
  assert.strictEqual(mapReceipt({ ...row, status: 'VOID' }).stayTotal, 1300);
  assert.strictEqual(mapReceipt({ ...row, subject_status: 'CANCELLED' }).stayTotal, 1300);
});
