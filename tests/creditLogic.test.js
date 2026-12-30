const test = require('node:test');
const assert = require('node:assert');
const { checkCreditSplit, allocateReceipt, entryStatus, ageBucket, dueDateFor } = require('../src/modules/credit/credit.logic');
const { creditInputSchema, createPartySchema } = require('../src/modules/credit/credit.schema');

test('no credit leaves the bill untouched', () => {
  assert.strictEqual(checkCreditSplit({ owed: 500, collected: 500, creditAmount: 0 }), 0);
  assert.strictEqual(checkCreditSplit({ owed: 500, collected: 0, creditAmount: undefined }), 0);
});

test('full credit and part-paid + credit both balance', () => {
  assert.strictEqual(checkCreditSplit({ owed: 500, collected: 0, creditAmount: 500 }), 500);
  assert.strictEqual(checkCreditSplit({ owed: 500, collected: 200, creditAmount: 300 }), 300);
});

test('collected + credit must equal what is owed', () => {
  assert.throws(() => checkCreditSplit({ owed: 500, collected: 100, creditAmount: 300 }), /must equal/);
  assert.throws(() => checkCreditSplit({ owed: 500, collected: 0, creditAmount: 600 }), /can’t exceed/);
});

test('an offline replay records the drift instead of refusing', () => {
  assert.strictEqual(checkCreditSplit({ owed: 500, collected: 100, creditAmount: 300, offlineReplay: true }), 300);
});

test('FIFO allocation fills the oldest bill first and spills over', () => {
  const entries = [
    { id: 2, amount: 300, paidAmount: 0, dueDate: '2026-02-01' },
    { id: 1, amount: 200, paidAmount: 50, dueDate: '2026-01-01' },
  ];
  assert.deepStrictEqual(allocateReceipt(entries, 200, undefined), [
    { entryId: 1, amount: 150 },
    { entryId: 2, amount: 50 },
  ]);
});

test('receiving more than is owed is refused', () => {
  assert.throws(() => allocateReceipt([{ id: 1, amount: 100, paidAmount: 0, dueDate: null }], 150), /exceeds/);
});

test('manual allocation must add up and respect each balance', () => {
  const entries = [{ id: 1, amount: 100, paidAmount: 0 }, { id: 2, amount: 100, paidAmount: 0 }];
  assert.deepStrictEqual(allocateReceipt(entries, 100, [{ entryId: 2, amount: 100 }]), [{ entryId: 2, amount: 100 }]);
  assert.throws(() => allocateReceipt(entries, 100, [{ entryId: 1, amount: 60 }]), /add up/);
  assert.throws(() => allocateReceipt(entries, 150, [{ entryId: 1, amount: 150 }]), /can’t exceed/);
});

test('status, ageing and due-date helpers', () => {
  assert.strictEqual(entryStatus(100, 0), 'OPEN');
  assert.strictEqual(entryStatus(100, 40), 'PARTIAL');
  assert.strictEqual(entryStatus(100, 100), 'SETTLED');
  assert.deepStrictEqual([0, 1, 30, 31, 61, 91].map(ageBucket), ['current', 'd1_30', 'd1_30', 'd31_60', 'd61_90', 'd90plus']);
  assert.strictEqual(dueDateFor(0), null);
  assert.strictEqual(dueDateFor(10, new Date('2026-01-01T00:00:00Z')), '2026-01-11');
  assert.strictEqual(dueDateFor(10, new Date(), '2026-03-03'), '2026-03-03');
});

test('a credit customer needs a name and a 10-digit phone', () => {
  assert.ok(createPartySchema.safeParse({ name: 'Asha', phone: '9876543210' }).success);
  assert.ok(!createPartySchema.safeParse({ name: 'Asha', phone: '123' }).success);
  assert.ok(!createPartySchema.safeParse({ name: '', phone: '9876543210' }).success);
});

test('credit input needs a party, existing or new', () => {
  assert.ok(!creditInputSchema.safeParse({ amount: 100 }).success);
  assert.ok(creditInputSchema.safeParse({ amount: 100, partyId: 4 }).success);
  assert.ok(creditInputSchema.safeParse({ amount: 100, party: { name: 'Asha', phone: '9876543210' } }).success);
});
