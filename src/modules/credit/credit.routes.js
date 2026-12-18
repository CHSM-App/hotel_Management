const { Router } = require('express');
const { authenticate, requirePermission } = require('../../middleware/authenticate');
const { idempotent } = require('../../middleware/idempotency');
const c = require('./credit.controller');

const router = Router();

// Anyone who can cut a bill or take a booking can find or add the party it goes on credit to; receiving money later and
// reading the whole ledger belong to credit.manage.
const canPick = requirePermission('billing.manage', 'bar.bill', 'credit.manage', 'bookings.manage');
const canManage = requirePermission('credit.manage');
const canReport = requirePermission('credit.manage', 'reports.view');

router.get('/parties', authenticate, canPick, c.listParties);
router.post('/parties', authenticate, canPick, c.createParty);
router.get('/parties/:id', authenticate, canManage, c.getParty);
router.patch('/parties/:id', authenticate, canManage, c.updateParty);
router.post('/parties/:id/receipts', authenticate, canManage, idempotent, c.createReceipt);
router.post('/receipts/:id/void', authenticate, canManage, c.voidReceipt);
router.get('/reports/outstanding', authenticate, canReport, c.outstandingReport);
router.get('/reports/register', authenticate, canReport, c.creditRegister);
router.get('/reports/summary', authenticate, canReport, c.periodSummary);

module.exports = router;
