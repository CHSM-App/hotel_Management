import 'booking.dart';
import 'json.dart';

/// A stay waiting to be billed — GET /billing/queue.
class BillableStay {
  final int id;
  final String? bookingNumber;
  final String? guestName;
  final String? guestPhone;
  final String? roomNumber;
  final String? categoryName;
  final String? checkInDate;
  final String? checkOutDate;
  final num? totalPrice;
  final num? foodTotal;
  final num? lateCheckoutCharge;
  final num? advanceAmount;
  final String? actualCheckOutAt;

  const BillableStay({
    required this.id,
    this.bookingNumber,
    this.guestName,
    this.guestPhone,
    this.roomNumber,
    this.categoryName,
    this.checkInDate,
    this.checkOutDate,
    this.totalPrice,
    this.foodTotal,
    this.lateCheckoutCharge,
    this.advanceAmount,
    this.actualCheckOutAt,
  });

  factory BillableStay.fromJson(Map<String, dynamic> json) => BillableStay(
    id: asInt(json['id']),
    bookingNumber: asStringOrNull(json['bookingNumber']),
    guestName: asStringOrNull(json['guestName']),
    guestPhone: asStringOrNull(json['guestPhone']),
    roomNumber: asStringOrNull(json['roomNumber']),
    categoryName: asStringOrNull(json['categoryName']),
    checkInDate: asStringOrNull(json['checkInDate']),
    checkOutDate: asStringOrNull(json['checkOutDate']),
    totalPrice: asNumOrNull(json['totalPrice']),
    foodTotal: asNumOrNull(json['foodTotal']),
    lateCheckoutCharge: asNumOrNull(json['lateCheckoutCharge']),
    advanceAmount: asNumOrNull(json['advanceAmount']),
    actualCheckOutAt: asStringOrNull(json['actualCheckOutAt']),
  );

  /// Room charge + late checkout + any open food tab, same as the web's own
  /// `b.totalPrice + (b.lateCheckoutCharge || 0) + (b.foodTotal || 0)`.
  num get subtotal =>
      (totalPrice ?? 0) + (lateCheckoutCharge ?? 0) + (foodTotal ?? 0);

  num get balanceDue => subtotal - (advanceAmount ?? 0);

  int get nights {
    if (checkInDate == null || checkOutDate == null) return 0;
    final inD = DateTime.tryParse(checkInDate!);
    final outD = DateTime.tryParse(checkOutDate!);
    if (inD == null || outD == null) return 0;
    return outD.difference(inD).inDays;
  }
}

/// One side of a bill — the GST reading or the non-GST one.
///
/// The server prices both every time and the property's registration decides
/// which is issued. Every figure here is GST-**inclusive**: the tax is taken
/// out of the amount, never added on top, so roomSubtotal already contains the
/// cgst and sgst shown beside it.
class BillSide {
  final String? documentType;
  final num roomSubtotal;
  final num nightsSubtotal;
  final num lateCheckoutCharge;
  final num cgstAmount;
  final num sgstAmount;
  final num cgstRatePercent;
  final num sgstRatePercent;
  final num foodSubtotal;
  final num foodCgstAmount;
  final num foodSgstAmount;
  final num foodCgstRatePercent;
  final num foodSgstRatePercent;

  /// Other-services side (laundry, pool, gaming ...) — a third supply, zeroed
  /// when there is none. Mirrors the web's own `serviceSubtotal`/`service*`
  /// fields on this same breakdown.
  final num serviceSubtotal;
  final num serviceCgstAmount;
  final num serviceSgstAmount;
  final num serviceCgstRatePercent;
  final num serviceSgstRatePercent;
  final num discountAmount;

  /// The parts of [discountAmount] given on restaurant / bar orders. The rest is
  /// the discount typed on the bill itself.
  final num foodDiscountAmount;
  final num barDiscountAmount;
  final num discountPercent;
  final num roundOff;
  final num totalAmount;

  num get generalDiscount => discountAmount - foodDiscountAmount - barDiscountAmount;

  const BillSide({
    this.documentType,
    this.roomSubtotal = 0,
    this.nightsSubtotal = 0,
    this.lateCheckoutCharge = 0,
    this.cgstAmount = 0,
    this.sgstAmount = 0,
    this.cgstRatePercent = 0,
    this.sgstRatePercent = 0,
    this.foodSubtotal = 0,
    this.foodCgstAmount = 0,
    this.foodSgstAmount = 0,
    this.foodCgstRatePercent = 0,
    this.foodSgstRatePercent = 0,
    this.serviceSubtotal = 0,
    this.serviceCgstAmount = 0,
    this.serviceSgstAmount = 0,
    this.serviceCgstRatePercent = 0,
    this.serviceSgstRatePercent = 0,
    this.discountAmount = 0,
    this.foodDiscountAmount = 0,
    this.barDiscountAmount = 0,
    this.discountPercent = 0,
    this.roundOff = 0,
    this.totalAmount = 0,
  });

  factory BillSide.fromJson(Map<String, dynamic> json) => BillSide(
    documentType: asStringOrNull(json['documentType']),
    roomSubtotal: asNum(json['roomSubtotal']),
    nightsSubtotal: asNum(json['nightsSubtotal']),
    lateCheckoutCharge: asNum(json['lateCheckoutCharge']),
    cgstAmount: asNum(json['cgstAmount']),
    sgstAmount: asNum(json['sgstAmount']),
    cgstRatePercent: asNum(json['cgstRatePercent']),
    sgstRatePercent: asNum(json['sgstRatePercent']),
    foodSubtotal: asNum(json['foodSubtotal']),
    foodCgstAmount: asNum(json['foodCgstAmount']),
    foodSgstAmount: asNum(json['foodSgstAmount']),
    foodCgstRatePercent: asNum(json['foodCgstRatePercent']),
    foodSgstRatePercent: asNum(json['foodSgstRatePercent']),
    serviceSubtotal: asNum(json['serviceSubtotal']),
    serviceCgstAmount: asNum(json['serviceCgstAmount']),
    serviceSgstAmount: asNum(json['serviceSgstAmount']),
    serviceCgstRatePercent: asNum(json['serviceCgstRatePercent']),
    serviceSgstRatePercent: asNum(json['serviceSgstRatePercent']),
    discountAmount: asNum(json['discountAmount']),
    foodDiscountAmount: asNum(json['foodDiscountAmount']),
    barDiscountAmount: asNum(json['barDiscountAmount']),
    discountPercent: asNum(json['discountPercent']),
    roundOff: asNum(json['roundOff']),
    totalAmount: asNum(json['totalAmount']),
  );
}

/// One line of the room charge — "Deluxe ₹1,300", "AC/Heater", a season uplift.
class BillLine {
  final String label;
  final num amount;
  final int nights;
  final String? firstDate;
  final String? lastDate;

  const BillLine({
    required this.label,
    required this.amount,
    this.nights = 0,
    this.firstDate,
    this.lastDate,
  });

  factory BillLine.fromJson(Map<String, dynamic> json) => BillLine(
    label: json['label']?.toString() ?? '',
    amount: asNum(json['amount']),
    nights: asInt(json['nights']),
    firstDate: asStringOrNull(json['firstDate']),
    lastDate: asStringOrNull(json['lastDate']),
  );
}

/// A multi-room bill's lines come back as one flat [BillLine] list whose
/// labels the backend already prefixes "Room 101 · Room rent" when a booking
/// spans several rooms (see `combineQuote`/`mergeRoomNights` on the web side —
/// this app shares that same backend). Splitting them back into one block per
/// room, mirroring the web's `roomSections` in `multiRoom.js`, so the preview
/// and PDF can show each room's own rate, extras and total.
class RoomBillSection {
  final String room;
  final BillLine base;
  final List<BillLine> extras;

