const { z } = require('zod');

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const dateField = (message) => z.string({ error: message }).regex(DATE_RE, message);

// Blank (a form field left empty) reads as "not sent": a room inherits the booking's dates, an edit keeps them.
const optionalDateField = (message) =>
  z.preprocess((value) => (value === '' || value === null ? undefined : value), dateField(message).optional());

const ID_PROOF_TYPES = ['AADHAAR', 'PAN', 'PASSPORT', 'DRIVING_LICENSE', 'VOTER_ID', 'OTHER'];

// An Indian mobile number: 10 digits, the first from 6-9 — landlines and
// invalid ranges (0-5) are rejected, not just "any 10 digits".
const TEN_DIGITS = /^[6-9]\d{9}$/;
const MOBILE_MESSAGE = 'Enter a valid 10-digit mobile number.';

// Takes what a desk actually types and keeps the ten digits that matter.
//
// Spaces and hyphens go, because "98765 43210" is how the number is read aloud
// and written on a slip. A +91 or a leading 0 goes too: both are ways of saying
// the same subscriber, and rejecting them would have staff retyping a number
// they had already entered correctly.
//
// Stored bare, so a guest looked up by phone matches whatever form the desk
// typed it in the second time.
function normaliseMobile(value) {
  if (typeof value !== 'string') return value;
  const digits = value.replace(/\D/g, '');
  if (digits.length === 12 && digits.startsWith('91')) return digits.slice(2);
  if (digits.length === 11 && digits.startsWith('0')) return digits.slice(1);
  return digits;
}

// The primary guest's number, which the stay cannot be taken without: it is how
// the property reaches whoever is in the room.
const requiredMobileField = () =>
  z.preprocess(
    normaliseMobile,
    z.string({ error: 'Enter the guest phone number.' }).regex(TEN_DIGITS, MOBILE_MESSAGE)
  );

// Everyone else on the booking. Blank stays blank — a second adult's number is
// useful, not required — but anything typed has to be a real one.
const optionalMobileField = () =>
  z.preprocess(
    (value) => {
      const digits = normaliseMobile(value);
      return digits === '' || digits == null ? undefined : digits;
    },
    z.string().regex(TEN_DIGITS, MOBILE_MESSAGE).optional()
  );
const VEHICLE_TYPES = ['TWO_WHEELER', 'FOUR_WHEELER', 'TRAVELLER', 'BUS'];
// The ID number read off the card, accepted instead of a scan of it. An
// untouched input posts '', which means "not given" rather than an empty ID,
// so it normalises to undefined and the COALESCE writes leave what's on file.
//
// Length only — no per-type format check. See the note in schema.sql: the
// number is a convenience for a desk without a scanner, and rejecting a
// legitimate passport because it doesn't look like an Aadhaar would push staff
// back to entering nothing at all.
const idProofNumberField = () =>
  z.preprocess(
    (value) => (typeof value === 'string' && value.trim() === '' ? undefined : value),
    z.string().trim().max(50, 'That ID number looks too long — check it.').optional()
  );

// The primary guest's postal address. Optional everywhere; '' on an edit clears it.
const guestAddressField = () => z.string().trim().max(500, 'Keep the address under 500 characters.').optional();

// A vehicle is its plate plus what it is — the type is what turns a list of
// numbers into a parking answer, so it's required whenever a plate is given.
const bookingVehicleSchema = z.object({
  number: z.string().trim().min(1, 'Enter a vehicle number.').max(20),
  type: z.enum(VEHICLE_TYPES, { error: 'Choose a type for each vehicle.' }),
});

// An additional guest beyond the primary one on dbo.bookings — phone and ID
// proof type are optional here (only the primary guest's are required),
// since a room can be booked for guests whose ID proof isn't in hand yet.
// isChild defaults to false so callers that don't split the party (check-in
// adding a late arrival) keep booking adults, as they always did.
const bookingGuestSchema = z.object({
  name: z.string().trim().min(1, 'Enter a name for each additional guest.').max(200),
  phone: optionalMobileField(),
  idProofType: z.enum(ID_PROOF_TYPES).optional(),
  idProofNumber: idProofNumberField(),
  address: guestAddressField(),
  isChild: z.boolean().optional().default(false),
  // A returning guest picked from the suggestions: the stay to copy their ID
  // document from when no new one is uploaded (resolveIdProofs).
  idProofFromBookingId: z.coerce.number().int().positive().optional(),
});

