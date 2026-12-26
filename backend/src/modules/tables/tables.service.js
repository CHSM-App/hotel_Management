const crypto = require('crypto');
const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const { customerKey, customerKeySql } = require('../orders/customerTag');

// The token goes in a QR that gets printed once and stuck to a table, so it
// has to survive being scanned by anything and never be guessable by counting.
// base64url from 18 random bytes gives 24 URL-safe chars with no ambiguity
// about case or padding.
function newQrToken() {
  return crypto.randomBytes(18).toString('base64url');
}

function mapTable(row) {
  return {
    id: row.id,
    label: row.label,
    seats: row.seats,
    qrToken: row.qr_token,
    isActive: !!row.is_active,
    x: row.pos_x ?? null,
    y: row.pos_y ?? null,
  };
}

async function listTables(lodgeId, area = 'RESTAURANT') {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('area', sql.NVarChar, area)
    .query(`
      SELECT id, label, seats, qr_token, is_active, pos_x, pos_y
      FROM dbo.dining_tables
      WHERE lodge_id = @lodgeId AND area = @area
      ORDER BY LEN(label) ASC, label ASC
    `);
  return result.recordset.map(mapTable);
}

// Customers with an open (unbilled) order, per table: { [tableId]: ['Anil', 'Raj'] }.
// Feeds the "Customer" pick on an order form; first spelling wins per customer.
async function listOpenCustomers(lodgeId) {
  const pool = await getPool();
  const r = await pool.request().input('lodgeId', sql.BigInt, lodgeId).query(`
    SELECT table_id, customer_tag FROM dbo.food_orders
      WHERE lodge_id = @lodgeId AND source = 'TABLE' AND invoice_id IS NULL AND status <> 'CANCELLED' AND customer_tag IS NOT NULL
    UNION ALL
    SELECT table_id, customer_tag FROM dbo.bar_orders
      WHERE lodge_id = @lodgeId AND source = 'TABLE' AND status = 'OPEN' AND customer_tag IS NOT NULL
  `);
  const out = {};
  const seen = new Set();
  for (const row of r.recordset) {
    const k = `${row.table_id}|${customerKey(row.customer_tag)}`;
    if (seen.has(k)) continue;
    seen.add(k);
    (out[row.table_id] ||= []).push(row.customer_tag);
  }
  return out;
}

async function setTablePosition(lodgeId, id, { x, y }) {
  const pool = await getPool();
  const r = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .input('x', sql.Int, x)
    .input('y', sql.Int, y)
    .query('UPDATE dbo.dining_tables SET pos_x = @x, pos_y = @y WHERE id = @id AND lodge_id = @lodgeId');
  if (r.rowsAffected[0] === 0) throw new ApiError('Table not found.', 404);
  return { id, x, y };
}

async function createTable(lodgeId, input, area = 'RESTAURANT') {
  const pool = await getPool();

  const existing = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('label', sql.NVarChar, input.label)
    .input('area', sql.NVarChar, area)
    .query('SELECT id FROM dbo.dining_tables WHERE lodge_id = @lodgeId AND area = @area AND label = @label');
  if (existing.recordset.length > 0) {
    throw new ApiError('A table with that name already exists.', 409, 'tableLabel');
  }

  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('label', sql.NVarChar, input.label)
    .input('seats', sql.Int, input.seats ?? null)
    .input('qrToken', sql.NVarChar, newQrToken())
    .input('area', sql.NVarChar, area)
    .query(`
      INSERT INTO dbo.dining_tables (lodge_id, label, seats, qr_token, area)
      OUTPUT inserted.id
      VALUES (@lodgeId, @label, @seats, @qrToken, @area)
    `);

  return { id: result.recordset[0].id };
}