  const RoomBillSection({
    required this.room,
    required this.base,
    required this.extras,
  });

  num get total =>
      extras.fold<num>(base.amount, (sum, e) => sum + e.amount);
}

final RegExp _roomLineLabel = RegExp(r'^Room (.+?) · (.*)$');

/// Null for a single-room bill, or an older one whose lines carry no room
/// prefix — the caller falls back to the plain flat list in that case.
List<RoomBillSection>? roomBillSections(List<BillLine> roomCharges) {
  final rooms = <String, List<BillLine>>{};
  for (final line in roomCharges) {
    final m = _roomLineLabel.firstMatch(line.label);
    if (m == null) return null;
    final room = m.group(1)!;
    final rest = BillLine(
      label: m.group(2)!,
      amount: line.amount,
      nights: line.nights,
      firstDate: line.firstDate,
      lastDate: line.lastDate,
    );
    rooms.putIfAbsent(room, () => []).add(rest);
  }
  if (rooms.length <= 1) return null;
  return [
    for (final entry in rooms.entries)
      RoomBillSection(
        room: entry.key,
        base: entry.value.first,
        extras: entry.value.skip(1).toList(),
      ),
  ];
}

/// A CYCLE guest who left before the nights they booked ran out.
///
/// The bill still carries every night that was sold; this is what the desk
/// reads to decide whether to give the unused ones back as a discount. Null
/// on every other checkin mode, and whenever nothing was left unused.
class EarlyCheckout {
  final int plannedNights;
  final int actualNights;
  final int unusedNights;
  final num unusedAmount;

  const EarlyCheckout({
    required this.plannedNights,
    required this.actualNights,
    required this.unusedNights,
    required this.unusedAmount,
  });

  factory EarlyCheckout.fromJson(Map<String, dynamic> json) => EarlyCheckout(
    plannedNights: asInt(json['plannedNights']),
    actualNights: asInt(json['actualNights']),
    unusedNights: asInt(json['unusedNights']),
    unusedAmount: asNum(json['unusedAmount']),
  );
}

/// What the bill will say, before it is issued.
class BillPreview {
  final int? bookingId;
  final String? guestName;
  final String? roomNumber;

  /// Whether [roomNumber] is a dormitory.
  final bool isDormitory;

  /// Which bed of a dormitory room this stay is billing — null on an
  /// ordinary room, and null on a dormitory stay that bought out the whole
  /// room.
  final String? bedLabel;
  final String? categoryName;
  final int nights;
  final List<BillLine> roomCharges;
  final num lateCheckoutCharge;

  /// Free-text extras the desk added at billing ("Extra 1 hour"); part of the
  /// room supply, so already inside the room subtotal and taxed with it.
  final List<BillLine> extraCharges;
  final int lateCheckoutMinutes;

  /// What reception agreed at checkout, in rupees — zero when nothing was
  /// agreed. Shown regardless of whether [lateCheckoutCharge] is actually
  /// carrying it on this bill: the desk needs the figure visible to decide
  /// against it, so dropping the charge must not also hide what is being
  /// dropped (mirrors the web's own `preview.lateCheckoutAgreed`).
  final num lateCheckoutAgreed;
  final num advancePaid;

  /// How much of [advancePaid] the guest already paid an online platform, and which one.
  final num otaPrepaidAmount;
  final String? otaChannel;
  final String? advanceReceiptNumbers;
  final bool isGstRegistered;
  final BillSide? gst;
  final BillSide? nonGst;
  final EarlyCheckout? earlyCheckout;

  /// Food ordered during the stay, itemised — what the web's "Food ordered
  /// during the stay" section lists above the bill summary.
  final List<FoodItemLine> foodItems;

  /// Other services (laundry, pool, gaming ...) riding on this bill,
  /// itemised the same way.
  final List<ServiceItemLine> serviceItems;

  /// The order numbers [foodItems] was swept off, so staff can trace a
  /// query back to a specific ticket — "From order #12, #13".
  final List<int> orderNumbers;

  /// True once a bill has already been issued for this stay. Issuing again
  /// would burn a second serial on one stay, so the screen shuts instead.
  final bool alreadyInvoiced;

  /// How this stay is checked in. A discount is only ever entered here on a
  /// CYCLE property — on the other two modes the bill is what the stay costs
  /// and any concession is settled through what the guest hands over.
  final String? checkinMode;

  /// Everything on this bill before tax and before anything comes off it —
  /// the figure a percentage discount is a percentage *of*.
  final num discountBase;

  /// Set only when the preview was asked for as a checkout (`settle=1`):
  /// 'ROOM' when one room leaves and the stay carries on (no bill yet),
  /// otherwise the whole stay is being settled and billed.
  final String? settleMode;

  const BillPreview({
    this.bookingId,
    this.guestName,
    this.roomNumber,
    this.isDormitory = false,
    this.bedLabel,
    this.categoryName,
    this.nights = 0,
    this.roomCharges = const [],
    this.lateCheckoutCharge = 0,
    this.extraCharges = const [],
    this.lateCheckoutMinutes = 0,
    this.lateCheckoutAgreed = 0,
    this.advancePaid = 0,
    this.otaPrepaidAmount = 0,
    this.otaChannel,
    this.advanceReceiptNumbers,
    this.isGstRegistered = false,
    this.gst,
    this.nonGst,
    this.earlyCheckout,
    this.foodItems = const [],
    this.serviceItems = const [],
    this.orderNumbers = const [],
    this.alreadyInvoiced = false,
    this.checkinMode,
    this.discountBase = 0,
    this.settleMode,
  });