// An extra the guest took, and how many of it: the lodge prices one extra bed
// and reception says the guest wanted three. A bare id still means one, so a
// client that hasn't learned about counts yet keeps working.
// The ceiling is a typo guard, not a policy — the lodge sets no limit of its
// own, so 999 beds is legal and 9999 is a slipped keystroke.
const chargeSelectionSchema = z.preprocess(
  (value) => (typeof value === 'number' || typeof value === 'string' ? { id: value, quantity: 1 } : value),
  z.object({
    id: z.coerce.number().int().positive('Choose a valid extra.'),
    quantity: z.coerce
      .number()
      .int('Enter a whole number of extras.')
      .positive('An extra needs a count of at least 1.')
      .max(999, 'That count looks wrong — check the number.')
      .optional()
      .default(1),
    // What reception agreed this extra costs per night, for the whole line
    // rather than per unit. Absent means "charge the lodge price times the
    // count". 0 is allowed — a free extra is a real thing to give away — but
    // negative would credit the guest against the room.
    agreedAmount: z.coerce
      .number()
      .min(0, 'An extra cannot cost less than nothing.')
      .max(999999, 'That price looks wrong — check the number.')
      .optional(),
  })
);

// What reception knocked off the stay total after every extra was on it — one
// concession on the whole quote, not a re-negotiated nightly rate. Multipart
// form fields arrive as strings and an untouched input posts '', which means
// "no concession" rather than an invalid number, so it normalises to 0.
//
// A function rather than a shared constant: create and update need the same
// rules but different presence semantics, and reusing one instance would give
// them the same one.
const discountAmountField = () =>
  z.preprocess(
    (value) => (value === '' ? 0 : value),
    z.coerce
      .number({ error: 'Enter a valid concession amount.' })
      .min(0, 'A concession can’t be negative.')
      .max(1000000, 'That concession looks wrong — check the amount.')
      .optional()
  );

// Money that arrived over UPI or a card leaves a reference on both sides —
// the guest's app and the property's settlement statement — and recording it
// is what makes month-end reconciliation possible. It is offered wherever such
// money is taken, but never demanded: the number is often not to hand at the
// moment of payment, and blocking the booking over it stops a guest at the
// desk. Cash leaves no such trail, so it is not asked for there at all.
const PAYMENT_METHODS = ['CASH', 'UPI', 'CARD'];
const ONLINE_METHODS = ['UPI', 'CARD'];

const paymentReferenceField = () =>
  z.preprocess(
    (value) => (typeof value === 'string' && value.trim() === '' ? undefined : value),
    z.string().trim().max(64, 'That transaction number looks too long — check it.').optional()
  );

// Applied wherever money is taken, so the rule reads the same at the desk and
// at the till. Named for what it guards rather than for the fields, since the
// two payment points call them different things.
//
// Always satisfied: the reference is optional on every method. Kept as a
// function, with its refines in place, so the rule stays in one place if the
// property ever wants it back for UPI and card.
function requiresReference() {
  return true;
}

const REFERENCE_REQUIRED = 'Enter the transaction number for a UPI or card payment.';

// ---------------------------------------------------------------------------
// Split payments
// ---------------------------------------------------------------------------

// One way money arrived. A guest settling a bill often hands over some cash and
// pays the rest by UPI or card, and every money document here used to record a
// single method — so the other half was filed under a method it never used.
//
// Each line carries its own reference because each is its own payment: two
// cards are two approval codes, and a cash line has none. Same rule as the
// single-method fields, applied per line.
const paymentLineSchema = z
  .object({
    method: z.enum(PAYMENT_METHODS, { error: 'Choose how this part was paid.' }),
    amount: z.coerce
      .number({ error: 'Enter the amount for each payment.' })
      .positive('Each payment must be more than zero.'),
    reference: paymentReferenceField(),
  })
  .refine((line) => requiresReference(line.method, line.reference), {
    message: REFERENCE_REQUIRED,
    path: ['reference'],
  });

