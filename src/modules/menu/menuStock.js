// Piece counting for menu items that opt in (cold drinks, ice creams). Same
// shape as the bar's moveStock: one guarded UPDATE plus a ledger row, always
// inside the caller's transaction. Counts are keyed by (item, size label);
// '' is a dish with no sizes.
const { sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');

// The row for one item and size, created at 0 if it isn't there yet.
async function ensureStockRow(tx, lodgeId, itemId, label) {
  const result = await new sql.Request(tx)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('itemId', sql.BigInt, itemId)
    .input('label', sql.NVarChar, label)
    .query(`
      INSERT INTO dbo.menu_stock (lodge_id, item_id, portion_label)
      SELECT @lodgeId, @itemId, @label
      WHERE NOT EXISTS (SELECT 1 FROM dbo.menu_stock WITH (UPDLOCK, HOLDLOCK)
                        WHERE item_id = @itemId AND portion_label = @label);

      SELECT id, qty, low_qty FROM dbo.menu_stock WITH (UPDLOCK)
      WHERE item_id = @itemId AND portion_label = @label AND lodge_id = @lodgeId;
    `);
  return result.recordset[0];
}

async function writeMovement(tx, { lodgeId, stockId, change, balance, reason, orderId = null, note = null, userId = null }) {
  await new sql.Request(tx)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('stockId', sql.BigInt, stockId)
    .input('change', sql.Int, change)
    .input('balance', sql.Int, balance)
    .input('reason', sql.NVarChar, reason)
    .input('orderId', sql.BigInt, orderId)
    .input('note', sql.NVarChar, note)
    .input('userId', sql.BigInt, userId)
    .query(`
      INSERT INTO dbo.menu_stock_movements
        (lodge_id, stock_id, change_qty, balance_after, reason, order_id, note, created_by)
      VALUES (@lodgeId, @stockId, @change, @balance, @reason, @orderId, @note, @userId)
    `);
}

// Takes one order line off the shelf and returns the stock row it came from, to
// be saved on the line. An untracked line costs no query and returns null. The
// `qty >= @quantity` guard is what stops two tills selling the last bottle.
async function takeStock(tx, lodgeId, line, orderId, userId = null) {
  if (!line.trackStock) return null;
  const row = await ensureStockRow(tx, lodgeId, line.menuItemId, line.portionLabel || '');
  const taken = await new sql.Request(tx)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('stockId', sql.BigInt, row.id)
    .input('quantity', sql.Int, line.quantity)
    .query(`
      UPDATE dbo.menu_stock SET qty = qty - @quantity
      OUTPUT inserted.qty
      WHERE id = @stockId AND lodge_id = @lodgeId AND qty >= @quantity
    `);
  if (!taken.recordset.length) {
    throw new ApiError(
      row.qty > 0 ? `Only ${row.qty} × “${line.itemName}” left.` : `“${line.itemName}” is sold out.`,
      409
    );
  }
  await writeMovement(tx, {
    lodgeId, stockId: row.id, change: -line.quantity, balance: taken.recordset[0].qty, reason: 'SALE', orderId, userId,
  });
  return row.id;
}

// Puts back what an order's lines took: all of them, only the uncooked ones, or
// only `itemIds`. Clearing stock_id is what stops a line being put back twice.
async function restoreStock(tx, lodgeId, orderId, { itemIds = null, onlyUnready = false, reason = 'CANCEL', userId = null } = {}) {
  const find = new sql.Request(tx).input('orderId', sql.BigInt, orderId);
  if (itemIds) itemIds.forEach((id, i) => find.input(`s${i}`, sql.BigInt, id));
  const lines = await find.query(`
    SELECT id, stock_id, quantity FROM dbo.food_order_items
    WHERE order_id = @orderId AND stock_id IS NOT NULL
      ${onlyUnready ? 'AND ready_at IS NULL' : ''}
      ${itemIds ? `AND id IN (${itemIds.map((_, i) => `@s${i}`).join(', ')})` : ''}
  `);

  for (const line of lines.recordset) {
    const back = await new sql.Request(tx)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('stockId', sql.BigInt, line.stock_id)
      .input('quantity', sql.Int, line.quantity)
      .query(`
        UPDATE dbo.menu_stock SET qty = qty + @quantity
        OUTPUT inserted.qty
        WHERE id = @stockId AND lodge_id = @lodgeId
      `);
    // No row: the dish has since been deleted, so there is no shelf to return to.
    if (back.recordset.length) {
      await writeMovement(tx, {
        lodgeId, stockId: line.stock_id, change: line.quantity, balance: back.recordset[0].qty, reason, orderId, userId,
      });
    }
    await new sql.Request(tx)
      .input('lineId', sql.BigInt, line.id)
      .query('UPDATE dbo.food_order_items SET stock_id = NULL WHERE id = @lineId');
  }
}

module.exports = { ensureStockRow, writeMovement, takeStock, restoreStock };