  factory BillPreview.fromJson(Map<String, dynamic> json) => BillPreview(
    bookingId: asIntOrNull(json['bookingId']),
    guestName: asStringOrNull(json['guestName']),
    roomNumber: asStringOrNull(json['roomNumber']),
    isDormitory: asBool(json['isDormitory']),
    bedLabel: asStringOrNull(json['bedLabel']),
    categoryName: asStringOrNull(json['categoryName']),
    nights: asInt(json['nights']),
    roomCharges:
        (json['roomCharges'] as List?)
            ?.map((e) => BillLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    lateCheckoutCharge: asNum(json['lateCheckoutCharge']),
    extraCharges: (json['extraCharges'] as List?)
            ?.map((e) => BillLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    lateCheckoutMinutes: asInt(json['lateCheckoutMinutes']),
    lateCheckoutAgreed: asNum(json['lateCheckoutAgreed']),
    advancePaid: asNum(json['advancePaid']),
    otaPrepaidAmount: asNum(json['otaPrepaidAmount']),
    otaChannel: asStringOrNull(json['otaChannel']),
    advanceReceiptNumbers: asStringOrNull(json['advanceReceiptNumbers']),
    isGstRegistered: asBool(json['isGstRegistered']),
    gst: json['gst'] == null
        ? null
        : BillSide.fromJson(json['gst'] as Map<String, dynamic>),
    nonGst: json['nonGst'] == null
        ? null
        : BillSide.fromJson(json['nonGst'] as Map<String, dynamic>),
    earlyCheckout: json['earlyCheckout'] == null
        ? null
        : EarlyCheckout.fromJson(json['earlyCheckout'] as Map<String, dynamic>),
    foodItems:
        (json['foodItems'] as List?)
            ?.map((e) => FoodItemLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    serviceItems:
        (json['serviceItems'] as List?)
            ?.map((e) => ServiceItemLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    orderNumbers:
        ((json['orders'] ?? json['foodOrders']) as List?)
            ?.map((e) => asIntOrNull((e as Map)['orderNumber']))
            .whereType<int>()
            .toList() ??
        const [],
    alreadyInvoiced: asBool(json['alreadyInvoiced']),
    checkinMode: asStringOrNull(
      (json['document'] as Map<String, dynamic>?)?['checkinMode'],
    ),
    discountBase: asNum(json['discountBase']),
    settleMode: asStringOrNull(json['settleMode']),
  );

  /// Which side is actually issued.
  ///
  /// Decided by the property, not by the desk: a registered lodge always issues
  /// on the GST side, and an unregistered one has no other document to issue.
  /// The choice the web screen used to offer was removed for exactly that
  /// reason, so it is not offered here either.
  String get billingSide => isGstRegistered ? 'GST' : 'NON_GST';

  BillSide? get amounts => isGstRegistered ? gst : nonGst;

  /// What the guest still owes.
  num get balanceDue {
    final total = amounts?.totalAmount ?? 0;
    return ((total - advancePaid) * 100).round() / 100;
  }
}

/// A checkout that is paid for on the bill: the guest is still checked in when
/// the bill opens, and leaves only if the settlement succeeds (the server does
/// both in one transaction, so a stay can never read "checked out" with
/// nothing collected). [roomId] scopes it to one room of a multi-room stay.
class BillSettle {
  final int? roomId;

  /// Departures earlier than now, by room id (ISO instants) — a forgotten
  /// checkout being closed late.
  final Map<String, String>? roomCheckOutTimes;

  const BillSettle({this.roomId, this.roomCheckOutTimes});
}

/// What `settle-checkout` answers: the bill, or — when other rooms are still
/// staying and only this one left — just the room's settlement.
class SettleResult {
  final String mode;
  final Invoice? invoice;

  const SettleResult({required this.mode, this.invoice});

  bool get isRoomOnly => mode == 'ROOM';
}

/// One line of food ordered — "2× Chicken Biryani ₹560" — on a food bill's
/// itemised list, whether it's still a preview or already on an invoice.
class FoodItemLine {
  final String name;
  final num unitPrice;
  final num quantity;
  final num lineTotal;

  const FoodItemLine({
    required this.name,
    this.unitPrice = 0,
    this.quantity = 0,
    this.lineTotal = 0,
  });

  factory FoodItemLine.fromJson(Map<String, dynamic> json) => FoodItemLine(
    name: json['name']?.toString() ?? '',
    unitPrice: asNum(json['unitPrice']),
    quantity: asNum(json['quantity']),
    lineTotal: asNum(json['lineTotal']),
  );
}

/// One line of a service used — "2× Laundry ₹200" — on the "Other services"
/// block of a bill, mirroring the web memo's `invoice.serviceItems`.
class ServiceItemLine {
  final String name;
  final num unitPrice;
  final num quantity;
  // People it was for; unit price x quantity x this is the line total.
  final int headcount;
  final num lineTotal;
  final num gstRatePercent;
  // Non-null when this line is a guest-laundry garment — used to keep a
  // laundry-only SERVICE invoice out of the general Bills list, since it
  // already has its own history under Housekeeping -> Guest laundry.
  final int? laundryOrderId;

  const ServiceItemLine({
    required this.name,
    this.unitPrice = 0,
    this.quantity = 0,
    this.headcount = 1,
    this.lineTotal = 0,
    this.gstRatePercent = 0,
    this.laundryOrderId,
  });

  factory ServiceItemLine.fromJson(Map<String, dynamic> json) =>
      ServiceItemLine(
        name: json['name']?.toString() ?? '',
        unitPrice: asNum(json['unitPrice']),
        quantity: asNum(json['quantity']),
    headcount: asInt(json['headcount'], fallback: 1),
        lineTotal: asNum(json['lineTotal']),
        gstRatePercent: asNum(json['gstRatePercent']),
        laundryOrderId: asIntOrNull(json['laundryOrderId']),
      );
}

/// A table, room, or takeaway with delivered food nobody has paid for yet —
/// one row of GET /billing/food-tabs. A table or a room keeps one running
/// tab; each takeaway is its own row, since the next one is a different
/// customer walking up to the till.
class FoodTab {
  final String tab;
  final String? tableLabel;
  final String? guestName;
  final String? guestPhone;
  final String? customerName;
  final String? customerPhone;
  final int orderCount;
  final num subtotal;
  final String? openedAt;

  const FoodTab({
    required this.tab,
    this.tableLabel,
    this.guestName,
    this.guestPhone,
    this.customerName,
    this.customerPhone,
    this.orderCount = 0,
    this.subtotal = 0,
    this.openedAt,
  });

  factory FoodTab.fromJson(Map<String, dynamic> json) => FoodTab(
    tab: json['tab']?.toString() ?? '',
    tableLabel: asStringOrNull(json['tableLabel']),
    guestName: asStringOrNull(json['guestName']),
    guestPhone: asStringOrNull(json['guestPhone']),
    customerName: asStringOrNull(json['customerName']),
    customerPhone: asStringOrNull(json['customerPhone']),
    orderCount: asInt(json['orderCount']),
    subtotal: asNum(json['subtotal']),
    openedAt: asStringOrNull(json['openedAt']),
  );

  /// A takeaway — one finished order rather than a tab still filling up, so
  /// it reads by when it was placed instead of "since" a running total.
  bool get isTakeaway => tab.startsWith('counter');
}

/// A guest checked in right now — one row of GET
/// /billing/food-tabs/in-house-guests, offered as the destination when a
/// table or takeaway order is added to a room bill (AddToRoomDialog on the
/// web).
class InHouseGuest {
  final int bookingId;
  final String? guestName;
  final String? roomNumber;

  const InHouseGuest({required this.bookingId, this.guestName, this.roomNumber});

  factory InHouseGuest.fromJson(Map<String, dynamic> json) => InHouseGuest(
    bookingId: asInt(json['bookingId']),
    guestName: asStringOrNull(json['guestName']),
    roomNumber: asStringOrNull(json['roomNumber']),
  );
}

/// What a food bill will say, before it is issued — GET
/// /billing/food-tabs/{tab}/preview. No advance, no nights, no room: a table
/// bill is the food side on its own.
class FoodBillPreview {
  final String tab;
  final String? tableLabel;
  final String? customerName;
  final String? customerPhone;
  final List<FoodItemLine> foodItems;

  /// The order numbers being swept onto this bill, so staff can trace a
  /// query back to a specific ticket — "From order #12, #13".
  final List<int> orderNumbers;

  /// Free-text extras added at billing; inside the food total.
  final List<BillLine> extraCharges;
  final bool isGstRegistered;
  final String? gstin;
  final BillSide? gst;
  final BillSide? nonGst;

  const FoodBillPreview({
    required this.tab,
    this.tableLabel,
    this.customerName,
    this.customerPhone,
    this.foodItems = const [],
    this.orderNumbers = const [],
    this.extraCharges = const [],
    this.isGstRegistered = false,
    this.gstin,
    this.gst,
    this.nonGst,
  });

  factory FoodBillPreview.fromJson(Map<String, dynamic> json) =>
      FoodBillPreview(
        tab: json['tab']?.toString() ?? '',
        tableLabel: asStringOrNull(json['tableLabel']),
        customerName: asStringOrNull(json['customerName']),
        customerPhone: asStringOrNull(json['customerPhone']),
        foodItems:
            (json['foodItems'] as List?)
                ?.map((e) => FoodItemLine.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
        extraCharges: (json['extraCharges'] as List?)
                ?.map((e) => BillLine.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
        orderNumbers:
            (json['orders'] as List?)
                ?.map((e) => asIntOrNull((e as Map)['orderNumber']))
                .whereType<int>()
                .toList() ??
            const [],
        isGstRegistered: asBool(json['isGstRegistered']),
        gstin: asStringOrNull(json['gstin']),
        gst: json['gst'] == null
            ? null
            : BillSide.fromJson(json['gst'] as Map<String, dynamic>),
        nonGst: json['nonGst'] == null
            ? null
            : BillSide.fromJson(json['nonGst'] as Map<String, dynamic>),
      );

  /// Which side is actually issued — decided by the property, not the desk.
  String get billingSide => isGstRegistered ? 'GST' : 'NON_GST';

  BillSide? get amounts => isGstRegistered ? gst : nonGst;

  /// No advance ever rides on a table tab, so what the customer hands over is
  /// the total.
  num get balanceDue => amounts?.totalAmount ?? 0;
}

/// A GST or non-GST reading of a standalone service bill — the fields
/// priceServiceBill/buildBreakdown emit under their "service*" names, since a
/// service-only document has no room or food side to share them with.
class ServiceBillSide {
  final String? documentType;
  final num serviceSubtotal;
  final num serviceCgstAmount;
  final num serviceSgstAmount;
  final num serviceCgstRatePercent;
  final num serviceSgstRatePercent;
  final num discountAmount;
  final num discountPercent;
  final num roundOff;
  final num totalAmount;

  const ServiceBillSide({
    this.documentType,
    this.serviceSubtotal = 0,
    this.serviceCgstAmount = 0,
    this.serviceSgstAmount = 0,
    this.serviceCgstRatePercent = 0,
    this.serviceSgstRatePercent = 0,
    this.discountAmount = 0,
    this.discountPercent = 0,
    this.roundOff = 0,
    this.totalAmount = 0,
  });

  factory ServiceBillSide.fromJson(Map<String, dynamic> json) =>
      ServiceBillSide(
        documentType: asStringOrNull(json['documentType']),
        serviceSubtotal: asNum(json['serviceSubtotal']),
        serviceCgstAmount: asNum(json['serviceCgstAmount']),
        serviceSgstAmount: asNum(json['serviceSgstAmount']),
        serviceCgstRatePercent: asNum(json['serviceCgstRatePercent']),
        serviceSgstRatePercent: asNum(json['serviceSgstRatePercent']),
        discountAmount: asNum(json['discountAmount']),
        discountPercent: asNum(json['discountPercent']),
        roundOff: asNum(json['roundOff']),
        totalAmount: asNum(json['totalAmount']),
      );
}

/// What a standalone service bill will say, before it is issued — GET
/// /billing/services/preview?ids=. No room, no food, no advance: a service
/// bill is whatever laundry/pool/gaming usages the desk selected (already
/// held on screen as [ServiceUsage] rows), priced on their own document.
class ServiceBillPreview {
  final String? tableLabel;
  final String? customerName;
  final String? customerPhone;
  final bool isGstRegistered;
  final String? gstin;
  final ServiceBillSide? gst;
  final ServiceBillSide? nonGst;

  const ServiceBillPreview({
    this.tableLabel,
    this.customerName,
    this.customerPhone,
    this.isGstRegistered = false,
    this.gstin,
    this.gst,
    this.nonGst,
  });

  factory ServiceBillPreview.fromJson(Map<String, dynamic> json) =>
      ServiceBillPreview(
        tableLabel: asStringOrNull(json['tableLabel']),
        customerName: asStringOrNull(json['customerName']),
        customerPhone: asStringOrNull(json['customerPhone']),
        isGstRegistered: asBool(json['isGstRegistered']),
        gstin: asStringOrNull(json['gstin']),
        gst: json['gst'] == null
            ? null
            : ServiceBillSide.fromJson(json['gst'] as Map<String, dynamic>),
        nonGst: json['nonGst'] == null
            ? null
            : ServiceBillSide.fromJson(json['nonGst'] as Map<String, dynamic>),
      );

  /// Which side is actually issued — decided by the property, not the desk.
  String get billingSide => isGstRegistered ? 'GST' : 'NON_GST';

  ServiceBillSide? get amounts => isGstRegistered ? gst : nonGst;

  /// No advance ever rides on a service bill, so what the guest hands over
  /// is the total.
  num get balanceDue => amounts?.totalAmount ?? 0;
}

/// One extra noted on the day of a function, not part of the original
/// quote — "50 more chairs", possibly still waiting on a price before the
/// function can be billed.
class EventExtraLine {
  final String label;
  final num quantity;
  final num amount;
  final bool needsPricing;

  const EventExtraLine({
    required this.label,
    this.quantity = 1,
    this.amount = 0,
    this.needsPricing = false,
  });

  factory EventExtraLine.fromJson(Map<String, dynamic> json) => EventExtraLine(
    label: json['label']?.toString() ?? '',
    quantity: asNum(json['quantity']),
    amount: asNum(json['amount']),
    needsPricing: asBool(json['needsPricing']),
  );
}

/// What a function's bill will say, before it is issued — GET
/// /billing/events/{id}/preview. No nights, no room: a function bill is the
/// venue hire plus whatever catering and extras rode with it.
class EventBillPreview {
  final int? eventBookingId;
  final String? guestName;
  final String? eventTitle;
  final String? venueName;
  final int billablePax;
  final List<BillLine> roomCharges;
  final List<FoodItemLine> foodItems;

  /// What was asked for on the day, named apart from the quoted add-ons.
  final List<EventExtraLine> extrasOnDay;

  /// Free-text extras added at billing; inside the venue charges.
  final List<BillLine> extraCharges;
  final num advancePaid;
  final String? advanceReceiptNumbers;
  final bool isGstRegistered;
  final String? gstin;
  final BillSide? gst;
  final BillSide? nonGst;

  /// True once a bill has already been issued for this function.
  final bool alreadyInvoiced;

  const EventBillPreview({
    this.eventBookingId,
    this.guestName,
    this.eventTitle,
    this.venueName,
    this.billablePax = 0,
    this.roomCharges = const [],
    this.foodItems = const [],
    this.extrasOnDay = const [],
    this.extraCharges = const [],
    this.advancePaid = 0,
    this.advanceReceiptNumbers,
    this.isGstRegistered = false,
    this.gstin,
    this.gst,
    this.nonGst,
    this.alreadyInvoiced = false,
  });

  factory EventBillPreview.fromJson(Map<String, dynamic> json) =>
      EventBillPreview(
        eventBookingId: asIntOrNull(json['eventBookingId']),
        guestName: asStringOrNull(json['guestName']),
        eventTitle: asStringOrNull(json['eventTitle']),
        venueName: asStringOrNull(json['venueName']),
        billablePax: asInt(json['billablePax']),
        roomCharges:
            (json['roomCharges'] as List?)
                ?.map((e) => BillLine.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
        foodItems:
            (json['foodItems'] as List?)
                ?.map((e) => FoodItemLine.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
        extraCharges: (json['extraCharges'] as List?)
                ?.map((e) => BillLine.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
        extrasOnDay:
            (json['extrasOnDay'] as List?)
                ?.map((e) => EventExtraLine.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
        advancePaid: asNum(json['advancePaid']),
        advanceReceiptNumbers: asStringOrNull(json['advanceReceiptNumbers']),
        isGstRegistered: asBool(json['isGstRegistered']),
        gstin: asStringOrNull(json['gstin']),
        gst: json['gst'] == null
            ? null
            : BillSide.fromJson(json['gst'] as Map<String, dynamic>),
        nonGst: json['nonGst'] == null
            ? null
            : BillSide.fromJson(json['nonGst'] as Map<String, dynamic>),
        alreadyInvoiced: asBool(json['alreadyInvoiced']),
      );

  /// Which side is actually issued — decided by the property, not the desk.
  String get billingSide => isGstRegistered ? 'GST' : 'NON_GST';

  BillSide? get amounts => isGstRegistered ? gst : nonGst;

  /// What the organiser still owes.
  num get balanceDue {
    final total = amounts?.totalAmount ?? 0;
    return ((total - advancePaid) * 100).round() / 100;
  }

  /// Extras noted on the day that still need a price before the bill can be
  /// issued — the server refuses to bill while any of these are unpriced.
  bool get hasUnpricedExtras => extrasOnDay.any((e) => e.needsPricing);
}

/// An issued bill.
class Invoice {
  final int id;
  final int? bookingId;

  /// The stay's own number (SKR2610001) — null on food, function and service
  /// bills, and on stays taken before numbering existed.
  final String? bookingNumber;
  final String? invoiceNumber;
  final String? documentType;
  final String? billingSide;

  /// 'STAY', 'EVENT' or 'FOOD' — the server's own tag for which of the three
  /// this bill is, rather than the screen sniffing at which fields are null.
  final String? kind;

  final String? guestName;
  final String? roomNumber;

  /// Whether [roomNumber] is a dormitory — printed alongside the room
  /// number so the bill reads as "your bed in a shared room" rather than
  /// exclusive use of it.
  final bool isDormitory;

  // ── What a function bill (kind == 'EVENT') states beyond the above ───────
  final int? eventBookingId;
  final String? eventTitle;
  final String? eventType;
  final String? venueName;
  final String? eventStartAt;
  final String? eventEndAt;

  /// Which bed of a dormitory room this stay billed — null on an ordinary
  /// room, and null on a dormitory stay that bought out the whole room.
  final String? bedLabel;
  final String? tableLabel;
  final String? checkInDate;
  final String? checkOutDate;
  final num totalAmount;
  final num advancePaid;

  /// How much of [advancePaid] the guest already paid an online platform, and which one.
  final num otaPrepaidAmount;
  final String? otaChannel;
  final num balanceCollected;

  /// The part of the balance left to be paid later, and by whom. Zero on an ordinary bill.
  final num creditAmount;
  final String? creditPartyName;
  final String? balancePaymentMethod;
  final String? balanceReference;
  final List<PaymentLine> paymentLines;
  final String? status;
  final String? voidReason;
  final String? createdAt;

  // ── The rest of what the printed memo states ─────────────────────────────
  final String? guestPhone;
  final String? guestAddress;
  final String? categoryName;
  final int? numGuests;

  /// Of [numGuests], how many are children — stays only; null elsewhere.
  final int? childCount;
  final String? bookingCreatedAt;
  final String? actualCheckInAt;
  final String? actualCheckOutAt;
  final String? checkOutTime;
  final String? checkinMode;

  /// One line per thing charged for the room — the rate, each extra, any
  /// season uplift. The document names them rather than folding them into one
  /// figure and leaving it to be argued about.
  final List<BillLine> roomCharges;

  /// Food charged on this bill, itemised — a different supply at a different
  /// rate, reported apart in GSTR-1, so a single folded figure would leave a
  /// customer no way to check what they ate.
  final List<FoodItemLine> foodItems;

  /// Other services used (laundry, pool, gaming ...) — a third supply,
  /// itemised separately from food. Mirrors the web memo's `serviceItems`.
  final List<ServiceItemLine> serviceItems;

  final num nightsSubtotal;
  final num roomSubtotal;
  final num lateCheckoutCharge;

  /// Free-text extras added at billing; inside [roomSubtotal], named on the bill.
  final List<BillLine> extraCharges;

  /// The taxable values — the amount with the tax taken out of it. TOTAL
  /// AMOUNT on the memo is this, not the gross.
  final num roomTaxable;
  final num foodTaxable;
  final num serviceTaxable;

  final num foodSubtotal;
  final num serviceSubtotal;
  final num barSubtotal;
  final num barFoodSubtotal;
  final num cgstAmount;
  final num sgstAmount;
  final num cgstRatePercent;
  final num sgstRatePercent;
  final num foodCgstAmount;
  final num foodSgstAmount;
  final num foodCgstRatePercent;
  final num foodSgstRatePercent;
  final num serviceCgstAmount;
  final num serviceSgstAmount;
  final num serviceCgstRatePercent;
  final num serviceSgstRatePercent;
  final num discountAmount;
  final num foodDiscountAmount;
  final num barDiscountAmount;
  final num discountPercent;
  final String? discountReason;
  final num roundOff;
  final String? advanceReceiptNumbers;

  /// What was taken off on the bill itself, apart from the restaurant and bar
  /// parts, which print inside their own sections.
  num get generalDiscount => discountAmount - foodDiscountAmount - barDiscountAmount;

  // ── The property, as it prints on the document ───────────────────────────
  final String? lodgeName;
  final String? lodgeAddress;
  final String? lodgePhone;
  final String? lodgeCity;
  final String? lodgeState;
  final String? gstin;
  final bool isGstRegistered;

  /// Null unless the property has both a logo and turned it on for printed
  /// documents — `/hotel-logos/<file>`, served without auth.
  final String? lodgeLogoUrl;

  const Invoice({
    required this.id,
    this.bookingId,
    this.bookingNumber,
    this.invoiceNumber,
    this.documentType,
    this.billingSide,
    this.kind,
    this.guestName,
    this.roomNumber,
    this.isDormitory = false,
    this.eventBookingId,
    this.eventTitle,
    this.eventType,
    this.venueName,
    this.eventStartAt,
    this.eventEndAt,
    this.bedLabel,
    this.tableLabel,
    this.checkInDate,
    this.checkOutDate,
    this.totalAmount = 0,
    this.advancePaid = 0,
    this.otaPrepaidAmount = 0,
    this.otaChannel,
    this.balanceCollected = 0,
    this.creditAmount = 0,
    this.creditPartyName,
    this.balancePaymentMethod,
    this.balanceReference,
    this.paymentLines = const [],
    this.status,
    this.voidReason,
    this.createdAt,
    this.guestPhone,
    this.guestAddress,
    this.categoryName,
    this.numGuests,
    this.childCount,
    this.bookingCreatedAt,
    this.actualCheckInAt,
    this.actualCheckOutAt,
    this.checkOutTime,
    this.checkinMode,
    this.roomCharges = const [],
    this.foodItems = const [],
    this.serviceItems = const [],
    this.nightsSubtotal = 0,
    this.roomSubtotal = 0,
    this.lateCheckoutCharge = 0,
    this.extraCharges = const [],
    this.roomTaxable = 0,
    this.foodTaxable = 0,
    this.serviceTaxable = 0,
    this.foodSubtotal = 0,
    this.serviceSubtotal = 0,
    this.barSubtotal = 0,
    this.barFoodSubtotal = 0,
    this.cgstAmount = 0,
    this.sgstAmount = 0,
    this.cgstRatePercent = 0,
    this.sgstRatePercent = 0,
    this.foodCgstAmount = 0,
    this.foodSgstAmount = 0,
    this.foodCgstRatePercent = 0,
    this.foodSgstRatePercent = 0,
    this.serviceCgstAmount = 0,
    this.serviceSgstAmount = 0,
    this.serviceCgstRatePercent = 0,
    this.serviceSgstRatePercent = 0,
    this.discountAmount = 0,
    this.foodDiscountAmount = 0,
    this.barDiscountAmount = 0,
    this.discountPercent = 0,
    this.discountReason,
    this.roundOff = 0,
    this.advanceReceiptNumbers,
    this.lodgeName,
    this.lodgeAddress,
    this.lodgePhone,
    this.lodgeCity,
    this.lodgeState,
    this.gstin,
    this.isGstRegistered = false,
    this.lodgeLogoUrl,
  });

  factory Invoice.fromJson(Map<String, dynamic> json) => Invoice(
    id: asInt(json['id']),
    bookingId: asIntOrNull(json['bookingId']),
    bookingNumber: asStringOrNull(json['bookingNumber']),
    invoiceNumber: asStringOrNull(json['invoiceNumber']),
    documentType: asStringOrNull(json['documentType']),
    billingSide: asStringOrNull(json['billingSide']),
    kind: asStringOrNull(json['kind']),
    guestName: asStringOrNull(json['guestName']),
    roomNumber: asStringOrNull(json['roomNumber']),
    isDormitory: asBool(json['isDormitory']),
    eventBookingId: asIntOrNull(json['eventBookingId']),
    eventTitle: asStringOrNull(json['eventTitle']),
    eventType: asStringOrNull(json['eventType']),
    venueName: asStringOrNull(json['venueName']),
    eventStartAt: asStringOrNull(json['eventStartAt']),
    eventEndAt: asStringOrNull(json['eventEndAt']),
    bedLabel: asStringOrNull(json['bedLabel']),
    tableLabel: asStringOrNull(json['tableLabel']),
    checkInDate: asStringOrNull(json['checkInDate']),
    checkOutDate: asStringOrNull(json['checkOutDate']),
    totalAmount: asNum(json['totalAmount']),
    advancePaid: asNum(json['advancePaid']),
    otaPrepaidAmount: asNum(json['otaPrepaidAmount']),
    otaChannel: asStringOrNull(json['otaChannel']),
    balanceCollected: asNum(json['balanceCollected']),
    creditAmount: asNum(json['creditAmount']),
    creditPartyName: asStringOrNull(json['creditPartyName']),
    balancePaymentMethod: asStringOrNull(json['balancePaymentMethod']),
    balanceReference: asStringOrNull(json['balanceReference']),
    paymentLines:
        (json['paymentLines'] as List?)
            ?.map((e) => PaymentLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    status: asStringOrNull(json['status']),
    voidReason: asStringOrNull(json['voidReason']),
    createdAt: asStringOrNull(json['createdAt']),
    guestPhone: asStringOrNull(json['guestPhone']),
    guestAddress: asStringOrNull(json['guestAddress']),
    categoryName: asStringOrNull(json['categoryName']),
    numGuests: asIntOrNull(json['numGuests']),
    childCount: asIntOrNull(json['childCount']),
    bookingCreatedAt: asStringOrNull(json['bookingCreatedAt']),
    actualCheckInAt: asStringOrNull(json['actualCheckInAt']),
    actualCheckOutAt: asStringOrNull(json['actualCheckOutAt']),
    checkOutTime: asStringOrNull(json['checkOutTime']),
    checkinMode: asStringOrNull(json['checkinMode']),
    roomCharges:
        (json['roomCharges'] as List?)
            ?.map((e) => BillLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    foodItems:
        (json['foodItems'] as List?)
            ?.map((e) => FoodItemLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    serviceItems:
        (json['serviceItems'] as List?)
            ?.map((e) => ServiceItemLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    nightsSubtotal: asNum(json['nightsSubtotal']),
    roomSubtotal: asNum(json['roomSubtotal']),
    lateCheckoutCharge: asNum(json['lateCheckoutCharge']),
    extraCharges: (json['extraCharges'] as List?)
            ?.map((e) => BillLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    roomTaxable: asNum(json['roomTaxable']),
    foodTaxable: asNum(json['foodTaxable']),
    serviceTaxable: asNum(json['serviceTaxable']),
    foodSubtotal: asNum(json['foodSubtotal']),
    serviceSubtotal: asNum(json['serviceSubtotal']),
    barSubtotal: asNum(json['barSubtotal']),
    barFoodSubtotal: asNum(json['barFoodSubtotal']),
    cgstAmount: asNum(json['cgstAmount']),
    sgstAmount: asNum(json['sgstAmount']),
    cgstRatePercent: asNum(json['cgstRatePercent']),
    sgstRatePercent: asNum(json['sgstRatePercent']),
    foodCgstAmount: asNum(json['foodCgstAmount']),
    foodSgstAmount: asNum(json['foodSgstAmount']),
    foodCgstRatePercent: asNum(json['foodCgstRatePercent']),
    foodSgstRatePercent: asNum(json['foodSgstRatePercent']),
    serviceCgstAmount: asNum(json['serviceCgstAmount']),
    serviceSgstAmount: asNum(json['serviceSgstAmount']),
    serviceCgstRatePercent: asNum(json['serviceCgstRatePercent']),
    serviceSgstRatePercent: asNum(json['serviceSgstRatePercent']),
    discountAmount: asNum(json['discountAmount']),
    foodDiscountAmount: asNum(json['foodDiscountAmount']),
    barDiscountAmount: asNum(json['barDiscountAmount']),
    discountPercent: asNum(json['discountPercent']),
    discountReason: asStringOrNull(json['discountReason']),
    roundOff: asNum(json['roundOff']),
    advanceReceiptNumbers: asStringOrNull(json['advanceReceiptNumbers']),
    lodgeName: asStringOrNull(json['lodgeName']),
    lodgeAddress: asStringOrNull(json['lodgeAddress']),
    lodgePhone: asStringOrNull(json['lodgePhone']),
    lodgeCity: asStringOrNull(json['lodgeCity']),
    lodgeState: asStringOrNull(json['lodgeState']),
    gstin: asStringOrNull(json['gstin']),
    isGstRegistered: asBool(json['isGstRegistered']),
    lodgeLogoUrl: asStringOrNull(json['lodgeLogoUrl']),
  );

  /// The nights the stay ran for, from its own dates.
  int get nights {
    final a = DateTime.tryParse(checkInDate ?? '');
    final b = DateTime.tryParse(checkOutDate ?? '');
    if (a == null || b == null) return 0;
    return b.difference(a).inDays;
  }

  /// The nightly rate, off the room's own line rather than divided out of a
  /// total — a stay with extras on it would otherwise print a "per day" that
  /// is not the rate anybody agreed.
  num? get perDay {
    if (nights <= 0 || roomCharges.isEmpty) return null;
    final base = roomCharges.first.amount;
    return (base / nights * 100).round() / 100;
  }

  /// Everything charged beyond the room's own rate: the extras, and any
  /// overstay. Named on the document rather than folded into the total.
  List<BillLine> get extras => [
    ...roomCharges.skip(1),
    if (lateCheckoutCharge > 0)
      BillLine(label: 'Late checkout', amount: lateCheckoutCharge),
    ...extraCharges,
  ];

  /// A bill written on a device with no network. It carries a number of the
  /// device's own (PRV-B-0001), not one from the gapless series — the real
  /// invoice is issued when the settlement reaches the server — so it is handed
  /// over marked PROVISIONAL and is not a tax invoice.
  bool get isProvisional =>
      (invoiceNumber?.startsWith('PRV-') ?? false) ||
      (invoiceNumber?.startsWith('OFF-') ?? false); // legacy prefix still on devices

  bool get isVoid => status == 'VOID';

  /// A function's bill — a venue hired for an event, not a room or a table.
  /// Mirrors the web's own `streamOf()` (Billing.jsx): an EVENT bill itself,
  /// or an ADVANCE receipt taken against a function's booking — both read as
  /// the same "event" stream there, not "room". [kind] is checked where the
  /// server sent one; the null-kind branch is the fallback for a cached
  /// object from before [kind] existed.
  bool get isEventBill =>
      kind == 'EVENT' ||
      (kind == 'ADVANCE' && eventBookingId != null) ||
      (kind == null && eventBookingId != null);

  /// A bill is a food bill when no stay and no function backs it — a table, a
  /// room with nobody checked in, or a takeaway. `roomNumber` only ever comes
  /// from a booking's own room (see getInvoice's join on `b.room_id`), so it
  /// is null on every food bill including a room-service tab — checked
  /// alongside `bookingId` rather than alone, since a payload that omits an
  /// absent `bookingId` key must not be mistaken for one that sent it null.
  /// Excludes an event bill, which also carries no `roomNumber`/`bookingId`
  /// of its own but is a different kind of bill entirely.
  bool get isFoodBill =>
      !isEventBill && bookingId == null && roomNumber == null;

  /// Rule 46(n) wants the place of supply named. For accommodation (and a
  /// venue hire) it is fixed at the location of the property (IGST Act
  /// §12(3)(b)) — a guest from anywhere is an intra-state supply here — so it
  /// is the lodge's own state, always. Null when the property never recorded
  /// one, same as the website's own `placeOfSupply`.
  ///
  /// The state code is the first two digits of the GSTIN rather than a
  /// lookup table: it is the same number by definition, and a table would be
  /// one more thing to get out of step with the registration.
  String? get placeOfSupply {
    final state = lodgeState;
    if (state == null || state.isEmpty) return null;
    final match = RegExp(r'^\d{2}').firstMatch(gstin ?? '');
    return match != null ? '$state (${match.group(0)})' : state;
  }

  /// How the balance was tendered, as one line or several.
  ///
  /// A bill paid part cash, part UPI reads as both. Documents issued before
  /// payment lines existed carry none, and fall back to the single method the
  /// invoice's own column holds — so every bill has one shape to render.
  List<PaymentLine> get tenders => paymentLines.isNotEmpty
      ? paymentLines
      : [
          if (balancePaymentMethod != null && balanceCollected > 0)
            PaymentLine(
              method: balancePaymentMethod!,
              amount: balanceCollected,
              reference: balanceReference,
            ),
        ];
}

/// What the provider said after POST /billing/invoices/{id}/share/whatsapp —
/// the bill went out (or didn't), and to which number.
///
/// The honest limit of this, worth keeping in mind wherever it's shown: the
/// provider accepting the message is not the guest reading it. This is
/// "handed to the provider", not "seen".
class WhatsAppShareResult {
  final String status;
  final String phone;
  final String? invoiceNumber;
  final String? sentAt;

  const WhatsAppShareResult({
    required this.status,
    required this.phone,
    this.invoiceNumber,
    this.sentAt,
  });

  factory WhatsAppShareResult.fromJson(Map<String, dynamic> json) =>
      WhatsAppShareResult(
        status: json['status']?.toString() ?? '',
        phone: json['phone']?.toString() ?? '',
        invoiceNumber: asStringOrNull(json['invoiceNumber']),
        sentAt: asStringOrNull(json['sentAt']),
      );
}

/// The label a document carries. Rule 50 names the taxable receipt; the rest
/// are plain acknowledgements.
const kDocumentLabels = <String, String>{
  'TAX_INVOICE': 'Tax invoice',
  'BILL_OF_SUPPLY': 'Bill of supply',
  'CASH_RECEIPT': 'Cash receipt',
  'RECEIPT_VOUCHER': 'Receipt voucher',
  'ADVANCE_RECEIPT': 'Advance receipt',
};

/// Paper for money taken before the bill exists — a deposit on a
/// reservation, or a top-up while the guest is in house. One booking can
/// hold several, one per handover.
class AdvanceReceipt {
  final int id;
  final String? receiptNumber;
  final String? documentType;
  final String? billingSide;
  final num amountReceived;
  final num cgstAmount;
  final num sgstAmount;
  final num cgstRatePercent;
  final num sgstRatePercent;
  final num stayTotal;

  final num roundOff;
  final num balanceDue;

  /// Unbilled services on the room bill, already counted in [balanceDue].
  final num servicesTotal;

  /// The priced lines the stay total is made of (room rent, extras) — empty
  /// for an event receipt or one from before the server sent them.
  final List<BillLine> roomCharges;
  final String? paymentMethod;
  final String? paymentReference;
  final List<PaymentLine> paymentLines;
  final String? status;
  final String? voidReason;
  final String? createdAt;

  // ── What the printed receipt names beyond the money ─────────────────────
  final String? guestName;
  final String? guestPhone;
  final String? guestAddress;
  final int? numGuests;

  /// Of [numGuests], how many are children — null when not recorded.
  final int? childCount;

  /// The stay's own number (SKR2610001); null on an event receipt.
  final String? bookingNumber;
  final String? roomNumber;
  final String? categoryName;
  final String? checkInDate;
  final String? checkOutDate;

  /// 'EVENT' or 'STAY' — which of the two this advance was taken against.
  final String? kind;
  final int? eventBookingId;
  final String? eventTitle;
  final String? venueName;

  // Same fields the printed bill reads (Invoice below), so the advance
  // receipt says just as plainly that this stay is a dormitory booking —
  // bedLabel null means a whole-room buyout, not "not a dormitory".
  final bool isDormitory;
  final String? bedLabel;

  // ── The property, as it prints on the document ───────────────────────────
  final String? gstin;
  final bool isGstRegistered;
  final String? lodgeName;
  final String? lodgePhone;
  final String? lodgeAddress;
  final String? lodgeNameMr;
  final String? lodgeAddressMr;
  final String? lodgeCity;
  final String? lodgeState;
  final String? lodgeLogoUrl;

  /// Whether the stay or function behind this receipt was later cancelled —
  /// the receipt itself stays ISSUED; [refundAmount] / [cancellationCharge]
  /// say how the cancellation settled (both null when not yet settled).
  final bool cancelled;
  final num? refundAmount;
  final num? cancellationCharge;

  const AdvanceReceipt({
    required this.id,
    this.receiptNumber,
    this.documentType,
    this.billingSide,
    this.amountReceived = 0,
    this.cgstAmount = 0,
    this.sgstAmount = 0,
    this.cgstRatePercent = 0,
    this.sgstRatePercent = 0,
    this.stayTotal = 0,
    this.roundOff = 0,
    this.balanceDue = 0,
    this.servicesTotal = 0,
    this.roomCharges = const [],
    this.paymentMethod,
    this.paymentReference,
    this.paymentLines = const [],
    this.status,
    this.voidReason,
    this.createdAt,
    this.guestName,
    this.guestPhone,
    this.guestAddress,
    this.numGuests,
    this.childCount,
    this.bookingNumber,
    this.roomNumber,
    this.categoryName,
    this.checkInDate,
    this.checkOutDate,
    this.kind,
    this.eventBookingId,
    this.eventTitle,
    this.venueName,
    this.isDormitory = false,
    this.bedLabel,
    this.gstin,
    this.isGstRegistered = false,
    this.lodgeName,
    this.lodgePhone,
    this.lodgeAddress,
    this.lodgeNameMr,
    this.lodgeAddressMr,
    this.lodgeCity,
    this.lodgeState,
    this.lodgeLogoUrl,
    this.cancelled = false,
    this.refundAmount,
    this.cancellationCharge,
  });

  factory AdvanceReceipt.fromJson(Map<String, dynamic> json) => AdvanceReceipt(
    id: asInt(json['id']),
    receiptNumber: asStringOrNull(json['receiptNumber']),
    documentType: asStringOrNull(json['documentType']),
    billingSide: asStringOrNull(json['billingSide']),
    amountReceived: asNum(json['amountReceived']),
    cgstAmount: asNum(json['cgstAmount']),
    sgstAmount: asNum(json['sgstAmount']),
    cgstRatePercent: asNum(json['cgstRatePercent']),
    sgstRatePercent: asNum(json['sgstRatePercent']),
    stayTotal: asNum(json['stayTotal']),
    roundOff: asNum(json['roundOff']),
    balanceDue: asNum(json['balanceDue']),
    servicesTotal: asNum(json['servicesTotal']),
    roomCharges:
        (json['roomCharges'] as List?)
            ?.map((e) => BillLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    paymentMethod: asStringOrNull(json['paymentMethod']),
    paymentReference: asStringOrNull(json['paymentReference']),
    paymentLines:
        (json['paymentLines'] as List?)
            ?.map((e) => PaymentLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    status: asStringOrNull(json['status']),
    voidReason: asStringOrNull(json['voidReason']),
    createdAt: asStringOrNull(json['createdAt']),
    guestName: asStringOrNull(json['guestName']),
    guestPhone: asStringOrNull(json['guestPhone']),
    guestAddress: asStringOrNull(json['guestAddress']),
    numGuests: asIntOrNull(json['numGuests']),
    childCount: asIntOrNull(json['childCount']),
    bookingNumber: asStringOrNull(json['bookingNumber']),
    roomNumber: asStringOrNull(json['roomNumber']),
    categoryName: asStringOrNull(json['categoryName']),
    checkInDate: asStringOrNull(json['checkInDate']),
    checkOutDate: asStringOrNull(json['checkOutDate']),
    kind: asStringOrNull(json['kind']),
    eventBookingId: asIntOrNull(json['eventBookingId']),
    eventTitle: asStringOrNull(json['eventTitle']),
    venueName: asStringOrNull(json['venueName']),
    isDormitory: asBool(json['isDormitory']),
    bedLabel: asStringOrNull(json['bedLabel']),
    gstin: asStringOrNull(json['gstin']),
    isGstRegistered: asBool(json['isGstRegistered']),
    lodgeName: asStringOrNull(json['lodgeName']),
    lodgePhone: asStringOrNull(json['lodgePhone']),
    lodgeAddress: asStringOrNull(json['lodgeAddress']),
    lodgeNameMr: asStringOrNull(json['lodgeNameMr']),
    lodgeAddressMr: asStringOrNull(json['lodgeAddressMr']),
    lodgeCity: asStringOrNull(json['lodgeCity']),
    lodgeState: asStringOrNull(json['lodgeState']),
    lodgeLogoUrl: asStringOrNull(json['lodgeLogoUrl']),
    cancelled: asBool(json['cancelled']),
    refundAmount: json['refundAmount'] == null ? null : asNum(json['refundAmount']),
    cancellationCharge: json['cancellationCharge'] == null
        ? null
        : asNum(json['cancellationCharge']),
  );

  /// What a cancelled subject's advance settled to — same wording as the
  /// web's advanceSettlementLabel().
  String get settlementLabel {
    if ((cancellationCharge ?? 0) > 0) return '${_rupees(cancellationCharge!)} kept';
    if ((refundAmount ?? 0) > 0) return '${_rupees(refundAmount!)} refunded';
    return 'not settled';
  }

  static String _rupees(num n) => '₹${n.toStringAsFixed(n % 1 == 0 ? 0 : 2)}';

  /// A function's advance — checked off [kind] where the server sent one;
  /// [eventBookingId] is the fallback for a cached object from before [kind]
  /// existed.
  bool get isEventReceipt =>
      kind == 'EVENT' || (kind == null && eventBookingId != null);

  bool get isVoid => status == 'VOID';

  /// Whether this advance already covers the whole stay — read off the
  /// figures rather than a flag, the same way the printed document decides
  /// which closing line to print.
  bool get paidInFull => balanceDue <= 0.005;

  /// Every way this arrived, as a list — a receipt taken before split
  /// payments existed, or paid a single way, still reads as one line built
  /// from its own scalar columns, so there is one rendering path rather than
  /// two.
  List<PaymentLine> get tenders => paymentLines.isNotEmpty
      ? paymentLines
      : [
          if (paymentMethod != null)
            PaymentLine(
              method: paymentMethod!,
              amount: amountReceived,
              reference: paymentReference,
            ),
        ];
}

/// One row the Bills list shows — an issued invoice or an advance receipt.
/// Mirrors the web's own `asDocument()` (Billing.jsx), which restates a
/// receipt onto the invoice shape so the list, its search and its columns
/// speak one document shape rather than two — done here as a thin wrapper
/// instead, so each side keeps its own real id and still opens its own
/// screen ([InvoicePreviewScreen] vs [AdvanceReceiptScreen]).
class BillDocument {
  final Invoice? invoice;
  final AdvanceReceipt? receipt;

  const BillDocument.ofInvoice(Invoice this.invoice) : receipt = null;
  const BillDocument.ofReceipt(AdvanceReceipt this.receipt) : invoice = null;

  bool get isReceipt => receipt != null;

  /// 'STAY', 'EVENT' or 'FOOD' off an invoice; 'ADVANCE' for a receipt — the
  /// same tag billSource()/streamOf() on the web key off.
  String? get kind => isReceipt ? 'ADVANCE' : invoice!.kind;

  String? get bookingNumber =>
      isReceipt ? receipt!.bookingNumber : invoice!.bookingNumber;
  String? get invoiceNumber =>
      isReceipt ? receipt!.receiptNumber : invoice!.invoiceNumber;
  String? get documentType =>
      isReceipt ? receipt!.documentType : invoice!.documentType;
  String? get guestName => isReceipt ? receipt!.guestName : invoice!.guestName;
  String? get roomNumber => isReceipt ? receipt!.roomNumber : invoice!.roomNumber;
  String? get tableLabel => isReceipt ? null : invoice!.tableLabel;
  String? get venueName => isReceipt ? receipt!.venueName : invoice!.venueName;
  bool get isDormitory => isReceipt ? receipt!.isDormitory : invoice!.isDormitory;
  num get foodSubtotal => isReceipt ? 0 : invoice!.foodSubtotal;
  String? get createdAt => isReceipt ? receipt!.createdAt : invoice!.createdAt;
  bool get isVoid => isReceipt ? receipt!.isVoid : invoice!.isVoid;

  /// What the list column means on every row: money actually taken — the
  /// advance itself for a receipt, the bill's own total otherwise.
  num get totalAmount => isReceipt ? receipt!.amountReceived : invoice!.totalAmount;

  /// What the stay/function still owes after this document — only ever
  /// non-zero for a receipt; an issued invoice is itself the document that
  /// settles the balance, so it never carries one of its own.
  num get dueAfter => isReceipt ? receipt!.balanceDue : 0;

  /// An advance whose stay/function was later cancelled — web's `inv.cancelled`.
  bool get isCancelledAdvance => isReceipt && receipt!.cancelled;
  String get settlementLabel => isReceipt ? receipt!.settlementLabel : '';

  /// Same split [BillingScreen] and [EventBillingScreen] key their own
  /// stream off of — an EVENT invoice, or a receipt taken against a
  /// function's booking.
  bool get isEventBill => isReceipt ? receipt!.isEventReceipt : invoice!.isEventBill;

  /// A guest-laundry invoice is a SERVICE bill whose lines all trace back to
  /// a laundry order — it already has its own history under Housekeeping ->
  /// Guest laundry, so the Bills list would just be showing it twice.
  bool get isLaundryInvoice =>
      !isReceipt &&
      kind == 'SERVICE' &&
      invoice!.serviceItems.any((item) => item.laundryOrderId != null);
}

/// One document series' numbering — GET/PATCH /billing/series, the same
/// shape BillNumberingPanel.jsx reads: where the next bill or advance
/// receipt continues from, and the floor below which a number has already
/// been printed.
class BillSeries {
  final String series;
  final int nextNumber;
  final String prefix;
  final String nextDocumentNumber;
  final int highestIssued;
  final int issuedCount;
  final int minimumAllowed;

  const BillSeries({
    required this.series,
    required this.nextNumber,
    this.prefix = '',
    required this.nextDocumentNumber,
    this.highestIssued = 0,
    this.issuedCount = 0,
    this.minimumAllowed = 1,
  });

  factory BillSeries.fromJson(Map<String, dynamic> json) => BillSeries(
    series: json['series']?.toString() ?? '',
    nextNumber: asInt(json['nextNumber']),
    prefix: json['prefix']?.toString() ?? '',
    nextDocumentNumber: json['nextDocumentNumber']?.toString() ?? '',
    highestIssued: asIntOrNull(json['highestIssued']) ?? 0,
    issuedCount: asIntOrNull(json['issuedCount']) ?? 0,
    minimumAllowed: asIntOrNull(json['minimumAllowed']) ?? 1,
  );
}
