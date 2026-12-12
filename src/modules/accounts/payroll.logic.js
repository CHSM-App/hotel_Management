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

// The month's base pay for someone who joined or left inside it: calendar days
// on payroll over days in the month. It is only the default; the desk can change it.
function proratedSalary(monthly, { period, end, joiningDate = null, leftDate = null, rejoinedDate = null }) {
  const daysInMonth = Number(end.slice(8, 10));
  let days = 0;
  for (let n = 1; n <= daysInMonth; n += 1) {
    const date = `${period.slice(0, 8)}${String(n).padStart(2, '0')}`;
    const notYet = joiningDate && date < joiningDate;
    // Away: after the leaving day, until the day they came back (if they did).
    const away = leftDate && date > leftDate && !(rejoinedDate && date >= rejoinedDate);
    if (!notYet && !away) days += 1;
  }
  return { salary: days === daysInMonth ? Number(monthly) : round2((Number(monthly) * days) / daysInMonth), days, daysInMonth };
}

// The monthly salary in force for a month. `history` lists earlier rates as
// { before: 'YYYY-MM-01', salary }: that salary applied to months before that.
function salaryFor(period, current, history = []) {
  const older = [...history].sort((a, b) => a.before.localeCompare(b.before)).find((h) => period < h.before);
  return older ? Number(older.salary) : Number(current);
}

// What can be cut from a month's salary: only advances given by the end of that
// month, and never more than is still unrecovered across all months.
function advanceAvailable({ givenByMonthEnd, givenEver, recoveredEarlier, recoveredOtherMonths }) {
  return round2(
    Math.max(0, Math.min(Number(givenByMonthEnd) - Number(recoveredEarlier), Number(givenEver) - Number(recoveredOtherMonths)))
  );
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

module.exports = { round2, netSalary, salaryFor, proratedSalary, advanceAvailable, advanceOutstanding, entryStatus, monthBounds, monthLabel };