// Five is a typo guard rather than a policy — nobody settles a room in six
// tenders, and an unbounded array is a way to write megabytes into a request.
const paymentLinesField = () => z.array(paymentLineSchema).max(5, 'That is too many payments for one settlement.').optional();

// Whether a set of lines settles exactly the amount they are meant to.
//
// Compared in paise, never as floats: 600 + 900.10 is 1500.0999999999999 in
// binary floating point, and a settlement refused for a rounding artefact is
// worse than one that adds up.
function paymentLinesSettle(lines, total) {
  const paise = (n) => Math.round(Number(n) * 100);
  return lines.reduce((sum, line) => sum + paise(line.amount), 0) === paise(total);
}

const PAYMENT_LINES_MISMATCH = 'The payments must add up to the amount collected.';

// The one place a caller turns "however this request expressed the payment"
// into the list of lines to store. Every writer goes through it, including
// autoIssueAdvanceReceipt, which is not an HTTP caller at all.
//
// A request may send lines, or the older single method/reference pair, or
// nothing at all when no money changed hands. The single pair becomes a
// one-line split, which is what makes every document — including every one
// issued before this existed — readable through one code path.
function paymentLinesOf(input, total) {
  if (Array.isArray(input.paymentLines) && input.paymentLines.length > 0) {
    return input.paymentLines.map((line) => ({
      method: line.method,
      amount: Number(line.amount),
      reference: line.reference ?? null,
    }));
  }
  if (!input.paymentMethod || !(Number(total) > 0)) return [];
  return [
    { method: input.paymentMethod, amount: Number(total), reference: input.paymentReference ?? null },
  ];
}


// One room of a booking. Its dates are optional: a room that carries none takes
// the booking's own, which is what "same check-in/check-out for all rooms" sends.
// Everything else follows the update rules — absent leaves the room's current
// value alone, a blank rate puts it back on the category's own price — so one
// shape serves both create and edit. bookingRoomId says which existing room of
// the booking an edit means, and is what lets a room be swapped for another.
const bookingRoomSchema = z.object({
  bookingRoomId: z.coerce.number().int().positive().optional(),
  roomId: z.coerce.number().int().positive('Choose a valid room.'),
  bedId: z.coerce.number().int().positive('Choose a valid bed.').optional(),
  bedIds: z.array(z.coerce.number().int().positive('Choose a valid bed.')).optional(),
  checkInDate: dateField('Choose a valid check-in date.').optional(),
  checkOutDate: optionalDateField('Choose a valid check-out date.'),
  // Edit only: the first night spent in a new room when a checked-in guest is
  // moved. Defaults to today; nights before it stay priced in the old room.
  moveDate: dateField('Choose a valid move date.').optional(),
  basePriceOverride: z.preprocess(
    (value) => (value === '' ? null : value),
    z
      .union([
        z.null(),
        z.coerce
          .number({ error: 'Enter the room rate as a number.' })
          .positive('A room rate has to be more than zero.'),
      ])
      .optional()
  ),
  switchableCharges: z.array(chargeSelectionSchema).optional(),
}).refine((room) => !room.checkInDate || !room.checkOutDate || room.checkOutDate > room.checkInDate, {
  message: 'Check-out date must be after check-in date.',
  path: ['checkOutDate'],
});

// A hotel books a handful of rooms at a time; the ceiling is a typo guard and a
// bound on the request, not a policy.
const roomsField = () => z.array(bookingRoomSchema).min(1, 'Choose a room.').max(30, 'That is too many rooms for one booking.');

// A booking an online platform sold, typed at the desk (hotels without the
// channel manager). The amount is what the guest pays for the whole stay, GST
// included; `pah` is true when they pay it at the hotel rather than online.
// The channel is stored lowercase, as the channel manager stores it, so one
// platform booking cannot be entered twice.
const otaSchema = z.object({
  channel: z.string().trim().min(1, 'Choose the platform.').max(50).transform((v) => v.toLowerCase()),
  externalBookingId: z.string().trim().min(1, 'Enter the platform booking ID.').max(100),
  amount: z.coerce.number().positive('Enter the amount the platform sold the stay for.').max(9999999, 'That amount looks wrong.'),
  pah: z.boolean({ error: 'Choose whether it was paid online or is due at the hotel.' }),
  commission: z.coerce.number().min(0, 'A commission can’t be negative.').max(9999999).optional(),
  mealPlan: z.enum(['EP', 'CP', 'MAP', 'AP']).optional(),
});

