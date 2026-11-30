const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const expensesService = require('../expenses/expenses.service');
const { toIsoDate } = require('./accounts.logic');
const logic = require('./payroll.logic');
const books = require('./books');
const { todayIst } = require('./accounts.schema');

// Staff salaries. Employees, a monthly salary sheet and advances live in their
// own tables; money only ever moves through ordinary expenses (category
// "Staff Salaries"), so the Expenses page, Money Out and Profit & Loss count a
// salary or an advance once. See migration 186.

const num = (v) => Number(v ?? 0);

function mapEmployee(row) {
  return {
    id: Number(row.id),
    userId: row.user_id == null ? null : Number(row.user_id),
    name: row.name,
    designation: row.designation ?? '',
    phone: row.phone ?? '',
    monthlySalary: num(row.monthly_salary),
    joiningDate: toIsoDate(row.joining_date),
    leftDate: toIsoDate(row.left_date ?? null),
    rejoinedDate: toIsoDate(row.rejoined_date ?? null),
    isActive: !!row.is_active,
    notes: row.notes ?? '',
  };
}

async function getEmployeeRow(pool, lodgeId, id) {
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, id)
    .query('SELECT * FROM dbo.acc_employees WHERE lodge_id = @lodgeId AND id = @id');
  if (result.recordset.length === 0) throw new ApiError('Employee not found.', 404);
  return result.recordset[0];
}

// ---------------------------------------------------------------------------
// Employees
// ---------------------------------------------------------------------------

async function listEmployees(lodgeId) {
  const pool = await getPool();
  const req = () => pool.request().input('lodgeId', sql.BigInt, lodgeId);
  const [employees, suggestions] = await Promise.all([
    req().query('SELECT * FROM dbo.acc_employees WHERE lodge_id = @lodgeId ORDER BY is_active DESC, name ASC'),
    // People who log in but are not on payroll yet: one tap adds them.
    req().query(`
      SELECT u.id, u.name, u.phone, u.role
      FROM dbo.users u
      WHERE u.lodge_id = @lodgeId AND u.is_active = 1 AND u.role <> 'SUPERADMIN'
        AND NOT EXISTS (SELECT 1 FROM dbo.acc_employees e WHERE e.lodge_id = @lodgeId AND e.user_id = u.id)
      ORDER BY u.name ASC
    `),
  ]);
  return {
    employees: employees.recordset.map(mapEmployee),
    suggestions: suggestions.recordset.map((u) => ({
      userId: Number(u.id),
      name: u.name,
      phone: u.phone ?? '',
      role: u.role,
    })),
  };
}

async function createEmployee(lodgeId, input) {
  const pool = await getPool();
  if (input.userId) {
    const user = await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('userId', sql.BigInt, input.userId)
      .query('SELECT id FROM dbo.users WHERE lodge_id = @lodgeId AND id = @userId');
    if (user.recordset.length === 0) throw new ApiError('That login does not belong to this property.', 400, 'userId');
    const taken = await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('userId', sql.BigInt, input.userId)
      .query('SELECT id FROM dbo.acc_employees WHERE lodge_id = @lodgeId AND user_id = @userId');
    if (taken.recordset.length > 0) throw new ApiError('This person is already on payroll.', 409, 'userId');
  }
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('userId', sql.BigInt, input.userId ?? null)
    .input('name', sql.NVarChar, input.name)
    .input('designation', sql.NVarChar, input.designation ?? null)
    .input('phone', sql.NVarChar, input.phone ?? null)
    .input('salary', sql.Decimal(12, 2), input.monthlySalary)
    .input('joiningDate', sql.Date, input.joiningDate ?? null)
    .input('notes', sql.NVarChar, input.notes ?? null)
    .query(`
      INSERT INTO dbo.acc_employees (lodge_id, user_id, name, designation, phone, monthly_salary, joining_date, notes)
      OUTPUT inserted.*
      VALUES (@lodgeId, @userId, @name, @designation, @phone, @salary, @joiningDate, @notes)
    `);
  return mapEmployee(result.recordset[0]);
}

