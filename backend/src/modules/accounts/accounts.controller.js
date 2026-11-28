const { rangeQuery, createVoucherSchema, updateVoucherSchema, cancelVoucherSchema } = require('./accounts.schema');
const accountsService = require('./accounts.service');
const { ApiError } = require('../../middleware/errorHandler');

function parse(schema, body) {
  const parsed = schema.safeParse(body);
  if (!parsed.success) {
    throw new ApiError(parsed.error.issues[0].message, 400, parsed.error.issues[0].path[0]);
  }
  return parsed.data;
}

// One handler per read-only ledger: parse the filters, run the service, send it.
function ledgerHandler(run) {
  return async (req, res, next) => {
    try {
      res.json(await run(req.user.lodgeId, parse(rangeQuery, req.query)));
    } catch (err) {
      next(err);
    }
  };
}

const salesHandler = ledgerHandler(accountsService.salesLedger);
const gstHandler = ledgerHandler(accountsService.gstLedger);
const expensesHandler = ledgerHandler(accountsService.expensesLedger);
const moneyHandler = ledgerHandler(accountsService.moneyLedger);

function voucherId(req) {
  const id = Number(req.params.id);
  if (!Number.isInteger(id) || id <= 0) throw new ApiError('Invalid voucher.', 400);
  return id;
}

async function createVoucherHandler(req, res, next) {
  try {
    const voucher = await accountsService.createVoucher(
      req.user.lodgeId,
      req.user.id,
      parse(createVoucherSchema, req.body)
    );
    res.status(201).json({ voucher });
  } catch (err) {
    next(err);
  }
}

async function getVoucherHandler(req, res, next) {
  try {
    res.json({ voucher: await accountsService.getVoucher(req.user.lodgeId, voucherId(req)) });
  } catch (err) {
    next(err);
  }
}

async function updateVoucherHandler(req, res, next) {
  try {
    const voucher = await accountsService.updateVoucher(
      req.user.lodgeId,
      voucherId(req),
      parse(updateVoucherSchema, req.body)
    );
    res.json({ voucher });
  } catch (err) {
    next(err);
  }
}

async function cancelVoucherHandler(req, res, next) {
  try {
    const voucher = await accountsService.cancelVoucher(
      req.user.lodgeId,
      voucherId(req),
      parse(cancelVoucherSchema, req.body).reason
    );
    res.json({ voucher });
  } catch (err) {
    next(err);
  }
}

module.exports = {
  salesHandler,
  gstHandler,
  expensesHandler,
  moneyHandler,
  createVoucherHandler,
  getVoucherHandler,
  updateVoucherHandler,
  cancelVoucherHandler,
};
