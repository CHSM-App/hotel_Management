const test = require('node:test');
const assert = require('node:assert');

const { sql } = require('../src/config/connection');
const { takeStock, restoreStock } = require('../src/modules/menu/menuStock');

// No database: sql.Request is replaced by a one-shelf fake that answers by the
// SQL it is handed, so the guard and the restore-once rule can be checked.
function install({ qty = 2, lines = [] } = {}) {
  const shelf = { qty, lines, movements: [], queries: 0 };
  const original = sql.Request;
  sql.Request = class FakeRequest {
    constructor() { this.p = {}; }
    input(name, _type, value) { this.p[name] = value; return this; }
    async query(text) {
      shelf.queries += 1;
      const p = this.p;
      if (/INSERT INTO dbo\.menu_stock \(/.test(text)) return { recordset: [{ id: 7, qty: shelf.qty, low_qty: 0 }] };
      if (/SET qty = qty - @quantity/.test(text)) {
        if (shelf.qty < p.quantity) return { recordset: [] };
        shelf.qty -= p.quantity;
        return { recordset: [{ qty: shelf.qty }] };
      }
      if (/SET qty = qty \+ @quantity/.test(text)) {
        shelf.qty += p.quantity;
        return { recordset: [{ qty: shelf.qty }] };
      }
      if (/INSERT INTO dbo\.menu_stock_movements/.test(text)) shelf.movements.push([p.reason, p.change]);
      if (/SELECT id, stock_id, quantity/.test(text)) {
        return { recordset: shelf.lines.filter((l) => l.stock_id != null).map((l) => ({ ...l })) };
      }
      if (/SET stock_id = NULL/.test(text)) shelf.lines.find((l) => l.id === p.lineId).stock_id = null;
      return { recordset: [] };
    }
  };
  return { shelf, restore: () => { sql.Request = original; } };
}

const coke = { trackStock: true, menuItemId: 3, portionLabel: null, itemName: 'Coke', quantity: 2 };

test('an untracked item costs no query and takes nothing', async () => {
  const fake = install();
  try {
    assert.strictEqual(await takeStock({}, 1, { ...coke, trackStock: false }, 10), null);
    assert.strictEqual(fake.shelf.queries, 0);
  } finally {
    fake.restore();
  }
});

test('selling takes stock; selling more than is left is a 409', async () => {
  const fake = install({ qty: 2 });
  try {
    await assert.rejects(takeStock({}, 1, { ...coke, quantity: 3 }, 10), (e) => e.status === 409 || e.statusCode === 409);
    assert.strictEqual(fake.shelf.qty, 2);
    assert.strictEqual(await takeStock({}, 1, coke, 10), 7);
    assert.strictEqual(fake.shelf.qty, 0);
    await assert.rejects(takeStock({}, 1, { ...coke, quantity: 1 }, 10), /sold out/);
    assert.deepStrictEqual(fake.shelf.movements, [['SALE', -2]]);
  } finally {
    fake.restore();
  }
});

test('restore puts a line back once only, so an edit can retake the last unit', async () => {
  const fake = install({ qty: 0, lines: [{ id: 101, stock_id: 7, quantity: 2 }] });
  try {
    await restoreStock({}, 1, 10);
    await restoreStock({}, 1, 10);
    assert.strictEqual(fake.shelf.qty, 2);
    assert.deepStrictEqual(fake.shelf.movements, [['CANCEL', 2]]);
    await takeStock({}, 1, coke, 10);
    assert.strictEqual(fake.shelf.qty, 0);
  } finally {
    fake.restore();
  }
});

test('a return only restocks when asked, and an edit or cancel always does', () => {
  const source = require('fs').readFileSync(require.resolve('../src/modules/orders/orders.service'), 'utf8');
  assert.match(source, /if \(!returning \|\| restock\) \{\s+await restoreStock/);
  const { cancelItemsSchema } = require('../src/modules/orders/orders.schema');
  assert.strictEqual(cancelItemsSchema.parse({ itemIds: [1] }).restock, false);
});

test('an item save that never mentions trackStock leaves it alone', () => {
  const { updateMenuItemSchema } = require('../src/modules/menu/menu.schema');
  const base = { categoryId: 1, name: 'Coke', price: 20 };
  assert.strictEqual(updateMenuItemSchema.parse(base).trackStock, undefined);
  assert.strictEqual(updateMenuItemSchema.parse({ ...base, trackStock: 'false' }).trackStock, false);
});

test('the menu hands each item its own counts, so a saved count shows on reload', () => {
  const source = require('fs').readFileSync(require.resolve('../src/modules/menu/menu.service'), 'utf8');
  assert.match(source, /mapItem\(row, portionsByItem\.get\(String\(row\.id\)\) \|\| \[\], stockByItem\.get\(String\(row\.id\)\)\)/);
});