const EMPLOYEE_COLUMNS = {
  name: ['name', sql.NVarChar],
  designation: ['designation', sql.NVarChar],
  phone: ['phone', sql.NVarChar],
  monthlySalary: ['monthly_salary', sql.Decimal(12, 2)],
  joiningDate: ['joining_date', sql.Date],
  notes: ['notes', sql.NVarChar],
  isActive: ['is_active', sql.Bit],
};

async function updateEmployee(lodgeId, id, input) {
  const pool = await getPool();
  const current = await getEmployeeRow(pool, lodgeId, id);
  const sets = [];
  const req = pool.request().input('lodgeId', sql.BigInt, lodgeId).input('id', sql.BigInt, id);
  // A new salary applies from this month; earlier months keep the old rate.
  if (input.monthlySalary !== undefined && Number(input.monthlySalary) !== num(current.monthly_salary)) {
    const before = `${todayIst().slice(0, 7)}-01`;
    const history = JSON.parse(current.salary_history || '[]');
    if (!history.some((h) => h.before === before)) history.push({ before, salary: num(current.monthly_salary) });
    sets.push('salary_history = @salaryHistory');
    req.input('salaryHistory', sql.NVarChar(sql.MAX), JSON.stringify(history));
  }
  for (const [key, [column, type]] of Object.entries(EMPLOYEE_COLUMNS)) {
    if (input[key] === undefined) continue;
    sets.push(`${column} = @${key}`);
    req.input(key, type, input[key]);
  }
  if (sets.length === 0) return mapEmployee(await getEmployeeRow(pool, lodgeId, id));
  // Marking someone as left records the day; bringing them back clears it.
  // The leaving day is kept when someone comes back, so the months away are not paid.
  if (input.isActive === false && current.is_active !== false && current.is_active !== 0) {
    sets.push('left_date = @leftDate', 'rejoined_date = NULL');
    req.input('leftDate', sql.Date, input.leftDate ?? todayIst());
  }
  if (input.isActive === true && !current.is_active) {
    sets.push('rejoined_date = @rejoinedDate');
    req.input('rejoinedDate', sql.Date, input.rejoinDate ?? todayIst());
  }
  const result = await req.query(`
    UPDATE dbo.acc_employees SET ${sets.join(', ')}, updated_at = SYSDATETIMEOFFSET()
    OUTPUT inserted.*
    WHERE lodge_id = @lodgeId AND id = @id
  `);
  return mapEmployee(result.recordset[0]);
}

// ---------------------------------------------------------------------------
// Monthly sheet
// ---------------------------------------------------------------------------

// Advances given to each employee, and what earlier months' entries already
// took back (this month's own entry is left out so it can be re-edited).
async function advancePositions(pool, lodgeId, period) {
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('period', sql.Date, period)
    .query(`
      SELECT e.id AS employee_id,
             ISNULL((SELECT SUM(a.amount - a.settled_amount) FROM dbo.acc_salary_advances a
                     WHERE a.employee_id = e.id AND a.advance_date <= EOMONTH(@period)), 0) AS given_by_end,
             ISNULL((SELECT SUM(a.amount - a.settled_amount) FROM dbo.acc_salary_advances a WHERE a.employee_id = e.id), 0) AS given,
             ISNULL((SELECT SUM(s.advance_recovered) FROM dbo.acc_salary_entries s
                     WHERE s.employee_id = e.id AND s.period < @period), 0) AS recovered_earlier,
             ISNULL((SELECT SUM(s.advance_recovered) FROM dbo.acc_salary_entries s
                     WHERE s.employee_id = e.id AND s.period <> @period), 0) AS recovered
      FROM dbo.acc_employees e WHERE e.lodge_id = @lodgeId
    `);
  return new Map(
    result.recordset.map((r) => [
      Number(r.employee_id),
      logic.advanceAvailable({
        givenByMonthEnd: r.given_by_end,
        givenEver: r.given,
        recoveredEarlier: r.recovered_earlier,
        recoveredOtherMonths: r.recovered,
      }),
    ])
  );
}

// An employee's default base pay for one month.
function defaultBase(employee, period, end) {
  const rate = logic.salaryFor(period, num(employee.monthly_salary), JSON.parse(employee.salary_history || '[]'));
  return logic.proratedSalary(rate, {
    period,
    end,
    joiningDate: toIsoDate(employee.joining_date),
    leftDate: toIsoDate(employee.left_date ?? null),
    rejoinedDate: toIsoDate(employee.rejoined_date ?? null),
  });
}

