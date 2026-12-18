const test = require('node:test');
const assert = require('node:assert');

const {
  billFigures, invoiceLines, barBillLine, summariseStreams, allocateStayMoney, splitSettlements, INVOICE_COLUMNS,
} = require('../src/modules/reports/sales');

const paise = (n) => Math.round(n * 100);
const same = (a, b, msg) => assert.equal(paise(a), paise(b), `${msg}: ${a} vs ${b}`);

// Room 2100 (100 GST inside) + bar on the room: drinks 1000 (91 bar tax) and dishes 525 (25 GST).
const stayWithBar = {
  booking_id: 1, room_subtotal: 2100, cgst_amount: 50, sgst_amount: 50,
  bar_subtotal: 1000, bar_food_subtotal: 525, bar_tax_amount: 91, bar_food_tax_amount: 25,
  discount_amount: 0, round_off: 0, total_amount: 3625,
};

test('every column billFigures reads is in the shared report query', () => {
  // A column missing from a report's SELECT is silently read as zero.
  const read = new Set();
  billFigures(new Proxy({}, { get: (_, key) => (read.add(key), 0) }));
  for (const column of read) assert.ok(INVOICE_COLUMNS.includes(`i.${column}`), `i.${column} is not selected`);
});

test('a stay bill with bar splits into Room and Bar and adds back to the bill', () => {
  const [room, bar] = invoiceLines(stayWithBar);
  assert.deepEqual([room.stream, bar.stream], ['ROOM', 'BAR']);
  same(room.taxable, 2000, 'room taxable');
  same(bar.taxable, 500, 'bar dishes taxable');
  same(bar.nonGst, 1000, 'liquor is non-GST');
  same(room.cgst + room.sgst + bar.cgst + bar.sgst, 125, 'all GST, bar dishes included');
  same(room.billed + bar.billed, 3625, 'sections add to the bill');
  // Revenue never contains a tax: 3625 - 125 GST - 91 bar tax.
  same(room.netRevenue + bar.netRevenue, 3409, 'net revenue');
});

test('drinks on a restaurant bill are Restaurant sales', () => {
  const lines = invoiceLines({
    number_series: 'FOOD', food_subtotal: 210, food_cgst_amount: 5, food_sgst_amount: 5,
    bar_subtotal: 300, bar_tax_amount: 27, total_amount: 510,
  });
  assert.deepEqual(lines.map((l) => l.stream), ['RESTAURANT']);
  same(lines[0].billed, 510, 'billed');
  same(lines[0].nonGst, 300, 'non-GST');
});

test('a discounted bar counter bill splits dishes from drinks', () => {
  // Drinks 800 + dishes 200, 100 off: dishes net 180, drinks net 720.
  const l = barBillLine({ subtotal: 1000, food_subtotal: 200, total: 900, tax_amount: 65.45, food_tax_amount: 8.57 });
  same(l.nonGst, 720, 'drinks');
  same(l.taxable + l.cgst + l.sgst, 180, 'dishes');
  same(l.billed, 900, 'bill total');
});

test('section rows foot to the totals, and totals plus round off to the bills', () => {
  const report = summariseStreams([
    { lines: invoiceLines({ ...stayWithBar, round_off: 0.4, total_amount: 3625.4 }), roundOff: 0.4, total: 3625.4 },
    { lines: [barBillLine({ subtotal: 500, food_subtotal: 0, total: 500, tax_amount: 45 })], roundOff: 0, total: 500 },
  ]);
  for (const key of ['taxable', 'cgst', 'sgst', 'nonGst', 'billed', 'netRevenue']) {
    same(report.rows.reduce((s, r) => s + r[key], 0), report.totals[key], key);
  }
  same(report.totals.billed + report.roundOff, report.totalBilled, 'total billed');
  assert.equal(report.rows.find((r) => r.stream === 'BAR').bills, 2);
});

test('an advance bigger than the room bill never leaves a negative room balance', () => {
  const s = allocateStayMoney({ advance: 3000, cash: 1000, credit: 0, roomBilled: 2000, foodBilled: 2000, barBilled: 0 });
  assert.equal(s.roomDue, 0);
  assert.equal(s.advanceToOthers, 1000);
  assert.equal(s.cash.food, 1000);
  assert.equal(s.cash.room, 0);
});

