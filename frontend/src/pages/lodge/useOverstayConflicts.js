import { useEffect, useState } from 'react';
import { apiGet } from '../../lib/api';

// Rooms where a guest has stayed past their booked check-out while the next
// guest is booked into the same room. Asked once per login — the popup is the
// "you have a clash to sort out" nudge, not a poll — and remembered for the
// rest of the session so a page refresh does not nag again. A new login gets a
// new token, so it is asked afresh.
export function useOverstayConflicts(token, enabled) {
  const [conflicts, setConflicts] = useState([]);

  useEffect(() => {
    if (!enabled || !token) return undefined;
    const seenKey = `overstayConflictsSeen:${token.slice(-16)}`;
    if (sessionStorage.getItem(seenKey)) return undefined;
    let stopped = false;
    apiGet('/bookings/overstay-conflicts', { token })
      .then((d) => {
        if (!stopped) setConflicts(d.conflicts || []);
      })
      .catch(() => {});
    return () => {
      stopped = true;
    };
  }, [token, enabled]);

  const dismiss = () => {
    if (token) sessionStorage.setItem(`overstayConflictsSeen:${token.slice(-16)}`, '1');
    setConflicts([]);
  };

  return { conflicts, dismiss };
}
