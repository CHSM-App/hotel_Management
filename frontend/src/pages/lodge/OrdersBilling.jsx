import { useState } from 'react';
import Billing from './Billing';
import { ViewToggle } from './OrdersPanel';
import FoodSection, { restaurantTabs } from './FoodSection';
import BarSection, { barTabs } from './BarSection';
import OrderScreen from './OrderScreen';
import FloorView from './FloorView';
import { useUrlState } from '../../lib/urlState';
import { printKot } from './barFormat';
import './Events.css';
import './Bar.css';

// One sidebar entry, "Orders & Billing", for the restaurant and the bar: one row of tabs
// (Open orders | History | Bills | Quotation) with a Restaurant | Bar switch at its
// right, and one take-order form whose small flag says which side the order is. Which
// sides exist follows the property's own flags (servesFood, hasBar), then what the login
// may do. Restaurant shows first.
const TABS = [['open', 'Open orders'], ['history', 'History'], ['bills', 'Bills'], ['quotation', 'Quotation'], ['cancelled', 'Cancelled']];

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
  const [takeTable, setTakeTable] = useState(null); // table picked on the floor
  // One spreadsheet | cards switch for whichever sides are on screen.
  const [listView, setListView] = useState('sheet');
  const [version, setVersion] = useState(0);
  // Where each side's own actions (sound toggle, list view) land: the right end of the one tab row.
  const [toolsHost, setToolsHost] = useState(null);
  if (!hasRest && !hasBar) return null;

  const sides = [hasRest && 'restaurant', hasBar && 'bar'].filter(Boolean);
  const side = sides.length > 1 && wantedSide === 'bar' ? 'bar' : sides[0];
  const shows = (s) => side === s;

  // A tab exists if a side that is showing has it. An accountant's "Open orders" is Food to bill.
  const has = (key) => (shows('restaurant') && hasRest && rest[key]) || (shows('bar') && hasBar && bar[key]);
  // The floor is for whoever serves or bills; a kitchen login starts on its queue.
  const may = (p) => permissions.includes(p);
  const floor =
    side === 'bar'
      ? Boolean(bar && (bar.canTake || may('bar.bill')))
      : Boolean(lodge?.foodTableService) && (may('orders.take') || (may('orders.manage') && !may('orders.cook')));
  const tabs = [...(floor ? [['floor', 'Tables']] : []), ...TABS.filter(([key]) => has(key))];
  const home = tabs[0]?.[0];
  const openLabel = !shows('bar') || !hasBar ? rest?.openLabel ?? 'Open orders' : 'Open orders';
  // Old links (?view=billing) land on Bills.
  const tab = tabs.some(([k]) => k === wantedTab) ? wantedTab : tabs.some(([k]) => k === 'bills') && initialView === 'billing' ? 'bills' : home;

  const canTakeRest = hasRest && permissions.includes('orders.take');
  const canTakeBar = hasBar && bar.canTake;
  const takeSide = canTakeRest && canTakeBar ? (side === 'bar' ? 'bar' : 'restaurant') : canTakeBar ? 'bar' : canTakeRest ? 'restaurant' : null;

  if (taking) {
    return (
      <OrderScreen
        key="take"
        lodge={lodge}
        permissions={permissions}
        initialSide={taking}
        initialTable={takeTable}
        onBarBill={(pickKey) => {
          setTaking(null);
          setPlaced({ billNow: { side: 'bar', pickKey } });
          setWantedTab('open');
        }}
        onBack={() => setTaking(null)}
        onPlaced={(o) => {
          setPlaced(o);
          setTaking(null);
          setVersion((v) => v + 1);
          // Land where the new order is: its own side, on the live tab.
          if (sides.length > 1) setWantedSide(o.side === 'bar' || o.billNow?.side === 'bar' ? 'bar' : null);
          // Back to the floor if it was started there; a bar bill opens on its own tab.
          setWantedTab(tab === 'floor' && !o.billNow ? 'floor' : 'open');
        }}
      />
    );
  }

  return (
    <div className="orders-billing">
      <div className="subtabs">
        {tabs.map(([key, label]) => (
          <button key={key} type="button" className="subtabs__item" aria-current={tab === key ? 'page' : undefined} onClick={() => setWantedTab(key === home ? null : key)}>
            {key === 'open' ? openLabel : label}
            {key === 'open' && pending > 0 && <span className="orders-tab__badge">{pending}</span>}
          </button>
        ))}
        <div className="subtabs__tools">
          <span className="orders-billing__host" ref={setToolsHost} />
          {(tab === 'open' || tab === 'history') && <ViewToggle view={listView} onChange={setListView} />}
          {sides.length > 1 && (
            <div className="bar-seg" role="group" aria-label="Show">
              {[['restaurant', 'Restaurant'], ['bar', 'Bar']].map(([key, label]) => (
                <button key={key} type="button" aria-pressed={side === key} onClick={() => setWantedSide(key === 'bar' ? 'bar' : null)}>{label}</button>
              ))}
            </div>
          )}
          {takeSide && (tab === 'open' || tab === 'floor') && (
            <button type="button" className="bar-btn bar-btn--primary" onClick={() => { setPlaced(null); setTakeTable(null); setTaking(takeSide); }}>+ Take order</button>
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

      {tab === 'floor' && (
        <FloorView
          key={`f${side}${version}`}
          lodge={lodge}
          permissions={permissions}
          side={side}
          onTake={(tableId) => {
            if (!takeSide) return;
            setPlaced(null);
            setTakeTable(tableId);
            setTaking(takeSide);
          }}
          onBarBill={(pickKey) => {
            setPlaced({ billNow: { side: 'bar', pickKey } });
            setWantedTab('open');
          }}
        />
      )}

      {shows('restaurant') && hasRest && rest[tab] && (
        <section className="orders-billing__side" aria-label="Restaurant">
          <FoodSection key={`r${version}`} lodge={lodge} permissions={permissions} tab={tab} toolsHost={toolsHost} onPendingChange={setPending} hideTake listView={listView} />
        </section>
      )}
      {shows('bar') && hasBar && bar[tab] && (
        <section className="orders-billing__side" aria-label="Bar">
          <BarSection key={`b${version}`} startPick={placed?.billNow?.side === 'bar' ? placed.billNow.pickKey : null} lodge={lodge} permissions={permissions} tab={tab} toolsHost={toolsHost} listView={listView} placed={placed?.side === 'bar' ? placed : null} onViewReport={onViewBarReport} />
        </section>
      )}
    </div>
  );
}
