require('dotenv').config();
(async()=>{const pool=await require('../src/config/connection').getPool();
const base=JSON.parse(require('fs').readFileSync(__dirname+'/_demo-baseline.json','utf8')).maxes.invoices;
const r=await pool.request().batch(`
UPDATE pl SET method = i.balance_payment_method, amount = t.total, reference = i.balance_reference
FROM dbo.payment_lines pl
JOIN dbo.invoices i ON i.id = pl.invoice_id
JOIN (SELECT invoice_id, MIN(id) keep_id, SUM(amount) total FROM dbo.payment_lines WHERE lodge_id=10 AND invoice_id>${base} GROUP BY invoice_id HAVING COUNT(*)>1) t ON t.invoice_id = pl.invoice_id AND pl.id = t.keep_id;
DELETE pl FROM dbo.payment_lines pl
JOIN (SELECT invoice_id, MIN(id) keep_id FROM dbo.payment_lines WHERE lodge_id=10 AND invoice_id>${base} GROUP BY invoice_id HAVING COUNT(*)>1) t ON t.invoice_id=pl.invoice_id AND pl.id<>t.keep_id;
SELECT i.id, i.invoice_number, i.created_at, i.total_amount, COUNT(DISTINCT pl.method) m FROM dbo.invoices i JOIN dbo.payment_lines pl ON pl.invoice_id=i.id WHERE i.lodge_id=10 GROUP BY i.id,i.invoice_number,i.created_at,i.total_amount HAVING COUNT(DISTINCT pl.method)>1;`);
console.log('multi-method invoices left:', r.recordset);
process.exit(0)})().catch(e=>{console.error(e.message);process.exit(1)});
