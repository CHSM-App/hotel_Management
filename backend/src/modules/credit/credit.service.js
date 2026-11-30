const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const { istDate } = require('../reports/sales');
const books = require('../accounts/books');
const { round2, allocateReceipt, entryStatus, ageBucket, dueDateFor } = require('./credit.logic');

function partyRow(r) {
  return {
    id: Number(r.id),
    name: r.name,
    phone: r.phone,
    defaultCreditDays: r.default_credit_days,
    notes: r.notes,
    isActive: Boolean(r.is_active),
    outstanding: r.outstanding != null ? Number(r.outstanding) : undefined,
    overdue: r.overdue != null ? Number(r.overdue) : undefined,
  };
}

const OUTSTANDING_SQL = `
  COALESCE((SELECT SUM(e.amount - e.paid_amount) FROM dbo.credit_entries e
            WHERE e.party_id = p.id AND e.status <> 'VOID'), 0) AS outstanding,
  COALESCE((SELECT SUM(e.amount - e.paid_amount) FROM dbo.credit_entries e
            WHERE e.party_id = p.id AND e.status <> 'VOID' AND e.due_date < ${istDate('SYSDATETIMEOFFSET()')}), 0) AS overdue`;

// ---- parties ---------------------------------------------------------------------------------

async function listParties(lodgeId, { q, includeInactive = false } = {}) {
  const pool = await getPool();
  const request = pool.request().input('lodgeId', sql.BigInt, lodgeId);
  let extra = '';
  if (!includeInactive) extra += ' AND p.is_active = 1';
  if (q && String(q).trim()) {
    request.input('q', sql.NVarChar, `%${String(q).trim()}%`);
    extra += ' AND (p.name LIKE @q OR p.phone LIKE @q)';
  }
  const result = await request.query(`
    SELECT TOP 200 p.*, ${OUTSTANDING_SQL}
    FROM dbo.credit_parties p WHERE p.lodge_id = @lodgeId ${extra} ORDER BY p.name`);
  return result.recordset.map(partyRow);
}

function bindParty(request, input) {
  return request
    .input('name', sql.NVarChar, input.name)
    .input('phone', sql.NVarChar, input.phone)
    .input('days', sql.Int, input.defaultCreditDays ?? 0)
    .input('notes', sql.NVarChar, input.notes ?? null);
}

// Reuses an existing party with the same phone instead of failing on the unique index, so
// putting a regular customer on credit twice never makes the desk hunt for the first record.
async function createPartyTx(tx, lodgeId, userId, input) {
  const dupe = await new sql.Request(tx)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('phone', sql.NVarChar, input.phone)
    .query(`SELECT TOP 1 id, is_active, default_credit_days FROM dbo.credit_parties
            WHERE lodge_id = @lodgeId AND phone = @phone`);
  if (dupe.recordset.length) {
    const d = dupe.recordset[0];
    if (!d.is_active) throw new ApiError('A credit account with this phone exists but is switched off. Re-enable it from the Credit page.', 409);
    return { id: Number(d.id), defaultCreditDays: d.default_credit_days };
  }
  const created = await bindParty(new sql.Request(tx).input('lodgeId', sql.BigInt, lodgeId).input('userId', sql.BigInt, userId ?? null), input)
    .query(`
      DECLARE @customerId BIGINT = (SELECT TOP 1 id FROM dbo.customers WHERE lodge_id = @lodgeId AND phone = @phone);
      INSERT INTO dbo.credit_parties
        (lodge_id, name, phone, default_credit_days, notes, customer_id, created_by)
      OUTPUT inserted.id
      VALUES (@lodgeId, @name, @phone, @days, @notes, @customerId, @userId)`);
  return { id: Number(created.recordset[0].id), defaultCreditDays: input.defaultCreditDays ?? 0 };
}

async function createParty(lodgeId, userId, input) {
  const pool = await getPool();
  const tx = new sql.Transaction(pool);
  await tx.begin();
  try {
    const { id } = await createPartyTx(tx, lodgeId, userId, input);
    await tx.commit();
    return getParty(lodgeId, id);
  } catch (err) {
    await tx.rollback();
    throw err;
  }
}

