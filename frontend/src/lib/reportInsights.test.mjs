// Run with: node src/lib/reportInsights.test.mjs
// Port of the findings tests in the mobile app (test/report_insights_test.dart).
import assert from 'node:assert/strict';
import { comparePeriods, trendInsights, sellers, profitInsights, bookingInsights, foodInsights } from './reportInsights.js';

// A period is compared with the same number of days before it.
const c = comparePeriods(
  [
    { date: '2026-09-05', category: 'Power', amount: 900 },
    { date: '2026-09-10', category: 'Soap', amount: 100 },
    { date: '2026-08-20', category: 'Power', amount: 500 }, // inside the 30 days before
    { date: '2026-08-01', category: 'Power', amount: 9999 }, // older than that
  ],
  '2026-09-01',
  '2026-09-30'
);
assert.deepEqual([c.current, c.prior, c.topRise, c.topRiseBy], [1000, 500, 'Power', 400]);
assert.equal(trendInsights(c, { spending: true })[0].tone, 'warn');
assert.equal(trendInsights(c, { spending: false })[0].tone, 'good');

// Nothing to compare against says nothing rather than guessing.
const none = comparePeriods([{ date: '2026-09-05', category: 'Power', amount: 900 }], '2026-09-01', '2026-09-30');
assert.deepEqual(trendInsights(none, { spending: true }), []);

// A short sales list is not split into best and worst.
const item = (n) => ({ name: `Dish ${n}`, quantity: n, amount: n * 10 });
assert.deepEqual(sellers(Array.from({ length: 6 }, (_, i) => item(i + 1))).bottom, []);
const many = sellers(Array.from({ length: 12 }, (_, i) => item(i + 1)));
assert.equal(many.top[0].name, 'Dish 12');
assert.equal(many.bottom[0].name, 'Dish 1');

// A loss is a warning; a profit reads as a margin.
assert.equal(profitInsights({ sales: 100, netProfit: -20, expenses: { totalExpenses: 120, byCategory: [] }, depreciation: { skipped: [] } })[0].tone, 'warn');
assert.match(profitInsights({ sales: 200, netProfit: 50, expenses: { totalExpenses: 150, byCategory: [] }, depreciation: { skipped: [] } })[0].title, /25% net margin/);
assert.deepEqual(profitInsights({ sales: 0, netProfit: 0, expenses: { totalExpenses: 0, byCategory: [] }, depreciation: { skipped: [] } }), []);

// Bookings: unbilled stays and a high cancellation share are flagged.
const b = bookingInsights({ summary: { totalBookings: 10, unbilledCount: 2, unbilledValue: 5000, byStatus: { CANCELLED: 3 } } }, null);
assert.equal(b[0].title, '2 stays not billed yet');
assert.equal(b.find((x) => x.title.includes('cancelled')).tone, 'warn');

// Food: the busiest hour is named.
assert.match(foodInsights({ summary: { totalOrders: 5 } }, [{ hour: 13, orderCount: 4 }, { hour: 9, orderCount: 1 }])[0].title, /13:00 to 14:00/);

console.log('reportInsights: all checks passed');