async function salarySheet(lodgeId, month) {
  const pool = await getPool();
  const { period, end } = logic.monthBounds(month);
  const req = () => pool.request().input('lodgeId', sql.BigInt, lodgeId).input('period', sql.Date, period).input('end', sql.Date, end);

  const [people, entries, outstanding] = await Promise.all([
    req().query(`
      SELECT e.* FROM dbo.acc_employees e
      WHERE e.lodge_id = @lodgeId
        AND (((e.is_active = 1 OR e.left_date >= @period) AND (e.joining_date IS NULL OR e.joining_date <= @end))
             OR EXISTS (SELECT 1 FROM dbo.acc_salary_entries s WHERE s.employee_id = e.id AND s.period = @period))
      ORDER BY e.name ASC
    `),
    req().query(`
      SELECT s.*, x.id AS expense_id, ISNULL(x.amount_paid, 0) AS paid
      FROM dbo.acc_salary_entries s
      LEFT JOIN dbo.expenses x ON x.salary_entry_id = s.id
      WHERE s.lodge_id = @lodgeId AND s.period = @period
    `),
    advancePositions(pool, lodgeId, period),
  ]);
  const entryOf = new Map(entries.recordset.map((s) => [Number(s.employee_id), s]));

  const rows = people.recordset
    // A month spent entirely away has nothing to pay unless it was saved.
    .filter((p) => entryOf.has(Number(p.id)) || defaultBase(p, period, end).days > 0)
    .map((p) => {
    const e = entryOf.get(Number(p.id));
    const share = defaultBase(p, period, end);
    const base = e ? num(e.base_salary) : share.salary;
    const bonus = e ? num(e.bonus) : 0;
    const deductions = e ? num(e.deductions) : 0;
    const advanceRecovered = e ? num(e.advance_recovered) : 0;
    const net = e ? num(e.net_amount) : logic.netSalary({ baseSalary: base });
    const paid = e ? num(e.paid) : 0;
    return {
      employeeId: Number(p.id),
      name: p.name,
      designation: p.designation ?? '',
      isActive: !!p.is_active,
      entryId: e ? Number(e.id) : null,
      baseSalary: base,
      // Set only for a part month with nothing saved yet.
      proratedDays: !e && share.days < share.daysInMonth ? share.days : null,
      daysInMonth: share.daysInMonth,
      bonus,
      deductions,
      advanceRecovered,
      net,
      paid,
      remaining: logic.round2(Math.max(net - paid, 0)),
      advanceOutstanding: outstanding.get(Number(p.id)) ?? 0,
      status: logic.entryStatus({ hasEntry: !!e, net, paid }),
      expenseId: e?.expense_id == null ? null : Number(e.expense_id),
      notes: e?.notes ?? '',
    };
  });
  const payable = logic.round2(rows.reduce((t, r) => t + r.net, 0));
  const paid = logic.round2(rows.reduce((t, r) => t + r.paid, 0));
  return { month, rows, totals: { count: rows.length, payable, paid, pending: logic.round2(payable - paid) } };
}

async function entryFor(pool, lodgeId, employeeId, period) {
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('employeeId', sql.BigInt, employeeId)
    .input('period', sql.Date, period)
    .query(`
      SELECT s.*, x.id AS expense_id
      FROM dbo.acc_salary_entries s
      LEFT JOIN dbo.expenses x ON x.salary_entry_id = s.id
      WHERE s.lodge_id = @lodgeId AND s.employee_id = @employeeId AND s.period = @period
    `);
  return result.recordset[0] ?? null;
}