async function bulkCreateTables(lodgeId, input, area = 'RESTAURANT') {
  if (input.rangeEnd < input.rangeStart) {
    throw new ApiError('The end number must be the same or higher than the start.', 400, 'tableTo');
  }
  if (input.rangeEnd - input.rangeStart + 1 > 100) {
    throw new ApiError('That range would create more than 100 tables — add them in smaller batches.', 400, 'tableTo');
  }

  const pool = await getPool();
  const labels = [];
  for (let n = input.rangeStart; n <= input.rangeEnd; n += 1) {
    labels.push(`${input.prefix}${n}`);
  }

  const existingResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('area', sql.NVarChar, area)
    .query('SELECT label FROM dbo.dining_tables WHERE lodge_id = @lodgeId AND area = @area');
  const taken = new Set(existingResult.recordset.map((r) => r.label));
  const toCreate = labels.filter((l) => !taken.has(l));

  if (toCreate.length === 0) {
    throw new ApiError('Every table in that range already exists.', 409, 'tableFrom');
  }

  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  try {
    for (const label of toCreate) {
      await new sql.Request(transaction)
        .input('lodgeId', sql.BigInt, lodgeId)
        .input('label', sql.NVarChar, label)
        .input('seats', sql.Int, input.seats ?? null)
        .input('qrToken', sql.NVarChar, newQrToken())
        .input('area', sql.NVarChar, area)
        .query(`
          INSERT INTO dbo.dining_tables (lodge_id, label, seats, qr_token, area)
          VALUES (@lodgeId, @label, @seats, @qrToken, @area)
        `);
    }
    await transaction.commit();
  } catch (err) {
    await transaction.rollback();
    throw err;
  }

  return { created: toCreate.length, skipped: labels.length - toCreate.length };
}

async function updateTable(lodgeId, tableId, input) {
  const pool = await getPool();

  const conflict = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('tableId', sql.BigInt, tableId)
    .input('label', sql.NVarChar, input.label)
    .query(`SELECT id FROM dbo.dining_tables WHERE lodge_id = @lodgeId AND label = @label AND id <> @tableId
            AND area = (SELECT area FROM dbo.dining_tables WHERE id = @tableId)`);
  if (conflict.recordset.length > 0) {
    throw new ApiError('A table with that name already exists.', 409, 'tableLabel');
  }

  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('tableId', sql.BigInt, tableId)
    .input('label', sql.NVarChar, input.label)
    .input('seats', sql.Int, input.seats ?? null)
    .query(`
      UPDATE dbo.dining_tables SET label = @label, seats = @seats
      OUTPUT inserted.id
      WHERE id = @tableId AND lodge_id = @lodgeId
    `);
  if (result.recordset.length === 0) {
    throw new ApiError('Table not found.', 404);
  }

  return { id: tableId };
}

async function setTableActive(lodgeId, tableId, isActive) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('tableId', sql.BigInt, tableId)
    .input('isActive', sql.Bit, isActive)
    .query(`
      UPDATE dbo.dining_tables SET is_active = @isActive
      OUTPUT inserted.id
      WHERE id = @tableId AND lodge_id = @lodgeId
    `);
  if (result.recordset.length === 0) {
    throw new ApiError('Table not found.', 404);
  }
  return { id: tableId };
}

// Issues a fresh token, which silently kills every printed copy of the old QR.
// Deliberately a separate action from editing the label: the owner needs to be
// able to rename "T4" without invalidating the sticker already on it.
async function regenerateQrToken(lodgeId, tableId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('tableId', sql.BigInt, tableId)
    .input('qrToken', sql.NVarChar, newQrToken())
    .query(`
      UPDATE dbo.dining_tables SET qr_token = @qrToken
      OUTPUT inserted.qr_token
      WHERE id = @tableId AND lodge_id = @lodgeId
    `);
  if (result.recordset.length === 0) {
    throw new ApiError('Table not found.', 404);
  }
  return { id: tableId, qrToken: result.recordset[0].qr_token };
}