test('bar cash on a stay bill is not counted as room money', () => {
  const s = allocateStayMoney({ advance: 500, cash: 2500, credit: 0, roomBilled: 2000, foodBilled: 0, barBilled: 1000 });
  assert.deepEqual(s.cash, { room: 1500, food: 0, bar: 1000 });
  assert.equal(s.roomDue, 0);
});

test('credit settles what cash left open, and unpaid money shows as due', () => {
  const s = allocateStayMoney({ advance: 0, cash: 1000, credit: 1500, roomBilled: 2000, foodBilled: 400, barBilled: 300 });
  assert.deepEqual(s.cash, { room: 300, food: 400, bar: 300 });
  assert.deepEqual(s.credit, { room: 1500, food: 0, bar: 0 });
  assert.equal(s.roomDue, 200);
});

test('money paid at its own checkout by a room stays room money', () => {
  const s = allocateStayMoney({
    advance: 3000, cash: 4000, credit: 825, roomBilled: 4200, foodBilled: 2100, barBilled: 1525, settledCash: 500,
  });
  assert.deepEqual(s.cash, { room: 500, food: 2100, bar: 1400 });
  assert.deepEqual(s.credit, { room: 700, food: 0, bar: 125 });
  assert.equal(s.roomDue, 0);
});

test('rooms paid at their own checkout take the oldest payment lines', () => {
  const { settlements, remainingLines } = splitSettlements(
    [{ method: 'CASH', amount: 1000 }, { method: 'UPI', amount: 1500 }, { method: 'CARD', amount: 700 }],
    [{ id: 1, collected: 1000 }, { id: 2, collected: 1500 }],
    null
  );
  assert.deepEqual(settlements.map((s) => s.tenders.map((t) => t.method)), [['CASH'], ['UPI']]);
  assert.deepEqual(remainingLines.map((l) => [l.method, l.amount]), [['CARD', 700]]);
});

const accounts = require('../src/modules/accounts/accounts.logic');
const payroll = require('../src/modules/accounts/payroll.logic');

test('ledger rows add up to the bill, round off and liquor included', () => {
  const rows = accounts.streamEntries({ ...stayWithBar, id: 1, round_off: 0.4, total_amount: 3625.4, created_at: '2026-01-01' });
  for (const r of rows) same(r.taxable + r.nonGst + r.tax + r.roundOff, r.amount, r.category);
  same(rows.reduce((s, r) => s + r.amount, 0), 3625.4, 'bill total');
});

test('a credit sale paid later counts on the day the money came in', () => {
  const sale = { id: 1, voucher_type: 'SALE', voucher_no: 'MV-S-1', voucher_date: '2026-01-10', category: 'ROOM',
    amount: 500, payment_method: null, paid_date: '2026-02-03', paid_method: 'UPI', status: 'ACTIVE' };
  assert.deepEqual(accounts.manualMoneyEntries(sale, { from: '2026-01-01', to: '2026-01-31' }), []);
  const [money] = accounts.manualMoneyEntries(sale, { from: '2026-02-01', to: '2026-02-28' });
  assert.deepEqual([money.date, money.mode, money.amount], ['2026-02-03', 'UPI', 500]);
  assert.equal(accounts.manualSaleEntry(sale).onCredit, false);
});

test('a part month is paid by calendar days, a full month exactly', () => {
  const month = { period: '2026-09-01', end: '2026-09-30' };
  assert.equal(payroll.proratedSalary(30000, month).salary, 30000);
  assert.equal(payroll.proratedSalary(30000, { ...month, joiningDate: '2026-09-16' }).salary, 15000);
  assert.equal(payroll.proratedSalary(30000, { ...month, leftDate: '2026-09-10' }).salary, 10000);
});

test('an advance given later is not cut from an earlier month', () => {
  // Nothing given by October's end; 5000 given in November.
  assert.equal(payroll.advanceAvailable({ givenByMonthEnd: 0, givenEver: 5000, recoveredEarlier: 0, recoveredOtherMonths: 0 }), 0);
  // 5000 given in September, November already cut 3000: October may cut only 2000.
  assert.equal(payroll.advanceAvailable({ givenByMonthEnd: 5000, givenEver: 5000, recoveredEarlier: 0, recoveredOtherMonths: 3000 }), 2000);
});

const guest = require('../src/modules/accounts/guestMoney');
const books = require('../src/modules/accounts/books');
const { isBookDate } = require('../src/modules/accounts/bookDate');
const { reconcileSales } = require('../src/modules/reports/sales');

