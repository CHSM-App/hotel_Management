const { rangeQuery, createVoucherSchema, updateVoucherSchema, cancelVoucherSchema, receiveVoucherSchema } = require('./accounts.schema');
const { z } = require('zod');
const accountsService = require('./accounts.service');
const { entryDetail, ENTRY_TYPES } = require('./entryDetail.service');
const books = require('./books');
const guestMoney = require('./guestMoney');
const { guestPaymentSchema, lockSchema, otaPayoutSchema } = require('./accounts.schema');
const otaPayouts = require('./otaPayouts');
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

const entryQuery = z.object({ type: z.enum(ENTRY_TYPES), id: z.coerce.number().int().positive() });
// requirePermission has already put what this user may do on the request.
async function entryHandler(req, res, next) {
  try {
    res.json(await entryDetail(req.user.lodgeId, parse(entryQuery, req.query), req.permissions));
  } catch (err) {
    next(err);
  }
}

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

async function receiveVoucherHandler(req, res, next) {
  try {
    const voucher = await accountsService.receiveVoucher(req.user.lodgeId, voucherId(req), parse(receiveVoucherSchema, req.body));
    res.json({ voucher });
  } catch (err) {
    next(err);
  }
}

async function duesHandler(req, res, next) {
  try {
    res.json(await accountsService.dues(req.user.lodgeId));
  } catch (err) {
    next(err);
  }
}

const send = (run, status = 200) => async (req, res, next) => {
  try {
    res.status(status).json(await run(req));
  } catch (err) {
    next(err);
  }
};
const guestPaymentHandler = send(
  (req) => guestMoney.recordPayment(req.user.lodgeId, req.user.id, parse(guestPaymentSchema, req.body)),
  201
);
const otaPayoutHandler = send(
  (req) => otaPayouts.record(req.user.lodgeId, parse(otaPayoutSchema, req.body)),
  201
);
const undoOtaPayoutHandler = send((req) => otaPayouts.undo(req.user.lodgeId, Number(req.params.bookingId) || 0));
const getLockHandler = send(async (req) => ({ lockedUntil: await books.lockedUntil(req.user.lodgeId) }));
const setLockHandler = send((req) => books.setLock(req.user.lodgeId, parse(lockSchema, req.body).lockedUntil));

module.exports = {
  entryHandler,
  guestPaymentHandler,
  otaPayoutHandler,
  undoOtaPayoutHandler,
  getLockHandler,
  setLockHandler,
  receiveVoucherHandler,
  duesHandler,
  salesHandler,
  gstHandler,
  expensesHandler,
  moneyHandler,
  createVoucherHandler,
  getVoucherHandler,
  updateVoucherHandler,
  cancelVoucherHandler,
};
