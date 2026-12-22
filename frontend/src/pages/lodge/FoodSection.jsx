import Quotations from './Quotations';
import OrdersPanel from './OrdersPanel';
import Billing from './Billing';
import CancelLog from './CancelLog';
import './Events.css';

// The Restaurant side of Orders & Billing. OrdersBilling.jsx draws the one tab strip and
// says which tab is open (open | history | bills | quotation); this only fills it in.
// Which tabs a login gets follows what it may already do — orders.manage / orders.take
// open the orders tabs, billing.manage the billing ones — so an accountant still sees only
// billing and a captain or the kitchen only orders.

// The tabs this login has on the restaurant side, and the label of its live tab.
export function restaurantTabs(permissions = []) {
  const canWork = permissions.includes('orders.manage');
  const canOrders = canWork || permissions.includes('orders.take');
  const canBill = permissions.includes('billing.manage');
  return {
    canWork,
    canOrders,
    canBill,
    // An accountant has no orders tabs: their live list is the food waiting to be billed.
    open: canOrders || canBill,
    history: canOrders,
    bills: canBill,
    quotation: canOrders,
    cancelled: canOrders,
    openLabel: canWork ? 'Kitchen queue' : canOrders ? 'Open orders' : 'Food to bill',
  };
}

export default function FoodSection({ lodge, permissions = [], tab = 'open', toolsHost = null, onPendingChange = null, hideTake = false, listView = null }) {
  const t = restaurantTabs(permissions);
  if (!t.open && !t.bills) return null;

  // The live tab: the kitchen queue for whoever works it, "what is still open" for a captain.
  const liveKey = t.canWork ? 'queue' : 'active';
  const billingOnly = !t.canOrders; // accountant: open = Food to bill

  if (tab === 'quotation') return t.quotation ? <Quotations kind="FOOD" /> : null;
  if (tab === 'history' && !t.history) return null;
  if (tab === 'cancelled') return t.cancelled ? <CancelLog showHistory={t.canWork} /> : null;

  if (tab === 'bills' || (tab === 'open' && billingOnly)) {
    if (!t.canBill) return null;
    return (
      <Billing
        lodge={lodge}
        stream="restaurant"
        hideTabs
        forceTab={tab === 'bills' ? 'bills' : 'tables'}
      />
    );
  }

  const view = tab === 'history' ? 'HISTORY' : liveKey.toUpperCase();
  return (
    <OrdersPanel
      lodge={lodge}
      permissions={permissions}
      view={view}
      onViewChange={() => {}}
      hideTabs
      hideTake={hideTake}
      listView={listView}
      toolsHost={toolsHost}
      onPendingChange={onPendingChange}
    />
  );
}
