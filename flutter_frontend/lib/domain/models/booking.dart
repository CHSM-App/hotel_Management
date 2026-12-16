import 'invoice.dart';
import 'json.dart';

/// A stay.
///
/// Nearly everything is nullable: a list row carries far less than the detail
/// endpoint does, and both decode through this class.
class Booking {
  final int id;

  /// The stay's own number — hotel code, year, month and a running count
  /// (SKR2610001). Null on a stay taken before numbering existed.
  final String? bookingNumber;
  final int? roomId;
  final String? roomNumber;

  /// The first (or only) bed this stay holds, on a dormitory room — null
  /// means either an ordinary room, or a buyout of the whole dormitory. Kept
  /// for every screen that only ever needed one; bedIds/bedLabels below are
  /// the full list a multi-bed stay holds.
  final int? bedId;
  final String? bedLabel;

  /// Every bed this stay holds — empty on a whole-room or non-dormitory
  /// booking, [bedId] for the common single-bed case, more for a multi-bed
  /// one.
  final List<int> bedIds;
  final List<String> bedLabels;
  final String? categoryName;
  final String? guestName;
  final String? guestPhone;
  final int? numGuests;
  final String? checkInDate;
  final String? checkOutDate;

  /// BOOKED, CHECKED_IN, CHECKED_OUT or CANCELLED.
  final String? status;

  final num? totalPrice;
  final num? discountAmount;
  final num? advanceAmount;

  /// The register's own two fields — only on the list endpoint. The number of
  /// whatever bill was last issued against this stay, and what it came to (or
  /// [totalPrice] where none has been raised yet).
  final String? invoiceNumber;
  final num? billAmount;

  /// The rest of the party, by name — only on the register's own fetch, for
  /// its search box to find a stay by anyone travelling on it, not only by
  /// whoever's name the booking was taken under.
  final List<String> coGuestNames;

  /// The first tender. A stay whose advance arrived two ways still has one
  /// method here — [advancePaymentLines] is what says the rest.
  final String? advancePaymentMethod;

  /// Every way the advance actually arrived. Only the detail endpoint carries
  /// it; a list row falls back to the single method above.
  final List<PaymentLine>? advancePaymentLines;

  final String? advanceReference;

  /// The nightly rate agreed for this stay, where it is not the category's
  /// own — null on most stays.
  final num? basePriceOverride;

  // ── Only on the detail endpoint — everything the tape chart's own lean
  // fetch leaves out, and everything the desk reads this whole page for.
  final String? idProofType;
  final String? idProofNumber;
  final bool hasIdProofDocument;

  /// When the guest actually walked in and actually left — separate from the
  /// dates booked, which are what was sold, not what happened.
  final String? actualCheckInAt;
  final String? actualCheckOutAt;

  final int? lateCheckoutMinutes;
  final num lateCheckoutCharge;

  /// Read out to a checked-in guest so they can order food from the room's
  /// QR code. Null once checked out, or on a property with no food service.
  final String? foodPin;

  /// Set once the guest has failed that PIN too many times — non-null means
  /// ordering is blocked for the room until reception clears it.
  final String? foodOrderingLockedUntil;

  final String? cancelReason;
  final num? refundAmount;
  final String? refundPaymentMethod;
  final num? cancellationCharge;
  final String? cancellationChargePaymentMethod;

  final List<SwitchableCharge> switchableCharges;
  final List<GuestInfo> guests;
  final int childCount;
  final List<Vehicle> vehicles;

  /// What the room charge is made of — base rate, season, each extra, summed
  /// across the nights each applied to, from the snapshot frozen at booking
  /// time. Empty on a stay taken before the snapshot existed.
  final List<RoomChargeLine> roomCharges;

  /// The bill, once one has been issued — null on every stay still unbilled.
  final Invoice? invoice;

  /// Food this stay has ordered: room service, plus table or takeaway food
  /// the desk moved onto the room bill. Cancelled orders are left out by the
  /// server. Only populated by the detail fetch, same as [rooms].
  final List<BookingFoodOrder> foodOrders;

  /// Services used against this stay — spa, pool, laundry, whatever the
  /// lodge sells beyond the room and food. Only populated by the detail
  /// fetch, mirrors Bookings.jsx's own `booking.serviceUsages`.
  final List<BookingServiceUsage> serviceUsages;

  /// Bar orders against this stay — StayDetails.jsx's `booking.barOrders`.
  final List<BookingBarOrder> barOrders;

