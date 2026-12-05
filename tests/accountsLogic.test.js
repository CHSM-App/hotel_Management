const test = require('node:test');
const assert = require('node:assert');

const logic = require('../src/modules/accounts/accounts.logic');
const { createVoucherSchema } = require('../src/modules/accounts/accounts.schema');

// A stay bill: room 5000 (12% inside), food 1000 (5% inside), no discount.
function stayInvoice(overrides = {}) {
  return {
    id: 1, invoice_number: 'INV-1', created_at: new Date('2026-03-10T08:00:00Z'),
    booking_id: 7, event_booking_id: null, party: 'Ravi Patil', credit_amount: 0,
    room_subtotal: 5000, cgst_amount: 267.86, sgst_amount: 267.86,
    food_subtotal: 1000, food_cgst_amount: 23.81, food_sgst_amount: 23.81,
    discount_amount: 0, round_off: 0, total_amount: 6000,
    ...overrides,
  };
}

test('an invoice becomes one entry per supply, tying to the bill', () => {
  const entries = logic.streamEntries(stayInvoice());
  assert.deepStrictEqual(entries.map((e) => e.category), ['ROOM', 'RESTAURANT']);
  const total = entries.reduce((s, e) => s + e.amount, 0);
  assert.ok(Math.abs(total - 6000) < 0.05, `entries add to the bill (${total})`);
  for (const e of entries) assert.ok(Math.abs(e.taxable + e.tax - e.amount) < 0.01);
});

test('event invoices put room, food and service under EVENT; bar stays BAR', () => {
  const entries = logic.streamEntries(
    stayInvoice({ booking_id: null, event_booking_id: 3, bar_subtotal: 400, bar_food_subtotal: 0, bar_food_tax_amount: 0 })
  );
  // One line per section: the function's venue and food together, bar apart.
  assert.deepStrictEqual(entries.map((e) => e.category), ['EVENT', 'BAR']);
});

test('a food-only bill is a single RESTAURANT entry carrying its order numbers', () => {
  const entries = logic.streamEntries({
    id: 2, invoice_number: 'F-1', created_at: '2026-03-10', booking_id: null, event_booking_id: null,
    party: 'Walk-in', room_subtotal: 0, cgst_amount: 0, sgst_amount: 0,
    food_subtotal: 850, food_cgst_amount: 20.24, food_sgst_amount: 20.24, total_amount: 850, order_numbers: '2',
  });
  assert.strictEqual(entries.length, 1);
  assert.strictEqual(entries[0].category, 'RESTAURANT');
  assert.match(entries[0].description, /Order 2/);
});

test('sales and money totals ignore cancelled manual vouchers', () => {
  const live = { amount: 100, taxable: 90, tax: 10, direction: 'IN', status: 'ACTIVE' };
  const gone = { amount: 500, taxable: 450, tax: 50, direction: 'IN', status: 'CANCELLED' };
  assert.strictEqual(logic.salesTotals([live, gone]).amount, 100);
  assert.deepStrictEqual(logic.moneyTotals([live, gone, { ...live, direction: 'OUT', amount: 30 }]),
    { count: 2, in: 100, out: 30, net: 70 });
});

test('days are grouped newest first with their own subtotals', () => {
  const days = logic.groupByDay(
    [
      { date: '2026-03-01', amount: 10, taxable: 10, tax: 0 },
      { date: '2026-03-03', amount: 5, taxable: 5, tax: 0 },
      { date: '2026-03-01', amount: 7, taxable: 7, tax: 0 },
    ],
    logic.salesTotals
  );
  assert.deepStrictEqual(days.map((d) => d.date), ['2026-03-03', '2026-03-01']);
  assert.strictEqual(days[1].totals.amount, 17);
});

test('a manual sale on credit moves no money; a paid one appears as money in', () => {
  const sale = { id: 1, voucher_type: 'SALE', voucher_no: 'MV-S-0001', voucher_date: '2026-03-02', category: 'ROOM',
    amount: 1000, payment_method: null, status: 'ACTIVE' };
  assert.deepStrictEqual(logic.manualMoneyEntries(sale), []);
  const paid = logic.manualMoneyEntries({ ...sale, payment_method: 'UPI' });
  assert.strictEqual(paid[0].direction, 'IN');
  assert.strictEqual(paid[0].mode, 'UPI');
  const pay = logic.manualMoneyEntries({ ...sale, voucher_type: 'PAYMENT', payment_method: 'CASH' });
  assert.strictEqual(pay[0].direction, 'OUT');
});

test('voucher numbers are zero padded per type', () => {
  assert.strictEqual(logic.voucherNumber('SALE', 7), 'MV-S-0007');
  assert.strictEqual(logic.voucherNumber('PAYMENT', 12), 'MV-P-0012');
});

test('an unknown payment method reads as UNRECORDED', () => {
  assert.strictEqual(logic.normalizeMode('UPI'), 'UPI');
  assert.strictEqual(logic.normalizeMode(null), 'UNRECORDED');
});

test('voucher validation: future dates, categories, modes and tax', () => {
  const ok = { type: 'SALE', date: '2026-01-05', category: 'ROOM', amount: 500 };
  assert.ok(createVoucherSchema.safeParse(ok).success, 'a sale may be left on credit');
  assert.ok(!createVoucherSchema.safeParse({ ...ok, date: '2999-01-01' }).success, 'no future dates');
  assert.ok(!createVoucherSchema.safeParse({ ...ok, category: 'SPA' }).success, 'sale category is fixed');
  assert.ok(!createVoucherSchema.safeParse({ ...ok, amount: 0 }).success, 'amount above zero');
  assert.ok(!createVoucherSchema.safeParse({ ...ok, taxAmount: 900 }).success, 'tax within amount');
  // A customer paying a credit balance belongs to Credit, never to a new voucher.
  assert.ok(!createVoucherSchema.safeParse({ type: 'RECEIPT', date: '2026-01-05', category: 'Customer payment', amount: 200, paymentMethod: 'CASH' }).success);
  const receipt = { type: 'RECEIPT', date: '2026-01-05', category: 'Other', amount: 200 };
  assert.ok(!createVoucherSchema.safeParse(receipt).success, 'money in needs a mode');
  assert.ok(createVoucherSchema.safeParse({ ...receipt, paymentMethod: 'CASH' }).success);
});