async function updateParty(lodgeId, id, input) {
  const pool = await getPool();
  const request = bindParty(pool.request().input('lodgeId', sql.BigInt, lodgeId).input('id', sql.BigInt, id), input).input(
    'active',
    sql.Bit,
    input.isActive ?? null
  );
  try {
    const result = await request.query(`
      UPDATE dbo.credit_parties SET name = @name, phone = @phone,
        default_credit_days = @days, notes = @notes, is_active = COALESCE(@active, is_active), updated_at = SYSDATETIMEOFFSET()
      WHERE id = @id AND lodge_id = @lodgeId`);
    if (result.rowsAffected[0] === 0) throw new ApiError('Credit account not found.', 404);
  } catch (err) {
    if (err.number === 2601 || err.number === 2627) throw new ApiError('Another credit account already uses that phone.', 409);
    throw err;
  }
  return getParty(lodgeId, id);
}

async function getParty(lodgeId, id) {
  const pool = await getPool();
  const partyResult = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .query(`SELECT p.*, ${OUTSTANDING_SQL} FROM dbo.credit_parties p WHERE p.id = @id AND p.lodge_id = @lodgeId`);
  if (!partyResult.recordset.length) throw new ApiError('Credit account not found.', 404);

  const entries = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .query(`
      SELECT e.id, e.source_type, e.invoice_id, e.bar_bill_id, e.amount, e.paid_amount, e.due_date, e.status, e.created_at,
             COALESCE(i.invoice_number, CONCAT('BAR-', e.bar_bill_id)) AS bill_number
      FROM dbo.credit_entries e
      LEFT JOIN dbo.invoices i ON i.id = e.invoice_id
      WHERE e.party_id = @id AND e.lodge_id = @lodgeId AND e.status <> 'VOID'
      ORDER BY e.created_at DESC`);
  const receipts = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .query(`SELECT id, receipt_number, amount, method, reference, received_at, notes, status, void_reason
            FROM dbo.credit_receipts WHERE party_id = @id AND lodge_id = @lodgeId ORDER BY received_at DESC, id DESC`);

  return {
    ...partyRow(partyResult.recordset[0]),
    entries: entries.recordset.map((e) => ({
      id: Number(e.id),
      sourceType: e.source_type,
      invoiceId: e.invoice_id ? Number(e.invoice_id) : null,
      barBillId: e.bar_bill_id ? Number(e.bar_bill_id) : null,
      billNumber: e.bill_number,
      amount: Number(e.amount),
      paidAmount: Number(e.paid_amount),
      balance: round2(Number(e.amount) - Number(e.paid_amount)),
      dueDate: e.due_date,
      status: e.status,
      createdAt: e.created_at,
    })),
    receipts: receipts.recordset.map((r) => ({
      id: Number(r.id),
      receiptNumber: r.receipt_number,
      amount: Number(r.amount),
      method: r.method,
      reference: r.reference,
      receivedAt: r.received_at,
      notes: r.notes,
      status: r.status,
      voidReason: r.void_reason,
    })),
  };
}

// Who a bill's credit is owed by, for printing: name and phone.
async function getPartyBrief(lodgeId, id) {
  const r = await (await getPool())
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .query('SELECT name, phone FROM dbo.credit_parties WHERE id = @id AND lodge_id = @lodgeId');
  const p = r.recordset[0];
  return p ? { name: p.name, phone: p.phone } : null;
}

// ---- credit on a bill (called inside the bill's own transaction) ------------------------------

