const test = require('node:test');
const assert = require('node:assert');

const logic = require('../src/modules/accounts/payroll.logic');
const { entrySchema, paySchema, advanceSchema, createEmployeeSchema } = require('../src/modules/accounts/payroll.schema');

test('net salary takes the advance out; advance + net = base + bonus - deductions', () => {
  const adv = 3000;
  const net = logic.netSalary({ baseSalary: 15000, bonus: 1000, deductions: 500, advanceRecovered: adv });
  assert.strictEqual(net, 12500);
  assert.strictEqual(adv + net, 15000 + 1000 - 500);
});

test('advance outstanding is what was given minus what was already recovered', () => {
  assert.strictEqual(logic.advanceOutstanding(5000, 2000), 3000);
  assert.strictEqual(logic.advanceOutstanding(5000, 5000), 0);
});

test('entry status follows the payments', () => {
  assert.strictEqual(logic.entryStatus({ hasEntry: false, net: 0, paid: 0 }), 'NOT_SET');
  assert.strictEqual(logic.entryStatus({ hasEntry: true, net: 1000, paid: 0 }), 'UNPAID');
  assert.strictEqual(logic.entryStatus({ hasEntry: true, net: 1000, paid: 400 }), 'PART_PAID');
  assert.strictEqual(logic.entryStatus({ hasEntry: true, net: 1000, paid: 1000 }), 'PAID');
});

test('month bounds and label, including February in a leap year', () => {
  assert.deepStrictEqual(logic.monthBounds('2026-11'), { period: '2026-11-01', end: '2026-11-30' });
  assert.strictEqual(logic.monthBounds('2028-02').end, '2028-02-29');
  assert.strictEqual(logic.monthLabel('2026-11'), 'Nov 2026');
});

test('payroll input validation', () => {
  assert.ok(entrySchema.safeParse({}).success, 'an entry can leave bonus, deductions and recovery out');
  assert.ok(!entrySchema.safeParse({ deductions: -5 }).success, 'no negative deductions');
  assert.ok(!paySchema.safeParse({ paymentMethod: 'CASH', paidDate: '2999-01-01' }).success, 'no future payment date');
  assert.ok(!paySchema.safeParse({ paymentMethod: 'GOLD', paidDate: '2026-01-05' }).success, 'known payment mode only');
  assert.ok(paySchema.safeParse({ paymentMethod: 'UPI', paidDate: '2026-01-05' }).success);
  assert.ok(!advanceSchema.safeParse({ employeeId: 1, amount: 0, advanceDate: '2026-01-05', paymentMethod: 'CASH' }).success);
  assert.ok(createEmployeeSchema.safeParse({ name: 'Ravi', monthlySalary: 12000 }).success);
  assert.ok(!createEmployeeSchema.safeParse({ name: '', monthlySalary: 12000 }).success);
});
