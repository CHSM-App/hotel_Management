const { Router } = require('express');
const { authenticate, requirePermission } = require('../../middleware/authenticate');
const {
  listOrdersHandler,
  listQueueHandler,
  getOrderHandler,
  createCounterOrderHandler,
  updateStatusHandler,
  updateItemReadyHandler,
  editOrderHandler,
  cancelItemsHandler,
  returnItemsHandler,
  readyToBillHandler,
  setCustomerHandler,
  listTabsHandler,
  updateItemDeliveredHandler,
  deliverAllHandler,
  clearPinLockoutHandler,
  listCancelsHandler,
  settleCancelHandler,
  roomOccupancyHandler,
  roomGuestsHandler,
} = require('./orders.controller');

const router = Router();

// Clearing a PIN lockout is front-desk work, not kitchen work — the guest is
// standing at the counter unable to order. Takes bookings.manage as well so
// reception can do it without holding the kitchen permission.
router.delete(
  '/pin-lockouts/:roomNumber',
  authenticate,
  requirePermission('orders.manage', 'orders.take', 'bookings.manage'),
  clearPinLockoutHandler
);

// /queue is declared before /:id so "queue" isn't swallowed as an order id.
// Kitchen work only — the captain taking an order never needs the queue.
router.get('/tabs', authenticate, requirePermission('orders.manage', 'orders.take'), listTabsHandler);
router.get('/queue', authenticate, requirePermission('orders.manage'), listQueueHandler);

// Looking up who's in a room is how a captain places a room order, so it
// takes orders.take as well as the kitchen's orders.manage.
router.get('/room-guests', authenticate, requirePermission('orders.manage', 'orders.take'), roomGuestsHandler);
router.get(
  '/room-occupancy/:roomId',
  authenticate,
  requirePermission('orders.manage', 'orders.take'),
  roomOccupancyHandler
);
// The record of dishes taken off orders, and what became of them.
router.get('/cancels', authenticate, requirePermission('orders.manage', 'orders.take', 'orders.cook'), listCancelsHandler);
router.post('/cancels/:id/settle', authenticate, requirePermission('orders.manage', 'orders.take', 'orders.cook'), settleCancelHandler);

// Kitchen sees the whole day; a captain sees only their own orders — the
// handler itself does that narrowing once it knows which permission got them
// in the door.
router.get('/', authenticate, requirePermission('orders.manage', 'orders.take'), listOrdersHandler);
router.get('/:id', authenticate, requirePermission('orders.manage'), getOrderHandler);
// Placing an order is the floor's job (orders.take); the kitchen only cooks.
router.post('/', authenticate, requirePermission('orders.take'), createCounterOrderHandler);
// orders.take is here for the captain, who delivers the order; the handler
// decides which moves each permission may make.
router.patch('/:id/status', authenticate, requirePermission('orders.manage', 'orders.take'), updateStatusHandler);
router.patch('/:id/items', authenticate, requirePermission('orders.take'), editOrderHandler);
router.post('/:id/ready-to-bill', authenticate, requirePermission('orders.take'), readyToBillHandler);
// Move an unbilled table order to another customer (rename / merge / move).
router.patch('/:id/customer', authenticate, requirePermission('orders.take', 'orders.manage'), setCustomerHandler);
router.post('/:id/items/return', authenticate, requirePermission('orders.take'), returnItemsHandler);
router.post('/:id/items/cancel', authenticate, requirePermission('orders.take'), cancelItemsHandler);
router.post('/:id/deliver-all', authenticate, requirePermission('orders.take'), deliverAllHandler);
router.patch('/:id/items/:itemId/delivered', authenticate, requirePermission('orders.take'), updateItemDeliveredHandler);
router.patch(
  '/:id/items/:itemId/ready',
  authenticate,
  requirePermission('orders.manage'),
  updateItemReadyHandler
);

module.exports = router;