  /// A stay stays editable right up until its bill is issued — extend it,
  /// move rooms, correct the party, fix a detail. Once this is true only the
  /// server's own further guards (room and check-out date edits close once
  /// checked out) narrow what is left.
  final bool hasIssuedInvoice;

  /// Every room this stay holds, for a multi-room booking — empty on an
  /// ordinary single-room stay and on any endpoint that doesn't load it (the
  /// list/register endpoints leave this empty; only the detail fetch
  /// populates it). [roomId]/[roomNumber]/[checkInDate]/[checkOutDate]/
  /// [totalPrice]/[status] above stay a roll-up mirror of the first room here
  /// so every screen that only ever knew one room keeps working unmodified.
  final List<BookingRoom> rooms;

  /// How many rooms this stay holds — from the server's own roll-up where
  /// given, else derived from [rooms], else a single room.
  final int? roomCount;

  /// Online (OTA) bookings. [source] is 'OTA' when an online platform sent it in;
  /// the rest is what the platform sent with it. All null on a desk booking.
  final String source;
  final String? channel;
  final String? externalBookingId;
  final String? cmBookingId;
  final String? specialRequests;
  final bool? payAtHotel;
  final num? otaCommission;

  /// What the guest already paid the platform. The bill counts it as paid.
  final num? otaPrepaidAmount;

  /// What the platform has since paid the property; all null until recorded.
  final num? otaPayoutAmount;
  final String? otaPayoutDate;
  final String? mealPlan;
  final String? guestEmail;
  final String? guestAddress;
  final String? otaBookedOn;
  final num? otaTax;
  final num? otaTcs;
  final num? otaTds;

  bool get isOta => source == 'OTA';

  /// Every room number on this stay, comma-joined — falls back to
  /// [roomNumber] on a legacy single-room stay.
  final String? roomNumbers;

  const Booking({
    required this.id,
    this.bookingNumber,
    this.roomId,
    this.roomNumber,
    this.bedId,
    this.bedLabel,
    this.bedIds = const [],
    this.bedLabels = const [],
    this.categoryName,
    this.guestName,
    this.guestPhone,
    this.numGuests,
    this.checkInDate,
    this.checkOutDate,
    this.status,
    this.totalPrice,
    this.discountAmount,
    this.advanceAmount,
    this.invoiceNumber,
    this.billAmount,
    this.coGuestNames = const [],
    this.advancePaymentMethod,
    this.advancePaymentLines,
    this.advanceReference,
    this.basePriceOverride,
    this.idProofType,
    this.idProofNumber,
    this.hasIdProofDocument = false,
    this.actualCheckInAt,
    this.actualCheckOutAt,
    this.lateCheckoutMinutes,
    this.lateCheckoutCharge = 0,
    this.foodPin,
    this.foodOrderingLockedUntil,
    this.cancelReason,
    this.refundAmount,
    this.refundPaymentMethod,
    this.cancellationCharge,
    this.cancellationChargePaymentMethod,
    this.switchableCharges = const [],
    this.guests = const [],
    this.childCount = 0,
    this.vehicles = const [],
    this.roomCharges = const [],
    this.invoice,
    this.foodOrders = const [],
    this.serviceUsages = const [],
    this.barOrders = const [],
    this.hasIssuedInvoice = false,
    this.rooms = const [],
    this.roomCount,
    this.roomNumbers,
    this.offlinePending = false,
    this.source = 'DIRECT',
    this.channel,
    this.externalBookingId,
    this.cmBookingId,
    this.specialRequests,
    this.payAtHotel,
    this.otaCommission,
    this.otaPrepaidAmount,
    this.otaPayoutAmount,
    this.otaPayoutDate,
    this.mealPlan,
    this.guestEmail,
    this.guestAddress,
    this.otaBookedOn,
    this.otaTax,
    this.otaTcs,
    this.otaTds,
  });

