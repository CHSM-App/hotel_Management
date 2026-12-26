// "Ledgers & accounts": a JSON document store for the standalone voucher book.
// The page recomputes every ledger from the vouchers, so the server only keeps
// and returns them. Own permission (ledgers.manage) and property add-on (hasLedgers).
const { Router } = require('express');
const { z } = require('zod');
const { authenticate, requirePermission } = require('../../middleware/authenticate');
const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');

const { importApp } = require('./importApp');
const { billDetail } = require('./billDetail');
const path = require('path');
const fs = require('fs');
const { UPLOAD_DIR: ID_DIR } = require('../../middleware/idProofUpload');
const { expenseBillUpload, UPLOAD_DIR } = require('../../middleware/expenseBillUpload');
const { todayIst } = require('../accounts/accounts.schema');

const router = Router();
const guard = [authenticate, requirePermission('ledgers.manage')];
const idSchema = z.string().min(1).max(40);
const wrap = (fn) => (req, res, next) => fn(req, res).catch(next);

async function put(lodgeId, kind, id, data) {
  const pool = await getPool();
  await pool.request()
    .input('l', sql.BigInt, lodgeId).input('k', sql.NVarChar(10), kind)
    .input('i', sql.NVarChar(40), id).input('d', sql.NVarChar(sql.MAX), JSON.stringify(data))
    .query(`MERGE dbo.ledger_docs AS t USING (SELECT @l AS l, @k AS k, @i AS i) AS s
            ON t.lodge_id = s.l AND t.kind = s.k AND t.doc_id = s.i
            WHEN MATCHED THEN UPDATE SET data = @d, updated_at = SYSDATETIMEOFFSET()
            WHEN NOT MATCHED THEN INSERT (lodge_id, kind, doc_id, data) VALUES (@l, @k, @i, @d);`);
}

router.get('/bill/:type/:id', ...guard, wrap(async (req, res) => {
  res.json(await billDetail(req.user.lodgeId, String(req.params.type).toUpperCase(), Number(req.params.id), ['ROOM', 'RESTAURANT', 'EVENT', 'OTHER', 'BAR'].find((x) => x === String(req.query.stream).toUpperCase())));
}));

// Purchase-bill photo/PDF for an expense. The voucher keeps only the file name.
router.post('/bill-file', ...guard, expenseBillUpload, wrap(async (req, res) => {
  if (!req.file) throw new ApiError('Choose a bill photo or PDF.', 400);
  res.json({ file: req.file.filename });
}));

// Served only to a signed-in user of the lodge whose voucher references the file.
router.get('/bill-file/:name', ...guard, wrap(async (req, res) => {
  const name = String(req.params.name);
  if (!/^[0-9a-f-]{36}\.(jpg|png|webp|pdf)$/.test(name)) throw new ApiError('Bill not found.', 404);
  const pool = await getPool();
  const { recordset } = await pool.request().input('l', sql.BigInt, req.user.lodgeId).input('n', sql.NVarChar(80), `%"billFile":"${name}"%`)
    .query("SELECT 1 AS ok FROM dbo.ledger_docs WHERE lodge_id = @l AND kind = 'voucher' AND data LIKE @n");
  if (!recordset.length) throw new ApiError('Bill not found.', 404);
  res.sendFile(path.join(UPLOAD_DIR, name));
}));

// Contact and profile details for the customer ledger. The vouchers only carry a name, so the page
// matches these by name (customer profile first, then credit party, then the latest booking phone).
// The ID document on the customer's profile, else the latest one from a booking made with the same phone.
const ID_DOC = `COALESCE(NULLIF(c.id_proof_document, ''), (SELECT TOP 1 b.id_proof_document FROM dbo.bookings b
  WHERE b.lodge_id = c.lodge_id AND b.guest_phone = c.phone AND b.id_proof_document IS NOT NULL ORDER BY b.id DESC))`;
router.get('/customers', ...guard, wrap(async (req, res) => {
  const pool = await getPool();
  const q = (text) => pool.request().input('l', sql.BigInt, req.user.lodgeId).query(text);
  const [cust, parties, books] = await Promise.all([
    q(`SELECT c.id, c.name, c.phone, c.email, c.id_proof_type, c.id_proof_number, c.date_of_birth, c.notes, c.tags, c.total_stays, c.last_stay_date, c.total_events,
              CASE WHEN ${ID_DOC} IS NULL THEN 0 ELSE 1 END AS has_doc
       FROM dbo.customers c WHERE c.lodge_id = @l`),
    q('SELECT name, phone, default_credit_days, notes FROM dbo.credit_parties WHERE lodge_id = @l AND is_active = 1'),
    q('SELECT guest_name, MAX(guest_phone) AS phone FROM dbo.bookings WHERE lodge_id = @l GROUP BY guest_name'),
  ]);
  const key = (n) => String(n || '').trim().toLowerCase();
  const by = new Map();
  const get = (name) => { const k = key(name); if (!by.has(k)) by.set(k, { name: String(name).trim() }); return by.get(k); };
  const day = (d) => (d ? new Date(d).toISOString().slice(0, 10) : '');
  for (const b of books.recordset) if (b.guest_name) Object.assign(get(b.guest_name), { phone: b.phone || '' });
  for (const p of parties.recordset) Object.assign(get(p.name), { phone: p.phone || '', creditDays: p.default_credit_days, partyNotes: p.notes || '' });
  for (const c of cust.recordset) {
    Object.assign(get(c.name), {
      phone: c.phone || '', email: c.email || '', id: Number(c.id), idType: c.id_proof_type || '', idNo: c.id_proof_number || '', hasDoc: !!c.has_doc, dob: day(c.date_of_birth),
      notes: c.notes || '', tags: c.tags || '', stays: c.total_stays, lastStay: day(c.last_stay_date), events: c.total_events,
    });
  }
  res.json({ customers: [...by.values()] });
}));