test('what is owed either way on a bill, without altering its payments', () => {
  assert.equal(guest.heldForGuest({ voided: true, total: 7825, advance: 3000, collected: 4000, credit: 825 }), 7000);
  assert.equal(guest.heldForGuest({ voided: false, total: 1000, advance: 1500 }), 500);
  assert.equal(guest.heldForGuest({ voided: false, total: 900, collected: 600 }), -300);
  assert.equal(guest.heldForGuest({ voided: false, total: 900, collected: 600, credit: 300 }), 0);
  assert.equal(guest.heldForGuest({ voided: true, total: 900, collected: 900, paidOut: 900 }), 0);
});

test('a closed month covers its last day and nothing after', () => {
  assert.equal(books.closedDate('2026-09-30', ['2026-10-01', null]), null);
  assert.equal(books.closedDate('2026-09-30', ['2026-10-02', '2026-09-30']), '2026-09-30');
  assert.equal(books.closedDate(null, ['2000-01-01']), null);
  // 01:30 IST on 1 October is still 30 September in UTC.
  assert.equal(books.dayOf(new Date('2026-09-30T20:00:00Z')), '2026-10-01');
});

test('book dates must exist and not be in the future', () => {
  assert.ok(isBookDate('2026-04-30', '2026-11-30'));
  assert.ok(!isBookDate('2026-04-31', '2026-11-30'));
  assert.ok(!isBookDate('2026-12-01', '2026-11-30'));
  assert.ok(!isBookDate('01/04/2026', '2026-11-30'));
});

test('a raise applies from its month, and time away is not paid', () => {
  const history = [{ before: '2026-11-01', salary: 10000 }];
  assert.equal(payroll.salaryFor('2026-10-01', 15000, history), 10000);
  assert.equal(payroll.salaryFor('2026-11-01', 15000, history), 15000);
  const gap = { leftDate: '2026-05-10', rejoinedDate: '2026-08-01' };
  assert.equal(payroll.proratedSalary(30000, { period: '2026-07-01', end: '2026-07-31', ...gap }).days, 0);
  assert.equal(payroll.proratedSalary(30000, { period: '2026-05-01', end: '2026-05-31', ...gap }).days, 10);
});

test('money already moved on a voucher cannot be edited away', () => {
  const paid = { type: 'SALE', amount: 50, date: '2026-09-18', paymentMethod: 'CASH', paidDate: null, category: 'ROOM' };
  assert.equal(accounts.voucherEditProblem(paid, { ...paid, paymentMethod: undefined }).field, 'paymentMethod');
  assert.equal(accounts.voucherEditProblem(paid, { ...paid, date: '2026-09-19' }).field, 'date');
  assert.equal(accounts.voucherEditProblem(paid, { ...paid, partyName: 'new' }), null);
  const receipt = { type: 'RECEIPT', amount: 5, date: '2026-09-18', paymentMethod: 'CASH', category: 'Other' };
  assert.equal(accounts.voucherEditProblem(receipt, { ...receipt, category: 'Customer payment' }).field, 'category');
});

test('the reconciliation walks from the sales ledger to the P&L', () => {
  const byStream = summariseStreams([{ lines: invoiceLines({ ...stayWithBar, round_off: 0.4, total_amount: 3625.4 }), roundOff: 0.4, total: 3625.4 }]);
  const lines = reconcileSales({ byStream, manualGross: 118, manualNet: 100, cancellationCharges: 50 });
  same(lines.at(-1).amount, byStream.totals.netRevenue + 100 + 50, 'P&L sales');
});

const { noDoubleSubmit } = require('../src/middleware/noDoubleSubmit');
const { EventEmitter } = require('node:events');

test('the same entry sent twice is refused, a different one is not', () => {
  const send = (body, status = 201) => {
    const res = Object.assign(new EventEmitter(), {
      statusCode: status, sent: null, status(code) { this.statusCode = code; return this; }, json(v) { this.sent = v; return this; },
    });
    let passed = false;
    noDoubleSubmit({ user: { lodgeId: 1, id: 2 }, method: 'POST', originalUrl: '/x', body }, res, () => { passed = true; });
    if (passed) res.emit('finish');
    return passed;
  };
  assert.ok(send({ amount: 10 }));
  assert.ok(!send({ amount: 10 }));
  assert.ok(send({ amount: 11 }));
  // A refused entry did nothing, so it may be sent again.
  assert.ok(send({ amount: 12 }, 400));
  assert.ok(send({ amount: 12 }, 400));
});
