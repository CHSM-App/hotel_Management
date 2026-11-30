const { ApiError } = require('../../middleware/errorHandler');
const payroll = require('./payroll.service');
const {
  monthQuery,
  createEmployeeSchema,
  updateEmployeeSchema,
  entrySchema,
  paySchema,
  advanceSchema,
  settleSchema,
} = require('./payroll.schema');

function parse(schema, body) {
  const parsed = schema.safeParse(body);
  if (!parsed.success) {
    throw new ApiError(parsed.error.issues[0].message, 400, parsed.error.issues[0].path[0]);
  }
  return parsed.data;
}

function idParam(req, name = 'id') {
  const id = Number(req.params[name]);
  if (!Number.isInteger(id) || id <= 0) throw new ApiError('Invalid id.', 400);
  return id;
}

// One wrapper: run the handler, send its result, hand any error to the error middleware.
const handle = (run, status = 200) => async (req, res, next) => {
  try {
    res.status(status).json(await run(req));
  } catch (err) {
    next(err);
  }
};

module.exports = {
  listEmployeesHandler: handle((req) => payroll.listEmployees(req.user.lodgeId)),
  createEmployeeHandler: handle(
    async (req) => ({ employee: await payroll.createEmployee(req.user.lodgeId, parse(createEmployeeSchema, req.body)) }),
    201
  ),
  updateEmployeeHandler: handle(async (req) => ({
    employee: await payroll.updateEmployee(req.user.lodgeId, idParam(req), parse(updateEmployeeSchema, req.body)),
  })),
  sheetHandler: handle((req) => payroll.salarySheet(req.user.lodgeId, parse(monthQuery, req.query).month)),
  saveEntryHandler: handle((req) =>
    payroll.saveEntry(
      req.user.lodgeId,
      idParam(req, 'employeeId'),
      parse(monthQuery, req.query).month,
      parse(entrySchema, req.body)
    )
  ),
  payEntryHandler: handle((req) =>
    payroll.payEntry(req.user.lodgeId, idParam(req), parse(paySchema, req.body), req.user.id)
  ),
  settleAdvanceHandler: handle((req) => payroll.settleAdvance(req.user.lodgeId, idParam(req), parse(settleSchema, req.body))),
  discardEntryHandler: handle((req) => payroll.discardEntry(req.user.lodgeId, idParam(req))),
  listAdvancesHandler: handle((req) =>
    payroll.listAdvances(req.user.lodgeId, req.query.employeeId ? Number(req.query.employeeId) || null : null)
  ),
  giveAdvanceHandler: handle((req) => payroll.giveAdvance(req.user.lodgeId, parse(advanceSchema, req.body), req.user.id), 201),
};