const OTA_PRICED = 'A platform booking is priced by the platform’s amount, without a rate, extras or concession.';
const typesOwnPrice = (d) =>
  Number(d.discountAmount) > 0 ||
  d.basePriceOverride != null ||
  d.switchableCharges?.length > 0 ||
  (d.rooms ?? []).some((r) => r.basePriceOverride != null || r.switchableCharges?.length > 0);

// idProofType is optional here — a walk-in guest provides ID proof on the
// spot (enforced by the controller requiring a matching file upload), but a
// pre-reservation only needs the primary guest's name and phone to hold the
// room; their ID proof is captured later at check-in instead.
const createBookingSchema = z
  .object({
    // Either the rooms list (one or more rooms, each with its own dates, beds and
    // extras) or the older single roomId below — the refine at the end insists on
    // one of them. The top-level dates are the booking's window, and the dates a
    // room falls back on.
    rooms: roomsField().optional(),
    roomId: z.coerce.number().int().positive('Choose a room.').optional(),
    // The bed(s) this booking holds, on a dormitory room — bedIds for two or
    // more, or the older single bedId when it's exactly one. Omitted (or a
    // normal room) means no bed. Whether they actually belong to roomId and
    // to a dormitory room needs a query, so that check happens in the
    // service, the same place the room itself is validated.
    bedId: z.coerce.number().int().positive('Choose a valid bed.').optional(),
    bedIds: z.array(z.coerce.number().int().positive('Choose a valid bed.')).optional(),
    checkInDate: dateField('Choose a check-in date.'),
    checkOutDate: dateField('Choose a check-out date.'),
    guestName: z.string({ error: 'Enter the guest name.' }).trim().min(1, 'Enter the guest name.'),
    // Required unless a platform booking: see the refine below.
    guestPhone: optionalMobileField(),
    ota: otaSchema.optional(),
    guestAddress: guestAddressField(),
    numGuests: z.coerce.number().int().positive().optional().default(1),
    // How many of numGuests are children, whether or not each has a row in
    // `guests`. Optional: clients that only send numGuests (the mobile app, older
    // browsers) get the children named in `guests` counted, as before.
    numChildren: z.coerce.number().int().nonnegative('Children can’t be negative.').optional(),
    discountAmount: discountAmountField(),
    idProofType: z.enum(ID_PROOF_TYPES).optional(),
    idProofNumber: idProofNumberField(),
    // A returning guest picked off the name suggestions: the stay whose ID
    // document should be carried onto this one, so reception doesn't ask for a
    // card the property already holds a copy of. The document is copied
    // server-side — the browser never sees it, and never sends it back.
    idProofFromBookingId: z.coerce.number().int().positive().optional(),
    advanceAmount: z.coerce.number().nonnegative().optional(),
    advancePaymentMethod: z.enum(PAYMENT_METHODS).optional(),
    advanceReference: paymentReferenceField(),
    // Part cash, part UPI — the usual shape of a deposit. advancePaymentMethod
    // above stays required and stays the first tender, so the booking row and
    // the register keep a single method to show; these say what really arrived.
    advanceLines: paymentLinesField(),
    // Whether the guest's WhatsApp confirmation goes out with this save. The
    // app offers "Save" and "Save & send WhatsApp" as separate buttons; a
    // caller that says nothing keeps the old behaviour of always sending.
    // Multipart bodies carry it as the string 'true'/'false'.
    sendWhatsApp: z
      .union([z.boolean(), z.enum(['true', 'false']).transform((v) => v === 'true')])
      .optional()
      .default(true),
    // The nightly rate reception agreed for this stay, where it is not the
    // category's own. Positive or absent — a zero or negative rate is a
    // mis-key, and the pricing engine ignores one rather than selling a room
    // for nothing.
    basePriceOverride: z.coerce
      .number({ error: 'Enter the room rate as a number.' })
      .positive('A room rate has to be more than zero.')
      .optional(),
    guests: z.array(bookingGuestSchema).optional().default([]),
    vehicles: z.array(bookingVehicleSchema).optional().default([]),
    switchableCharges: z.array(chargeSelectionSchema).optional().default([]),
    // Set only when this booking started from an enquiry's "Confirm booking"
    // action (Enquiries.jsx) — carried on the pre-filled form the desk opened
    // it from. The service links the two inside the booking's own
    // transaction; see enquiries.service.js's linkConvertedBooking. Absent on
    // every ordinary booking.
    enquiryId: z.coerce.number().int().positive().optional(),
    // 'WALK_IN' means the client checks the stay in straight after saving it.
    bookingType: z.string().optional(),
  })
  .refine((data) => data.checkOutDate > data.checkInDate, {
    message: 'Check-out date must be after check-in date.',
    path: ['checkOutDate'],
  })
  .refine((data) => data.rooms?.length > 0 || data.roomId != null, {
    message: 'Choose a room.',
    path: ['roomId'],
  })
  .refine((data) => data.ota || data.guestPhone, {
    message: 'Enter the guest phone number.',
    path: ['guestPhone'],
  })
  .refine((data) => !data.ota || !typesOwnPrice(data), { message: OTA_PRICED, path: ['ota'] })
  .refine((data) => !data.ota || data.ota.pah || !(Number(data.advanceAmount) > 0), {
    message: 'No advance is taken for a stay already paid online.',
    path: ['advanceAmount'],
  })
  .refine((data) => data.guests.length + 1 <= data.numGuests, {
    message: 'Guest details can’t exceed the number of guests.',
    path: ['guests'],
  })
  .refine((data) => data.numChildren == null || data.numChildren <= data.numGuests - 1, {
    message: 'There has to be at least one adult — the primary guest.',
    path: ['numChildren'],
  })
  .refine(
    (data) => {
      if (data.numChildren == null) return true;
      const namedChildren = data.guests.filter((g) => g.isChild).length;
      const namedAdults = data.guests.length - namedChildren + 1;
      return namedChildren <= data.numChildren && namedAdults <= data.numGuests - data.numChildren;
    },
    { message: 'Guest details can’t exceed the number of adults or children.', path: ['guests'] }
  )
  .refine(
    (data) => (data.advanceAmount == null) === (data.advancePaymentMethod == null),
    { message: 'Choose a payment method for the advance amount.', path: ['advancePaymentMethod'] }
  )
  .refine((data) => requiresReference(data.advancePaymentMethod, data.advanceReference), {
    message: REFERENCE_REQUIRED,
    path: ['advanceReference'],
  })
  .refine(
    (data) => !data.advanceLines?.length || paymentLinesSettle(data.advanceLines, data.advanceAmount),
    { message: PAYMENT_LINES_MISMATCH, path: ['advanceLines'] }
  );

