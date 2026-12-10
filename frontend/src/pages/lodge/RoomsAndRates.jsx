import { useUrlState } from '../../lib/urlState';
import RoomsPanel from './RoomsPanel';
import PriceChartPanel from './PriceChartPanel';
import CheckoutPolicyPanel from './CheckoutPolicyPanel';
import ChannelManagerPanel from './ChannelManagerPanel';
import './RoomsAndRates.css';

const TABS = [
  { key: 'rooms', label: 'Rooms' },
  { key: 'chart', label: 'Price chart' },
  // Sits with rates rather than under bookings: the checkout time and grace period are a price
  // rule the owner sets, not a decision the front desk makes on the day.
  { key: 'checkout', label: 'Checkout policy' },
  { key: 'online', label: 'Online bookings' },
];

export default function RoomsAndRates({ showOnline = false }) {
  const [tab, setTab] = useUrlState('tab', 'rooms');
  // A ?tab= this screen doesn't own falls back to the first tab rather than
  // matching nothing and rendering an empty page under an unselected strip.
  // The sidebar drops the key when it moves between sections, so this catches
  // what it can't: a bookmark, a pasted link, a hand-edited URL.
  // The online-bookings tab exists only where Vengurla Tech has switched it on.
  const tabs = TABS.filter((t) => t.key !== 'online' || showOnline);
  const activeTab = tabs.some((t) => t.key === tab) ? tab : 'rooms';

  return (
    <div>
      <div className="subtabs">
        {tabs.map((t) => (
          <button
            key={t.key}
            type="button"
            className="subtabs__item"
            aria-current={activeTab === t.key ? 'page' : undefined}
            onClick={() => setTab(t.key)}
          >
            {t.label}
          </button>
        ))}
      </div>

      {activeTab === 'rooms' && <RoomsPanel />}
      {activeTab === 'chart' && <PriceChartPanel />}
      {activeTab === 'checkout' && <CheckoutPolicyPanel />}
      {activeTab === 'online' && <ChannelManagerPanel />}
    </div>
  );
}
