import BillDocument from './BillDocument';
import { roomSections } from './multiRoom';
import IconButton from '../../components/IconButton';
import { EyeIcon } from '../../components/ActionIcons';
import './stayDetails.css';
import { formatPrice } from './priceFormat';
import { describeAdvance } from './paymentSplit';
import {
  VEHICLE_TYPE_LABEL,
  describeParty,
  formatDateLong,
  formatDateTime,
  formatLateBy,
  idProofLabel,
  outstandingBeforeTax,
  formatCheckOutLong,
} from './stayFormat';

const ROOM_STATUS_LABEL = {
  BOOKED: 'Reserved',
  CHECKED_IN: 'Checked in',
  CHECKED_OUT: 'Checked out',
  CANCELLED: 'Cancelled',
};

// Everything known about a stay, read-only, laid out as the five sections the
// booking was taken through. Shared rather than re-rendered per screen: the
// tape chart and the billing queue both have to answer "what is this stay",
// and two answers to that question is one too many.
//
// The ID-proof "View" links only appear when the caller supplies a handler.
// Billing staff read this to decide what to charge, not to inspect a guest's
// documents, and the routes behind those links want a different permission.
const formatNightDate = (key) =>
  new Date(`${String(key).slice(0, 10)}T00:00:00`).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' });