async function saveEntry(lodgeId, employeeId, month, input) {
  const pool = await getPool();
  const employee = await getEmployeeRow(pool, lodgeId, employeeId);
  const { period, end } = logic.monthBounds(month);
  await books.assertOpen(lodgeId, end);
  const existing = await entryFor(pool, lodgeId, employeeId, period);
  if (existing?.expense_id) {
    throw new ApiError('This salary is already in Expenses. To change it, delete that expense first, then edit it here.', 409);
  }

  const baseSalary = input.baseSalary ?? (existing ? num(existing.base_salary) : defaultBase(employee, period, end).salary);
  const outstanding = (await advancePositions(pool, lodgeId, period)).get(Number(employeeId)) ?? 0;
  if (input.advanceRecovered > outstanding + 0.005) {
    throw new ApiError(
      `Only ₹${outstanding.toFixed(2)} of advance is outstanding for ${employee.name}.`,
      400,
      'advanceRecovered'
    );
  }
  const net = logic.netSalary({ baseSalary, bonus: input.bonus, deductions: input.deductions, advanceRecovered: input.advanceRecovered });
  if (net < 0) throw new ApiError('Deductions and advance recovered are more than the salary.', 400, 'deductions');

  const req = pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('employeeId', sql.BigInt, employeeId)
    .input('period', sql.Date, period)
    .input('base', sql.Decimal(12, 2), baseSalary)
    .input('bonus', sql.Decimal(12, 2), input.bonus)
    .input('deductions', sql.Decimal(12, 2), input.deductions)
    .input('recovered', sql.Decimal(12, 2), input.advanceRecovered)
    .input('net', sql.Decimal(12, 2), net)
    .input('notes', sql.NVarChar, input.notes ?? null);
  const result = existing
    ? await req.input('id', sql.BigInt, existing.id).query(`
        UPDATE dbo.acc_salary_entries
        SET base_salary = @base, bonus = @bonus, deductions = @deductions, advance_recovered = @recovered,
            net_amount = @net, notes = @notes, updated_at = SYSDATETIMEOFFSET()
        OUTPUT inserted.id
        WHERE id = @id AND lodge_id = @lodgeId
      `)
    : await req.query(`
        INSERT INTO dbo.acc_salary_entries
          (lodge_id, employee_id, period, base_salary, bonus, deductions, advance_recovered, net_amount, notes)
        OUTPUT inserted.id
        VALUES (@lodgeId, @employeeId, @period, @base, @bonus, @deductions, @recovered, @net, @notes)
      `);
  return { entryId: Number(result.recordset[0].id), net };
}

// First payment books the salary as an expense for the net amount; later
// payments (a part-payment, then the rest) are added to that same expense.
async function payEntry(lodgeId, entryId, input, userId) {
  const pool = await getPool();
  const found = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('entryId', sql.BigInt, entryId)
    .query(`
      SELECT s.id, s.period, s.net_amount, e.name, x.id AS expense_id, ISNULL(x.amount_paid, 0) AS paid
      FROM dbo.acc_salary_entries s
      JOIN dbo.acc_employees e ON e.id = s.employee_id
      LEFT JOIN dbo.expenses x ON x.salary_entry_id = s.id
      WHERE s.lodge_id = @lodgeId AND s.id = @entryId
    `);
  if (found.recordset.length === 0) throw new ApiError('Salary entry not found.', 404);
  const entry = found.recordset[0];
  const net = num(entry.net_amount);
  if (net <= 0) throw new ApiError('There is nothing to pay for this month.', 400);
  const remaining = logic.round2(net - num(entry.paid));
  if (remaining <= 0) throw new ApiError('This salary is already paid.', 409);
  const amount = input.amount ?? remaining;
  if (amount > remaining + 0.005) {
    throw new ApiError(`That is more than the ₹${remaining.toFixed(2)} left to pay.`, 400, 'amount');
  }

  let expenseId = entry.expense_id == null ? null : Number(entry.expense_id);
  let created = false;
  if (expenseId == null) {
    const categoryId = await expensesService.resolveStaffSalaryCategoryId(pool, lodgeId);
    const month = toIsoDate(entry.period).slice(0, 7);
    const { end } = logic.monthBounds(month);
    // The cost belongs to the month worked; the payment keeps its own date.
    const earnedOn = end <= input.paidDate ? end : input.paidDate;
    await books.assertOpen(lodgeId, input.paidDate);
    const expense = await expensesService.createExpense(
      lodgeId,
      {
        categoryId,
        title: `Salary · ${entry.name} · ${logic.monthLabel(month)}`,
        amount: net,
        paymentMethod: input.paymentMethod,
        expenseDate: earnedOn,
        paymentStatus: 'PENDING',
      },
      userId
    );
    expenseId = Number(expense.id);
    created = true;
    try {
      await pool
        .request()
        .input('lodgeId', sql.BigInt, lodgeId)
        .input('expenseId', sql.BigInt, expenseId)
        .input('entryId', sql.BigInt, entryId)
        .query('UPDATE dbo.expenses SET salary_entry_id = @entryId WHERE id = @expenseId AND lodge_id = @lodgeId');
    } catch (err) {
      await expensesService.deleteExpense(lodgeId, expenseId);
      throw err;
    }
  }
  try {
    await expensesService.addPayment(lodgeId, expenseId, {
      amount,
      paymentMethod: input.paymentMethod,
      referenceNumber: input.referenceNumber,
      paidDate: input.paidDate,
    });
  } catch (err) {
    if (created) await expensesService.deleteExpense(lodgeId, expenseId);
    throw err;
  }
  return { expenseId, paid: logic.round2(num(entry.paid) + amount), remaining: logic.round2(remaining - amount) };
}

