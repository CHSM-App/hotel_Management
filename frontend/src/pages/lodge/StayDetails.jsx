import BillDocument from './BillDocument';
import { roomSections } from './multiRoom';
import { EyeIcon } from '../../components/ActionIcons';
import {
  BedIcon,
  UsersIcon,
  ReceiptIcon,
} from '../../components/StaySummaryIcons';
import './stayDetails.css';
import { channelInfo } from './otaChannels';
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

// The body of the one Stay Details modal, opened from both the tape chart and
// the guest register: a glance strip, what needs attention, then the stay on
// the left and its money on the right. The modal itself (Bookings.jsx) owns
// the header, the footer actions and everything that changes the booking.
const formatNightDate = (key) =>
  new Date(`${String(key).slice(0, 10)}T00:00:00`).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' });

// The night after a room's last night is the day it checks out.
const addOneNight = (key) => {
  const d = new Date(`${String(key).slice(0, 10)}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + 1);
  return d.toISOString().slice(0, 10);
};

function Section({ icon, title, extra, children }) {
  return (
    <section className="sdm-card">
      <h4 className="sdm-card__title">
        <span className="sdm-card__icon" aria-hidden="true">{icon}</span>
        {title}
        {extra && <span className="sdm-card__extra">{extra}</span>}
      </h4>
      {children}
    </section>
  );
}

function Tile({ label, value, note, tone }) {
  return (
    <div className={`sdm-tile${tone ? ` sdm-tile--${tone}` : ''}`}>
      <dt>{label}</dt>
      <dd>
        {value}
        {note && <small>{note}</small>}
      </dd>
    </div>
  );
}

// One guest with every detail entered for them; a missing one says so.
function Person({ name, role, phone, idType, idNumber, hasDocument, onView, viewLabel }) {
  return (
    <div className="sdm-person">
      <div className="sdm-person__head">
        <strong>{name}</strong>
        <span className="sdm-chip">{role}</span>
        {hasDocument && onView && (
          <button type="button" className="sdm-view" onClick={onView} aria-label={viewLabel}>
            <EyeIcon />
            View ID
          </button>
        )}
      </div>
      <dl className="sdm-person__facts">
        <div>
          <dt>Phone</dt>
          <dd>{phone ? <a href={`tel:${phone}`}>{phone}</a> : '—'}</dd>
        </div>
        <div>
          <dt>ID type</dt>
          <dd>{idType ? idProofLabel(idType) : '—'}</dd>
        </div>
        <div>
          <dt>ID number</dt>
          <dd>{idNumber || '—'}</dd>
        </div>
        <div>
          <dt>ID document</dt>
          <dd>{hasDocument ? 'Uploaded' : '—'}</dd>
        </div>
      </dl>
    </div>
  );
}

// What the last part of an online rate plan code means for the guest.
const MEAL_PLAN = {
  EP: 'Room only',
  CP: 'Breakfast included',
  MAP: 'Breakfast and one more meal included',
  AP: 'All three meals included',
};

const extrasText =(charges) => (charges || []).map((c) => (c.quantity > 1 ? `${c.name} ×${c.quantity}` : c.name));

export default function StayDetails({
  booking,
  idProofError = '',
  onViewIdProof,
  onViewGuestIdProof,
  onClearFoodLockout,
  clearingLockout = false,
  // Each room of a multi-room stay carries its own check-in / check-out buttons.
  renderRoomActions = null,
  // Things the desk has to act on or know, shown above the record.
  alerts = null,
  // Food and services taken, with their own "add to room bill" action.
  children = null,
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

  const cancelled = booking.status === 'CANCELLED';
  // Once a bill exists it is the answer to what is owed; a cancelled stay owes
  // nothing for its nights.
  const showDue = !booking.invoice && !cancelled;
  const due = outstandingBeforeTax(booking) + foodOpenTotal + servicesOpenTotal + barOpenTotal;
  const multi = booking.rooms?.length > 1;
  const nightCount = booking.nights?.length || 0;
  const lateBy = formatLateBy(booking.lateCheckoutMinutes);
  const extras = extrasText(booking.switchableCharges);

  return (
    <div className="stay-details sdm">
      <dl className="sdm-glance">
        <Tile
          label="Room"
          value={multi ? `${booking.rooms.length} rooms` : booking.roomNumber}
          note={multi ? booking.roomNumbers : booking.categoryName}
        />
        <Tile
          label="Stay dates"
          value={`${formatDateLong(booking.checkInDate)} – ${formatCheckOutLong(booking.checkOutDate)}`}
          note={nightCount > 0 ? `${nightCount} ${nightCount === 1 ? 'night' : 'nights'}` : null}
        />
        <Tile label="Came in" value={booking.actualCheckInAt ? formatDateTime(booking.actualCheckInAt) : 'Not arrived yet'} />
        <Tile
          label="Left"
          value={
            booking.actualCheckOutAt
              ? formatDateTime(booking.actualCheckOutAt)
              : booking.actualCheckInAt
                ? 'Still staying'
                : 'Not arrived yet'
          }
          note={
            lateBy
              ? `Late by ${lateBy} · ${booking.lateCheckoutCharge > 0 ? `${formatPrice(booking.lateCheckoutCharge)} agreed` : 'no charge taken'}`
              : null
          }
        />
        {showDue ? (
          <Tile tone="due" label="Still to collect" value={formatPrice(due)} note="Before GST" />
        ) : booking.invoice ? (
          <Tile tone="due" label="Total bill" value={formatPrice(booking.invoice.totalAmount)} note={`Bill ${booking.invoice.invoiceNumber}`} />
        ) : (
          <Tile tone="cancelled" label="Cancellation charge" value={formatPrice(booking.cancellationCharge ?? 0)} />
        )}
      </dl>

      {alerts}

      <div className="sdm-grid">
        <div className="sdm-col">
          <Section icon={<BedIcon />} title={multi ? 'Rooms' : 'Room'}>
            {multi ? (
              booking.rooms.map((room) => (
                <div className="sdm-room" key={room.bookingRoomId}>
                  <div className="sdm-room__main">
                    <div className="sdm-room__head">
                      <strong>Room {room.roomNumber}</strong>
                      <span className={`sdm-status sdm-status--${String(room.status).toLowerCase()}`}>
                        {ROOM_STATUS_LABEL[room.status] ?? room.status}
                      </span>
                    </div>
                    <p>
                      {room.categoryName}
                      {room.bedLabels?.length > 0 && ` · ${room.bedLabels.join(', ')}`}
                      {' · '}
                      {formatDateLong(room.checkInDate)} – {formatCheckOutLong(room.checkOutDate)}
                      {' · '}
                      {formatPrice(room.totalPrice)}
                      {room.actualCheckOutAt && ` · left ${formatDateTime(room.actualCheckOutAt)}`}
                    </p>
                    {room.switchableCharges?.length > 0 && <p>Extras: {extrasText(room.switchableCharges).join(', ')}</p>}
                    {room.status === 'CHECKED_IN' && room.foodPin && (
                      <p>
                        Food PIN <b className="sdm-pin">{room.foodPin}</b>
                      </p>
                    )}
                  </div>
                  {renderRoomActions && <div className="sdm-room__actions">{renderRoomActions(room)}</div>}
                </div>
              ))
            ) : (
              <div className="sdm-room">
                <div className="sdm-room__main">
                  <div className="sdm-room__head">
                    <strong>Room {booking.roomNumber}</strong>
                    <span>{booking.categoryName}</span>
                  </div>
                </div>
                {booking.foodOrderingLockedUntil && (
                  <div className="sdm-room__actions">
                    <button type="button" className="btn-secondary" onClick={onClearFoodLockout} disabled={clearingLockout}>
                      {clearingLockout ? 'Unlocking…' : 'Unlock food ordering'}
                    </button>
                  </div>
                )}
              </div>
            )}
            <dl className="sdm-rows">
              {!multi && booking.status === 'CHECKED_IN' && booking.foodPin && (
                <>
                  <dt>Food PIN</dt>
                  <dd>
                    <b className="sdm-pin">{booking.foodPin}</b>
                    <small>
                      {booking.foodOrderingLockedUntil
                        ? 'Locked after too many wrong PINs'
                        : 'Read it to the guest to order food from the QR code'}
                    </small>
                  </dd>
                </>
              )}
              <dt>Extras</dt>
              <dd>
                {extras.length === 0
                  ? 'None'
                  : extras.map((e) => (
                      <span className="sdm-chip" key={e}>
                        {e}
                      </span>
                    ))}
              </dd>
              <dt>Vehicles</dt>
              <dd>
                {booking.vehicles.length === 0
                  ? 'None on file'
                  : booking.vehicles.map((v) => (
                      <span className="sdm-chip" key={v.number}>
                        {v.number} · {v.type ? VEHICLE_TYPE_LABEL[v.type] : 'Type not recorded'}
                      </span>
                    ))}
              </dd>
            </dl>
          </Section>

          <Section
            icon={<UsersIcon />}
            title="Guests"
            extra={`${booking.numGuests} guest${booking.numGuests === 1 ? '' : 's'} · ${describeParty(booking.numGuests - booking.childCount, booking.childCount)}`}
          >
            <Person
              name={booking.guestName}
              role="Primary"
              phone={booking.guestPhone}
              idType={booking.idProofType}
              idNumber={booking.idProofNumber}
              hasDocument={booking.hasIdProofDocument}
              onView={onViewIdProof}
              viewLabel="View ID proof"
            />
            {booking.guests.map((g) => (
              <Person
                key={g.id}
                name={g.name}
                role={g.isChild ? 'Child' : 'Adult'}
                phone={g.phone}
                idType={g.idProofType}
                idNumber={g.idProofNumber}
                hasDocument={g.hasIdProofDocument}
                onView={onViewGuestIdProof ? () => onViewGuestIdProof(g.id) : undefined}
                viewLabel={`View ID proof for ${g.name}`}
              />
            ))}
            {idProofError && <div className="form-banner form-banner--error" role="alert">{idProofError}</div>}
          </Section>

          {booking.source === 'OTA' && (
            <Section icon={<ReceiptIcon />} title="Online booking" extra={channelInfo(booking.channel).name}>
              <dl className="sdm-rows">
                <dt>Payment</dt>
                <dd>
                  {booking.payAtHotel
                    ? 'Pay at the hotel: collect the full amount'
                    : `Already paid to ${channelInfo(booking.channel).name}`}
                </dd>
                {booking.otaCommission != null && (
                  <>
                    <dt>Platform commission</dt>
                    <dd>{formatPrice(booking.otaCommission)}</dd>
                  </>
                )}
                {booking.mealPlan && (
                  <>
                    <dt>Meal plan</dt>
                    <dd>{MEAL_PLAN[booking.mealPlan] || booking.mealPlan}</dd>
                  </>
                )}
                <dt>Guest requests</dt>
                <dd>{booking.specialRequests?.trim() || 'None'}</dd>
                {booking.guestEmail && (
                  <>
                    <dt>Guest email</dt>
                    <dd>{booking.guestEmail}</dd>
                  </>
                )}
                {booking.guestAddress && (
                  <>
                    <dt>Guest address</dt>
                    <dd>{booking.guestAddress}</dd>
                  </>
                )}
                {booking.otaBookedOn && (
                  <>
                    <dt>Booked online on</dt>
                    <dd>{booking.otaBookedOn}</dd>
                  </>
                )}
                {booking.otaTax != null && (
                  <>
                    <dt>Tax reported by the platform</dt>
                    <dd>
                      {formatPrice(booking.otaTax)}
                      {booking.otaTcs ? ` · TCS ${formatPrice(booking.otaTcs)}` : ''}
                      {booking.otaTds ? ` · TDS ${formatPrice(booking.otaTds)}` : ''}
                    </dd>
                  </>
                )}
              </dl>
            </Section>
          )}

          {children}
        </div>

        <div className="sdm-col sdm-col--money">
          <Section icon={<ReceiptIcon />} title="Price breakdown">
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
          {(booking.advanceAmount != null || booking.otaPrepaidAmount > 0 || foodOrdersOpen.length > 0 || servicesOpen.length > 0 || barOpen.length > 0) && <div className="pb__group">Payments</div>}
          {booking.otaPrepaidAmount > 0 && (
            <div className="sim-result__line">
              <span>
                Paid on {channelInfo(booking.channel).name}
                <span className="bookings-panel__muted"> · prepaid by the guest</span>
              </span>
              <span>− {formatPrice(booking.otaPrepaidAmount)}</span>
            </div>
          )}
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
          {showDue && (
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
        {showDue && (
          <p className="bookings-panel__hint">
            Before GST — tax is worked out on the bill, night by night, when it is issued.
          </p>
        )}
          </Section>

          {cancelled && (booking.refundAmount != null || booking.cancellationCharge > 0 || booking.cancelReason) && (
          <section className="sdm-card">
            <h4 className="sdm-card__title">Cancellation</h4>
              <dl className="sdm-pairs">
                {booking.refundAmount != null && (
                  <>
                    <dt>Refunded</dt>
                    <dd>
                      {formatPrice(booking.refundAmount)}
                      {booking.refundPaymentMethod ? ` · ${booking.refundPaymentMethod}` : ''}
                    </dd>
                  </>
                )}
                {(booking.refundAmount != null || booking.cancellationCharge > 0) && (
                  <>
                    <dt>Cancellation charge</dt>
                    <dd>
                      {formatPrice(booking.cancellationCharge ?? 0)}
                      {booking.cancellationChargePaymentMethod ? ` · ${booking.cancellationChargePaymentMethod}` : ''}
                    </dd>
                  </>
                )}
                {booking.cancelReason && (
                  <>
                    <dt>Cancelled because</dt>
                    <dd>{booking.cancelReason}</dd>
                  </>
                )}
              </dl>
          </section>
          )}
        </div>
      </div>

      {/* The issued document itself, rendered by the same component the bills
          screen and the printout use. */}
      {booking.invoice && (
        <section className="sdm-card">
          <h4 className="sdm-card__title">Bill {booking.invoice.invoiceNumber}</h4>
          <div className="bill-print-target">
            <BillDocument invoice={booking.invoice} />
          </div>
        </section>
      )}
    </div>
  );
}
