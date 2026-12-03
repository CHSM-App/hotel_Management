import { useEffect, useState } from 'react';
import { apiGet } from '../../lib/api';

// How many online (OTA) bookings the desk still has to place, and whether
// sending rooms and prices to Aiosell is failing: a number for the Rooms &
// Rates menu. Quiet when the lodge has no channel manager.
export const ONLINE_CHANGED = 'online-bookings-changed';

export function useOnlineAttention(token, enabled) {
  const [state, setState] = useState({ count: 0, pushFailing: false });

  useEffect(() => {
    if (!enabled) return undefined;
    let stopped = false;
    const load = () =>
      apiGet('/channel/attention-count', { token })
        .then((d) => {
          if (!stopped) setState({ count: d.count || 0, pushFailing: Boolean(d.pushFailing) });
        })
        .catch(() => {
          if (!stopped) setState({ count: 0, pushFailing: false });
        });
    load();
    const timer = setInterval(load, 60000);
    window.addEventListener(ONLINE_CHANGED, load);
    return () => {
      stopped = true;
      clearInterval(timer);
      window.removeEventListener(ONLINE_CHANGED, load);
    };
  }, [token, enabled]);

  return enabled ? state : { count: 0, pushFailing: false };
}
