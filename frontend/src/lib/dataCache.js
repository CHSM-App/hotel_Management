// What the dashboard has already fetched this session.
//
// Every section is conditionally rendered, so switching away unmounts the
// panel and throws its state out. That is the right shape — a mounted Bookings
// panel polls, and eight panels polling in the background would be worse than
// any refetch — but it means revisiting a section starts from nothing and
// shows a loading state again.
//
// That is fine against a local database and painful against this one: the
// server talks to SQL Server over the internet, where listing rooms costs
// ~400ms warm and a couple of seconds cold. Paying that every time somebody
// clicks between Rooms and Bookings is what makes the app feel like it is
// always loading.
//
// So: a panel paints immediately from whatever it saw last, and refetches
// behind that to correct it. Stale for the length of one request, never
// stale-and-silent — the fetch always runs.
//
// Deliberately a plain module-level Map, not React state or a library. It has
// to outlive the components that fill it, which is the whole point, and it
// holds nothing a page couldn't re-request a moment later.
//
// Mirrored to sessionStorage so a reload on a slow connection still paints
// instantly. sessionStorage, not localStorage: it is per tab and the browser
// wipes it when the tab closes, so guest data never outlives the session on a
// shared desk PC. Entries also expire after MAX_AGE_MS, and sign-in/sign-out
// clear everything (auth.js).
const PREFIX = 'dc:';
const MAX_AGE_MS = 12 * 60 * 60 * 1000;
const store = new Map();

function storage() {
  try {
    return window.sessionStorage;
  } catch {
    return null; // storage disabled: memory-only, as before
  }
}

// Load what this tab saved before the reload, dropping anything expired.
(() => {
  const ss = storage();
  if (!ss) return;
  const now = Date.now();
  for (const k of Object.keys(ss)) {
    if (!k.startsWith(PREFIX)) continue;
    try {
      const { t, v } = JSON.parse(ss.getItem(k));
      if (now - t < MAX_AGE_MS) store.set(k.slice(PREFIX.length), v);
      else ss.removeItem(k);
    } catch {
      ss.removeItem(k);
    }
  }
})();

function forget(key) {
  store.delete(key);
  storage()?.removeItem(PREFIX + key);
}

export function readCache(key) {
  return store.has(key) ? store.get(key) : null;
}

export function writeCache(key, value) {
  store.set(key, value);
  try {
    storage()?.setItem(PREFIX + key, JSON.stringify({ t: Date.now(), v: value }));
  } catch {
    // Quota full: the memory copy still works for this page load.
  }
  return value;
}

// Cleared on sign-in and sign-out. The next person at this terminal must not be
// shown the last one's guest list while their own request is still in flight.
export function clearCache() {
  for (const key of Array.from(store.keys())) forget(key);
  const ss = storage();
  if (ss) for (const k of Object.keys(ss)) if (k.startsWith(PREFIX)) ss.removeItem(k);
}

// Drops every key for one resource after a write that changed it.
//
// The same rows are cached under several keys — tables live under both
// `/tables` and `/tables:active` — so a panel that deletes a table cannot just
// rewrite its own key: the other panels would keep painting the deleted row
// from their stale entry until something else happened to refetch it. Matching
// on the prefix clears the whole family in one call.
//
// Prefix, not exact key, because some keys carry a query string
// (`/bookings?fromDate=…`) and the caller has no way to know which date ranges
// somebody else cached.
export function invalidateCache(prefix) {
  for (const key of Array.from(store.keys())) {
    if (key === prefix || key.startsWith(`${prefix}:`) || key.startsWith(`${prefix}?`)) {
      forget(key);
    }
  }
}
