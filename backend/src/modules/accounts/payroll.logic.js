// Pure payroll rules: no database, so every rule here is unit-tested.

function round2(n) {
  return Math.round(n * 100) / 100;
}

// What the employee is actually handed for the month. An advance already
// given is taken out here, so over time advances + net payments = base + bonus
// - deductions, and the expenses book never counts the same rupee twice.
function netSalary({ baseSalary = 0, bonus = 0, deductions = 0, advanceRecovered = 0 }) {
  return round2(Number(baseSalary) + Number(bonus) - Number(deductions) - Number(advanceRecovered));
}

// Advances given minus what earlier salary entries already took back.
function advanceOutstanding(given, recoveredElsewhere) {
  return round2(Number(given) - Number(recoveredElsewhere));
}

// NOT_SET: nothing saved for the month yet. UNPAID / PART_PAID / PAID follow
// the linked expense's payments.
function entryStatus({ hasEntry, net, paid }) {
  if (!hasEntry) return 'NOT_SET';
  if (paid <= 0) return 'UNPAID';
  return paid + 0.005 >= net ? 'PAID' : 'PART_PAID';
}

// '2026-11' -> the first day of that month, and the last, as YYYY-MM-DD.
function monthBounds(month) {
  const [y, m] = month.split('-').map(Number);
  const last = new Date(Date.UTC(y, m, 0)).getUTCDate();
  const mm = String(m).padStart(2, '0');
  return { period: `${y}-${mm}-01`, end: `${y}-${mm}-${String(last).padStart(2, '0')}` };
}

const MONTH_NAMES = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
function monthLabel(month) {
  const [y, m] = month.split('-').map(Number);
  return `${MONTH_NAMES[m - 1]} ${y}`;
}

module.exports = { round2, netSalary, advanceOutstanding, entryStatus, monthBounds, monthLabel };
