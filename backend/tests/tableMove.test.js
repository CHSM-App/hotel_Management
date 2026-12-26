const test = require('node:test');
const assert = require('node:assert/strict');

// Moving guests to another table: the database is faked, so this checks who gets moved
// and the refusals, not the SQL itself.
const connection = require('../src/config/connection');

const fake = (found, moved) => {
  const inputs = {};
  const request = {
    input(name, _type, value) { inputs[name] = value; return this; },
    query: async (text) => ({ recordset: /SELECT t\.id/.test(text) ? found : [{ moved }] }),
  };
  connection.getPool = async () => ({ request: () => request });
  return inputs;
};
// The service takes getPool when it loads, so load it afresh after faking.
const service = () => {
  delete require.cache[require.resolve('../src/modules/tables/tables.service')];
  return require('../src/modules/tables/tables.service');
};

test('a seat moves alone; no tag moves the whole table', async () => {
  let inputs = fake([{ id: 2 }], 1);
  assert.deepEqual(await service().moveOrders(1, 1, 2, ' Seat  2 '), { moved: 1 });
  assert.equal(inputs.all, false);
  assert.equal(inputs.key, 'seat 2');
  inputs = fake([{ id: 2 }], 3);
  await service().moveOrders(1, 1, 2, null);
  assert.equal(inputs.all, true);
});

test('refuses the same table, an unknown table and an empty move', async () => {
  fake([], 0);
  await assert.rejects(service().moveOrders(1, 1, 1, null), { statusCode: 400 });
  await assert.rejects(service().moveOrders(1, 1, 9, null), { statusCode: 404 });
  fake([{ id: 2 }], 0);
  await assert.rejects(service().moveOrders(1, 1, 2, null), { statusCode: 409 });
  fake([{ id: 2, busy: 1 }], 1);
  await assert.rejects(service().moveOrders(1, 1, 2, null), { message: 'That table already has an order.' });
});
