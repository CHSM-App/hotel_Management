const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const inventoryService = require('../inventory/inventory.service');

const OUTCOMES = ['REUSED', 'WASTED', 'STAFF_MEAL', 'COMPLIMENTARY'];

// What an edit took off: quantity before minus quantity after, per dish and portion.
function removedByEdit(before, after) {
  const key = (l) => `${l.menuItemId ?? l.name}|${l.portionId ?? ''}`;
  const left = new Map();
  for (const l of after) left.set(key(l), (left.get(key(l)) || 0) + l.quantity);
  const removed = [];
  for (const l of before) {
    const kept = Math.min(l.quantity, left.get(key(l)) || 0);
    left.set(key(l), (left.get(key(l)) || 0) - kept);
    if (l.quantity > kept) removed.push({ ...l, quantity: l.quantity - kept });
  }
  return removed;
}

// Writes down dishes leaving an order, inside the caller's transaction. A dish the
// kitchen had not started is closed as NOT_MADE; anything else goes on hold.
async function logRemoved(transaction, lodgeId, orderId, lines, { kind, status, reason = null, userId = null }) {
  for (const line of lines) {
    const stage = line.readyAt ? 'READY' : status === 'PREPARING' ? 'COOKING' : 'WAITING';
    await new sql.Request(transaction)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('orderId', sql.BigInt, orderId)
      .input('menuItemId', sql.BigInt, line.menuItemId ?? null)
      .input('portionId', sql.BigInt, line.portionId ?? null)
      .input('name', sql.NVarChar, line.name)
      .input('qty', sql.Int, line.quantity)
      .input('amount', sql.Decimal(10, 2), Math.round(line.unitPrice * line.quantity * 100) / 100)
      .input('kind', sql.NVarChar, kind)
      .input('stage', sql.NVarChar, stage)
      .input('stockUsed', sql.Bit, Boolean(line.readyAt))
      .input('reason', sql.NVarChar, reason || null)
      .input('userId', sql.BigInt, userId)
      .input('outcome', sql.NVarChar, stage === 'WAITING' ? 'NOT_MADE' : null)
      .query(`
        INSERT INTO dbo.food_cancel_log
          (lodge_id, order_id, order_number, where_label, menu_item_id, portion_id, item_name, quantity, amount, kind, stage, stock_used, reason, cancelled_by, outcome)
        SELECT o.lodge_id, o.id, o.order_number,
               COALESCE(N'Room ' + r.room_number, N'Table ' + t.label, CASE WHEN o.is_parcel = 1 THEN N'Parcel' ELSE N'Counter' END),
               @menuItemId, @portionId, @name, @qty, @amount, @kind, @stage, @stockUsed, @reason, @userId, @outcome
        FROM dbo.food_orders o
        LEFT JOIN dbo.rooms r ON r.id = o.room_id
        LEFT JOIN dbo.dining_tables t ON t.id = o.table_id
        WHERE o.id = @orderId AND o.lodge_id = @lodgeId
      `);
  }
}

// The lines of an order in the shape logRemoved takes.
async function orderLines(transaction, orderId) {
  const r = await new sql.Request(transaction)
    .input('orderId', sql.BigInt, orderId)
    .query('SELECT id, menu_item_id, menu_item_portion_id, item_name, unit_price, quantity, ready_at FROM dbo.food_order_items WHERE order_id = @orderId');
  return r.recordset.map((i) => ({
    id: i.id,
    menuItemId: i.menu_item_id,
    portionId: i.menu_item_portion_id,
    name: i.item_name,
    unitPrice: Number(i.unit_price),
    quantity: i.quantity,
    readyAt: i.ready_at,
  }));
}

const mapEntry = (e) => ({
  id: e.id,
  orderNumber: e.order_number,
  where: e.where_label,
  name: e.item_name,
  quantity: e.quantity,
  amount: Number(e.amount),
  kind: e.kind,
  stage: e.stage,
  reason: e.reason,
  cancelledBy: e.cancelled_by_name || (e.cancelled_by == null ? 'Guest' : 'Staff'),
  cancelledAt: e.cancelled_at,
  outcome: e.outcome,
  outcomeNote: e.outcome_note,
  outcomeOrder: e.outcome_order,
  settledBy: e.settled_by_name || null,
});

// Everything on hold (whatever its date) plus, unless holdOnly, the period's entries.
async function listCancels(lodgeId, { from, to, holdOnly = false }) {
  const pool = await getPool();
  const rows = (
    await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('from', sql.Date, from)
      .input('to', sql.Date, to)
      .query(`
        SELECT l.*, u.name AS cancelled_by_name, s.name AS settled_by_name
        FROM dbo.food_cancel_log l
        LEFT JOIN dbo.users u ON u.id = l.cancelled_by
        LEFT JOIN dbo.users s ON s.id = l.settled_by
        WHERE l.lodge_id = @lodgeId AND (l.outcome IS NULL
          ${holdOnly ? '' : "OR CAST(SWITCHOFFSET(l.cancelled_at, '+05:30') AS date) BETWEEN @from AND @to"})
        ORDER BY l.cancelled_at DESC
      `)
  ).recordset;

  // Live dishes a held one could go to instead of being cooked again.
  const waiting = rows.some((r) => !r.outcome)
    ? (
        await pool.request().input('lodgeId', sql.BigInt, lodgeId).query(`
          SELECT i.id, i.order_id, i.menu_item_id, i.menu_item_portion_id, i.quantity, o.order_number,
                 COALESCE(N'Room ' + r.room_number, N'Table ' + t.label, CASE WHEN o.is_parcel = 1 THEN N'Parcel' ELSE N'Counter' END) AS where_label
          FROM dbo.food_order_items i
          JOIN dbo.food_orders o ON o.id = i.order_id
          LEFT JOIN dbo.rooms r ON r.id = o.room_id
          LEFT JOIN dbo.dining_tables t ON t.id = o.table_id
          WHERE o.lodge_id = @lodgeId AND o.status IN ('QUEUED', 'PREPARING') AND i.ready_at IS NULL
          ORDER BY o.placed_at
        `)
      ).recordset
    : [];

  return rows.map((row) => ({
    ...mapEntry(row),
    targets: row.outcome
      ? []
      : waiting
          .filter((w) => String(w.menu_item_id) === String(row.menu_item_id) && String(w.menu_item_portion_id) === String(row.portion_id) && w.quantity <= row.quantity)
          .map((w) => ({ orderId: w.order_id, itemId: w.id, orderNumber: w.order_number, where: w.where_label, quantity: w.quantity })),
  }));
}