  factory Booking.fromJson(Map<String, dynamic> json) => Booking(
    // bookings.id and rooms.id are BIGINTs and arrive as strings, while
    // num_guests is an INT and arrives as a number — see json.dart.
    id: asInt(json['id']),
    bookingNumber: asStringOrNull(json['bookingNumber']),
    roomId: asIntOrNull(json['roomId']),
    roomNumber: asStringOrNull(json['roomNumber']),
    bedId: asIntOrNull(json['bedId']),
    bedLabel: asStringOrNull(json['bedLabel']),
    bedIds: (json['bedIds'] as List<dynamic>?)?.map(asInt).toList() ?? const [],
    bedLabels: (json['bedLabels'] as List<dynamic>?)?.map((v) => v.toString()).toList() ?? const [],
    categoryName: asStringOrNull(json['categoryName']),
    guestName: asStringOrNull(json['guestName']),
    guestPhone: asStringOrNull(json['guestPhone']),
    numGuests: asIntOrNull(json['numGuests']),
    checkInDate: asStringOrNull(json['checkInDate']),
    checkOutDate: asStringOrNull(json['checkOutDate']),
    status: asStringOrNull(json['status']),
    totalPrice: asNumOrNull(json['totalPrice']),
    discountAmount: asNumOrNull(json['discountAmount']),
    advanceAmount: asNumOrNull(json['advanceAmount']),
    invoiceNumber: asStringOrNull(json['invoiceNumber']),
    billAmount: asNumOrNull(json['billAmount']),
    coGuestNames: (json['coGuestNames'] as List?)
            ?.map((e) => e.toString())
            .toList() ??
        const [],
    advancePaymentMethod: asStringOrNull(json['advancePaymentMethod']),
    advancePaymentLines: (json['advancePaymentLines'] as List?)
        ?.map((e) => PaymentLine.fromJson(e as Map<String, dynamic>))
        .toList(),
    advanceReference: asStringOrNull(json['advanceReference']),
    basePriceOverride: asNumOrNull(json['basePriceOverride']),
    idProofType: asStringOrNull(json['idProofType']),
    idProofNumber: asStringOrNull(json['idProofNumber']),
    hasIdProofDocument: asBool(json['hasIdProofDocument']),
    actualCheckInAt: asStringOrNull(json['actualCheckInAt']),
    actualCheckOutAt: asStringOrNull(json['actualCheckOutAt']),
    lateCheckoutMinutes: asIntOrNull(json['lateCheckoutMinutes']),
    lateCheckoutCharge: asNum(json['lateCheckoutCharge']),
    foodPin: asStringOrNull(json['foodPin']),
    foodOrderingLockedUntil: asStringOrNull(json['foodOrderingLockedUntil']),
    cancelReason: asStringOrNull(json['cancelReason']),
    refundAmount: asNumOrNull(json['refundAmount']),
    refundPaymentMethod: asStringOrNull(json['refundPaymentMethod']),
    cancellationCharge: asNumOrNull(json['cancellationCharge']),
    cancellationChargePaymentMethod: asStringOrNull(
      json['cancellationChargePaymentMethod'],
    ),
    switchableCharges: (json['switchableCharges'] as List?)
            ?.map((e) => SwitchableCharge.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    guests: (json['guests'] as List?)
            ?.map((e) => GuestInfo.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    childCount: asInt(json['childCount']),
    vehicles: (json['vehicles'] as List?)
            ?.map((e) => Vehicle.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    roomCharges: (json['roomCharges'] as List?)
            ?.map((e) => RoomChargeLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    invoice: json['invoice'] == null
        ? null
        : Invoice.fromJson(json['invoice'] as Map<String, dynamic>),
    foodOrders: (json['foodOrders'] as List?)
            ?.map((e) => BookingFoodOrder.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    serviceUsages: (json['serviceUsages'] as List?)
            ?.map((e) => BookingServiceUsage.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    barOrders: (json['barOrders'] as List?)
            ?.map((e) => BookingBarOrder.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    hasIssuedInvoice: asBool(json['hasIssuedInvoice']),
    rooms: (json['rooms'] as List?)
            ?.map((e) => BookingRoom.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    roomCount: asIntOrNull(json['roomCount']),
    roomNumbers: asStringOrNull(json['roomNumbers']),
    offlinePending: asBool(json['offlinePending']),
    source: asStringOrNull(json['source']) ?? 'DIRECT',
    channel: asStringOrNull(json['channel']),
    externalBookingId: asStringOrNull(json['externalBookingId']),
    cmBookingId: asStringOrNull(json['cmBookingId']),
    specialRequests: asStringOrNull(json['specialRequests']),
    payAtHotel: json['payAtHotel'] == null ? null : asBool(json['payAtHotel']),
    otaCommission: asNumOrNull(json['otaCommission']),
    otaPrepaidAmount: asNumOrNull(json['otaPrepaidAmount']),
    otaPayoutAmount: asNumOrNull(json['otaPayoutAmount']),
    otaPayoutDate: asStringOrNull(json['otaPayoutDate']),
    mealPlan: asStringOrNull(json['mealPlan']),
    guestEmail: asStringOrNull(json['guestEmail']),
    guestAddress: asStringOrNull(json['guestAddress']),
    otaBookedOn: asStringOrNull(json['otaBookedOn']),
    otaTax: asNumOrNull(json['otaTax']),
    otaTcs: asNumOrNull(json['otaTcs']),
    otaTds: asNumOrNull(json['otaTds']),
  );

  /// Saved on this device and not yet accepted by the server — a booking, a
  /// check-in or a check-out made while offline that is still queued.
  final bool offlinePending;

  /// Whether this stay holds more than one room.
  bool get isMultiRoom => rooms.length > 1;

  /// Food on this stay that no bill carries yet. It lands on the stay bill
  /// at checkout, so it belongs in what is still to collect — same filter
  /// StayDetails.jsx's own `foodOrdersOpen` applies.
  List<BookingFoodOrder> get foodOrdersOpen =>
      foodOrders.where((o) => !o.billed).toList();

  /// The unbilled food total, rounded the same way StayDetails.jsx rounds
  /// `foodOpenTotal` — to the paisa, not the rupee.
  num get foodOpenTotal =>
      (foodOrdersOpen.fold<num>(0, (sum, o) => sum + o.subtotal) * 100)
          .round() /
      100;

  /// Services used that have not yet landed on a bill and that the desk has
  /// put on the room bill — same filter StayDetails.jsx's own `servicesOpen`
  /// applies.
  List<BookingServiceUsage> get servicesOpen => serviceUsages
      .where((u) => !u.billed && u.onRoomBill && u.status == 'COMPLETED')
      .toList();

  /// The unbilled services total, rounded the same way StayDetails.jsx
  /// rounds `servicesOpenTotal` — to the paisa, not the rupee.
  num get servicesOpenTotal =>
      (servicesOpen.fold<num>(0, (sum, u) => sum + u.amount) * 100).round() /
      100;

  /// What is still to collect, before the bill is cut — the room charge and
  /// whatever was agreed for leaving late, less the advance. Deliberately
  /// before tax and rounding: the bill works out GST per night against its
  /// own slabs, so a figure worked out here would differ from the one the
  /// guest is eventually handed.
  num get outstandingBeforeTax =>
      (totalPrice ?? 0) +
      lateCheckoutCharge -
      (advanceAmount ?? 0) -
      // What the guest already paid the online platform is not asked for again.
      (otaPrepaidAmount ?? 0);

  /// Kept for the places that still ask for a plain figure rather than the
  /// pre-tax breakdown above.
  num get balanceDue => (totalPrice ?? 0) - (advanceAmount ?? 0);

  /// Whether what was taken at booking already covers the whole stay — read
  /// off the two figures rather than stored, since the server allows an
  /// advance equal to the stay and once it is, "advance" is the wrong word
  /// for it everywhere this reads.
  bool get paidInFull =>
      advanceAmount != null &&
      totalPrice != null &&
      (advanceAmount! * 100).round() >= (totalPrice! * 100).round();

  /// How the advance reads on screen. One method prints as its own name; a
  /// split names each with what arrived that way, because "CASH" alone against
  /// an advance of ₹200 cash and ₹100 UPI is something the guest can see is
  /// wrong — and it is the guest who paid it.
  String get advanceDescription {
    final lines = advancePaymentLines;
    if (lines == null || lines.isEmpty) return advancePaymentMethod ?? '';
    if (lines.length == 1) return lines.first.method;
    return lines.map((l) => '${l.method} ₹${l.amount}').join(' · ');
  }

  int? get nights {
    final a = DateTime.tryParse(checkInDate ?? '');
    final b = DateTime.tryParse(checkOutDate ?? '');
    if (a == null) return null;
    if (b == null) {
      // Open stay: nights so far, at least one — matches what the backend prices.
      final n = DateTime.now();
      return DateTime(n.year, n.month, n.day).difference(a).inDays.clamp(1, 100000);
    }
    return b.difference(a).inDays;
  }
}

/// One way money arrived.
///
/// A guest settling a bill often hands over some cash and pays the rest by UPI
/// or card. Every money document used to record a single method, so the other
/// half was filed under a method it never used.
class PaymentLine {
  final String method;
  final num amount;

  /// Required on UPI and card, absent on cash — cash leaves no trail to
  /// reconcile against a settlement statement.
  final String? reference;

  const PaymentLine({
    required this.method,
    required this.amount,
    this.reference,
  });

  factory PaymentLine.fromJson(Map<String, dynamic> json) => PaymentLine(
    method: json['method']?.toString() ?? '',
    amount: asNum(json['amount']),
    reference: asStringOrNull(json['reference']),
  );

  Map<String, dynamic> toJson() => {
    'method': method,
    'amount': amount,
    if (reference != null && reference!.isNotEmpty) 'reference': reference,
  };
}

/// An extra switched on for this stay — AC, an extra bed, whatever the lodge
/// sells beyond the room itself.
class SwitchableCharge {
  final int id;
  final String name;
  final num chargePerNight;
  final num? agreedAmount;
  final num quantity;

  const SwitchableCharge({
    required this.id,
    required this.name,
    required this.chargePerNight,
    this.agreedAmount,
    this.quantity = 1,
  });

  factory SwitchableCharge.fromJson(Map<String, dynamic> json) =>
      SwitchableCharge(
        id: asInt(json['id']),
        name: json['name']?.toString() ?? '',
        chargePerNight: asNum(json['chargePerNight']),
        agreedAmount: asNumOrNull(json['agreedAmount']),
        quantity: asNum(json['quantity'], fallback: 1),
      );
}

/// A co-guest on the party, beyond the primary guest the booking is named
/// for.
class GuestInfo {
  final int id;
  final String name;
  final String? phone;
  final String? address;
  final String? idProofType;
  final String? idProofNumber;
  final bool hasIdProofDocument;
  final bool isChild;

  const GuestInfo({
    required this.id,
    required this.name,
    this.phone,
    this.address,
    this.idProofType,
    this.idProofNumber,
    this.hasIdProofDocument = false,
    this.isChild = false,
  });

  factory GuestInfo.fromJson(Map<String, dynamic> json) => GuestInfo(
    id: asInt(json['id']),
    name: json['name']?.toString() ?? '',
    phone: asStringOrNull(json['phone']),
    address: asStringOrNull(json['address']),
    idProofType: asStringOrNull(json['idProofType']),
    idProofNumber: asStringOrNull(json['idProofNumber']),
    hasIdProofDocument: asBool(json['hasIdProofDocument']),
    isChild: asBool(json['isChild']),
  );
}

class Vehicle {
  final String number;
  final String? type;

  const Vehicle({required this.number, this.type});

  factory Vehicle.fromJson(Map<String, dynamic> json) => Vehicle(
    number: json['number']?.toString() ?? '',
    type: asStringOrNull(json['type']),
  );
}

/// One line of what the room charge is made of — the base rate, a season
/// uplift, one extra — summed across every night it applied to.
class RoomChargeLine {
  final String label;
  final num amount;
  final int nights;

  /// First and last night the line ran (ISO dates), so a room on its own
  /// dates can say when it checked in and out.
  final String? firstDate;
  final String? lastDate;

  const RoomChargeLine({
    required this.label,
    required this.amount,
    required this.nights,
    this.firstDate,
    this.lastDate,
  });

  factory RoomChargeLine.fromJson(Map<String, dynamic> json) =>
      RoomChargeLine(
        label: json['label']?.toString() ?? '',
        amount: asNum(json['amount']),
        nights: asInt(json['nights']),
        firstDate: asStringOrNull(json['firstDate']),
        lastDate: asStringOrNull(json['lastDate']),
      );
}

/// One bar order against a stay, as getBooking sends it.
class BookingBarOrder {
  final int id;
  final int orderNumber;
  final num drinks;
  final num food;
  final num amount;
  final bool billed;
  final bool onRoomBill;

  const BookingBarOrder({
    required this.id,
    required this.orderNumber,
    required this.drinks,
    required this.food,
    required this.amount,
    this.billed = false,
    this.onRoomBill = false,
  });

  factory BookingBarOrder.fromJson(Map<String, dynamic> json) => BookingBarOrder(
    id: asInt(json['id']),
    orderNumber: asInt(json['orderNumber']),
    drinks: asNum(json['drinks']),
    food: asNum(json['food']),
    amount: asNum(json['amount']),
    billed: asBool(json['billed']),
    onRoomBill: asBool(json['onRoomBill']),
  );
}

/// One food order against a stay — room service, or table/takeaway food the
/// desk moved onto the room bill. Mirrors the shape bookings.service.js's own
/// `getBooking` builds for StayDetails.jsx's price breakdown.
class BookingFoodOrder {
  final int id;
  final int orderNumber;

  /// ROOM_SERVICE (ordered from the room) or ADDED (a table/takeaway order
  /// the desk charged to this stay).
  final String origin;

  /// Where an ADDED order came from — a table's label, or "Takeaway" — null
  /// for ROOM_SERVICE, which has nowhere else to say.
  final String? placedFrom;

  final String status;
  final num subtotal;
  final String? placedAt;

  /// Whether an invoice already carries this order — [Booking.foodOrdersOpen]
  /// is everything that isn't.
  final bool billed;

  /// Whether the desk has deliberately added this delivered order to the room
  /// bill — mirrors the backend's own `onRoomBill`. A delivered order that
  /// isn't billed may still be sitting off the bill until the desk adds it,
  /// the same distinction Bookings.jsx's own RoomFoodSection draws.
  final bool onRoomBill;

  /// The dishes on this ticket, so the register's own food section can show
  /// what was actually ordered rather than just its total — same lines
  /// Bookings.jsx's own RoomFoodSection reads off `o.items`.
  final List<BookingFoodOrderItem> items;

  const BookingFoodOrder({
    required this.id,
    this.orderNumber = 0,
    this.origin = 'ADDED',
    this.placedFrom,
    this.status = 'DELIVERED',
    this.subtotal = 0,
    this.placedAt,
    this.billed = false,
    this.onRoomBill = false,
    this.items = const [],
  });

  factory BookingFoodOrder.fromJson(Map<String, dynamic> json) =>
      BookingFoodOrder(
        id: asInt(json['id']),
        orderNumber: asIntOrNull(json['orderNumber']) ?? 0,
        origin: json['origin']?.toString() ?? 'ADDED',
        placedFrom: asStringOrNull(json['placedFrom']),
        status: json['status']?.toString() ?? 'DELIVERED',
        subtotal: asNumOrNull(json['subtotal']) ?? 0,
        placedAt: asStringOrNull(json['placedAt']),
        billed: asBool(json['billed']),
        onRoomBill: asBool(json['onRoomBill']),
        items: (json['items'] as List? ?? const [])
            .map((e) => BookingFoodOrderItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// One dish on a [BookingFoodOrder] ticket, as the booking detail endpoint
/// sends it — just enough to print a line, not the full ticket shape
/// [FoodOrderItem] carries.
class BookingFoodOrderItem {
  final String name;
  final int quantity;
  final num lineTotal;

  const BookingFoodOrderItem({
    required this.name,
    this.quantity = 1,
    this.lineTotal = 0,
  });

  factory BookingFoodOrderItem.fromJson(Map<String, dynamic> json) =>
      BookingFoodOrderItem(
        name: asStringOrNull(json['name']) ?? '',
        quantity: asIntOrNull(json['quantity']) ?? 1,
        lineTotal: asNumOrNull(json['lineTotal']) ?? 0,
      );
}

/// One service used against a stay — spa, pool, laundry, whatever the lodge
/// sells beyond the room and food. Mirrors the shape bookings.service.js's
/// own `getBooking` builds for StayDetails.jsx's price breakdown, and
/// Bookings.jsx's own RoomServicesSection.
class BookingServiceUsage {
  final int id;
  final String name;
  final num quantity;
  final int headcount;
  final String unitLabel;
  final num? unitPrice;
  final num amount;
  final num gstRatePercent;

  /// IN_USE or COMPLETED.
  final String status;
  final String? startedAt;

  /// Whether an invoice already carries this usage — [Booking.servicesOpen]
  /// is everything that isn't.
  final bool billed;

  /// Whether the desk has deliberately added this completed usage to the
  /// room bill — mirrors the backend's own `onRoomBill`, same distinction
  /// [BookingFoodOrder.onRoomBill] draws for food.
  final bool onRoomBill;

  const BookingServiceUsage({
    required this.id,
    this.name = '',
    this.quantity = 1,
    this.headcount = 1,
    this.unitLabel = '',
    this.unitPrice,
    this.amount = 0,
    this.gstRatePercent = 0,
    this.status = 'COMPLETED',
    this.startedAt,
    this.billed = false,
    this.onRoomBill = false,
  });

  factory BookingServiceUsage.fromJson(Map<String, dynamic> json) => BookingServiceUsage(
    id: asInt(json['id']),
    name: json['name']?.toString() ?? '',
    quantity: asNum(json['quantity'], fallback: 1),
    headcount: asInt(json['headcount'], fallback: 1),
    unitLabel: json['unitLabel']?.toString() ?? '',
    unitPrice: asNumOrNull(json['unitPrice']),
    amount: asNumOrNull(json['amount']) ?? 0,
    gstRatePercent: asNum(json['gstRatePercent']),
    status: json['status']?.toString() ?? 'COMPLETED',
    startedAt: asStringOrNull(json['startedAt']),
    billed: asBool(json['billed']),
    onRoomBill: asBool(json['onRoomBill']),
  );
}

/// One room of a multi-room stay — only present on [Booking.rooms], which
/// only the detail endpoint populates.
class BookingRoom {
  final int bookingRoomId;
  final int roomId;
  final String roomNumber;
  final String? categoryName;
  final int? maxOccupancy;
  final bool isDormitory;
  final List<int> bedIds;
  final List<String> bedLabels;
  final String? checkInDate;
  final String? checkOutDate;

  /// BOOKED, CHECKED_IN, CHECKED_OUT or CANCELLED.
  final String status;
  final String? actualCheckInAt;
  final String? actualCheckOutAt;
  final num? basePriceOverride;
  final num? totalPrice;
  final num? discountAmount;
  final num? grossTotalPrice;
  final List<RoomChargeLine> roomCharges;
  final int? nights;
  final num lateCheckoutCharge;
  final int? lateCheckoutMinutes;
  final String? foodPin;
  final String? foodOrderingLockedUntil;
  final List<SwitchableCharge> switchableCharges;

  const BookingRoom({
    required this.bookingRoomId,
    required this.roomId,
    required this.roomNumber,
    this.categoryName,
    this.maxOccupancy,
    this.isDormitory = false,
    this.bedIds = const [],
    this.bedLabels = const [],
    this.checkInDate,
    this.checkOutDate,
    this.status = 'BOOKED',
    this.actualCheckInAt,
    this.actualCheckOutAt,
    this.basePriceOverride,
    this.totalPrice,
    this.discountAmount,
    this.grossTotalPrice,
    this.roomCharges = const [],
    this.nights,
    this.lateCheckoutCharge = 0,
    this.lateCheckoutMinutes,
    this.foodPin,
    this.foodOrderingLockedUntil,
    this.switchableCharges = const [],
  });

  factory BookingRoom.fromJson(Map<String, dynamic> json) => BookingRoom(
    bookingRoomId: asInt(json['bookingRoomId']),
    roomId: asInt(json['roomId']),
    roomNumber: json['roomNumber']?.toString() ?? '',
    categoryName: asStringOrNull(json['categoryName']),
    maxOccupancy: asIntOrNull(json['maxOccupancy']),
    isDormitory: asBool(json['isDormitory']),
    bedIds: (json['bedIds'] as List?)?.map(asInt).toList() ?? const [],
    bedLabels:
        (json['bedLabels'] as List?)?.map((v) => v.toString()).toList() ??
        const [],
    checkInDate: asStringOrNull(json['checkInDate']),
    checkOutDate: asStringOrNull(json['checkOutDate']),
    status: asStringOrNull(json['status']) ?? 'BOOKED',
    actualCheckInAt: asStringOrNull(json['actualCheckInAt']),
    actualCheckOutAt: asStringOrNull(json['actualCheckOutAt']),
    basePriceOverride: asNumOrNull(json['basePriceOverride']),
    totalPrice: asNumOrNull(json['totalPrice']),
    discountAmount: asNumOrNull(json['discountAmount']),
    grossTotalPrice: asNumOrNull(json['grossTotalPrice']),
    roomCharges: (json['roomCharges'] as List?)
            ?.map((e) => RoomChargeLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    nights: asIntOrNull(json['nights']),
    lateCheckoutCharge: asNum(json['lateCheckoutCharge']),
    lateCheckoutMinutes: asIntOrNull(json['lateCheckoutMinutes']),
    foodPin: asStringOrNull(json['foodPin']),
    foodOrderingLockedUntil: asStringOrNull(json['foodOrderingLockedUntil']),
    switchableCharges: (json['switchableCharges'] as List?)
            ?.map((e) => SwitchableCharge.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
  );
}