// Removes a saved month that was never paid, so backing out of Pay leaves nothing
// behind. A month already booked in Expenses is left alone.
async function discardEntry(lodgeId, entryId) {
  const pool = await getPool();
  const saved = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('entryId', sql.BigInt, entryId)
    .query('SELECT EOMONTH(period) AS month_end FROM dbo.acc_salary_entries WHERE id = @entryId AND lodge_id = @lodgeId');
  if (saved.recordset[0]) await books.assertOpen(lodgeId, saved.recordset[0].month_end);
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('entryId', sql.BigInt, entryId)
    .query(`
      DELETE FROM dbo.acc_salary_entries
      WHERE id = @entryId AND lodge_id = @lodgeId
        AND NOT EXISTS (SELECT 1 FROM dbo.expenses x WHERE x.salary_entry_id = @entryId AND x.lodge_id = @lodgeId)
    `);
  return { discarded: result.rowsAffected[0] > 0 };
}

// ---------------------------------------------------------------------------
// Advances
// ---------------------------------------------------------------------------

async function giveAdvance(lodgeId, input, userId) {
  const pool = await getPool();
  const employee = await getEmployeeRow(pool, lodgeId, input.employeeId);
  const inserted = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('employeeId', sql.BigInt, input.employeeId)
    .input('date', sql.Date, input.advanceDate)
    .input('amount', sql.Decimal(12, 2), input.amount)
    .input('reason', sql.NVarChar, input.reason ?? null)
    .input('createdBy', sql.BigInt, userId ?? null)
    .query(`
      INSERT INTO dbo.acc_salary_advances (lodge_id, employee_id, advance_date, amount, reason, created_by)
      OUTPUT inserted.id
      VALUES (@lodgeId, @employeeId, @date, @amount, @reason, @createdBy)
    `);
  const advanceId = Number(inserted.recordset[0].id);
  let expenseId = null;
  try {
    const categoryId = await expensesService.resolveStaffSalaryCategoryId(pool, lodgeId);
    const expense = await expensesService.createExpense(
      lodgeId,
      {
        categoryId,
        title: `Salary advance · ${employee.name}`,
        description: input.reason,
        amount: input.amount,
        paymentMethod: input.paymentMethod,
        referenceNumber: input.referenceNumber,
        expenseDate: input.advanceDate,
        paymentStatus: 'PAID',
      },
      userId
    );
    expenseId = Number(expense.id);
    await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('expenseId', sql.BigInt, expenseId)
      .input('advanceId', sql.BigInt, advanceId)
      .query('UPDATE dbo.expenses SET salary_advance_id = @advanceId WHERE id = @expenseId AND lodge_id = @lodgeId');
  } catch (err) {
    if (expenseId != null) await expensesService.deleteExpense(lodgeId, expenseId).catch(() => {});
    await pool
      .request()
      .input('lodgeId', sql.BigInt, lodgeId)
      .input('id', sql.BigInt, advanceId)
      .query('DELETE FROM dbo.acc_salary_advances WHERE id = @id AND lodge_id = @lodgeId');
    throw err;
  }
  return { id: advanceId, expenseId };
}

