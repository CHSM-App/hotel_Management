const test = require('node:test');
const assert = require('node:assert/strict');
const { serviceSideOf, buildBreakdown } = require('../src/modules/billing/billing.service');

// 118 at 18% holds 18 of tax; 105 at 5% holds 5. Prices are GST-inclusive.
const usages = [
  { lineTotal: 118, gstRatePercent: 18 },
  { lineTotal: 105, gstRatePercent: 5 },
];
const none = { roomSubtotal: 0, cgstAmount: 0, sgstAmount: 0 };

test('service tax is extracted per use at its own rate, halved into CGST/SGST', () => {
  const side = serviceSideOf(usages, null);
  assert.equal(side.subtotal, 223);
  assert.equal(side.cgstAmount, 11.5);
  assert.equal(side.sgstAmount, 11.5);
  assert.equal(side.taxable, true);
});

test('a bill of services alone adds up: taxable + tax = total', () => {
  const b = buildBreakdown({ ...none, service: serviceSideOf(usages, 223) });
  assert.equal(b.totalAmount, 223);
  assert.equal(b.serviceTaxable, 200);
  assert.equal(b.serviceTaxable + b.serviceCgstAmount + b.serviceSgstAmount, 223);
});

test('a discount lowers the services tax and the total', () => {
  const b = buildBreakdown({ ...none, service: serviceSideOf(usages, 200), discountAmount: 23 });
  assert.equal(b.discountAmount, 23);
  assert.equal(b.totalAmount, 200);
  assert.ok(b.serviceCgstAmount < 11.5);
});

test('no services leaves the breakdown zeroed', () => {
  assert.equal(serviceSideOf([], null), null);
  const b = buildBreakdown({ roomSubtotal: 1000, cgstAmount: 0, sgstAmount: 0 });
  assert.equal(b.serviceSubtotal, 0);
  assert.equal(b.totalAmount, 1000);
});

// The list offers "Issue bill" off `billable`; billing refuses on its own
// rule. If the two drift apart the desk gets buttons that fail, or none.
const fs = require('node:fs');
const path = require('node:path');
const source = (p) => fs.readFileSync(path.join(__dirname, '..', 'src', 'modules', p), 'utf8').replace(/\s+/g, ' ');

test('billable follows the rule billing enforces', () => {
  const list = source('services/services.service.js');
  assert.match(list, /u\.status = 'COMPLETED' AND u\.invoice_id IS NULL AND \(u\.on_room_bill = 0 OR EXISTS/);
  assert.match(list, /bi\.booking_id = u\.booking_id AND bi\.status = 'ISSUED'/);
  assert.match(source('billing/billing.service.js'), /on_room_bill = 0 OR EXISTS \( SELECT 1 FROM dbo\.invoices bi/);
});

test('an unbilled use is never pushed out of the 200-row list', () => {
  assert.match(source('services/services.service.js'), /ORDER BY CASE WHEN x\.status = 'IN_USE' OR \(x\.status = 'COMPLETED' AND x\.invoice_id IS NULL\) THEN 0 ELSE 1 END/);
});

const { serviceSeriesOf } = require('../src/modules/billing/billing.service');
const { billNumberLabel } = require('../src/modules/reports/reports.service');

test('a standalone bill is numbered in the laundry or the services run', () => {
  assert.equal(serviceSeriesOf([{ laundryOrderId: null }, {}]), 'SERVICE');
  assert.equal(serviceSeriesOf([{ laundryOrderId: 4 }, { laundryOrderId: 4 }]), 'LAUNDRY');
  assert.throws(() => serviceSeriesOf([{ laundryOrderId: 4 }, {}]), /Bill laundry separately/);
});

test('only the standalone service bill writes the new series; a room bill keeps the room number', () => {
  const billing = fs.readFileSync(path.join(__dirname, '..', 'src', 'modules', 'billing', 'billing.service.js'), 'utf8');
  const uses = billing.split('serviceSeriesOf(').length - 1;
  assert.equal(uses, 2, 'its definition, and issueServiceInvoice alone');
  for (const name of ['issueInvoice', 'issueFoodInvoice']) {
    const from = billing.indexOf(`async function ${name}(`);
    const body = billing.slice(from, billing.indexOf('\nasync function ', from + 10));
    assert.doesNotMatch(body, /'SERVICE'\s*:\s*'LAUNDRY'|serviceSeriesOf|'LAUNDRY'/, name);
  }
});

test('numbers that repeat across runs say which run in the GST report', () => {
  assert.equal(billNumberLabel({ invoice_number: '5', number_series: 'MAIN' }), '5');
  assert.equal(billNumberLabel({ invoice_number: '5', number_series: 'SERVICE' }), '5 (Service)');
  assert.equal(billNumberLabel({ invoice_number: '5', number_series: 'LAUNDRY' }), '5 (Laundry)');
  assert.equal(billNumberLabel({ invoice_number: '5', number_series: 'FOOD' }), '5 (Restaurant)');
});