// The ID document (photo or PDF) of a customer, to the signed-in user of the same lodge only.
router.get('/customers/:id/id-proof', ...guard, wrap(async (req, res) => {
  const id = Number(req.params.id);
  if (!Number.isInteger(id) || id < 1) throw new ApiError('Document not found.', 404);
  const pool = await getPool();
  const { recordset } = await pool.request().input('l', sql.BigInt, req.user.lodgeId).input('i', sql.BigInt, id)
    .query(`SELECT ${ID_DOC} AS doc FROM dbo.customers c WHERE c.lodge_id = @l AND c.id = @i`);
  const doc = recordset[0]?.doc;
  if (!doc) throw new ApiError('No ID document on file for this customer.', 404);
  const file = path.join(ID_DIR, path.basename(doc));
  if (!fs.existsSync(file)) throw new ApiError('The ID document file is missing.', 404);
  res.setHeader('Cross-Origin-Resource-Policy', 'cross-origin');
  res.sendFile(file);
}));

router.get('/state', ...guard, wrap(async (req, res) => {
  const pool = await getPool();
  const { recordset } = await pool.request().input('l', sql.BigInt, req.user.lodgeId)
    .query('SELECT kind, doc_id, data FROM dbo.ledger_docs WHERE lodge_id = @l');
  const out = { vouchers: [], config: null };
  for (const r of recordset) {
    const d = JSON.parse(r.data);
    if (r.kind === 'voucher') out.vouchers.push({ ...d, id: r.doc_id });
    else out.config = d;
  }
  res.json(out);
}));

router.put('/vouchers/:id', ...guard, wrap(async (req, res) => {
  const id = idSchema.safeParse(req.params.id);
  if (!id.success || typeof req.body !== 'object' || !req.body) throw new ApiError('Invalid voucher.', 400);
  if (req.body.type === 'expense' && String(req.body.date) > todayIst()) throw new ApiError('An expense can’t be dated in the future.', 400);
  // Stamp the signed-in user on first save only; later edits and cancellations keep the original author.
  // The browser can't set these: whatever it sends is overwritten.
  const pool = await getPool();
  const { recordset } = await pool.request().input('l', sql.BigInt, req.user.lodgeId).input('i', sql.NVarChar(40), id.data)
    .query(`SELECT d.data, u.name FROM dbo.users u LEFT JOIN dbo.ledger_docs d
            ON d.lodge_id = @l AND d.kind = 'voucher' AND d.doc_id = @i WHERE u.id = ${Number(req.user.sub) || 0}`);
  const prev = recordset[0]?.data ? JSON.parse(recordset[0].data) : null;
  const who = recordset[0]?.name ?? '';
  // Audit trail: built here from what changed, never taken from the browser.
  const history = [...(prev?.history || [])];
  const stamp = (action, reason) => history.push({ at: new Date().toISOString(), action, by: who, byId: req.user.sub, ...(reason ? { reason: String(reason).slice(0, 200) } : {}) });
  if (!prev) stamp('Entered');
  else if (prev.status !== req.body.status) stamp(req.body.status === 'cancelled' ? 'Cancelled' : 'Restored', req.body.cancelReason);
  const body = { ...req.body, history, enteredById: prev?.enteredById ?? req.user.sub, enteredByName: prev?.enteredByName ?? who };
  await put(req.user.lodgeId, 'voucher', id.data, body);
  res.json({ ok: true });
}));

router.delete('/vouchers/:id', ...guard, wrap(async (req, res) => {
  const pool = await getPool();
  await pool.request().input('l', sql.BigInt, req.user.lodgeId).input('i', sql.NVarChar(40), req.params.id.slice(0, 40))
    .query("DELETE FROM dbo.ledger_docs WHERE lodge_id = @l AND kind = 'voucher' AND doc_id = @i");
  res.json({ ok: true });
}));

const supInfo = z.object({ contact: z.string().max(80), phone: z.string().max(20), email: z.string().max(120), speciality: z.string().max(80), gstin: z.string().max(15) }).partial();
router.put('/config', ...guard, wrap(async (req, res) => {
  const c = z.object({ counters: z.array(z.string()).min(1), banks: z.array(z.string()).min(1), suppliers: z.array(z.string().max(120)).max(500).optional(), supInfo: z.record(z.string().max(120), supInfo).refine((o) => Object.keys(o).length <= 500).optional(), filed: z.record(z.string().max(7), z.string().max(10)).refine((o) => Object.keys(o).length <= 240).optional() }).safeParse(req.body);
  if (!c.success) throw new ApiError('Invalid setup.', 400);
  await put(req.user.lodgeId, 'config', 'main', c.data);
  res.json({ ok: true });
}));

// Pull the property's real records for a date range (a year at most) into the book.
router.post('/import', ...guard, wrap(async (req, res) => {
  const iso = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
  const b = z.object({ from: iso, to: iso }).safeParse(req.body);
  if (!b.success) throw new ApiError('Choose a date range.', 400);
  res.json(await importApp(req.user.lodgeId, { from: b.data.from, to: b.data.to > todayIst() ? todayIst() : b.data.to }));
}));

module.exports = router;
