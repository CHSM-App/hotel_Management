// Small line icons shared by the booking form's room card and the cards of the
// rooms added after it.
export const Ico = ({ d, size = 14 }) => (
  <svg viewBox="0 0 24 24" width={size} height={size} fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d={d} />
  </svg>
);
export const ICO_BED = 'M3 18V6M3 14h18v4M21 14v-2a3 3 0 0 0-3-3h-7v5';
export const ICO_LAYERS = 'M12 3 3 8l9 5 9-5-9-5zM3 13l9 5 9-5';
export const ICO_BATH = 'M4 12h16v3a4 4 0 0 1-4 4H8a4 4 0 0 1-4-4v-3zM7 12V6a2 2 0 0 1 2-2h1';
export const ICO_PEOPLE = 'M16 8a4 4 0 1 0-8 0 4 4 0 0 0 8 0zM4 20a8 8 0 0 1 16 0';
export const ICO_STAR = 'M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1L3.2 9.5l6.1-.9z';

// The round bed badge at the head of a room card.
export const RoomBadge = () => (
  <span className="room-card__icon" aria-hidden="true">
    <Ico d={ICO_BED} size={20} />
  </span>
);
