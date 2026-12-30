// A date typed into the books: a real calendar day, not in the future (India).
const { z } = require('zod');

function isBookDate(value, today = new Date(Date.now() + 5.5 * 3600 * 1000).toISOString().slice(0, 10)) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const parsed = new Date(`${value}T00:00:00Z`);
  // The round trip refuses days that do not exist, like 31 April.
  return !Number.isNaN(parsed.getTime()) && parsed.toISOString().slice(0, 10) === value && value <= today;
}

const bookDate = (required) =>
  z.string().trim().min(1, required).refine((v) => isBookDate(v), 'Enter a real date that is not in the future.');

module.exports = { isBookDate, bookDate };
