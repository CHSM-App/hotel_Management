const { z } = require('zod');
const { MODES } = require('./accounts.logic');
const { todayIst } = require('./accounts.schema');

const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'Use a date like 2026-03-31.');
const blankToUndefined = (v) => (v === '' || v === null ? undefined : v);
const money = (label) => z.coerce.number({ invalid_type_error: `Enter ${label}.` }).min(0, `${label} cannot be negative.`).max(99999999);
const optionalText = (max) => z.preprocess(blankToUndefined, z.string().trim().max(max).optional());

const monthQuery = z.object({
  month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/, 'Choose a month like 2026-11.'),
});

const employeeFields = {
  name: z.string().trim().min(1, 'Enter the employee name.').max(150),
  designation: optionalText(80),
  phone: z.preprocess(blankToUndefined, z.string().trim().regex(/^[0-9+\- ]{7,20}$/, 'Enter a valid phone number.').optional()),
  monthlySalary: money('the monthly salary'),
  joiningDate: z.preprocess(blankToUndefined, isoDate.optional()),
  notes: optionalText(300),
};

const createEmployeeSchema = z.object({
  ...employeeFields,
  userId: z.preprocess(blankToUndefined, z.coerce.number().int().positive().optional()),
});

const updateEmployeeSchema = z.object({
  ...Object.fromEntries(Object.entries(employeeFields).map(([k, v]) => [k, v.optional()])),
  leftDate: z.preprocess(blankToUndefined, isoDate.refine((d) => d <= todayIst(), 'The leaving date cannot be in the future.').optional()),
  rejoinDate: z.preprocess(blankToUndefined, isoDate.refine((d) => d <= todayIst(), 'The rejoining date cannot be in the future.').optional()),
  isActive: z.preprocess((v) => (v === undefined ? undefined : v === true || v === 'true'), z.boolean().optional()),
});

const entrySchema = z.object({
  baseSalary: money('the base salary').optional(),
  bonus: money('the bonus').optional().default(0),
  deductions: money('the deductions').optional().default(0),
  advanceRecovered: money('the advance recovered').optional().default(0),
  notes: optionalText(300),
});

const paySchema = z.object({
  amount: z.preprocess(blankToUndefined, z.coerce.number().positive('Enter an amount above zero.').max(99999999).optional()),
  paymentMethod: z.enum(MODES, { errorMap: () => ({ message: 'Choose how it was paid.' }) }),
  paidDate: isoDate.refine((d) => d <= todayIst(), 'A payment cannot be dated in the future.'),
  referenceNumber: optionalText(80),
});

const advanceSchema = z.object({
  employeeId: z.coerce.number().int().positive('Choose the employee.'),
  amount: z.coerce.number().positive('Enter an amount above zero.').max(99999999),
  advanceDate: isoDate.refine((d) => d <= todayIst(), 'An advance cannot be dated in the future.'),
  paymentMethod: z.enum(MODES, { errorMap: () => ({ message: 'Choose how it was paid.' }) }),
  referenceNumber: optionalText(80),
  reason: optionalText(200),
});

const settleSchema = z
  .object({
    kind: z.enum(['REPAID', 'WRITE_OFF']),
    date: isoDate.refine((d) => d <= todayIst(), 'This cannot be dated in the future.'),
    paymentMethod: z.preprocess(blankToUndefined, z.enum(MODES).optional()),
  })
  .refine((v) => v.kind !== 'REPAID' || v.paymentMethod, { message: 'Choose how it was repaid.', path: ['paymentMethod'] });

module.exports = { settleSchema, monthQuery, createEmployeeSchema, updateEmployeeSchema, entrySchema, paySchema, advanceSchema };
