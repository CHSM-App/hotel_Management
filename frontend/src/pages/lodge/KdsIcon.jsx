// Line icons for the kitchen-style order cards (restaurant and bar).
const PATHS = {
  table: 'M3 9h18M5 9v11M19 9v11M3 9l1.5-4h15L21 9M9 14h6',
  room: 'M3 19V6M3 15h18v4M21 15v-3a3 3 0 0 0-3-3h-7v6M7 12.5a1.5 1.5 0 1 0 0-3 1.5 1.5 0 0 0 0 3z',
  counter: 'M4 10v10h16V10M3 10l2-6h14l2 6zM9 20v-5h6v5',
  parcel: 'M5 8h14l-1 12H6zM9 8V6a3 3 0 0 1 6 0v2',
  clock: 'M12 7v5l3 2M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z',
};

export default function KdsIcon({ name, size = 22 }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d={PATHS[name]} />
    </svg>
  );
}
