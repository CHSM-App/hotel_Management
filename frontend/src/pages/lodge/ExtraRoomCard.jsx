import { useEffect, useState } from 'react';
import { apiGet, ApiError } from '../../lib/api';
import { formatPrice, floorLabel } from './priceFormat';
import { isHiddenExtra, selectionOf, toggleSelection, withAgreedAmount, withQuantity } from './chargeSelections';
import PageLoader from '../../components/PageLoader';
import QtyStepper from '../../components/QtyStepper';
import StayDates from './StayDates';
import CheckInRoomStatus from './CheckInRoomStatus';
import Req from '../../components/RequiredMark';
import { Ico, ICO_BED, ICO_PEOPLE, ICO_STAR, RoomBadge } from './roomIcons';

// One further room of a multi-room booking: which room, its beds if it is a
// dormitory, its extras, an optional agreed rate, and — when the booking's rooms
// don't all share dates — its own check-in and check-out. It asks the server
// which rooms are free for ITS dates, so a room can be free for its shorter stay
// even where the booking as a whole runs longer.
export default function ExtraRoomCard({
  room,
  index,
  // How many rooms the booking holds, for "2 of 3".
  total = 0,
  // Today's date, to show housekeeping's status only for a room arriving today.
  today = '',
  token,
  dates,
  sameDates,
  pastMode = false,
  hideExtras = false,
  editingBookingId,
  takenRoomIds,
  // The message the last failed save left against one of this card's controls
  // (by control id), or null — the form focuses the control, this says why.
  errorFor,
  onChange,
  onRemove,
  lockPrices = false,
}) {
  const [rooms, setRooms] = useState(null);
  const [error, setError] = useState('');
  const [note, setNote] = useState('');
  const [beds, setBeds] = useState(null);
  const [bedsError, setBedsError] = useState('');

  // Once a room has left, nothing about it can change; one that has arrived can
  // still be extended or have its extras corrected, but not be taken off.
  const settled = room.status === 'CHECKED_OUT';
  const removable = !room.status || room.status === 'BOOKED';
  const arrived = room.status === 'CHECKED_IN';

  const validRange = dates.checkInDate && dates.checkOutDate && dates.checkOutDate > dates.checkInDate;

  useEffect(() => {
    if (!validRange) return undefined;
    let current = true;
    const path = editingBookingId
      ? `/bookings/${editingBookingId}/available-rooms?checkOutDate=${dates.checkOutDate}&checkInDate=${dates.checkInDate}`
      : `/bookings/available-rooms?checkInDate=${dates.checkInDate}&checkOutDate=${dates.checkOutDate}`;
    apiGet(path, { token })
      .then((data) => {
        if (!current) return;
        setRooms(data.rooms);
        setError('');
        const chosen = room.roomId && data.rooms.find((r) => String(r.id) === String(room.roomId));
        if (room.roomId && !chosen) {
          setNote(`That room isn’t free for ${dates.checkInDate} to ${dates.checkOutDate} — choose another.`);
          onChange({ roomId: '', bedIds: [], switchableCharges: [], meta: null });
        } else {
          setNote('');
        }
      })
      .catch((err) => {
        if (!current) return;
        setRooms([]);
        setError(err instanceof ApiError ? err.message : 'Could not load available rooms.');
      });
    return () => {
      current = false;
    };
    // The card re-asks when its dates move; the room it holds is re-checked then.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [dates.checkInDate, dates.checkOutDate, editingBookingId]);

  const selected = rooms?.find((r) => String(r.id) === String(room.roomId));

  // The form totals capacity and names rooms from this, without holding every
  // card's room list itself.
  useEffect(() => {
    if (!selected) return;
    const meta = {
      roomNumber: selected.roomNumber,
      maxOccupancy: selected.maxOccupancy ?? null,
      isDormitory: Boolean(selected.isDormitory),
      categoryName: selected.categoryName,
    };
    if (
      !room.meta ||
      room.meta.roomNumber !== meta.roomNumber ||
      room.meta.maxOccupancy !== meta.maxOccupancy ||
      room.meta.isDormitory !== meta.isDormitory
    ) {
      onChange({ meta });
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [selected?.id, selected?.maxOccupancy, selected?.isDormitory]);

  useEffect(() => {
    // Nothing to fetch off a dormitory room; the bed grid below is only drawn for one.
    if (!selected?.isDormitory || !validRange) return undefined;
    let current = true;
    const bookingIdParam = editingBookingId ? `&bookingId=${editingBookingId}` : '';
    apiGet(
      `/bookings/available-beds?roomId=${selected.id}&checkInDate=${dates.checkInDate}&checkOutDate=${dates.checkOutDate}${bookingIdParam}`,
      { token }
    )
      .then((data) => {
        if (!current) return;
        setBeds(data);
        setBedsError('');
        // A bed picked against earlier dates may have gone. The booking's own
        // beds are already excluded from isTaken server-side (bookingIdParam
        // above), so this only strips beds genuinely lost to someone else.
        const stillFree = room.bedIds.filter((id) =>
          data.beds.some((b) => String(b.id) === String(id) && !b.isTaken)
        );
        if (stillFree.length !== room.bedIds.length) onChange({ bedIds: stillFree });
      })
      .catch((err) => {
        if (!current) return;
        setBeds(null);
        setBedsError(err instanceof ApiError ? err.message : 'Could not load beds for this room.');
      });
    return () => {
      current = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [selected?.id, selected?.isDormitory, dates.checkInDate, dates.checkOutDate, editingBookingId]);

  const toggleBed = (bedId) => {
    const on = room.bedIds.some((id) => String(id) === String(bedId));
    onChange({
      bedIds: on ? room.bedIds.filter((id) => String(id) !== String(bedId)) : [...room.bedIds, String(bedId)],
    });
  };

  const choices = (rooms ?? []).filter(
    (r) => String(r.id) === String(room.roomId) || !takenRoomIds.has(String(r.id))
  );

  // Room select + its notes: the column beside this room's own dates.
  const roomField = error ? null : !sameDates ? (
    <div className="field">
      <label htmlFor={`extraRoom-${room.key}`}>
        <Ico d={ICO_BED} size={15} /> Room
        <Req />
      </label>
      <select
        id={`extraRoom-${room.key}`}
        value={room.roomId}
        disabled={!rooms || settled}
        onChange={(e) => {
          setNote('');
          onChange({ roomId: e.target.value, bedIds: [], switchableCharges: [], meta: null });
        }}
      >
        <option value="">{rooms ? 'Choose a room' : 'Loading…'}</option>
        {choices.map((r) => (
          <option key={r.id} value={r.id}>
            {r.roomNumber} — {r.categoryName}
            {r.floor ? ` · ${floorLabel(r.floor)}` : ''}
          </option>
        ))}
      </select>
      {note ? (
        <p className="field__error">{note}</p>
      ) : (
        errorFor?.(`extraRoom-${room.key}`) && <p className="field__error">{errorFor(`extraRoom-${room.key}`)}</p>
      )}
      {rooms && choices.length === 0 && !room.roomId && (
        <p className="bookings-panel__hint">No more rooms are free for these dates.</p>
      )}
    </div>
  ) : null;

  return (
    <details className="room-card" open data-testid={`extra-room-${index}`}>
      <summary className="room-card__head">
        <RoomBadge />
        <strong>{selected || room.meta ? `Room ${selected?.roomNumber ?? room.meta.roomNumber}` : 'Choose a room'}</strong>
        {(selected || room.meta) && (
          <span className="room-card__sub">{selected?.categoryName ?? room.meta.categoryName}</span>
        )}
        {/* Housekeeping's word on the room, as on the first room's card. */}
        {validRange && room.roomId && dates.checkInDate === today && (
          <CheckInRoomStatus
            inline
            token={token}
            rooms={[{ roomId: room.roomId, roomNumber: selected?.roomNumber ?? room.meta?.roomNumber }]}
          />
        )}
        {total > 1 && <span className="room-card__count">{index + 2} of {total}</span>}
        {room.status && <span className="room-card__state">{room.status.replace('_', ' ').toLowerCase()}</span>}
        <button
          type="button"
          className="room-card__remove"
          onClick={(e) => {
            // In the summary: this must not also fold the card.
            e.preventDefault();
            e.stopPropagation();
            onRemove();
          }}
          disabled={!removable}
          title={removable ? 'Take this room off the booking' : 'Only a room that has not checked in can be removed'}
        >
          Remove
        </button>
        <span className="room-card__chev" aria-hidden="true" />
      </summary>
      <div className="room-card__body">
        {!sameDates ? (
          <StayDates
            required
            ids={[`extraIn-${room.key}`, `extraOut-${room.key}`]}
            checkIn={room.checkInDate}
            checkOut={room.checkOutDate}
            lockIn={arrived}
            disabled={settled}
            aside={roomField}
            outError={errorFor?.(`extraOut-${room.key}`) && <p className="field__error">{errorFor(`extraOut-${room.key}`)}</p>}
            onChange={(checkInDate, checkOutDate) => onChange({ checkInDate, checkOutDate })}
          />
        ) : (
          (note || errorFor?.(`extraRoom-${room.key}`)) && (
            <p className="field__error">{note || errorFor(`extraRoom-${room.key}`)}</p>
          )
        )}

        {pastMode && (
          <div className="field-row">
            <div className="field">
              <label htmlFor={`extraInTime-${room.key}`}>Checked in at</label>
              <input
                id={`extraInTime-${room.key}`}
                type="time"
                value={room.pastInTime ?? '14:00'}
                onChange={(e) => onChange({ pastInTime: e.target.value })}
              />
            </div>
            <div className="field">
              <label htmlFor={`extraOutTime-${room.key}`}>Checked out at</label>
              <input
                id={`extraOutTime-${room.key}`}
                type="time"
                value={room.pastOutTime ?? '11:00'}
                onChange={(e) => onChange({ pastOutTime: e.target.value })}
              />
              {errorFor?.(`extraOutTime-${room.key}`) && (
                <p className="field__error">{errorFor(`extraOutTime-${room.key}`)}</p>
              )}
            </div>
          </div>
        )}

        {error && <div className="form-banner form-banner--error">{error}</div>}

        {selected && (
          <div className="booking-form__room-meta">
            <div className="booking-form__chips">
              <span className="booking-form__chip booking-form__chip--rate">
                {formatPrice(selected.categoryBasePrice)}/night
              </span>
              {selected.maxOccupancy && (
                <span className="booking-form__chip">
                  <Ico d={ICO_PEOPLE} />
                  Capacity: {selected.maxOccupancy}
                </span>
              )}
            </div>
          </div>
        )}

        {selected?.isDormitory && (
          <div className="field">
            <label>Bed{room.bedIds.length > 1 ? 's' : ''}</label>
            {bedsError && <div className="form-banner form-banner--error">{bedsError}</div>}
            {!beds && !bedsError && <PageLoader inline label="Loading beds" />}
            {beds && (
              <div className="booking-form__bed-grid">
                {beds.beds.map((bed) => {
                  const on = room.bedIds.some((id) => String(id) === String(bed.id));
                  const disabled = (bed.isTaken && !on) || settled;
                  return (
                    <button
                      type="button"
                      key={bed.id}
                      className={`booking-form__bed-option${on ? ' booking-form__bed-option--selected' : ''}${
                        disabled ? ' booking-form__bed-option--disabled' : ''
                      }`}
                      disabled={disabled}
                      aria-pressed={on}
                      onClick={() => toggleBed(bed.id)}
                    >
                      <span className="booking-form__bed-label">{bed.bedLabel}</span>
                      <span className="booking-form__bed-state">{on ? 'Selected' : bed.isTaken ? 'Taken' : 'Free'}</span>
                    </button>
                  );
                })}
              </div>
            )}
          </div>
        )}

        {!hideExtras && selected && !selected.isDormitory && selected.switchableCharges.length > 0 && (
          <div className="field">
            <label>
              <Ico d={ICO_STAR} size={13} /> Extras
            </label>
            <div className="checkbox-grid checkbox-grid--fit">
              {selected.switchableCharges.map((charge) => {
                const selection = selectionOf(room.switchableCharges, charge.id);
                if (isHiddenExtra(room.switchableCharges, charge)) return null;
                return (
                  <label className="checkbox-chip" key={charge.id}>
                    <input
                      type="checkbox"
                      checked={Boolean(selection)}
                      onChange={() => onChange({ switchableCharges: toggleSelection(room.switchableCharges, charge.id, selected.switchableCharges) })}
                    />
                    {charge.name} ({formatPrice(charge.chargePerNight)}/night)
                    {selection && charge.isCounter && (
                      <QtyStepper
                        label={charge.name}
                        value={selection.quantity}
                        onChange={(quantity) =>
                          onChange({
                            switchableCharges: withQuantity(
                              lockPrices ? withAgreedAmount(room.switchableCharges, charge.id, '') : room.switchableCharges,
                              charge.id,
                              quantity
                            ),
                          })
                        }
                      />
                    )}
                  </label>
                );
              })}
            </div>
          </div>
        )}
      </div>
    </details>
  );
}
