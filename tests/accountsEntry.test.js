// What a ledger row opens into: the right sections and links for each source,
// nothing from another lodge, and no link the user may not follow.
const test = require('node:test');
const assert = require('node:assert');
const { describeEntry, ENTRY_TYPES } = require('../src/modules/accounts/entryDetail.service');

const ALL = ['bookings.manage', 'events.manage', 'billing.manage', 'bar.bill'];

// A stand-in database: rows by the first table a query reads, items by what is joined.
function fake(tables) {
  const seen = [];
  const q = async (query) => {
    seen.push(query);
    const from = query.match(/FROM dbo\.(\w+)(?![^]*SELECT STRING_AGG)/g)?.[0].slice(9);
    const main = /FROM dbo\.bookings b/.test(query) ? 'bookings' : from;
    return tables[main] ?? [];
  };
  return { q, seen };
}

const stay = {
  id: 7, booking_number: 12, guest_name: 'Asha', num_guests: 2, status: 'CHECKED_OUT', room_number: '101',
  check_in_date: new Date('2026-12-01'), check_out_date: new Date('2026-12-03'), total_price: 3000,
};
const bill = { id: 5, invoice_number: '55', booking_id: 7, total_amount: 3500, status: 'ISSUED', created_at: new Date('2026-12-03T06:00:00Z') };

test('a room bill shows the stay, its restaurant order and links to both', async () => {
  const { q } = fake({
    invoices: [bill],
    bookings: [stay],
    food_orders: [{ order_id: 3, order_number: 9, source: 'ROOM', room_number: '101', item_name: 'Tea', quantity: 2, line_total: 40 }],
  });
  const out = await describeEntry(q, 'INVOICE', 5, ALL);
  assert.deepStrictEqual(out.sections.map((s) => s.title), ['Bill', 'Room booking', 'Restaurant order #9']);
  assert.deepStrictEqual(out.sections[2].items, [{ name: 'Tea', qty: 2, amount: 40 }]);
  assert.deepStrictEqual(out.links.map((l) => [l.type, l.id]), [['INVOICE', 5], ['BOOKING', 7]]);
  assert.strictEqual(out.sections[1].fields.find((f) => f.label === 'Nights').value, '2');
  assert.ok(!JSON.stringify(out).includes('phone'));
});

test('links are dropped for a user who may not open them', async () => {
  const { q } = fake({ invoices: [bill], bookings: [stay] });
  const out = await describeEntry(q, 'INVOICE', 5, ['expenses.manage']);
  assert.deepStrictEqual(out.links, []);
});

test('a paid expense row resolves through its payment', async () => {
  const q = async (query) => {
    if (query.includes('AS parent_id')) return [{ parent_id: 4 }];
    if (query.startsWith('SELECT p.paid_date')) return [{ paid_date: new Date('2026-12-02'), payment_method: 'CASH', amount: 300 }];
    return [{ title: 'Gas', amount: 500, payment_status: 'PARTIAL', category_name: 'Kitchen', on_date: new Date('2026-12-01') }];
  };
  const out = await describeEntry(q, 'EXPENSE_PAYMENT', 2, []);
  assert.strictEqual(out.sections[0].fields.find((f) => f.label === 'Due').value, 200);
  assert.strictEqual(out.sections[1].items[0].name, '2026-12-02 · Cash');
});

test('every source type answers 404 for a row that is not this lodge\'s, and every query is held to the lodge', async () => {
  for (const type of ENTRY_TYPES) {
    const { q, seen } = fake({});
    await assert.rejects(describeEntry(q, type, 1, ALL), { statusCode: 404 }, type);
    for (const query of seen) assert.match(query, /lodge_id = @lodgeId/, type);
  }
});

test('the item queries are held to the lodge too', async () => {
  const { q, seen } = fake({ invoices: [bill], bookings: [stay], bar_bills: [{ id: 1, bill_seq: 2, total: 10 }] });
  await describeEntry(q, 'INVOICE', 5, ALL);
  await describeEntry(q, 'BAR_BILL', 1, ALL);
  for (const query of seen) assert.match(query, /lodge_id = @lodgeId/);
});
