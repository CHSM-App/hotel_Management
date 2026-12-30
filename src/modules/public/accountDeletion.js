const crypto = require('crypto');
const { z } = require('zod');
const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');

const schema = z.object({
  name: z.string().trim().min(1, 'Enter your full name.').max(120),
  phone: z.string().trim().regex(/^[0-9+\-\s()]{7,20}$/, 'Enter the registered phone number.'),
  email: z.string().trim().email('Enter a valid email.').max(200).optional().or(z.literal('')),
  reason: z.string().trim().max(1000).optional().default(''),
  confirm: z.boolean().refine((v) => v, 'Please confirm you understand.'),
  website: z.string().optional(), // honeypot
});

const ALPHABET = 'ABCDEFGHJKMNPQRSTVWXYZ23456789';
const makeCode = () =>
  'DEL-' + Array.from(crypto.randomBytes(6), (b) => ALPHABET[b % ALPHABET.length]).join('');

// POST /public/account-deletion — stores the request for support to verify and action.
async function submitAccountDeletionHandler(req, res, next) {
  try {
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) throw new ApiError(parsed.error.issues[0].message, 400);
    const d = parsed.data;
    // Honeypot filled: pretend success, store nothing.
    if (d.website) return res.status(201).json({ referenceCode: makeCode() });

    const pool = await getPool();
    for (let attempt = 0; attempt < 3; attempt += 1) {
      const referenceCode = makeCode();
      try {
        await pool
          .request()
          .input('code', sql.NVarChar, referenceCode)
          .input('name', sql.NVarChar, d.name)
          .input('phone', sql.NVarChar, d.phone)
          .input('email', sql.NVarChar, d.email || null)
          .input('reason', sql.NVarChar, d.reason || null)
          .query(`INSERT INTO dbo.account_deletion_requests (reference_code, name, phone, email, reason)
                  VALUES (@code, @name, @phone, @email, @reason)`);
        return res.status(201).json({ referenceCode });
      } catch (err) {
        if ((err.number === 2601 || err.number === 2627) && attempt < 2) continue;
        throw err;
      }
    }
    throw new ApiError('Could not save your request. Please try again.', 500);
  } catch (err) {
    next(err);
  }
}

module.exports = { submitAccountDeletionHandler };
