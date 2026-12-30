const { z } = require('zod');
const { TEN_DIGITS, MOBILE_MESSAGE, normaliseMobile } = require('../bookings/bookings.schema');

const blankToUndefined = (v) => (typeof v === 'string' && v.trim() === '' ? undefined : v);
const optText = (max) => z.preprocess(blankToUndefined, z.string().trim().max(max).optional());

const phoneField = () =>
  z.preprocess(normaliseMobile, z.string({ error: 'Enter a phone number.' }).regex(TEN_DIGITS, MOBILE_MESSAGE));

// A customer on credit: name and phone, and optionally how many days they usually take to pay.
const partyFields = {
  name: z.string({ error: 'Enter the name.' }).trim().min(1, 'Enter the name.').max(150),
  phone: phoneField(),
  defaultCreditDays: z.coerce.number().int().min(0).max(365).optional().default(0),
  notes: optText(500),
};

const createPartySchema = z.object(partyFields);
const updatePartySchema = z.object({ ...partyFields, isActive: z.boolean().optional() });

// What a bill carries when part or all of it goes on credit: either an existing party, or the details
// of a new one to create in the same transaction as the bill.
const creditInputSchema = z
  .object({
    amount: z.coerce.number({ error: 'Enter the credit amount.' }).positive('Credit amount must be above zero.'),
    partyId: z.coerce.number().int().positive().optional(),
    party: createPartySchema.optional(),
    dueDate: z.preprocess(blankToUndefined, z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'Enter a valid due date.').optional()),
  })
  .refine((d) => d.partyId || d.party, { message: 'Choose who the credit is for.', path: ['partyId'] });

const METHODS = ['CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER'];

const receiptSchema = z.object({
  amount: z.coerce.number({ error: 'Enter the amount received.' }).positive('Amount must be above zero.'),
  method: z.enum(METHODS, { error: 'Choose how it was paid.' }),
  reference: optText(64),
  notes: optText(300),
  receivedAt: optText(40),
  allocations: z
    .array(z.object({ entryId: z.coerce.number().int().positive(), amount: z.coerce.number().positive() }))
    .optional(),
});

const voidReceiptSchema = z.object({
  reason: z.string({ error: 'Enter a reason.' }).trim().min(1, 'Enter a reason.').max(200),
});

module.exports = { createPartySchema, updatePartySchema, creditInputSchema, receiptSchema, voidReceiptSchema, METHODS };
