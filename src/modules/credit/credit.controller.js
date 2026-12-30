const service = require('./credit.service');
const { createPartySchema, updatePartySchema, receiptSchema, voidReceiptSchema } = require('./credit.schema');
const { ApiError } = require('../../middleware/errorHandler');

function parse(schema, body) {
  const parsed = schema.safeParse(body);
  if (!parsed.success) throw new ApiError(parsed.error.issues[0].message, 400, parsed.error.issues[0].path?.[0]);
  return parsed.data;
}

const wrap = (fn) => async (req, res, next) => {
  try {
    res.json(await fn(req));
  } catch (err) {
    next(err);
  }
};

const listParties = wrap(async (req) => ({
  parties: await service.listParties(req.user.lodgeId, { q: req.query.q, includeInactive: req.query.includeInactive === 'true' }),
}));
const getParty = wrap(async (req) => ({ party: await service.getParty(req.user.lodgeId, Number(req.params.id)) }));
const createParty = wrap(async (req) => ({
  party: await service.createParty(req.user.lodgeId, req.user.sub, parse(createPartySchema, req.body)),
}));
const updateParty = wrap(async (req) => ({
  party: await service.updateParty(req.user.lodgeId, Number(req.params.id), parse(updatePartySchema, req.body)),
}));
const createReceipt = wrap(async (req) => ({
  party: await service.createReceipt(req.user.lodgeId, req.user.sub, Number(req.params.id), parse(receiptSchema, req.body)),
}));
const voidReceipt = wrap(async (req) => ({
  party: await service.voidReceipt(req.user.lodgeId, Number(req.params.id), parse(voidReceiptSchema, req.body).reason),
}));
const outstandingReport = wrap(async (req) => service.outstandingReport(req.user.lodgeId));
const creditRegister = wrap(async (req) =>
  service.creditRegister(req.user.lodgeId, { from: req.query.from, to: req.query.to, partyId: req.query.partyId, source: req.query.source })
);
const periodSummary = wrap(async (req) => service.periodSummary(req.user.lodgeId, req.query.from, req.query.to));

module.exports = { listParties, getParty, createParty, updateParty, createReceipt, voidReceipt, outstandingReport, periodSummary, creditRegister };