// A stay recorded after the fact. The ordinary booking fields come through
// createBookingSchema (the controller derives the stay dates from the two
// timestamps); this is what is specific to a stay that already happened.
// Timestamps without an offset are read as IST — the lodge's own clock, and what
// a datetime-local box produces.
function parseIstDateTime(value) {
  const text = String(value ?? '').trim();
  const withOffset = /(Z|[+-]\d\d:?\d\d)$/i.test(text) ? text : `${text.length === 16 ? `${text}:00` : text}+05:30`;
  return new Date(withOffset);
}
function istDateOf(date) {
  return new Date(date.getTime() + 5.5 * 60 * 60 * 1000).toISOString().slice(0, 10);
}
const istDateTimeField = (message) =>
  z
    .string({ error: message })
    .trim()
    .transform((v, ctx) => {
      const d = parseIstDateTime(v);
      if (Number.isNaN(d.getTime())) {
        ctx.addIssue({ code: 'custom', message });
        return z.NEVER;
      }
      return d;
    });
const pastBookingExtrasSchema = z
  .object({
    checkedInAt: istDateTimeField('Enter the date and time the guest checked in.'),
    checkedOutAt: istDateTimeField('Enter the date and time the guest checked out.'),
    // A booking of several rooms: when each room's guest really came and went.
    // checkedInAt / checkedOutAt above are then the earliest arrival and latest
    // departure; a room with no entry here takes those.
    roomTimes: z
      .array(
        z.object({
          roomId: z.coerce.number().int().positive(),
          checkedInAt: istDateTimeField('Enter the date and time each room checked in.'),
          checkedOutAt: istDateTimeField('Enter the date and time each room checked out.'),
        })
      )
      .default([]),
    // How the rest of the bill (after the advance) was paid: one line per method.
    paymentLines: paymentLinesField(),
    billingSide: z.enum(['GST', 'NON_GST']).optional(),
    discountReason: z.string().trim().max(100).optional(),
  })
  .refine((d) => d.checkedOutAt > d.checkedInAt, {
    message: 'Check-out must be after check-in.',
    path: ['checkedOutAt'],
  })
  .refine((d) => d.checkedOutAt.getTime() <= Date.now(), {
    message: 'A past booking can’t end in the future.',
    path: ['checkedOutAt'],
  })
  .refine((d) => d.roomTimes.every((t) => t.checkedOutAt > t.checkedInAt), {
    message: 'Each room’s check-out must be after its check-in.',
    path: ['roomTimes'],
  })
  .refine((d) => d.roomTimes.every((t) => t.checkedOutAt.getTime() <= Date.now()), {
    message: 'A past booking can’t end in the future.',
    path: ['roomTimes'],
  });