// Records the credit portion of a just-inserted bill: resolves/creates the party, writes the
// receivable, and stamps the bill. Everything commits or rolls back with the bill itself.
async function applyCreditTx(tx, { lodgeId, userId, credit, sourceType, invoiceId = null, barBillId = null, billDate = new Date() }) {
  if (!credit || !credit.amount) return null;
  let partyId = credit.partyId;
  let defaultDays = 0;
  if (partyId) {
    const found = await new sql.Request(tx)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('id', sql.BigInt, partyId)
      .query('SELECT id, default_credit_days, is_active FROM dbo.credit_parties WHERE id = @id AND lodge_id = @lodgeId');
    if (!found.recordset.length) throw new ApiError('That credit account was not found.', 404, 'partyId');
    if (!found.recordset[0].is_active) throw new ApiError('That credit account is switched off.', 409, 'partyId');
    defaultDays = found.recordset[0].default_credit_days;
  } else {
    const created = await createPartyTx(tx, lodgeId, userId, credit.party);
    partyId = created.id;
    defaultDays = created.defaultCreditDays;
  }
  const amount = round2(credit.amount);
  const dueDate = dueDateFor(defaultDays, billDate, credit.dueDate);

  await new sql.Request(tx)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('partyId', sql.BigInt, partyId)
    .input('sourceType', sql.NVarChar, sourceType)
    .input('invoiceId', sql.BigInt, invoiceId)
    .input('barBillId', sql.BigInt, barBillId)
    .input('amount', sql.Decimal(10, 2), amount)
    .input('dueDate', sql.Date, dueDate)
    .input('userId', sql.BigInt, userId ?? null)
    .query(`INSERT INTO dbo.credit_entries (lodge_id, party_id, source_type, invoice_id, bar_bill_id, amount, due_date, created_by)
            VALUES (@lodgeId, @partyId, @sourceType, @invoiceId, @barBillId, @amount, @dueDate, @userId)`);

  const stamp = new sql.Request(tx).input('lodgeId', sql.BigInt, lodgeId).input('partyId', sql.BigInt, partyId).input('amount', sql.Decimal(10, 2), amount);
  if (invoiceId) {
    await stamp
      .input('id', sql.BigInt, invoiceId)
      .query(`UPDATE i SET i.credit_amount = @amount, i.credit_party_id = @partyId,
                     i.customer_name = COALESCE(i.customer_name, p.name), i.customer_phone = COALESCE(i.customer_phone, p.phone)
              FROM dbo.invoices i JOIN dbo.credit_parties p ON p.id = @partyId WHERE i.id = @id AND i.lodge_id = @lodgeId`);
  } else {
    await stamp
      .input('id', sql.BigInt, barBillId)
      .query('UPDATE dbo.bar_bills SET credit_amount = @amount, credit_party_id = @partyId WHERE id = @id AND lodge_id = @lodgeId');
  }
  return { partyId, amount, dueDate };
}

// Voiding a bill cancels its receivable — unless money has already been received against it, in
// which case the receipt has to be voided first so nothing is silently orphaned.
async function voidEntryForBillTx(tx, lodgeId, { invoiceId = null, barBillId = null }) {
  const found = await new sql.Request(tx)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('invoiceId', sql.BigInt, invoiceId)
    .input('barBillId', sql.BigInt, barBillId)
    .query(`SELECT id, paid_amount FROM dbo.credit_entries WITH (UPDLOCK)
            WHERE lodge_id = @lodgeId AND status <> 'VOID'
              AND ((@invoiceId IS NOT NULL AND invoice_id = @invoiceId) OR (@barBillId IS NOT NULL AND bar_bill_id = @barBillId))`);
  if (!found.recordset.length) return;
  const entry = found.recordset[0];
  if (Number(entry.paid_amount) > 0) {
    throw new ApiError('Payments have already been received against this credit. Void those receipts first, then void the bill.', 409);
  }
  await new sql.Request(tx)
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, entry.id)
    .query("UPDATE dbo.credit_entries SET status = 'VOID' WHERE id = @id AND lodge_id = @lodgeId");
}

// ---- receiving payment -----------------------------------------------------------------------