// Closes what is left of an advance without cutting salary: repaid in money
// (a leaver paying it back) or written off (it becomes a cost).
async function settleAdvance(lodgeId, advanceId, input) {
  await books.assertOpen(lodgeId, input.date);
  const pool = await getPool();
  const found = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, advanceId)
    .query(`
      SELECT a.employee_id, a.amount, a.settled_amount, a.advance_date,
             ISNULL((SELECT SUM(x.amount - x.settled_amount) FROM dbo.acc_salary_advances x WHERE x.employee_id = a.employee_id), 0) AS open_total,
             ISNULL((SELECT SUM(s.advance_recovered) FROM dbo.acc_salary_entries s WHERE s.employee_id = a.employee_id), 0) AS recovered
      FROM dbo.acc_salary_advances a WHERE a.id = @id AND a.lodge_id = @lodgeId
    `);
  const row = found.recordset[0];
  if (!row) throw new ApiError('Advance not found.', 404);
  if (num(row.settled_amount) > 0) throw new ApiError('This advance is already settled.', 409);
  if (input.date < toIsoDate(row.advance_date)) throw new ApiError('It cannot be settled before it was given.', 400, 'date');
  const amount = logic.round2(Math.min(num(row.amount), num(row.open_total) - num(row.recovered)));
  if (amount <= 0) throw new ApiError('Salary cuts have already recovered this advance.', 409);
  const result = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('id', sql.BigInt, advanceId)
    .input('amount', sql.Decimal(12, 2), amount)
    .input('kind', sql.NVarChar, input.kind)
    .input('date', sql.Date, input.date)
    .input('method', sql.NVarChar, input.kind === 'REPAID' ? input.paymentMethod : null)
    .query(`
      UPDATE dbo.acc_salary_advances
      SET settled_amount = @amount, settled_kind = @kind, settled_date = @date, settled_method = @method
      OUTPUT inserted.id
      WHERE id = @id AND lodge_id = @lodgeId AND settled_amount = 0
    `);
  if (result.recordset.length === 0) throw new ApiError('This advance is already settled.', 409);
  return { settled: amount };
}

async function listAdvances(lodgeId, employeeId) {
  const pool = await getPool();
  const req = () => pool.request().input('lodgeId', sql.BigInt, lodgeId).input('employeeId', sql.BigInt, employeeId ?? null);
  const [advances, summary] = await Promise.all([
    req().query(`
      SELECT a.id, a.employee_id, e.name, a.advance_date, a.amount, a.reason, a.settled_amount, a.settled_kind, x.id AS expense_id
      FROM dbo.acc_salary_advances a
      JOIN dbo.acc_employees e ON e.id = a.employee_id
      LEFT JOIN dbo.expenses x ON x.salary_advance_id = a.id
      WHERE a.lodge_id = @lodgeId AND (@employeeId IS NULL OR a.employee_id = @employeeId)
      ORDER BY a.advance_date DESC, a.id DESC
    `),
    req().query(`
      SELECT e.id AS employee_id, e.name,
             ISNULL((SELECT SUM(a.amount - a.settled_amount) FROM dbo.acc_salary_advances a WHERE a.employee_id = e.id), 0) AS given,
             ISNULL((SELECT SUM(s.advance_recovered) FROM dbo.acc_salary_entries s WHERE s.employee_id = e.id), 0) AS recovered
      FROM dbo.acc_employees e
      WHERE e.lodge_id = @lodgeId AND (@employeeId IS NULL OR e.id = @employeeId)
      ORDER BY e.name ASC
    `),
  ]);
  return {
    advances: advances.recordset.map((a) => ({
      id: Number(a.id),
      employeeId: Number(a.employee_id),
      employee: a.name,
      date: toIsoDate(a.advance_date),
      amount: num(a.amount),
      reason: a.reason ?? '',
      settledAmount: num(a.settled_amount),
      settledKind: a.settled_kind ?? null,
      expenseId: a.expense_id == null ? null : Number(a.expense_id),
    })),
    summary: summary.recordset
      .map((s) => ({
        employeeId: Number(s.employee_id),
        employee: s.name,
        given: num(s.given),
        recovered: num(s.recovered),
        outstanding: logic.advanceOutstanding(s.given, s.recovered),
      }))
      .filter((s) => s.given > 0),
  };
}

module.exports = {
  listEmployees,
  createEmployee,
  updateEmployee,
  salarySheet,
  saveEntry,
  discardEntry,
  payEntry,
  giveAdvance,
  settleAdvance,
  listAdvances,
};