// The night after a room's last night is the day it checks out.
const addOneNight = (key) => {
  const d = new Date(`${String(key).slice(0, 10)}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + 1);
  return d.toISOString().slice(0, 10);
};

export default function StayDetails({
  booking,
  idProofError = '',
  onViewIdProof,
  onViewGuestIdProof,
  onClearFoodLockout,
  clearingLockout = false,
  // The billing modal works out the real balance due, with tax, a few rows
  // further down its own screen. Two answers to "what is owed" in one modal —
  // one of them a pre-tax estimate — is one too many, so that caller turns
  // this off.
  showOutstanding = true,
  // Given by the booking screen so each room of a multi-room stay can carry its
  // own check-in / check-out buttons; billing reads the stay without them.
  renderRoomActions = null,
}) {
  // Whether what was taken at booking was the whole stay. Read off the two
  // figures rather than stored: the server allows an advance equal to the
  // stay, and once it is, "advance" is the wrong word for it everywhere the
  // desk reads this — there is nothing left to collect.
  // Food the desk has added to this stay's room bill and no bill carries yet.
  // Food that is merely ordered stays out of what is still to collect until it
  // is added, from Food ordered below.
  const foodOrdersOpen = (booking.foodOrders || []).filter((o) => !o.billed && o.onRoomBill);
  const foodNotAdded = (booking.foodOrders || []).filter((o) => !o.billed && !o.onRoomBill);
  // Completed services the desk put on this stay's room bill, not billed yet.
  const servicesOpen = (booking.serviceUsages || []).filter((u) => !u.billed && u.onRoomBill && u.status === 'COMPLETED');
  const servicesOpenTotal = Math.round(servicesOpen.reduce((sum, u) => sum + u.amount, 0) * 100) / 100;
  const foodOpenTotal = Math.round(foodOrdersOpen.reduce((sum, o) => sum + o.subtotal, 0) * 100) / 100;
  // Bar orders posted to this stay's room bill, not billed yet.
  const barOpen = (booking.barOrders || []).filter((o) => !o.billed && o.onRoomBill);
  const barOpenTotal = Math.round(barOpen.reduce((sum, o) => sum + o.amount, 0) * 100) / 100;
  const paidInFull =
    booking.advanceAmount != null &&
    booking.totalPrice != null &&
    Math.round(booking.advanceAmount * 100) >= Math.round(booking.totalPrice * 100);

  return (
    <div className="stay-details">
      <div className="form-section">
        <div className="form-section__title">
          <span className="form-section__num">1</span>Stay &amp; room
        </div>
        {/* Label above value, in the same grid the form lays its
            fields out in — so a fact sits exactly where the field
            that captured it does, and Edit is a change of control
            rather than a change of layout. */}
        {/* A stay of several rooms lists each with its own dates, price and
            state — they can arrive and leave on different days. */}
        {booking.rooms?.length > 1 && (
          <div className="booking-detail__rooms">
            {booking.rooms.map((room) => (
              <div className="booking-detail__room" key={room.bookingRoomId}>
                <div className="booking-detail__room-main">
                  <strong>Room {room.roomNumber}</strong> · {room.categoryName}
                  {room.bedLabels?.length > 0 && ` · ${room.bedLabels.join(', ')}`}
                  <div className="booking-detail__room-meta">
                    {formatDateLong(room.checkInDate)} – {formatCheckOutLong(room.checkOutDate)}
                    {' · '}
                    {formatPrice(room.totalPrice)}
                    {' · '}
                    {ROOM_STATUS_LABEL[room.status] ?? room.status}
                    {room.actualCheckOutAt && ` · left ${formatDateTime(room.actualCheckOutAt)}`}
                    {room.switchableCharges?.length > 0 &&
                      ` · ${room.switchableCharges
                        .map((c) => (c.quantity > 1 ? `${c.name} ×${c.quantity}` : c.name))
                        .join(', ')}`}
                    {room.status === 'CHECKED_IN' && room.foodPin && ` · Food PIN ${room.foodPin}`}
                  </div>
                </div>
                {renderRoomActions && (
                  <div className="booking-detail__room-actions">{renderRoomActions(room)}</div>
                )}
              </div>
            ))}
          </div>
        )}
        <div className="detail-facts">
          <div className="detail-fact">
            <span className="detail-fact__label">Room</span>
            <span className="detail-fact__value">
              {booking.rooms?.length > 1
                ? `${booking.rooms.length} rooms · ${booking.roomNumbers}`
                : `${booking.roomNumber} · ${booking.categoryName}`}
            </span>
          </div>
          <div className="detail-fact">
            <span className="detail-fact__label">Dates</span>
            <span className="detail-fact__value">
              {formatDateLong(booking.checkInDate)} –{' '}
              {formatCheckOutLong(booking.checkOutDate)}
              {booking.nights?.length > 0 && (
                <span className="bookings-panel__muted">
                  {' · '}
                  {booking.nights.length}{' '}
                  {booking.nights.length === 1 ? 'night' : 'nights'}
                </span>
              )}
            </span>
          </div>
          {/* What the guest booked is above; this is what actually
              happened. Blanks are spelled out rather than dashed — "—"
              makes a reader stop and work out whether the guest hasn't
              arrived or the arrival simply wasn't recorded. */}
          <div className="detail-fact">
            <span className="detail-fact__label">Came in</span>
            <span className="detail-fact__value">
              {booking.actualCheckInAt
                ? formatDateTime(booking.actualCheckInAt)
                : 'Not arrived yet'}
            </span>
          </div>
          <div className="detail-fact">
            <span className="detail-fact__label">Left</span>
            <span className="detail-fact__value">
              {booking.actualCheckOutAt
                ? formatDateTime(booking.actualCheckOutAt)
                : booking.actualCheckInAt
                  ? 'Still staying'
                  : 'Not arrived yet'}
            </span>
          </div>
          {formatLateBy(booking.lateCheckoutMinutes) && (
            <div className="detail-fact">
              <span className="detail-fact__label">Left late by</span>
              <span className="detail-fact__value">
                {formatLateBy(booking.lateCheckoutMinutes)}
                {/* "agreed", not "charged" — this is what reception
                    settled on at the door. Whether it reached the
                    guest's bill is the billing desk's call. */}
                <span className="bookings-panel__muted">
                  {' · '}
                  {booking.lateCheckoutCharge > 0
                    ? `${formatPrice(booking.lateCheckoutCharge)} agreed`
                    : 'no charge taken'}
                </span>
              </span>
            </div>
          )}
          {booking.switchableCharges.length > 0 && (
            <div className="detail-fact detail-fact--wide">
              <span className="detail-fact__label">Extras</span>
              <span className="detail-fact__value">
                {booking.switchableCharges
                  .map((c) => (c.quantity > 1 ? `${c.name} ×${c.quantity}` : c.name))
                  .join(' · ')}
              </span>
            </div>
          )}
          {/* Full width: the PIN carries an instruction to read out,
              and sometimes an unlock button. */}
          {booking.status === 'CHECKED_IN' && booking.foodPin && !(booking.rooms?.length > 1) && (
            <div className="detail-fact detail-fact--wide">
              <span className="detail-fact__label">Food PIN</span>
              <div className="bookings-panel__pin">
                <span className="bookings-panel__pin-value">{booking.foodPin}</span>
                {booking.foodOrderingLockedUntil ? (
                  <span className="badge badge--off">Locked</span>
                ) : null}
              </div>
              <div className="bookings-panel__pin-hint">
                {booking.foodOrderingLockedUntil ? (
                  <>
                    Too many wrong PINs — ordering is blocked for this room.
                    <button
                      type="button"
                      className="bookings-panel__link-btn"
                      onClick={onClearFoodLockout}
                      disabled={clearingLockout}
                    >
                      {clearingLockout ? 'Clearing…' : 'Unlock now'}
                    </button>
                  </>
                ) : (
                  'Read this out to the guest — they need it to order food from the QR code.'
                )}
              </div>
            </div>
          )}
        </div>
      </div>

      <div className="form-section">
        <div className="form-section__title">
          <span className="form-section__num">2</span>Guest details
        </div>
        <div className="booking-form__party-summary">
          <span className="booking-form__party-total">
            {booking.numGuests} guest{booking.numGuests === 1 ? '' : 's'}
          </span>
          <span className="booking-form__party-split">
            {describeParty(
              booking.numGuests - booking.childCount,
              booking.childCount
            )}
          </span>
        </div>
        {/* One row per person, the same order the party editor lists
            them in: the primary guest first, then adults, then
            children. The role sits under the name rather than beside
            it so a long name and a long ID type can't collide. */}
        <div className="detail-people">
          <div className="detail-person">
            <span className="detail-person__name">
              {booking.guestName}
              <span className="detail-person__role">Primary guest</span>
            </span>
            <span className="detail-person__meta">
              {booking.guestPhone}
              {booking.idProofType && ` · ${idProofLabel(booking.idProofType)}`}
              {booking.hasIdProofDocument && onViewIdProof && (
                <IconButton
                  label="View ID proof"
                  icon={<EyeIcon />}
                  onClick={onViewIdProof}
                />
              )}
            </span>
          </div>
          {booking.guests.map((g) => (
            <div className="detail-person" key={g.id}>
              <span className="detail-person__name">
                {g.name}
                {g.isChild && <span className="detail-person__role">Child</span>}
              </span>
              <span className="detail-person__meta">
                {[g.phone, g.idProofType && idProofLabel(g.idProofType)]
                  .filter(Boolean)
                  .join(' · ') || 'No details on file'}
                {g.hasIdProofDocument && onViewGuestIdProof && (
                  <IconButton
                    label={`View ID proof for ${g.name}`}
                    icon={<EyeIcon />}
                    onClick={() => onViewGuestIdProof(g.id)}
                  />
                )}
              </span>
            </div>
          ))}
        </div>
        {idProofError && <div className="form-banner form-banner--error">{idProofError}</div>}
      </div>

      {/* Sections 3 and 4 share a row the way they do on the form —
          both are usually short, and stacked they push the money down
          the modal. Stated even when empty: "no advance" is an answer
          reception is asked for, and a missing row isn't one. */}
      <div className="booking-form__optional">
        <div className="form-section">
          <div className="form-section__title">
            <span className="form-section__num">3</span>
            {paidInFull ? 'Payment' : 'Advance payment'}
          </div>
          {booking.advanceAmount != null ? (
            <div className="detail-facts">
              <div className="detail-fact">
                <span className="detail-fact__label">{paidInFull ? 'Paid in full' : 'Taken'}</span>
                <span className="detail-fact__value">
                  {formatPrice(booking.advanceAmount)}
                  <span className="bookings-panel__muted">
                    {' · '}
                    {describeAdvance(booking.advancePaymentLines, booking.advancePaymentMethod)}
                  </span>
                </span>
              </div>
              {/* Only ever set for UPI and card — it is the number
                  the settlement statement is reconciled against. */}
              {booking.advanceReference && (
                <div className="detail-fact detail-fact--wide">
                  <span className="detail-fact__label">Transaction no.</span>
                  <span className="detail-fact__value">{booking.advanceReference}</span>
                </div>
              )}
              {/* How the cancellation settled the advance. Only on stays whose
                  cancellation answered the question — older ones recorded
                  nothing, and inventing figures for them would be worse. */}
              {booking.status === 'CANCELLED' && booking.refundAmount != null && (
                <>
                  <div className="detail-fact">
                    <span className="detail-fact__label">Refunded</span>
                    <span className="detail-fact__value">
                      {formatPrice(booking.refundAmount)}
                      {booking.refundPaymentMethod && (
                        <span className="bookings-panel__muted"> · {booking.refundPaymentMethod}</span>
                      )}
                    </span>
                  </div>
                  <div className="detail-fact">
                    <span className="detail-fact__label">Cancellation charge</span>
                    <span className="detail-fact__value">{formatPrice(booking.cancellationCharge ?? 0)}</span>
                  </div>
                </>
              )}
              {booking.status === 'CANCELLED' && booking.cancelReason && (
                <div className="detail-fact detail-fact--wide">
                  <span className="detail-fact__label">Cancelled because</span>
                  <span className="detail-fact__value">{booking.cancelReason}</span>
                </div>
              )}
            </div>
          ) : (
            <>
              <p className="detail-empty">No advance taken.</p>
              {booking.status === 'CANCELLED' && (booking.cancelReason || booking.cancellationCharge > 0) && (
                <div className="detail-facts">
                  {/* A fee taken at the desk while cancelling — there was no
                      advance to keep it from, so it carries its own tender. */}
                  {booking.cancellationCharge > 0 && (
                    <div className="detail-fact">
                      <span className="detail-fact__label">Cancellation charge</span>
                      <span className="detail-fact__value">
                        {formatPrice(booking.cancellationCharge)}
                        {booking.cancellationChargePaymentMethod && (
                          <span className="bookings-panel__muted">
                            {' · '}
                            {booking.cancellationChargePaymentMethod}
                          </span>
                        )}
                      </span>
                    </div>
                  )}
                  {booking.cancelReason && (
                    <div className="detail-fact detail-fact--wide">
                      <span className="detail-fact__label">Cancelled because</span>
                      <span className="detail-fact__value">{booking.cancelReason}</span>
                    </div>
                  )}
                </div>
              )}
            </>
          )}
        </div>

        <div className="form-section">
          <div className="form-section__title">
            <span className="form-section__num">4</span>Vehicles
          </div>
          {booking.vehicles.length === 0 ? (
            <p className="detail-empty">None on file.</p>
          ) : (
            <div className="detail-people">
              {booking.vehicles.map((v) => (
                <div className="detail-person" key={v.number}>
                  <span className="detail-person__name">{v.number}</span>
                  <span className="detail-person__meta">
                    {v.type ? VEHICLE_TYPE_LABEL[v.type] : 'Type not recorded'}
                  </span>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>

      {/* What the stay costs and what has been paid against it, from the
          rates frozen when the booking was taken. Composed of rates rather
          than of dates: a guest querying their bill asks what the room cost a
          night and what the extras were, not what each individual night came
          to — and a stay crossing a season shows that in its lines. */}
      <div className="form-section">
        <div className="form-section__title">
          <span className="form-section__num">5</span>Price breakdown
        </div>
        <div className="sim-result pb">
          {/* ROOM — what those nightly figures are made of: the base rate, any
              season on top, each extra, the discount, summed across the nights each
              one applied to. Read from the booking's own snapshot, so it says what
              was charged even if a season or an extra has been re-priced since. */}
          <div className="pb__group">Room</div>
          {(() => {
            const row = (line, label = line.label) => (
              <div className="sim-result__line sim-result__line--part" key={label}>
                <span>
                  {label}
                  {line.nights > 1 && line.amount > 0 && (
                    <span className="sim-result__part-nights">× {line.nights} nights</span>
                  )}
                </span>
                <span>{formatPrice(line.amount)}</span>
              </div>
            );
            const rooms = roomSections(booking.roomCharges);
            // Rooms on their own dates say so; rooms sharing the stay don't repeat it.
            const datesDiffer = rooms && new Set(rooms.map((r) => `${r.base.firstDate}|${r.base.lastDate}`)).size > 1;
            if (!rooms) return booking.roomCharges?.map((line) => row(line));
            // One block per room, as the bill prints it: the room and its nights,
            // then its own rate and extras, then what that room came to.
            return rooms.map(({ room, base, extras }) => (
              <div className="pb__room" key={room}>
                <div className="pb__room-head">
                  <strong>
                    Room {room} · {base.nights} {base.nights === 1 ? 'night' : 'nights'}
                  </strong>
                  {datesDiffer && base.firstDate && (
                    <span>
                      {formatNightDate(base.firstDate)} → {formatNightDate(addOneNight(base.lastDate))}
                    </span>
                  )}
                </div>
                {[base, ...extras].map((line) => row(line))}
                <div className="sim-result__line pb__room-total">
                  <span>Room {room} total</span>
                  <span>{formatPrice([base, ...extras].reduce((sum, l) => sum + l.amount, 0))}</span>
                </div>
              </div>
            ));
          })()}
          <div className="pb__sub">
            <span>Room charge for {booking.nights?.length === 1 ? 'the night' : 'all nights'}</span>
            <span>{formatPrice(booking.totalPrice)}</span>
          </div>
          {booking.lateCheckoutCharge > 0 && (
            <div className="sim-result__line">
              <span>Agreed for leaving late</span>
              <span>{formatPrice(booking.lateCheckoutCharge)}</span>
            </div>
          )}

          {/* FOOD — everything this stay has ordered that is not on a bill yet:
              room service, and table food moved onto the room. Cancelled orders are
              not in the list the server sends. Orders still being cooked count too,
              and say so, because they will be on the bill. */}
          {foodOrdersOpen.length > 0 && (
            <>
              <div className="pb__group">Food</div>
              {foodOrdersOpen.map((o) => (
                <div className="sim-result__line sim-result__line--part" key={o.id}>
                  <span>
                    Order #{o.orderNumber}
                    <span className="sim-result__part-nights">
                      {o.origin === 'ROOM_SERVICE' ? 'room service' : `from ${o.placedFrom || 'restaurant'}`}
                      {o.status !== 'DELIVERED' ? ' · in progress' : ''}
                    </span>
                  </span>
                  <span>{formatPrice(o.subtotal)}</span>
                </div>
              ))}
              <div className="pb__sub">
                <span>Food ordered</span>
                <span>{formatPrice(foodOpenTotal)}</span>
              </div>
            </>
          )}

          {servicesOpen.length > 0 && (
            <>
              <div className="pb__group">Services</div>
              {servicesOpen.map((u) => (
                <div className="sim-result__line sim-result__line--part" key={u.id}>
                  <span>
                    {u.name}
                    {/* Rate × quantity, as the room lines say rate × nights. The
                        rate is the one snapshotted when the service was used.
                        A × headcount only appears when more than one person
                        shared the use — the common solo case stays unchanged. */}
                    <span className="sim-result__part-nights">
                      {formatPrice(u.unitPrice ?? u.amount / (u.quantity * (u.headcount || 1)))} per {u.unitLabel} ×{' '}
                      {u.quantity}
                      {u.headcount > 1 ? ` × ${u.headcount} people` : ''}
                      {u.gstRatePercent > 0 ? ` · incl. ${u.gstRatePercent}% GST` : ''}
                    </span>
                  </span>
                  <span>{formatPrice(u.amount)}</span>
                </div>
              ))}
              <div className="pb__sub">
                <span>
                  Services used · {servicesOpen.length} {servicesOpen.length === 1 ? 'item' : 'items'}
                </span>
                <span>{formatPrice(servicesOpenTotal)}</span>
              </div>
            </>
          )}

          {barOpen.length > 0 && (
            <>
              <div className="pb__group">Bar</div>
              {barOpen.map((o) => (
                <div className="sim-result__line sim-result__line--part" key={o.id}>
                  <span>
                    Bar order #{o.orderNumber}
                    <span className="sim-result__part-nights">
                      {o.food > 0 ? `drinks ${formatPrice(o.drinks)} + food ${formatPrice(o.food)}` : 'drinks'}
                    </span>
                  </span>
                  <span>{formatPrice(o.amount)}</span>
                </div>
              ))}
              <div className="pb__sub">
                <span>Bar · {barOpen.length} {barOpen.length === 1 ? 'order' : 'orders'}</span>
                <span>{formatPrice(barOpenTotal)}</span>
              </div>
            </>
          )}

          {/* PAYMENTS */}
          {(booking.advanceAmount != null || foodOrdersOpen.length > 0 || servicesOpen.length > 0 || barOpen.length > 0) && <div className="pb__group">Payments</div>}
          {booking.advanceAmount != null && (
            <div className="sim-result__line">
              <span>
                {paidInFull ? 'Paid in full at booking' : 'Advance already paid'}
                <span className="bookings-panel__muted">
                  {' · '}
                  {describeAdvance(booking.advancePaymentLines, booking.advancePaymentMethod)}
                  {booking.advanceReference ? ` · ${booking.advanceReference}` : ''}
                </span>
              </span>
              <span>− {formatPrice(booking.advanceAmount)}</span>
            </div>
          )}

          {/* Only while the stay is still unbilled. Once a bill exists it is the
              answer to "what is owed", and a pre-tax guess sitting beside it would
              be a second, wrong one. */}
          {showOutstanding && !booking.invoice && (
            <div className="pb__due">
              <div>
                <span>Still to collect</span>
                <small>
                  {'Room' + (booking.lateCheckoutCharge > 0 ? ' + late checkout' : '') + (foodOrdersOpen.length > 0 ? ' + food' : '') + (servicesOpen.length > 0 ? ' + services' : '') + (barOpen.length > 0 ? ' + bar' : '') + ' − advance'}
                </small>
              </div>
              <strong>{formatPrice(outstandingBeforeTax(booking) + foodOpenTotal + servicesOpenTotal + barOpenTotal)}</strong>
            </div>
          )}
        </div>
        {foodNotAdded.length > 0 && !booking.invoice && (
          <p className="bookings-panel__hint">
            {foodNotAdded.length} food order{foodNotAdded.length === 1 ? ' is' : 's are'} not on the room bill yet ({formatPrice(foodNotAdded.reduce((n, o) => n + o.subtotal, 0))}). Add {foodNotAdded.length === 1 ? 'it' : 'them'} from Food ordered below to include {foodNotAdded.length === 1 ? 'it' : 'them'} here.
          </p>
        )}
        {showOutstanding && !booking.invoice && (
          <p className="bookings-panel__hint">
            Before GST — tax is worked out on the bill, night by night, when it is issued.
          </p>
        )}
      </div>

      {/* The issued document itself, rendered by the same component
          the bills screen and the printout use. Reception is asked
          what a guest was charged while looking at this screen, and
          the booking must not become a second opinion on it. */}
      {booking.invoice && (
        <div className="form-section">
          <div className="form-section__title">
            Bill {booking.invoice.invoiceNumber}
          </div>
          <div className="bill-print-target">
            <BillDocument invoice={booking.invoice} />
          </div>
        </div>
      )}
    </div>
  );
}
