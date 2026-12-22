// node scripts/kitchenPlan.test.mjs
import assert from 'node:assert/strict';
import { kitchenPlan } from '../src/pages/lodge/kitchenPlan.js';

const at = (min) => new Date(min * 60000).toISOString();
const item = (id, menuItemId, category, extra = {}) => ({ id, menuItemId, name: `D${menuItemId}`, category, quantity: 1, ...extra });
const order = (id, placed, items, extra = {}) => ({ id, status: 'PREPARING', placedAt: at(placed), items, ...extra });
const run = (orders) => kitchenPlan(orders, 30 * 60000, 20, (o) => `T${o.id}`);

// Same dish on two tables is one row; the main waits behind the starter.
let p = run([order(1, 25, [item(1, 10, 'Starters'), item(2, 20, 'Main Course')]), order(2, 28, [item(3, 10, 'Starters')])]);
assert.deepEqual(p.cook.map((e) => [e.name, e.qty]), [['D10', 2]]);
assert.deepEqual(p.later, [{ name: 'D20', qty: 1 }]);

// A note keeps a dish apart; pending and fully ready orders are left out.
p = run([
  order(1, 25, [item(1, 10, 'Starters')]),
  order(2, 25, [item(2, 10, 'Starters')], { note: 'no onion' }),
  order(3, 1, [item(3, 30, 'Starters')], { status: 'PENDING' }),
  order(4, 1, [item(4, 30, 'Starters', { readyAt: at(2) })]),
]);
assert.equal(p.cook.length, 2);

// The main's wait starts when the starter came out; a late dish jumps the queue.
p = run([
  order(1, 0, [item(1, 10, 'Starters', { readyAt: at(27), deliveredAt: at(28) }), item(2, 20, 'Mains')]),
  order(2, 5, [item(3, 30, 'Mains')]),
]);
assert.deepEqual(p.cook.map((e) => [e.name, e.minutes, e.late]), [['D30', 25, true], ['D20', 2, false]]);

// Dessert is held until the mains are on the table.
p = run([order(1, 0, [item(1, 20, 'Mains', { readyAt: at(9) }), item(2, 40, 'Desserts')])]);
assert.equal(p.cook.length, 0);
assert.deepEqual(p.later, [{ name: 'D40', qty: 1 }]);
console.log('kitchenPlan ok');