// Check-in is also where staff fill in guest/vehicle details that weren't
// available at booking time (a pre-booked stay might arrive with a vehicle
// the guest didn't know about in advance) — same shape as createBookingSchema,
// added on top of whatever guests/vehicles the booking already has. The
// primary guest's idProofType is only meaningful here when the booking was
// created without one (a pre-reservation) — the controller and service treat
// it as filling in what's missing, not replacing what's already on file.
const checkInSchema = z
  .object({
    advanceAmount: z.coerce.number().nonnegative().optional(),
    advancePaymentMethod: z.enum(PAYMENT_METHODS).optional(),
    advanceReference: paymentReferenceField(),
    // Part cash, part UPI — the usual shape of a deposit. advancePaymentMethod
    // above stays required and stays the first tender, so the booking row and
    // the register keep a single method to show; these say what really arrived.
    advanceLines: paymentLinesField(),
    // True when this check-in is the second half of a walk-in: the guest then
    // gets one combined WhatsApp message instead of confirmation + welcome.
    walkIn: z
      .union([z.boolean(), z.enum(['true', 'false']).transform((v) => v === 'true')])
      .optional()
      .default(false),
    // When the guest really arrived, if the desk recorded it offline and is only
    // now sending it. An ISO instant; validated in the controller (clientTime.js).
    checkedInAt: z.string().trim().max(40).optional(),
    guestAddress: guestAddressField(),
    idProofType: z.enum(ID_PROOF_TYPES).optional(),
    idProofNumber: idProofNumberField(),
    guests: z.array(bookingGuestSchema).optional().default([]),
    vehicles: z.array(bookingVehicleSchema).optional().default([]),
  })
  .refine(
    (data) => (data.advanceAmount == null) === (data.advancePaymentMethod == null),
    { message: 'Choose a payment method for the advance amount.', path: ['advancePaymentMethod'] }
  )
  .refine((data) => requiresReference(data.advancePaymentMethod, data.advanceReference), {
    message: REFERENCE_REQUIRED,
    path: ['advanceReference'],
  })
  .refine(
    (data) => !data.advanceLines?.length || paymentLinesSettle(data.advanceLines, data.advanceAmount),
    { message: PAYMENT_LINES_MISMATCH, path: ['advanceLines'] }
  );

// An edit sends the whole party back, not a list of changes — so an existing
// guest has to say which row they are, or a save would delete and re-create
// them and lose the ID proof already on file. No id means a guest added by
// this edit; a row whose id doesn't come back was removed by it.
const editBookingGuestSchema = z.object({
  id: z.coerce.number().int().positive().optional(),
  name: z.string().trim().min(1, 'Enter a name for each additional guest.').max(200),
  phone: optionalMobileField(),
  idProofType: z.enum(ID_PROOF_TYPES).optional(),
  idProofNumber: idProofNumberField(),
  address: guestAddressField(),
  isChild: z.boolean().optional().default(false),
});

