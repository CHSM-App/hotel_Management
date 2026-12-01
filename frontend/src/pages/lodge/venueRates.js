// A venue's rate card, as the web reads it — mirrors VenueRate in the Flutter app.
import { formatPrice } from './priceFormat';

export const RATE_TYPES = [
  ['HOUR', 'Per hour'],
  ['DAY', 'Per day'],
  ['BLOCK', 'Fixed block'],
];

// "₹2,000 / hour", "₹12,000 / day", "₹6,000 for 4 hrs".
export function rateSummary(r) {
  const price = formatPrice(r.amount);
  if (r.rateType === 'HOUR') return `${price} / hour`;
  if (r.rateType === 'BLOCK') return `${price} for ${Number(r.blockHours)} hr${Number(r.blockHours) === 1 ? '' : 's'}`;
  return `${price} / day`;
}

export function chargeLabel(type) {
  if (type === 'HOUR') return 'Venue rate (per hour)';
  if (type === 'BLOCK') return 'Block price (whole function)';
  return 'Venue rent (per day)';
}

// A venue with a rate card starts on its first line; one without, on its
// per-day charge.
export function venueDefaults(venue) {
  const first = venue?.rates?.[0];
  return { rateId: first ? String(first.id) : '', venueCharge: String(first?.amount ?? venue?.baseCharge ?? '') };
}
