const test = require('node:test');
const assert = require('node:assert');

const { sql } = require('../src/config/connection');
const rolesService = require('../src/modules/roles/roles.service');
const inventoryService = require('../src/modules/inventory/inventory.service');
const ordersService = require('../src/modules/orders/orders.service');

// A lodge with no cook never moves an order past "In the queue", so billing has
// to finish it. A lodge with a cook must be left alone (a pay-first order is
// still being cooked). No database: sql.Request is replaced by a script that
// answers by the SQL it is handed and records every statement.

function install({ hasCook, openOrders = [10], readyItems = [101, 102] }) {
  const log = { statements: [], stock: [] };
  const original = sql.Request;
  sql.Request = class FakeRequest {
    input() { return this; }
    async query(text) {
      log.statements.push(text);
      if (/FROM dbo\.users u/.test(text)) return { recordset: hasCook ? [{ ok: 1 }] : [] };
      if (/WITH \(UPDLOCK\)/.test(text)) return { recordset: openOrders.map((id) => ({ id })) };
      if (/SET ready_at = SYSDATETIMEOFFSET\(\)/.test(text)) return { recordset: readyItems.map((id) => ({ id })) };
      return { recordset: [] };
    }
  };
  const restoreCaps = rolesService.getLodgeCapabilities;
  rolesService.getLodgeCapabilities = async () => ({ servesFood: true });
  const restoreStock = inventoryService.applyOrderItemStock;
  inventoryService.applyOrderItemStock = async (_tx, _lodge, args) => { log.stock.push(args.orderItemId); return []; };
  return {
    log,
    restore() {
      sql.Request = original;
      rolesService.getLodgeCapabilities = restoreCaps;
      inventoryService.applyOrderItemStock = restoreStock;
    },
  };
}

test('no cook: billing delivers the order and eats each untouched dish once', async () => {
  const fake = install({ hasCook: false });
  try {
    await ordersService.completeOrdersOnBilling({}, 1, [10], 5);
    assert.deepStrictEqual(fake.log.stock, [101, 102]);
    const all = fake.log.statements.join('\n');
    assert.match(all, /status = 'DELIVERED'/);
    assert.match(all, /SET delivered_at = COALESCE\(delivered_at, SYSDATETIMEOFFSET\(\)\)/);
  } finally {
    fake.restore();
  }
});

test('a kitchen exists: billing leaves the order exactly as it was', async () => {
  const fake = install({ hasCook: true });
  try {
    await ordersService.completeOrdersOnBilling({}, 1, [10], 5);
    assert.deepStrictEqual(fake.log.stock, []);
    assert.doesNotMatch(fake.log.statements.join('\n'), /status = 'DELIVERED'/);
  } finally {
    fake.restore();
  }
});

test('an order already delivered or cancelled is skipped', async () => {
  const fake = install({ hasCook: false, openOrders: [] });
  try {
    await ordersService.completeOrdersOnBilling({}, 1, [10], 5);
    assert.deepStrictEqual(fake.log.stock, []);
    assert.doesNotMatch(fake.log.statements.join('\n'), /status = 'DELIVERED'/);
  } finally {
    fake.restore();
  }
});

test('nothing to complete is a no-op that does not even ask who can cook', async () => {
  const fake = install({ hasCook: false });
  try {
    await ordersService.completeOrdersOnBilling({}, 1, [], 5);
    assert.strictEqual(fake.log.statements.length, 0);
  } finally {
    fake.restore();
  }
});

test('a lodge that no longer serves food has no cook, whoever holds the role', async () => {
  const fake = install({ hasCook: true });
  rolesService.getLodgeCapabilities = async () => ({ servesFood: false });
  try {
    assert.strictEqual(await ordersService.lodgeHasCook(1, {}), false);
  } finally {
    fake.restore();
  }
});