// Blank clears, absent leaves alone. An advance is the one money field on a
// booking that can legitimately go back to "none" — a deposit refunded or
// keyed in against the wrong stay — so '' has to mean something different
// from not sending the field at all.
// z.null() is tried first on purpose. A union takes the first branch that
// matches, and z.coerce.number() matches null by coercing it to 0 — so with
// the value schema first, clearing an advance silently recorded a ₹0 payment
// with no method against it instead of no payment at all.
const clearableField = (schema) =>
  z.preprocess((value) => (value === '' ? null : value), z.union([z.null(), schema]).optional());

// Every field is optional and independently updatable — a save might touch
// only the guest's phone number, or only the room. switchableCharges has
// no .default([]) here (unlike createBookingSchema) on purpose: omitted
// means "leave the current extras alone", an explicit [] means "clear
// them", and the service needs to tell those two apart. guests and vehicles
// follow the same rule.
// discountAmount is the same two-way rule: omitted keeps whatever concession
// was already agreed, and a number (0 included, which is how a concession is
// taken back) re-prices the stay against it.
const updateBookingSchema = z
  .object({
    discountAmount: discountAmountField(),
    // Only a stay that hasn't started yet can be moved — see the guard in
    // updateBooking. Once a guest is in the room, when they arrived is a fact,
    // not a field.
    checkInDate: dateField('Choose a valid check-in date.').optional(),
    // Blank = keep the stay as it is.
    checkOutDate: optionalDateField('Choose a valid check-out date.'),
    // The whole room list, reconciled against what the booking holds: rooms
    // named here are updated (or added), rooms left out are taken off. Omitted
    // leaves the rooms alone, and the flat roomId / bedIds below then act on the
    // first room, for clients that only know one.
    rooms: roomsField().optional(),
    roomId: z.coerce.number().int().positive('Choose a valid room.').optional(),
    // With the flat roomId: the first night in the new room for a guest already
    // checked in (default today). Same meaning as moveDate on a rooms[] entry.
    moveDate: dateField('Choose a valid move date.').optional(),
    // Omitted keeps the bed(s) this booking already holds. Explicit null (or
    // []) clears back to no bed; it needs the same three-way handling as
    // discountAmount and the advance fields below, so it can't just be
    // .optional() like roomId. bedIds is the two-or-more shape; bedId (kept
    // for back-compat) is exactly one.
    bedId: clearableField(z.coerce.number().int().positive('Choose a valid bed.')),
    bedIds: z.array(z.coerce.number().int().positive('Choose a valid bed.')).optional(),
    numGuests: z.coerce.number().int().positive('Enter a guest count greater than 0.').optional(),
    numChildren: z.coerce.number().int().nonnegative('Children can’t be negative.').optional(),
    guestName: z.string().trim().min(1, 'Enter the guest name.').optional(),
    guestPhone: requiredMobileField().optional(),
    // The desk correcting a platform booking's details; sent only when changed.
    ota: otaSchema.optional(),
    guestAddress: guestAddressField(),
    switchableCharges: z.array(chargeSelectionSchema).optional(),
    guests: z.array(editBookingGuestSchema).optional(),
    vehicles: z.array(bookingVehicleSchema).optional(),
    // Set, not added to — unlike check-in, which tops up whatever was already
    // taken. An edit is a correction of the record, so what is typed is what
    // the booking ends up holding.
    advanceAmount: clearableField(z.coerce.number().nonnegative('An advance can’t be negative.')),
    advancePaymentMethod: clearableField(z.enum(PAYMENT_METHODS)),
    advanceReference: clearableField(z.string().trim().max(64, 'That transaction number looks too long — check it.')),
    // Same two-way rule as the advance: absent leaves the agreed rate alone,
    // blank puts the stay back on the category's own price.
    basePriceOverride: clearableField(
      z.coerce
        .number({ error: 'Enter the room rate as a number.' })
        .positive('A room rate has to be more than zero.')
    ),
    idProofType: z.enum(ID_PROOF_TYPES).optional(),
    idProofNumber: idProofNumberField(),
  })
  .refine((data) => (data.advanceAmount == null) === (data.advancePaymentMethod == null), {
    message: 'Choose a payment method for the advance amount.',
    path: ['advancePaymentMethod'],
  })
  .refine((data) => requiresReference(data.advancePaymentMethod, data.advanceReference), {
    message: REFERENCE_REQUIRED,
    path: ['advanceReference'],
  });

