import ActionModal from '../../components/ActionModal';
import { formatDateLong } from './stayFormat';
import './OverstayConflictsModal.css';

// Where the next guest's arrival stands, on the property's own calendar (IST).
function arrival(isoDate) {
  const today = new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Kolkata' });
  const next = new Date(`${today}T00:00:00Z`);
  next.setUTCDate(next.getUTCDate() + 1);
  const tomorrow = next.toISOString().slice(0, 10);
  if (isoDate < today) return { tone: 'overdue', chip: 'Overdue', text: `Was due ${formatDateLong(isoDate)}` };
  if (isoDate === today) return { tone: 'today', chip: 'Today', text: `Arriving today, ${formatDateLong(isoDate)}` };
  if (isoDate === tomorrow) return { tone: 'soon', chip: 'Tomorrow', text: `Arriving ${formatDateLong(isoDate)}` };
  return { tone: 'soon', chip: 'Upcoming', text: `Arriving ${formatDateLong(isoDate)}` };
}

// Shown once per login to booking staff: rooms where a guest is still in past
// their check-out while the next guest booked into that room is due.
export default function OverstayConflictsModal({ conflicts, onOpenChart, onDismiss }) {
  const many = conflicts.length > 1;
  return (
    <ActionModal
      open={conflicts.length > 0}
      tone="warning"
      title={many ? `${conflicts.length} rooms needed for new guests` : 'Room needed for a new guest'}
      message="The current guest has not checked out, but the next guest is due. Check the guest out, or move the new booking to another room."
      confirmLabel="Open room chart"
      cancelLabel="Later"
      dismissOnBackdrop={false}
      onConfirm={onOpenChart}
      onCancel={onDismiss}
    >
      <ul className="oc-list">
        {conflicts.map((c) => {
          const a = arrival(c.nextCheckInDate);
          return (
            <li key={c.bookingRoomId} className="oc-card">
              <div className="oc-card__room">
                <span className="oc-card__room-label">Room</span>
                <span className="oc-card__room-no">{c.roomNumber}</span>
              </div>
              <div className="oc-card__rows">
                <div className="oc-row">
                  <span className="oc-row__dot oc-row__dot--out" aria-hidden="true" />
                  <div className="oc-row__text">
                    <span className="oc-row__label">Still in the room</span>
                    <strong className="oc-row__name">{c.guestName}</strong>
                    <span className="oc-row__meta">
                      Check-out was {formatDateLong(c.checkOutDate)} · {c.overstayNights} extra night
                      {c.overstayNights === 1 ? '' : 's'}
                    </span>
                  </div>
                </div>
                <div className="oc-row">
                  <span className="oc-row__dot oc-row__dot--in" aria-hidden="true" />
                  <div className="oc-row__text">
                    <span className="oc-row__label">Booked next</span>
                    <strong className="oc-row__name">{c.nextGuestName}</strong>
                    <span className="oc-row__meta">{a.text}</span>
                  </div>
                  <span className={`oc-chip oc-chip--${a.tone}`}>{a.chip}</span>
                </div>
              </div>
            </li>
          );
        })}
      </ul>
    </ActionModal>
  );
}
