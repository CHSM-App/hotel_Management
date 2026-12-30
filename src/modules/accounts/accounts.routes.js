const { Router } = require('express');
const { authenticate, requirePermission } = require('../../middleware/authenticate');
const {
  salesHandler,
  gstHandler,
  expensesHandler,
  moneyHandler,
  createVoucherHandler,
  getVoucherHandler,
  updateVoucherHandler,
  cancelVoucherHandler,
  receiveVoucherHandler,
  duesHandler,
  guestPaymentHandler,
  otaPayoutHandler,
  undoOtaPayoutHandler,
  getLockHandler,
  setLockHandler,
  entryHandler,
} = require('./accounts.controller');
const { noDoubleSubmit } = require('../../middleware/noDoubleSubmit');
const payroll = require('./payroll.controller');

const router = Router();

// The ledgers show sales, payments and expenses together, so they sit behind
// the same finance permission (and hasExpenses add-on) as the Expenses module
// rather than a new permission that every lodge's roles would need seeding with.
const canAccess = requirePermission('expenses.manage');

router.get('/sales', authenticate, canAccess, salesHandler);
router.get('/gst', authenticate, canAccess, gstHandler);
router.get('/expenses', authenticate, canAccess, expensesHandler);
router.get('/money', authenticate, canAccess, moneyHandler);
// What is behind one ledger row.
router.get('/entry', authenticate, canAccess, entryHandler);

router.post('/vouchers', authenticate, canAccess, noDoubleSubmit, createVoucherHandler);
router.get('/vouchers/:id', authenticate, canAccess, getVoucherHandler);
router.patch('/vouchers/:id', authenticate, canAccess, updateVoucherHandler);
router.post('/vouchers/:id/cancel', authenticate, canAccess, cancelVoucherHandler);
router.post('/vouchers/:id/receive', authenticate, canAccess, receiveVoucherHandler);
router.get('/dues', authenticate, canAccess, duesHandler);
router.post('/guest-payments', authenticate, canAccess, noDoubleSubmit, guestPaymentHandler);
router.post('/ota-payouts', authenticate, canAccess, noDoubleSubmit, otaPayoutHandler);
router.delete('/ota-payouts/:bookingId', authenticate, canAccess, undoOtaPayoutHandler);
// Closing or reopening a month, and writing off staff money, are for whoever
// answers for the profit figure, not everyone who keeps the books.
const approver = requirePermission('profitLoss.view');
router.get('/lock', authenticate, canAccess, getLockHandler);
router.put('/lock', authenticate, canAccess, approver, setLockHandler);
router.post('/payroll/advances/:id/settle', authenticate, canAccess, approver, noDoubleSubmit, payroll.settleAdvanceHandler);

// Staff salaries: employees, the monthly sheet and advances. Payments are booked as ordinary
// expenses (see payroll.service.js), under the same finance permission.
router.get('/payroll/employees', authenticate, canAccess, payroll.listEmployeesHandler);
router.post('/payroll/employees', authenticate, canAccess, payroll.createEmployeeHandler);
router.patch('/payroll/employees/:id', authenticate, canAccess, payroll.updateEmployeeHandler);
router.get('/payroll/sheet', authenticate, canAccess, payroll.sheetHandler);
router.put('/payroll/sheet/:employeeId', authenticate, canAccess, payroll.saveEntryHandler);
router.post('/payroll/entries/:id/pay', authenticate, canAccess, noDoubleSubmit, payroll.payEntryHandler);
router.delete('/payroll/entries/:id', authenticate, canAccess, payroll.discardEntryHandler);
router.get('/payroll/advances', authenticate, canAccess, payroll.listAdvancesHandler);
router.post('/payroll/advances', authenticate, canAccess, noDoubleSubmit, payroll.giveAdvanceHandler);

module.exports = router;