async function createReceipt(lodgeId, userId, partyId, input) {
  await books.assertOpen(lodgeId, input.receivedAt ? new Date(input.receivedAt) : new Date());
  const pool = await getPool();
  const tx = new sql.Transaction(pool);
  await tx.begin();
  try {
    const party = await new sql.Request(tx)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('id', sql.BigInt, partyId)
      .query('SELECT id FROM dbo.credit_parties WHERE id = @id AND lodge_id = @lodgeId');
    if (!party.recordset.length) throw new ApiError('Credit account not found.', 404);

    // Locked so two people receiving against the same party can't both spend the same balance.
    const open = await new sql.Request(tx)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('partyId', sql.BigInt, partyId)
      .query(`SELECT id, amount, paid_amount, due_date, created_at FROM dbo.credit_entries WITH (UPDLOCK, HOLDLOCK)
              WHERE lodge_id = @lodgeId AND party_id = @partyId AND status IN ('OPEN', 'PARTIAL')`);
    const entries = open.recordset.map((e) => ({
      id: Number(e.id),
      amount: Number(e.amount),
      paidAmount: Number(e.paid_amount),
      dueDate: e.due_date ? new Date(e.due_date).toISOString().slice(0, 10) : null,
      createdAt: e.created_at ? new Date(e.created_at).toISOString() : '',
    }));
    const allocations = allocateReceipt(entries, input.amount, input.allocations);

    const inserted = await new sql.Request(tx)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('partyId', sql.BigInt, partyId)
      .input('amount', sql.Decimal(10, 2), round2(input.amount))
      .input('method', sql.NVarChar, input.method)
      .input('reference', sql.NVarChar, input.reference ?? null)
      .input('notes', sql.NVarChar, input.notes ?? null)
      .input('receivedAt', sql.DateTimeOffset, input.receivedAt ? new Date(input.receivedAt) : new Date())
      .input('userId', sql.BigInt, userId ?? null)
      .query(`INSERT INTO dbo.credit_receipts (lodge_id, party_id, receipt_number, amount, method, reference, received_at, notes, created_by)
              OUTPUT inserted.id
              VALUES (@lodgeId, @partyId, 'PENDING', @amount, @method, @reference, @receivedAt, @notes, @userId)`);
    const receiptId = Number(inserted.recordset[0].id);
    // The identity value is the receipt's serial: unique per lodge by construction, no counter to race on.
    await new sql.Request(tx)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('id', sql.BigInt, receiptId)
      .query(`UPDATE dbo.credit_receipts SET receipt_number = CONCAT('CR-', RIGHT(CONCAT('00000', id), 5)) WHERE id = @id AND lodge_id = @lodgeId`);

    for (const a of allocations) {
      await new sql.Request(tx)
        .input('receiptId', sql.BigInt, receiptId)
        .input('entryId', sql.BigInt, a.entryId)
        .input('amount', sql.Decimal(10, 2), a.amount)
        .query('INSERT INTO dbo.credit_receipt_allocations (receipt_id, credit_entry_id, amount) VALUES (@receiptId, @entryId, @amount)');
      const entry = entries.find((e) => e.id === a.entryId);
      const paid = round2(entry.paidAmount + a.amount);
      await new sql.Request(tx)
        .input('lodgeId', sql.BigInt, lodgeId)
        .input('id', sql.BigInt, a.entryId)
        .input('paid', sql.Decimal(10, 2), paid)
        .input('status', sql.NVarChar, entryStatus(entry.amount, paid))
        .query('UPDATE dbo.credit_entries SET paid_amount = @paid, status = @status WHERE id = @id AND lodge_id = @lodgeId');
    }
    await tx.commit();
    return getParty(lodgeId, partyId);
  } catch (err) {
    await tx.rollback();
    throw err;
  }
}

async function voidReceipt(lodgeId, receiptId, reason) {
  const pool = await getPool();
  const dated = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, receiptId)
    .query('SELECT received_at AS credit_received_at FROM dbo.credit_receipts WHERE id = @id AND lodge_id = @lodgeId');
  if (dated.recordset[0]?.credit_received_at) await books.assertOpen(lodgeId, dated.recordset[0].credit_received_at);
  const tx = new sql.Transaction(pool);
  await tx.begin();
  try {
    const found = await new sql.Request(tx)
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('id', sql.BigInt, receiptId)
      .query('SELECT id, party_id, status FROM dbo.credit_receipts WITH (UPDLOCK) WHERE id = @id AND lodge_id = @lodgeId');
    if (!found.recordset.length) throw new ApiError('Receipt not found.', 404);
    if (found.recordset[0].status === 'VOID') throw new ApiError('This receipt is already void.', 409);
    const partyId = Number(found.recordset[0].party_id);

    await new sql.Request(tx).input('lodgeId', sql.BigInt, lodgeId).input('id', sql.BigInt, receiptId).query(`
      UPDATE e SET e.paid_amount = e.paid_amount - a.amount,
                   e.status = CASE WHEN e.paid_amount - a.amount <= 0 THEN 'OPEN' ELSE 'PARTIAL' END
      FROM dbo.credit_entries e JOIN dbo.credit_receipt_allocations a ON a.credit_entry_id = e.id
      WHERE a.receipt_id = @id AND e.lodge_id = @lodgeId AND e.status <> 'VOID'`);
    await new sql.Request(tx)
      .input('id', sql.BigInt, receiptId)
      .input('reason', sql.NVarChar, reason)
      .query("UPDATE dbo.credit_receipts SET status = 'VOID', void_reason = @reason, voided_at = SYSDATETIMEOFFSET() WHERE id = @id");
    await tx.commit();
    return getParty(lodgeId, partyId);
  } catch (err) {
    await tx.rollback();
    throw err;
  }
}