// Says what became of a held dish. REUSED also ticks the matching dish of another
// order ready, so the kitchen does not cook it twice.
async function settleCancel(lodgeId, id, { outcome, note, orderId, itemId }, userId) {
  const pool = await getPool();
  const transaction = new sql.Transaction(pool);
  await transaction.begin();
  let allReady = false;
  try {
    const entry = (
      await new sql.Request(transaction)
        .input('lodgeId', sql.BigInt, lodgeId)
        .input('id', sql.BigInt, id)
        .query('SELECT * FROM dbo.food_cancel_log WITH (UPDLOCK) WHERE id = @id AND lodge_id = @lodgeId')
    ).recordset[0];
    if (!entry) throw new ApiError('Not found.', 404);
    if (entry.outcome) throw new ApiError('Someone else already settled this dish.', 409);

    let used = entry.quantity;
    let orderNumber = null;
    if (outcome === 'REUSED') {
      const target = (
        await new sql.Request(transaction)
          .input('lodgeId', sql.BigInt, lodgeId)
          .input('orderId', sql.BigInt, orderId)
          .input('itemId', sql.BigInt, itemId)
          .query(`
            SELECT i.quantity, i.menu_item_id, i.menu_item_portion_id, i.ready_at, o.status, o.order_number
            FROM dbo.food_orders o WITH (UPDLOCK)
            JOIN dbo.food_order_items i ON i.order_id = o.id AND i.id = @itemId
            WHERE o.id = @orderId AND o.lodge_id = @lodgeId
          `)
      ).recordset[0];
      const same =
        target &&
        String(target.menu_item_id) === String(entry.menu_item_id) &&
        String(target.menu_item_portion_id) === String(entry.portion_id);
      if (!same || target.ready_at || !['QUEUED', 'PREPARING'].includes(target.status) || target.quantity > entry.quantity) {
        throw new ApiError('That order no longer needs this dish. Refresh and pick again.', 409);
      }
      used = target.quantity;
      orderNumber = target.order_number;
      await new sql.Request(transaction)
        .input('orderId', sql.BigInt, orderId)
        .input('itemId', sql.BigInt, itemId)
        .query(`
          UPDATE dbo.food_order_items SET ready_at = SYSDATETIMEOFFSET() WHERE id = @itemId;
          UPDATE dbo.food_orders SET status = 'PREPARING' WHERE id = @orderId AND status = 'QUEUED';
        `);
      // A dish that was already cooked has eaten its ingredients once.
      if (!entry.stock_used) {
        await inventoryService.applyOrderItemStock(transaction, lodgeId, { orderId, orderItemId: itemId, userId });
      }
      const left = await new sql.Request(transaction)
        .input('orderId', sql.BigInt, orderId)
        .query('SELECT COUNT(*) AS n FROM dbo.food_order_items WHERE order_id = @orderId AND ready_at IS NULL');
      allReady = left.recordset[0].n === 0;
    }

    // Only part of the held quantity was taken: the rest stays on hold as its own row.
    if (used < entry.quantity) {
      await new sql.Request(transaction)
        .input('id', sql.BigInt, id)
        .input('rest', sql.Int, entry.quantity - used)
        .query(`
          INSERT INTO dbo.food_cancel_log
            (lodge_id, order_id, order_number, where_label, menu_item_id, portion_id, item_name, quantity, amount, kind, stage, stock_used, reason, cancelled_by, cancelled_at)
          SELECT lodge_id, order_id, order_number, where_label, menu_item_id, portion_id, item_name, @rest,
                 ROUND(amount * @rest / quantity, 2), kind, stage, stock_used, reason, cancelled_by, cancelled_at
          FROM dbo.food_cancel_log WHERE id = @id
        `);
    }
    await new sql.Request(transaction)
      .input('id', sql.BigInt, id)
      .input('used', sql.Int, used)
      .input('outcome', sql.NVarChar, outcome)
      .input('note', sql.NVarChar, note || null)
      .input('order', sql.Int, orderNumber)
      .input('userId', sql.BigInt, userId)
      .query(`
        UPDATE dbo.food_cancel_log
        SET amount = ROUND(amount * @used / quantity, 2), quantity = @used, outcome = @outcome, outcome_note = @note,
            outcome_order = @order, settled_by = @userId, settled_at = SYSDATETIMEOFFSET()
        WHERE id = @id
      `);
    await transaction.commit();
  } catch (err) {
    await transaction.rollback();
    throw err;
  }
  return { allReady };
}

module.exports = { OUTCOMES, removedByEdit, logRemoved, orderLines, listCancels, settleCancel };
