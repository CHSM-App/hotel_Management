import { useState } from 'react';
import './OtaBadge.css';
import { channelInfo } from './otaChannels';

// The platform's name as a pill, for places with room to say it: the chart's
// hover card, the stay details, the guest register. Nothing for a booking made
// at the desk, so it only ever means "online".
export default function OtaBadge({ booking }) {
  if (!booking || booking.source !== 'OTA') return null;
  const { name, color } = channelInfo(booking.channel);
  return (
    <span className="ota-badge" style={{ '--ota-color': color }} title={`Booked online through ${name}`}>
      {name}
    </span>
  );
}

// The one-letter chip on a stay's first night in the tape chart.
export function OtaChip({ channel }) {
  const { name, letter, color } = channelInfo(channel);
  return (
    <span className="ota-chip" style={{ '--ota-color': color }} title={name} aria-hidden="true">
      {letter}
    </span>
  );
}

// The platform's own booking number, which staff quote when they call the OTA
// or the guest. One click copies it for pasting into the OTA's extranet.
export function OtaRef({ booking, withItinerary = false }) {
  const [copied, setCopied] = useState(false);
  if (!booking || booking.source !== 'OTA' || !booking.externalBookingId) return null;
  const { name } = channelInfo(booking.channel);
  const copy = () => {
    const done = () => {
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    };
    // Refused in some embedded views; the number stays on screen to select.
    navigator.clipboard?.writeText(booking.externalBookingId).then(done, () => {});
  };
  const itinerary = withItinerary && booking.cmBookingId && booking.cmBookingId !== booking.externalBookingId;
  return (
    <p className="ota-ref">
      <span>{name} ref</span>
      <button type="button" className="ota-ref__id" onClick={copy} title="Copy the booking number">
        {booking.externalBookingId}
      </button>
      {copied && <span className="ota-ref__copied" role="status">Copied</span>}
      {itinerary && <span className="ota-ref__alt">Itinerary {booking.cmBookingId}</span>}
    </p>
  );
}
