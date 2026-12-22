// Both sides' open orders in one shape, for the floor and the order screen.
import { apiGet } from '../../lib/api';

export const custKey = (tag) => String(tag ?? '').replace(/\s+/g, ' ').trim().toLowerCase();

const fromFood = (o) => ({
  ...o,
  placed: o.placedAt,
  lines: [...o.items, ...(o.drinkItems || [])],
  ready: o.items.filter((i) => i.readyAt && !i.deliveredAt).length,
  cooking: o.items.filter((i) => !i.readyAt).length,
});
const fromBar = (o) => ({
  ...o,
  placed: o.createdAt,
  lines: [...o.foodItems, ...o.items],
  ready: o.foodItems.filter((i) => i.readyAt && !i.deliveredAt).length,
  cooking: o.foodItems.filter((i) => !i.readyAt).length,
});

export async function loadOpenOrders(isBar, manage, token) {
  if (isBar) return (await apiGet('/bar/orders', { token })).orders.map(fromBar);
  const [today, queue] = await Promise.all([
    apiGet('/orders', { token }),
    // The queue also holds what was ordered before midnight and is still open.
    manage ? apiGet('/orders/queue', { token }) : Promise.resolve({ orders: [] }),
  ]);
  const byId = new Map([...today.orders, ...queue.orders].map((o) => [o.id, o]));
  return [...byId.values()].filter((o) => o.status !== 'CANCELLED' && !o.billed && !o.onRoomBill && !o.barOrderId).map(fromFood);
}