// ---- reports ---------------------------------------------------------------------------------

async function outstandingReport(lodgeId) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`
      SELECT p.id AS party_id, p.name, p.phone, e.amount - e.paid_amount AS balance,
             DATEDIFF(DAY, COALESCE(e.due_date, ${istDate('e.created_at')}), ${istDate('SYSDATETIMEOFFSET()')}) AS days_over
      FROM dbo.credit_entries e JOIN dbo.credit_parties p ON p.id = e.party_id
      WHERE e.lodge_id = @lodgeId AND e.status IN ('OPEN', 'PARTIAL')`);
  const byParty = new Map();
  const totals = { current: 0, d1_30: 0, d31_60: 0, d61_90: 0, d90plus: 0, total: 0 };
  for (const r of result.recordset) {
    const bucket = ageBucket(Number(r.days_over));
    const row =
      byParty.get(r.party_id) ||
      { partyId: Number(r.party_id), name: r.name, phone: r.phone, current: 0, d1_30: 0, d31_60: 0, d61_90: 0, d90plus: 0, total: 0 };
    const balance = Number(r.balance);
    row[bucket] = round2(row[bucket] + balance);
    row.total = round2(row.total + balance);
    totals[bucket] = round2(totals[bucket] + balance);
    totals.total = round2(totals.total + balance);
    byParty.set(r.party_id, row);
  }
  return { parties: [...byParty.values()].sort((a, b) => b.total - a.total), totals };
}

// Credit given and recovered in a period (default: this month, IST), so the day's cash can be
// reconciled against what was put on credit instead of collected.
async function periodSummary(lodgeId, from, to) {
  const pool = await getPool();
  const ymd = /^\d{4}-\d{2}-\d{2}$/;
  const now = new Date(Date.now() + 5.5 * 3600 * 1000).toISOString().slice(0, 10);
  const fromDate = ymd.test(from || '') ? from : `${now.slice(0, 7)}-01`;
  const toDate = ymd.test(to || '') ? to : now;
  const sales = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('f', sql.Date, fromDate)
    .input('t', sql.Date, toDate)
    .query(`SELECT source_type, SUM(amount) AS total FROM dbo.credit_entries
            WHERE lodge_id = @lodgeId AND status <> 'VOID' AND ${istDate('created_at')} BETWEEN @f AND @t GROUP BY source_type`);
  const recovered = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('f', sql.Date, fromDate)
    .input('t', sql.Date, toDate)
    .query(`SELECT method, SUM(amount) AS total FROM dbo.credit_receipts
            WHERE lodge_id = @lodgeId AND status = 'ACTIVE' AND ${istDate('received_at')} BETWEEN @f AND @t GROUP BY method`);
  const bySource = Object.fromEntries(sales.recordset.map((r) => [r.source_type, Number(r.total)]));
  const byMethod = Object.fromEntries(recovered.recordset.map((r) => [r.method, Number(r.total)]));
  const sum = (o) => round2(Object.values(o).reduce((a, b) => a + b, 0));
  return { from: fromDate, to: toDate, creditGiven: sum(bySource), bySource, recovered: sum(byMethod), byMethod };
}

