const test = require('node:test');
const assert = require('node:assert/strict');
const { removedByEdit } = require('../src/modules/orders/cancelLog');

const line = (menuItemId, quantity, portionId = null) => ({ menuItemId, portionId, quantity, name: `D${menuItemId}` });
const got = (before, after) => removedByEdit(before, after).map((l) => [l.menuItemId, l.portionId, l.quantity]);

test('an edit records only what it takes off', () => {
  assert.deepEqual(got([line(1, 2), line(2, 1)], [line(1, 2), line(2, 1), line(3, 4)]), []);
  assert.deepEqual(got([line(1, 3), line(2, 1)], [line(1, 1)]), [[1, null, 2], [2, null, 1]]);
  // Swapping the portion is a removal; two rows of one dish are counted together.
  assert.deepEqual(got([line(1, 1, 5)], [line(1, 1, 6)]), [[1, 5, 1]]);
  assert.deepEqual(got([line(1, 1), line(1, 2)], [line(1, 2)]), [[1, null, 1]]);
});