// A parked booking form. Deliberately barely validated: the whole point of a
// draft is that it is allowed to be wrong and incomplete — half a phone
// number, no room yet, a date range the wrong way round. It gets validated
// properly when it is turned into a booking, by the schema above.
//
// The two rules that do apply are about the shape the screen has to be able to
// render back, and a size ceiling so a draft can't be used to write megabytes
// into the row.
const bookingDraftSchema = z.object({
  form: z
    .object({
      adults: z.array(z.object({ name: z.string().max(200).optional().default('') }).loose()).min(1),
      children: z.array(z.looseObject({})),
    })
    .loose()
    .refine((form) => JSON.stringify(form).length <= 200000, {
      message: 'That draft is too large to save.',
    }),
});

// A late-checkout fee no longer exists; an old client's `lateCharge` is dropped.
const checkOutSchema = z.object({
  // One room of the booking. Omitted checks out every room still in.
  roomId: z.coerce.number().int().positive('Choose a valid room.').optional(),
});

// The settlement a cancellation records. Both fields are optional so a bare
// cancel — an old client, or a stay with no advance — still goes through and
// simply leaves the settlement unrecorded. When a refund figure does arrive,
// the service holds it against the advance and keeps the remainder as the
// cancellation charge; a blank reason is "none given", not an error.
const cancelBookingSchema = z.object({
  reason: z.preprocess(
    (value) => (typeof value === 'string' && value.trim() === '' ? undefined : value),
    z.string().trim().max(200, 'Keep the cancellation reason under 200 characters.').optional()
  ),
  refundAmount: z.preprocess(
    (value) => (value === '' || value == null ? undefined : value),
    z.coerce
      .number({ error: 'Enter the refund as a number.' })
      .min(0, 'A refund can’t be negative.')
      .max(9999999, 'That refund looks wrong — check it.')
      .optional()
  ),
  refundPaymentMethod: z.preprocess(
    (value) => (value === '' || value == null ? undefined : value),
    z.enum(PAYMENT_METHODS, { error: 'Choose how the refund was given.' }).optional()
  ),
  // A charge collected at the desk while cancelling a stay that held no
  // advance. Mutually exclusive with the refund pair — the service enforces
  // that, since which pair applies depends on whether an advance exists.
  cancellationCharge: z.preprocess(
    (value) => (value === '' || value == null ? undefined : value),
    z.coerce
      .number({ error: 'Enter the cancellation charge as a number.' })
      .min(0, 'A cancellation charge can’t be negative.')
      .max(9999999, 'That charge looks wrong — check it.')
      .optional()
  ),
  cancellationChargePaymentMethod: z.preprocess(
    (value) => (value === '' || value == null ? undefined : value),
    z.enum(PAYMENT_METHODS, { error: 'Choose how the charge was collected.' }).optional()
  ),
});

module.exports = {
  DATE_RE,
  TEN_DIGITS,
  MOBILE_MESSAGE,
  normaliseMobile,
  optionalMobileField,
  PAYMENT_METHODS,
  ONLINE_METHODS,
  requiresReference,
  REFERENCE_REQUIRED,
  paymentLineSchema,
  paymentLinesField,
  paymentLinesSettle,
  paymentLinesOf,
  PAYMENT_LINES_MISMATCH,
  ID_PROOF_TYPES,
  VEHICLE_TYPES,
  roomsField,
  createBookingSchema,
  pastBookingExtrasSchema,
  istDateOf,
  checkInSchema,
  updateBookingSchema,
  checkOutSchema,
  cancelBookingSchema,
  bookingDraftSchema,
};
