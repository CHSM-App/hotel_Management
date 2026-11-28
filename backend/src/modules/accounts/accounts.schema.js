const { z } = require('zod');
const { MODES, SALE_CATEGORIES } = require('./accounts.logic');

const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'Use a date like 2026-03-31.');

// Today in IST, as YYYY-MM-DD, for the "no future dates" rule.
function todayIst() {
  return new Date(Date.now() + 5.5 * 60 * 60 * 1000).toISOString().slice(0, 10);
}

const blankToUndefined = (v) => (v === '' || v === null ? undefined : v);

const rangeQuery = z.object({
  from: z.preprocess(blankToUndefined, isoDate.optional()),
  to: z.preprocess(blankToUndefined, isoDate.optional()),
  q: z.preprocess(blankToUndefined, z.string().trim().max(80).optional()),
  category: z.preprocess(blankToUndefined, z.string().trim().max(60).optional()),
  mode: z.preprocess(blankToUndefined, z.enum([...MODES, 'UNRECORDED']).optional()),
  direction: z.preprocess(blankToUndefined, z.enum(['IN', 'OUT']).optional()),
  source: z.preprocess(blankToUndefined, z.string().trim().max(40).optional()),
  status: z.preprocess(blankToUndefined, z.enum(['PAID', 'PARTIAL', 'PENDING']).optional()),
  categoryId: z.preprocess(blankToUndefined, z.coerce.number().int().positive().optional()),
  includeCancelled: z.preprocess((v) => v === 'true' || v === true, z.boolean()),
});

const voucherFields = {
  date: isoDate.refine((d) => d <= todayIst(), 'A voucher cannot be dated in the future.'),
  category: z.string().trim().min(1, 'Choose a category.').max(40),
  partyName: z.string().trim().max(150).optional().default(''),
  description: z.string().trim().max(300).optional().default(''),
  amount: z.coerce.number().positive('Enter an amount above zero.').max(99999999),
  taxAmount: z.preprocess(blankToUndefined, z.coerce.number().min(0).optional()),
  paymentMethod: z.preprocess(blankToUndefined, z.enum(MODES).optional()),
  referenceNumber: z.string().trim().max(80).optional().default(''),
};

function checkVoucher(v, ctx) {
  if (v.type === 'SALE' && !SALE_CATEGORIES.includes(v.category)) {
    ctx.addIssue({ code: 'custom', path: ['category'], message: 'Choose Room, Event, Restaurant, Bar or Other.' });
  }
  // Only a sale may be left on credit; money in or out needs a mode.
  if (v.type !== 'SALE' && !v.paymentMethod) {
    ctx.addIssue({ code: 'custom', path: ['paymentMethod'], message: 'Choose how it was paid.' });
  }
  if (v.type !== 'SALE' && v.taxAmount != null) {
    ctx.addIssue({ code: 'custom', path: ['taxAmount'], message: 'Tax applies to sales only.' });
  }
  if (v.taxAmount != null && v.taxAmount > v.amount) {
    ctx.addIssue({ code: 'custom', path: ['taxAmount'], message: 'Tax cannot exceed the amount.' });
  }
}

const createVoucherSchema = z
  .object({ type: z.enum(['SALE', 'RECEIPT', 'PAYMENT']), ...voucherFields })
  .superRefine(checkVoucher);

const updateVoucherSchema = createVoucherSchema;

const cancelVoucherSchema = z.object({
  reason: z.string().trim().min(1, 'Say why this voucher is cancelled.').max(200),
});

module.exports = { rangeQuery, createVoucherSchema, updateVoucherSchema, cancelVoucherSchema, todayIst };