// The credit register: every bill put on credit in the period (optionally one party or one kind of bill),
// what has been paid against it so far, and what is still open with its age; plus the payments received
// in the period. Credit given is not cash; payments received are.
async function creditRegister(lodgeId, { from, to, partyId, source } = {}) {
  const pool = await getPool();
  const ymd = /^\d{4}-\d{2}-\d{2}$/;
  const now = new Date(Date.now() + 5.5 * 3600 * 1000).toISOString().slice(0, 10);
  const fromDate = ymd.test(from || '') ? from : `${now.slice(0, 7)}-01`;
  const toDate = ymd.test(to || '') ? to : now;
  const rq = () =>
    pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('f', sql.Date, fromDate)
      .input('t', sql.Date, toDate)
      .input('partyId', sql.BigInt, partyId ? Number(partyId) : null)
      .input('source', sql.NVarChar, source || null);

  const entries = await rq().query(`
    SELECT e.id, e.party_id, p.name AS party_name, p.phone, e.source_type, e.amount, e.paid_amount,
           e.due_date, e.status, e.created_at,
           COALESCE(i.invoice_number, CONCAT('BAR-', e.bar_bill_id)) AS bill_number,
           DATEDIFF(DAY, COALESCE(e.due_date, ${istDate('e.created_at')}), ${istDate('SYSDATETIMEOFFSET()')}) AS days_over
    FROM dbo.credit_entries e
    JOIN dbo.credit_parties p ON p.id = e.party_id
    LEFT JOIN dbo.invoices i ON i.id = e.invoice_id
    WHERE e.lodge_id = @lodgeId AND e.status <> 'VOID'
      AND ${istDate('e.created_at')} BETWEEN @f AND @t
      AND (@partyId IS NULL OR e.party_id = @partyId) AND (@source IS NULL OR e.source_type = @source)
    ORDER BY e.created_at DESC`);

  const receipts = await rq().query(`
    SELECT r.id, r.party_id, p.name AS party_name, r.receipt_number, r.amount, r.method, r.reference, r.received_at
    FROM dbo.credit_receipts r JOIN dbo.credit_parties p ON p.id = r.party_id
    WHERE r.lodge_id = @lodgeId AND r.status = 'ACTIVE' AND ${istDate('r.received_at')} BETWEEN @f AND @t
      AND (@partyId IS NULL OR r.party_id = @partyId)
    ORDER BY r.received_at DESC`);

  const rows = entries.recordset.map((e) => {
    const balance = round2(Number(e.amount) - Number(e.paid_amount));
    return {
      id: Number(e.id),
      partyId: Number(e.party_id),
      party: e.party_name,
      phone: e.phone,
      sourceType: e.source_type,
      billNumber: String(e.bill_number),
      billDate: e.created_at,
      dueDate: e.due_date,
      amount: Number(e.amount),
      paidAmount: Number(e.paid_amount),
      outstanding: balance,
      status: e.status,
      age: balance > 0 ? ageBucket(Number(e.days_over)) : null,
    };
  });
  const sum = (list, key) => round2(list.reduce((a, r) => a + r[key], 0));
  const byParty = new Map();
  for (const r of rows) {
    const x = byParty.get(r.partyId) || { partyId: r.partyId, party: r.party, given: 0, paid: 0, outstanding: 0 };
    x.given = round2(x.given + r.amount);
    x.paid = round2(x.paid + r.paidAmount);
    x.outstanding = round2(x.outstanding + r.outstanding);
    byParty.set(r.partyId, x);
  }
  const receiptRows = receipts.recordset.map((r) => ({
    id: Number(r.id),
    partyId: Number(r.party_id),
    party: r.party_name,
    receiptNumber: r.receipt_number,
    amount: Number(r.amount),
    method: r.method,
    reference: r.reference,
    receivedAt: r.received_at,
  }));
  const byMethod = {};
  for (const r of receiptRows) byMethod[r.method] = round2((byMethod[r.method] ?? 0) + r.amount);
  return {
    from: fromDate,
    to: toDate,
    summary: {
      creditGiven: sum(rows, 'amount'),
      paidSoFar: sum(rows, 'paidAmount'),
      outstanding: sum(rows, 'outstanding'),
      receivedInPeriod: sum(receiptRows, 'amount'),
      receivedByMethod: byMethod,
    },
    byParty: [...byParty.values()].sort((a, b) => b.outstanding - a.outstanding),
    entries: rows,
    receipts: receiptRows,
  };
}

module.exports = {
  creditRegister,
  periodSummary,
  listParties,
  getParty,
  getPartyBrief,
  createParty,
  updateParty,
  applyCreditTx,
  voidEntryForBillTx,
  createReceipt,
  voidReceipt,
  outstandingReport,
};
