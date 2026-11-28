import { useState } from 'react';
import Billing from './Billing';
import { ViewToggle } from './OrdersPanel';
import FoodSection, { restaurantTabs } from './FoodSection';
import BarSection, { barTabs } from './BarSection';
import BarTakeOrder from './BarTakeOrder';
import { useUrlState } from '../../lib/urlState';
import { printKot } from './barFormat';
import './Events.css';
import './Bar.css';

// One sidebar entry, "Orders & Billing", for the restaurant and the bar: one row of tabs
// (Open orders | History | Bills | Quotation) with an All | Restaurant | Bar filter at its
// right, and one take-order form whose small flag says which side the order is. Which
// sides exist follows the property's own flags (servesFood, hasBar), then what the login
// may do. All shows both sides one under the other.
const TABS = [['open', 'Open orders'], ['history', 'History'], ['bills', 'Bills'], ['quotation', 'Quotation']];

export default function OrdersBilling({ lodge, permissions = [], initialView = null, onViewBarReport = null }) {
  const rest = lodge?.servesFood ? restaurantTabs(permissions) : null;
  const bar = lodge?.hasBar ? barTabs(permissions) : null;
  const hasRest = Boolean(rest && (rest.open || rest.bills));
  const hasBar = Boolean(bar && bar.open);
  const [wantedSide, setWantedSide] = useUrlState('side');
  const [wantedTab, setWantedTab] = useUrlState('otab');
  const [taking, setTaking] = useState(null); // 'restaurant' | 'bar' while the take-order form is open
  const [placed, setPlaced] = useState(null); // { side, orderNumber, kot } just placed
  const [pending, setPending] = useState(0);
  // One spreadsheet | cards switch for whichever sides are on screen.
  const [listView, setListView] = useState('sheet');
  const [version, setVersion] = useState(0);
  // Where each side's own actions (sound toggle, list view) land: the right end of the one tab row.
  const [toolsHost, setToolsHost] = useState(null);
  if (!hasRest && !hasBar) return null;

  const sides = [hasRest && 'restaurant', hasBar && 'bar'].filter(Boolean);
  const side = sides.length > 1 && (wantedSide === 'restaurant' || wantedSide === 'bar') ? wantedSide : sides.length > 1 ? 'all' : sides[0];
  const shows = (s) => side === 'all' || side === s;

  // A tab exists if a side that is showing has it. An accountant's "Open orders" is Food to bill.
  const has = (key) => (shows('restaurant') && hasRest && rest[key]) || (shows('bar') && hasBar && bar[key]);
  const tabs = TABS.filter(([key]) => has(key));
  const openLabel = !shows('bar') || !hasBar ? rest?.openLabel ?? 'Open orders' : 'Open orders';
  // Old links (?view=billing) land on Bills.
  const tab = tabs.some(([k]) => k === wantedTab) ? wantedTab : tabs.some(([k]) => k === 'bills') && initialView === 'billing' ? 'bills' : tabs[0]?.[0];

  const canTakeRest = hasRest && permissions.includes('orders.take');
  const canTakeBar = hasBar && bar.canTake;
  const takeSide = canTakeRest && canTakeBar ? (side === 'bar' ? 'bar' : 'restaurant') : canTakeBar ? 'bar' : canTakeRest ? 'restaurant' : null;

  if (taking) {
    return (
      <BarTakeOrder
        key="take"
        lodge={lodge}
        permissions={permissions}
        initialSide={taking}
        hasFood={Boolean(lodge?.servesFood)}
        onBack={() => setTaking(null)}
        onPlaced={(o) => {
          setPlaced(o);
          setTaking(null);
          setVersion((v) => v + 1);
          // Land where the new order is: its own side, on the live tab.
          if (sides.length > 1 && side !== 'all') setWantedSide(o.side);
          if (o.billNow?.side === 'bar') setWantedSide(sides.length > 1 ? 'bar' : null);
          setWantedTab('open');
        }}
      />
    );
  }

  return (
    <div>
      <div className="subtabs">
        {tabs.map(([key, label]) => (
          <button key={key} type="button" className="subtabs__item" aria-current={tab === key ? 'page' : undefined} onClick={() => setWantedTab(key === 'open' ? null : key)}>
            {key === 'open' ? openLabel : label}
            {key === 'open' && pending > 0 && <span className="orders-tab__badge">{pending}</span>}
          </button>
        ))}
        <div className="subtabs__tools">
          <span className="orders-billing__host" ref={setToolsHost} />
          {(tab === 'open' || (tab === 'history' && shows('restaurant') && hasRest)) && <ViewToggle view={listView} onChange={setListView} />}
          {sides.length > 1 && (
            <div className="bar-seg" role="group" aria-label="Show">
              {[['all', 'All'], ['restaurant', 'Restaurant'], ['bar', 'Bar']].map(([key, label]) => (
                <button key={key} type="button" aria-pressed={side === key} onClick={() => setWantedSide(key === 'all' ? null : key)}>{label}</button>
              ))}
            </div>
          )}
          {takeSide && tab === 'open' && (
            <button type="button" className="bar-btn bar-btn--primary" onClick={() => { setPlaced(null); setTaking(takeSide); }}>+ Take order</button>
          )}
        </div>
      </div>

      {placed?.side === 'restaurant' && (
        <div className="bar-note bar-note--ok" role="status">
          ✓ Restaurant order #{placed.orderNumber} placed.
          {placed.kot && <> <button type="button" className="bar-btn bar-btn--sm" onClick={() => printKot({ lodgeName: lodge?.name || '', orderNo: placed.orderNumber, ...placed.kot }) || window.alert('Allow pop-ups to print the KOT.')}>Print KOT</button></>}
        </div>
      )}

      {placed?.billNow?.side === 'restaurant' && (
        <Billing lodge={lodge} billNowTab={placed.billNow} modalOnly onClose={() => { setPlaced((p) => (p ? { ...p, billNow: null } : p)); setVersion((v) => v + 1); }} />
      )}

      {shows('restaurant') && hasRest && rest[tab] && (
        <Section label="Restaurant" show={side === 'all'}>
          <FoodSection key={`r${version}`} lodge={lodge} permissions={permissions} tab={tab} toolsHost={toolsHost} onPendingChange={setPending} hideTake listView={listView} />
        </Section>
      )}
      {shows('bar') && hasBar && bar[tab] && (
        <Section label="Bar" show={side === 'all'}>
          <BarSection key={`b${version}`} startPick={placed?.billNow?.side === 'bar' ? placed.billNow.pickKey : null} lodge={lodge} permissions={permissions} tab={tab} toolsHost={toolsHost} listView={listView} placed={placed?.side === 'bar' ? placed : null} onViewReport={onViewBarReport} />
        </Section>
      )}
    </div>
  );
}

// A small heading over each side's content, only when both are on screen at once.
function Section({ label, show, children }) {
  return (
    <section className="orders-billing__side" aria-label={label}>
      {show && <h3 className="orders-billing__head">{label}</h3>}
      {children}
    </section>
  );
}
