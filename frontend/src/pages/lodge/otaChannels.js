// The online platforms a booking can come from. Aiosell sends the channel in
// lowercase ("booking.com", "gommt"); this gives each its desk name, the one
// letter shown on the tape chart, and its colour.
const CHANNELS = {
  'booking.com': { name: 'Booking.com', letter: 'B', color: '#1d5fa8' },
  agoda: { name: 'Agoda', letter: 'A', color: '#5b3fa0' },
  airbnb: { name: 'Airbnb', letter: 'A', color: '#c2185b' },
  expedia: { name: 'Expedia', letter: 'E', color: '#a36b00' },
  goibibo: { name: 'Goibibo', letter: 'G', color: '#0f8b8d' },
  gommt: { name: 'MakeMyTrip', letter: 'M', color: '#d6452f' },
  makemytrip: { name: 'MakeMyTrip', letter: 'M', color: '#d6452f' },
  'vrbo.com': { name: 'Vrbo', letter: 'V', color: '#2c4a8a' },
  'hotels.com': { name: 'Hotels.com', letter: 'H', color: '#b3261e' },
  'google.com': { name: 'Google', letter: 'G', color: '#3c7a3c' },
  easemytrip: { name: 'EaseMyTrip', letter: 'E', color: '#0b7aa8' },
  cleartrip: { name: 'Cleartrip', letter: 'C', color: '#e0561b' },
  ctrip: { name: 'Trip.com', letter: 'T', color: '#1b5fd1' },
  traveloka: { name: 'Traveloka', letter: 'T', color: '#1f8bc9' },
  hostelworld: { name: 'Hostelworld', letter: 'H', color: '#e0701b' },
};

// What the desk can pick for a booking typed in by hand. Keep in step with the
// app's kOtaPlatforms.
export const OTA_PLATFORMS = ['booking.com', 'gommt', 'goibibo', 'agoda', 'airbnb', 'expedia', 'cleartrip', 'easemytrip', 'ctrip', 'hostelworld'];

// A channel not listed still gets a chip: its first letter, in a neutral blue.
export function channelInfo(channel) {
  const key = String(channel || '').toLowerCase();
  if (CHANNELS[key]) return CHANNELS[key];
  const name = channel || 'Online';
  return { name, letter: String(name).charAt(0).toUpperCase() || '?', color: '#4a5a6a' };
}