// Blocked once any order references the table, so the order history keeps
// pointing at a real row — deactivating is the way out at that point.
async function deleteTable(lodgeId, tableId) {
  const pool = await getPool();

  const existing = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('tableId', sql.BigInt, tableId)
    .query('SELECT id FROM dbo.dining_tables WHERE id = @tableId AND lodge_id = @lodgeId');
  if (existing.recordset.length === 0) {
    throw new ApiError('Table not found.', 404);
  }

  const ordersResult = await pool
    .request()
    .input('tableId', sql.BigInt, tableId)
    .query(`SELECT TOP 1 id FROM dbo.food_orders WHERE table_id = @tableId
            UNION ALL SELECT TOP 1 id FROM dbo.bar_orders WHERE table_id = @tableId`);
  if (ordersResult.recordset.length > 0) {
    throw new ApiError('This table has orders against it and can’t be deleted — deactivate it instead.', 409);
  }

  await pool
    .request()
    .input('tableId', sql.BigInt, tableId)
    .query('DELETE FROM dbo.dining_tables WHERE id = @tableId');
}

// Guests change seats: their unbilled orders, restaurant and bar, follow them to another
// table. customerTag null moves everyone at the table. One batch, so all or nothing.
async function moveOrders(lodgeId, fromId, toId, customerTag) {
  if (fromId === toId) throw new ApiError('Choose a different table.', 400);
  const pool = await getPool();
  const request = pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('from', sql.BigInt, fromId)
    .input('to', sql.BigInt, toId)
    .input('all', sql.Bit, customerTag == null)
    .input('key', sql.NVarChar, customerKey(customerTag));

  const target = await request.query(`
    SELECT t.id,
      CASE WHEN EXISTS (SELECT 1 FROM dbo.food_orders o WHERE o.table_id = @to AND o.source = 'TABLE' AND o.status <> 'CANCELLED' AND o.invoice_id IS NULL AND o.on_room_bill = 0 AND o.bar_order_id IS NULL)
        OR EXISTS (SELECT 1 FROM dbo.bar_orders b WHERE b.table_id = @to AND b.source = 'TABLE' AND b.status = 'OPEN' AND b.on_room_bill = 0)
      THEN 1 ELSE 0 END AS busy
    FROM dbo.dining_tables t
    JOIN dbo.dining_tables f ON f.id = @from AND f.lodge_id = t.lodge_id AND f.area = t.area
    WHERE t.id = @to AND t.lodge_id = @lodgeId AND t.is_active = 1
  `);
  if (!target.recordset.length) throw new ApiError('Table not found.', 404);
  // One table, one order: never move onto a table that already has one.
  if (target.recordset[0].busy) throw new ApiError('That table already has an order.', 409);

  const result = await request.query(`
    SET XACT_ABORT ON;
    DECLARE @moved INT;
    BEGIN TRANSACTION;
    UPDATE o SET table_id = @to FROM dbo.food_orders o
    WHERE o.lodge_id = @lodgeId AND o.table_id = @from AND o.source = 'TABLE' AND o.status <> 'CANCELLED'
      AND o.invoice_id IS NULL AND o.on_room_bill = 0
      AND (o.bar_order_id IS NULL OR EXISTS (SELECT 1 FROM dbo.bar_orders b WHERE b.id = o.bar_order_id AND b.status = 'OPEN' AND b.on_room_bill = 0))
      AND (@all = 1 OR ${customerKeySql('o.customer_tag')} = @key);
    SET @moved = @@ROWCOUNT;
    UPDATE dbo.bar_orders SET table_id = @to
    WHERE lodge_id = @lodgeId AND table_id = @from AND source = 'TABLE' AND status = 'OPEN' AND on_room_bill = 0
      AND (@all = 1 OR ${customerKeySql('customer_tag')} = @key);
    SET @moved = @moved + @@ROWCOUNT;
    COMMIT TRANSACTION;
    SELECT @moved AS moved;
  `);
  const { moved } = result.recordset[0];
  if (!moved) throw new ApiError('There is no unbilled order to move.', 409);
  return { moved };
}

module.exports = {
  moveOrders,
  setTablePosition,
  listTables,
  listOpenCustomers,
  createTable,
  bulkCreateTables,
  updateTable,
  setTableActive,
  regenerateQrToken,
  deleteTable,
};
