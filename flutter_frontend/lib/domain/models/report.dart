import 'json.dart';
import 'sales_by_stream.dart';

export 'sales_by_stream.dart';

/// One payment method's slice of a totals figure — "Cash 2,000", "UPI 3,000".
class TenderLine {
  final String method;
  final num amount;

  const TenderLine({required this.method, required this.amount});

  factory TenderLine.fromJson(Map<String, dynamic> json) => TenderLine(
    method: json['method']?.toString() ?? '',
    amount: asNum(json['amount']),
  );
}

/// One room of a booking with its own dates — a multi-room booking need not
/// have every room on the same nights.
class ReportBookingRoom {
  final String? roomNumber;
  final String checkInDate;
  final String checkOutDate;

  const ReportBookingRoom({
    this.roomNumber,
    required this.checkInDate,
    required this.checkOutDate,
  });

  factory ReportBookingRoom.fromJson(Map<String, dynamic> json) => ReportBookingRoom(
    roomNumber: asStringOrNull(json['roomNumber']),
    checkInDate: json['checkInDate']?.toString() ?? '',
    checkOutDate: json['checkOutDate']?.toString() ?? '',
  );
}

/// One row of the booking register — GET /reports/bookings.
class ReportBooking {
  final List<ReportBookingRoom> rooms;
  final int id;
  final String? guestName;
  final String? guestPhone;
  final String? roomNumber;
  final String? categoryName;
  final String checkInDate;
  final String checkOutDate;
  final int nights;
  final String status;
  final String? actualCheckInAt;
  final String? actualCheckOutAt;
  final num totalPrice;
  final num advanceAmount;
  final List<TenderLine> advanceTenders;
  // Receipt number(s) the advance was issued under, comma-joined when more
  // than one receipt was issued against the same booking. Null until billed
  // the same way a stay carries no advance receipt at all.
  final String? advanceReceiptNo;
  final String? invoiceNumber;
  final String? documentType;
  final num? discountAmount;
  final num? taxableValue;
  final num? cgstAmount;
  final num? sgstAmount;
  final num? roundOff;
  final num? billedAmount;
  final num? balanceCollected;
  final List<TenderLine> balanceTenders;

  // Added for the PDF register/Excel parity with bookingReportFile.js — the
  // bill's own figures the server already sends but the app previously
  // dropped. Null on an unbilled stay, same as the fields above.
  final int? numGuests;
  final String? invoiceDate;
  final num? grossAmount;
  final num? netAmount;
  final num? roomTaxable;
  final num? foodTaxable;
  final num? roomCgst;
  final num? roomSgst;
  final num? foodCgst;
  final num? foodSgst;
  final num? totalTax;
  // What the bill deducted as advance when it was issued — the figure
  // buildBookingReportPdf sums over non-cancelled billed rows to derive
  // summary.bills.advanceDeducted, which the server does not send by name.
  final num? advancePaid;
  // The part of it that paid restaurant or bar on the same stay bill.
  final num advanceToOtherSections;
  final num? balanceDue;
  final num? creditAmount; // this stay's room share put on credit
  final int roomNights; // nights across every room of the booking

  // How a cancellation settled the advance: refunded to the guest, and kept
  // as the cancellation charge. Null on live stays, and on cancellations
  // that never settled the money. Mirrors cancelReason/refundAmount/
  // cancellationCharge in bookingReportFile.js.
  final String? cancelReason;
  final num? refundAmount;
  final num? cancellationCharge;

  const ReportBooking({
    this.rooms = const [],
    required this.id,
    this.guestName,
    this.guestPhone,
    this.roomNumber,
    this.categoryName,
    required this.checkInDate,
    required this.checkOutDate,
    this.nights = 0,
    required this.status,
    this.actualCheckInAt,
    this.actualCheckOutAt,
    this.totalPrice = 0,
    this.advanceAmount = 0,
    this.advanceTenders = const [],
    this.advanceReceiptNo,
    this.invoiceNumber,
    this.documentType,
    this.discountAmount,
    this.taxableValue,
    this.cgstAmount,
    this.sgstAmount,
    this.roundOff,
    this.billedAmount,
    this.balanceCollected,
    this.balanceTenders = const [],
    this.numGuests,
    this.invoiceDate,
    this.grossAmount,
    this.netAmount,
    this.roomTaxable,
    this.foodTaxable,
    this.roomCgst,
    this.roomSgst,
    this.foodCgst,
    this.foodSgst,
    this.totalTax,
    this.advancePaid,
    this.advanceToOtherSections = 0,
    this.balanceDue,
    this.creditAmount,
    this.roomNights = 0,
    this.cancelReason,
    this.refundAmount,
    this.cancellationCharge,
  });

  factory ReportBooking.fromJson(Map<String, dynamic> json) => ReportBooking(
    rooms:
        (json['rooms'] as List?)
            ?.map((e) => ReportBookingRoom.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    id: asInt(json['id']),
    guestName: asStringOrNull(json['guestName']),
    guestPhone: asStringOrNull(json['guestPhone']),
    roomNumber: asStringOrNull(json['roomNumber']),
    categoryName: asStringOrNull(json['categoryName']),
    checkInDate: json['checkInDate']?.toString() ?? '',
    checkOutDate: json['checkOutDate']?.toString() ?? '',
    nights: asInt(json['nights']),
    status: json['status']?.toString() ?? '',
    actualCheckInAt: asStringOrNull(json['actualCheckInAt']),
    actualCheckOutAt: asStringOrNull(json['actualCheckOutAt']),
    totalPrice: asNum(json['totalPrice']),
    advanceAmount: asNum(json['advanceAmount']),
    advanceTenders:
        (json['advanceTenders'] as List?)
            ?.map((e) => TenderLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    advanceReceiptNo: asStringOrNull(json['advanceReceiptNo']),
    invoiceNumber: asStringOrNull(json['invoiceNumber']),
    documentType: asStringOrNull(json['documentType']),
    discountAmount: asNumOrNull(json['discountAmount']),
    taxableValue: asNumOrNull(json['taxableValue']),
    cgstAmount: asNumOrNull(json['cgstAmount']),
    sgstAmount: asNumOrNull(json['sgstAmount']),
    roundOff: asNumOrNull(json['roundOff']),
    billedAmount: asNumOrNull(json['billedAmount']),
    balanceCollected: asNumOrNull(json['balanceCollected']),
    balanceTenders:
        (json['balanceTenders'] as List?)
            ?.map((e) => TenderLine.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    numGuests: json['numGuests'] == null ? null : asInt(json['numGuests']),
    invoiceDate: asStringOrNull(json['invoiceDate']),
    grossAmount: asNumOrNull(json['grossAmount']),
    netAmount: asNumOrNull(json['netAmount']),
    roomTaxable: asNumOrNull(json['roomTaxable']),
    foodTaxable: asNumOrNull(json['foodTaxable']),
    roomCgst: asNumOrNull(json['roomCgst']),
    roomSgst: asNumOrNull(json['roomSgst']),
    foodCgst: asNumOrNull(json['foodCgst']),
    foodSgst: asNumOrNull(json['foodSgst']),
    totalTax: asNumOrNull(json['totalTax']),
    advancePaid: asNumOrNull(json['advancePaid']),
    advanceToOtherSections: asNum(json['advanceToOtherSections']),
    balanceDue: asNumOrNull(json['balanceDue']),
    creditAmount: asNumOrNull(json['creditAmount']),
    roomNights: asInt(json['roomNights']),
    cancelReason: asStringOrNull(json['cancelReason']),
    refundAmount: asNumOrNull(json['refundAmount']),
    cancellationCharge: asNumOrNull(json['cancellationCharge']),
  );

  bool get isBilled => billedAmount != null;
}

/// A money-and-count triple by tender or by which stay it was for — the
/// shape of both summary.byPaymentMode and collections.byStayPeriod entries.
class ReportMoneySplit {
  final num advance;
  final num balance;
  final num refund;
  final num total;
  final int count;

  const ReportMoneySplit({
    this.advance = 0,
    this.balance = 0,
    this.refund = 0,
    this.total = 0,
    this.count = 0,
  });

  factory ReportMoneySplit.fromJson(Map<String, dynamic> json) => ReportMoneySplit(
    advance: asNum(json['advance']),
    balance: asNum(json['balance']),
    refund: asNum(json['refund']),
    total: asNum(json['total']),
    count: asInt(json['count']),
  );
}

/// Money actually taken in the period, cash basis — summary.collections.
/// Dated by when each payment moved, not by check-in date, so it does not
/// reconcile with the register on screen and is not meant to.
class ReportCollections {
  final num advanceCollected;
  final int advanceCount;

  /// Advance by what became of the booking: upcoming (not arrived), confirmed
  /// (checked in / out) or cancelled. Only the first is not yet earned.
  final num advanceUpcoming;
  final num advanceConfirmed;
  final num advanceCancelled;
  final num balanceCollected;
  final int balanceCount;
  final num cancellationChargesKept;
  final int cancellationChargeCount;
  final num totalCollected;
  final Map<String, ReportMoneySplit> byPaymentMode;
  final Map<String, ReportMoneySplit> byStayPeriod;

  const ReportCollections({
    this.advanceCollected = 0,
    this.advanceCount = 0,
    this.advanceUpcoming = 0,
    this.advanceConfirmed = 0,
    this.advanceCancelled = 0,
    this.balanceCollected = 0,
    this.balanceCount = 0,
    this.cancellationChargesKept = 0,
    this.cancellationChargeCount = 0,
    this.totalCollected = 0,
    this.byPaymentMode = const {},
    this.byStayPeriod = const {},
  });

  factory ReportCollections.fromJson(Map<String, dynamic> json) {
    final byModeJson = json['byPaymentMode'] as Map<String, dynamic>? ?? {};
    final byStayJson = json['byStayPeriod'] as Map<String, dynamic>? ?? {};
    final byStatusJson = json['advanceByStatus'] as Map<String, dynamic>? ?? {};
    return ReportCollections(
      advanceCollected: asNum(json['advanceCollected']),
      advanceCount: asInt(json['advanceCount']),
      advanceUpcoming: asNum(byStatusJson['upcoming']),
      advanceConfirmed: asNum(byStatusJson['confirmed']),
      advanceCancelled: asNum(byStatusJson['cancelled']),
      balanceCollected: asNum(json['balanceCollected']),
      balanceCount: asInt(json['balanceCount']),
      cancellationChargesKept: asNum(json['cancellationChargesKept']),
      cancellationChargeCount: asInt(json['cancellationChargeCount']),
      totalCollected: asNum(json['totalCollected']),
      byPaymentMode: byModeJson.map(
        (k, v) => MapEntry(k, ReportMoneySplit.fromJson(v as Map<String, dynamic>)),
      ),
      byStayPeriod: byStayJson.map(
        (k, v) => MapEntry(k, ReportMoneySplit.fromJson(v as Map<String, dynamic>)),
      ),
    );
  }
}

/// What cancelled bookings would have added, kept aside rather than folded
/// into the live totals — summary.cancelled.
class ReportCancelledTotals {
  final int count;
  final num bookedValue;
  final num advanceHeld;
  final num refunded;
  final num chargesKept;

  const ReportCancelledTotals({
    this.count = 0,
    this.bookedValue = 0,
    this.advanceHeld = 0,
    this.refunded = 0,
    this.chargesKept = 0,
  });

  factory ReportCancelledTotals.fromJson(Map<String, dynamic> json) => ReportCancelledTotals(
    count: asInt(json['count']),
    bookedValue: asNum(json['bookedValue']),
    advanceHeld: asNum(json['advanceHeld']),
    refunded: asNum(json['refunded']),
    chargesKept: asNum(json['chargesKept']),
  );
}

/// The bill-level totals a set of issued bills foots to — summary.bills and
/// each entry of summary.byDocumentType share this shape.
class ReportBillTotals {
  final int count;
  final num grossAmount;
  final num discountAmount;
  final num netAmount;
  final num roomTaxable;
  final num foodTaxable;
  final num serviceTaxable;
  final num serviceCgst;
  final num serviceSgst;
  final num taxableValue;
  final num roomCgst;
  final num roomSgst;
  final num foodCgst;
  final num foodSgst;
  final num cgstAmount;
  final num sgstAmount;
  final num totalTax;
  final num roundOff;
  final num totalAmount;
  // Not sent by the server under this name — derived client-side the same
  // way bookingReportFile.js's withDerived() does, as the sum of advancePaid
  // over billed, non-cancelled rows. Zero until that derivation runs.
  final num advanceDeducted;

  const ReportBillTotals({
    this.count = 0,
    this.grossAmount = 0,
    this.discountAmount = 0,
    this.netAmount = 0,
    this.roomTaxable = 0,
    this.foodTaxable = 0,
    this.serviceTaxable = 0,
    this.serviceCgst = 0,
    this.serviceSgst = 0,
    this.taxableValue = 0,
    this.roomCgst = 0,
    this.roomSgst = 0,
    this.foodCgst = 0,
    this.foodSgst = 0,
    this.cgstAmount = 0,
    this.sgstAmount = 0,
    this.totalTax = 0,
    this.roundOff = 0,
    this.totalAmount = 0,
    this.advanceDeducted = 0,
  });

  factory ReportBillTotals.fromJson(Map<String, dynamic> json) => ReportBillTotals(
    count: asInt(json['count']),
    grossAmount: asNum(json['grossAmount']),
    discountAmount: asNum(json['discountAmount']),
    netAmount: asNum(json['netAmount']),
    roomTaxable: asNum(json['roomTaxable']),
    foodTaxable: asNum(json['foodTaxable']),
    serviceTaxable: asNum(json['serviceTaxable']),
    serviceCgst: asNum(json['serviceCgst']),
    serviceSgst: asNum(json['serviceSgst']),
    taxableValue: asNum(json['taxableValue']),
    roomCgst: asNum(json['roomCgst']),
    roomSgst: asNum(json['roomSgst']),
    foodCgst: asNum(json['foodCgst']),
    foodSgst: asNum(json['foodSgst']),
    cgstAmount: asNum(json['cgstAmount']),
    sgstAmount: asNum(json['sgstAmount']),
    totalTax: asNum(json['totalTax']),
    roundOff: asNum(json['roundOff']),
    totalAmount: asNum(json['totalAmount']),
  );

  ReportBillTotals withAdvanceDeducted(num value) => ReportBillTotals(
    count: count,
    grossAmount: grossAmount,
    discountAmount: discountAmount,
    netAmount: netAmount,
    roomTaxable: roomTaxable,
    foodTaxable: foodTaxable,
    serviceTaxable: serviceTaxable,
    serviceCgst: serviceCgst,
    serviceSgst: serviceSgst,
    taxableValue: taxableValue,
    roomCgst: roomCgst,
    roomSgst: roomSgst,
    foodCgst: foodCgst,
    foodSgst: foodSgst,
    cgstAmount: cgstAmount,
    sgstAmount: sgstAmount,
    totalTax: totalTax,
    roundOff: roundOff,
    totalAmount: totalAmount,
    advanceDeducted: value,
  );
}

/// The register's own summary block, over the same period as its rows.
class BookingsReportSummary {
  final int totalBookings;
  final int activeBookings;
  final int roomNights;
  final num bookedValue;
  final int unbilledCount;
  final num unbilledValue;
  final num billedAmount;
  final num foodBilledAmount;
  final int billedCount;
  final num stayAdvance;
  final num stayBalance;
  final num stayBalanceDue;
  final num cancellationChargesKept;
  final num advanceCollected;
  final num balanceCollected;
  final num totalCollected;

  /// Cash received for rooms in the period: collected at billing plus earlier credit paid now.
  final num totalCashReceived;

  /// Fees paid at cancellation, money returned to guests, and room credit on these stays' bills.
  final num cancellationChargesCollected;
  final num refundsPaid;
  final num stayCreditGiven;

  /// Billed on credit (not cash) and credit paid back in the period, room side.
  final num creditGiven;
  final num creditRecovered;
  final num stayCreditOutstanding;
  final Map<String, int> byStatus;
  final Map<String, ReportMoneySplit> byPaymentMode;
  final Map<String, ReportBillTotals> byDocumentType;
  final ReportCollections collections;
  final ReportCancelledTotals cancelled;
  final ReportBillTotals bills;

  const BookingsReportSummary({
    this.totalBookings = 0,
    this.activeBookings = 0,
    this.roomNights = 0,
    this.bookedValue = 0,
    this.unbilledCount = 0,
    this.unbilledValue = 0,
    this.billedAmount = 0,
    this.foodBilledAmount = 0,
    this.billedCount = 0,
    this.stayAdvance = 0,
    this.stayBalance = 0,
    this.stayBalanceDue = 0,
    this.cancellationChargesKept = 0,
    this.advanceCollected = 0,
    this.balanceCollected = 0,
    this.totalCollected = 0,
    this.totalCashReceived = 0,
    this.cancellationChargesCollected = 0,
    this.refundsPaid = 0,
    this.stayCreditGiven = 0,
    this.creditGiven = 0,
    this.creditRecovered = 0,
    this.stayCreditOutstanding = 0,
    this.byStatus = const {},
    this.byPaymentMode = const {},
    this.byDocumentType = const {},
    this.collections = const ReportCollections(),
    this.cancelled = const ReportCancelledTotals(),
    this.bills = const ReportBillTotals(),
  });

  factory BookingsReportSummary.fromJson(Map<String, dynamic> json) {
    final byStatusJson = json['byStatus'] as Map<String, dynamic>? ?? {};
    final byModeJson = json['byPaymentMode'] as Map<String, dynamic>? ?? {};
    final byDocJson = json['byDocumentType'] as Map<String, dynamic>? ?? {};
    return BookingsReportSummary(
      totalBookings: asInt(json['totalBookings']),
      activeBookings: asInt(json['activeBookings']),
      roomNights: asInt(json['roomNights']),
      bookedValue: asNum(json['bookedValue']),
      unbilledCount: asInt(json['unbilledCount']),
      unbilledValue: asNum(json['unbilledValue']),
      billedAmount: asNum(json['billedAmount']),
      foodBilledAmount: asNum(json['foodBilledAmount']),
      billedCount: asInt(json['billedCount']),
      stayAdvance: asNum(json['stayAdvance']),
      stayBalance: asNum(json['stayBalance']),
      stayBalanceDue: asNum(json['stayBalanceDue']),
      cancellationChargesKept: asNum(json['cancellationChargesKept']),
      advanceCollected: asNum(json['advanceCollected']),
      balanceCollected: asNum(json['balanceCollected']),
      totalCollected: asNum(json['totalCollected']),
      cancellationChargesCollected: asNum(json['cancellationChargesCollected']),
      refundsPaid: asNum(json['refundsPaid']),
      stayCreditGiven: asNum(json['stayCreditGiven']),
      totalCashReceived: json['totalCashReceived'] == null ? asNum(json['totalCollected']) : asNum(json['totalCashReceived']),
      creditGiven: asNum(json['creditGiven']),
      creditRecovered: asNum(json['creditRecovered']),
      stayCreditOutstanding: asNum(json['stayCreditOutstanding']),
      byStatus: byStatusJson.map((k, v) => MapEntry(k, asInt(v))),
      byPaymentMode: byModeJson.map(
        (k, v) => MapEntry(k, ReportMoneySplit.fromJson(v as Map<String, dynamic>)),
      ),
      byDocumentType: byDocJson.map(
        (k, v) => MapEntry(k, ReportBillTotals.fromJson(v as Map<String, dynamic>)),
      ),
      collections: ReportCollections.fromJson(
        json['collections'] as Map<String, dynamic>? ?? const {},
      ),
      cancelled: ReportCancelledTotals.fromJson(
        json['cancelled'] as Map<String, dynamic>? ?? const {},
      ),
      bills: ReportBillTotals.fromJson(json['bills'] as Map<String, dynamic>? ?? const {}),
    );
  }

  int statusCount(String status) => byStatus[status] ?? 0;
}

/// GET /reports/bookings.
class BookingsReport {
  final String fromDate;
  final String toDate;
  final String billingSide;
  final String? generatedAt;
  final String lodgeName;
  final bool servesFood;
  final String? gstin;
  final BookingsReportSummary summary;
  final List<ReportBooking> bookings;

  const BookingsReport({
    required this.fromDate,
    required this.toDate,
    this.billingSide = 'ALL',
    this.generatedAt,
    this.lodgeName = '',
    this.servesFood = false,
    this.gstin,
    required this.summary,
    this.bookings = const [],
  });

  factory BookingsReport.fromJson(Map<String, dynamic> json) => BookingsReport(
    fromDate: json['fromDate']?.toString() ?? '',
    toDate: json['toDate']?.toString() ?? '',
    billingSide: json['billingSide']?.toString() ?? 'ALL',
    generatedAt: asStringOrNull(json['generatedAt']),
    lodgeName: json['lodgeName']?.toString() ?? '',
    servesFood: asBool(json['servesFood']),
    gstin: asStringOrNull(json['gstin']),
    summary: BookingsReportSummary.fromJson(
      json['summary'] as Map<String, dynamic>? ?? const {},
    ),
    bookings:
        (json['bookings'] as List?)
            ?.map((e) => ReportBooking.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
  );
}

/// One day's occupancy — a row of the occupancy report.
class OccupancyDay {
  final String date;
  final int occupiedRooms;
  final int totalRooms;
  final num occupancyPercent;

  const OccupancyDay({
    required this.date,
    this.occupiedRooms = 0,
    this.totalRooms = 0,
    this.occupancyPercent = 0,
  });

  factory OccupancyDay.fromJson(Map<String, dynamic> json) => OccupancyDay(
    date: json['date']?.toString() ?? '',
    occupiedRooms: asInt(json['occupiedRooms']),
    totalRooms: asInt(json['totalRooms']),
    occupancyPercent: asNum(json['occupancyPercent']),
  );
}

/// GET /reports/occupancy.
class OccupancyReport {
  final String fromDate;
  final String toDate;
  final int totalRooms;
  final List<OccupancyDay> days;
  final int occupiedRoomNights;
  final int totalRoomNights;
  final num occupancyPercent;

  const OccupancyReport({
    required this.fromDate,
    required this.toDate,
    this.totalRooms = 0,
    this.days = const [],
    this.occupiedRoomNights = 0,
    this.totalRoomNights = 0,
    this.occupancyPercent = 0,
  });

  factory OccupancyReport.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'] as Map<String, dynamic>? ?? const {};
    return OccupancyReport(
      fromDate: json['fromDate']?.toString() ?? '',
      toDate: json['toDate']?.toString() ?? '',
      totalRooms: asInt(json['totalRooms']),
      days:
          (json['days'] as List?)
              ?.map((e) => OccupancyDay.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      occupiedRoomNights: asInt(summary['occupiedRoomNights']),
      totalRoomNights: asInt(summary['totalRoomNights']),
      occupancyPercent: asNum(summary['occupancyPercent']),
    );
  }
}

/// One room category's occupancy over the period — a row of
/// [RoomsAnalytics.occupancyByCategory].
class CategoryOccupancy {
  final String categoryName;
  final int occupiedNights;
  final int availableNights;
  final num occupancyPercent;

  const CategoryOccupancy({
    required this.categoryName,
    this.occupiedNights = 0,
    this.availableNights = 0,
    this.occupancyPercent = 0,
  });

  factory CategoryOccupancy.fromJson(Map<String, dynamic> json) => CategoryOccupancy(
    categoryName: json['categoryName']?.toString() ?? '',
    occupiedNights: asInt(json['occupiedNights']),
    availableNights: asInt(json['availableNights']),
    occupancyPercent: asNum(json['occupancyPercent']),
  );
}

/// One venue's booking count over the period — a row of
/// [AnalyticsOverview.venueUtilization].
class VenueUtilization {
  final String venueName;
  final int eventCount;

  const VenueUtilization({required this.venueName, this.eventCount = 0});

  factory VenueUtilization.fromJson(Map<String, dynamic> json) => VenueUtilization(
    venueName: json['venueName']?.toString() ?? '',
    eventCount: asInt(json['eventCount']),
  );
}

/// One hour's order count over the period — a row of
/// [AnalyticsOverview.ordersByHour].
class OrdersByHour {
  final int hour;
  final int orderCount;

  const OrdersByHour({required this.hour, this.orderCount = 0});

  factory OrdersByHour.fromJson(Map<String, dynamic> json) => OrdersByHour(
    hour: asInt(json['hour']),
    orderCount: asInt(json['orderCount']),
  );
}

/// One menu item's sales over the period — a row of
/// [AnalyticsOverview.topFoodItems].
class TopFoodItem {
  final String itemName;
  final num quantity;
  final num revenue;

  const TopFoodItem({required this.itemName, this.quantity = 0, this.revenue = 0});

  factory TopFoodItem.fromJson(Map<String, dynamic> json) => TopFoodItem(
    itemName: json['itemName']?.toString() ?? '',
    quantity: asNum(json['quantity']),
    revenue: asNum(json['revenue']),
  );
}

/// One day's billed revenue — a row of [AnalyticsOverview.dailyTrend] and
/// [AnalyticsPriorPeriod.dailyTrend].
class DailyRevenuePoint {
  final String date;
  final num totalRevenue;

  const DailyRevenuePoint({required this.date, this.totalRevenue = 0});

  factory DailyRevenuePoint.fromJson(Map<String, dynamic> json) => DailyRevenuePoint(
    date: json['date']?.toString() ?? '',
    totalRevenue: asNum(json['totalRevenue']),
  );
}

/// The comparison window the daily trend is measured against —
/// [AnalyticsOverview.priorPeriod].
class AnalyticsPriorPeriod {
  final String fromDate;
  final String toDate;
  final List<DailyRevenuePoint> dailyTrend;

  const AnalyticsPriorPeriod({this.fromDate = '', this.toDate = '', this.dailyTrend = const []});

  factory AnalyticsPriorPeriod.fromJson(Map<String, dynamic> json) => AnalyticsPriorPeriod(
    fromDate: json['fromDate']?.toString() ?? '',
    toDate: json['toDate']?.toString() ?? '',
    dailyTrend:
        (json['dailyTrend'] as List?)
            ?.map((e) => DailyRevenuePoint.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
  );
}

/// One room category's billed revenue — a row of
/// [AnalyticsOverview.revenueByRoomCategory].
class RevenueByCategory {
  final String categoryName;
  final num revenue;

  const RevenueByCategory({required this.categoryName, this.revenue = 0});

  factory RevenueByCategory.fromJson(Map<String, dynamic> json) => RevenueByCategory(
    categoryName: json['categoryName']?.toString() ?? '',
    revenue: asNum(json['revenue']),
  );
}

/// One function type's billed revenue — a row of
/// [AnalyticsOverview.revenueByFunctionType].
class RevenueByFunctionType {
  final String eventType;
  final num revenue;

  const RevenueByFunctionType({required this.eventType, this.revenue = 0});

  factory RevenueByFunctionType.fromJson(Map<String, dynamic> json) => RevenueByFunctionType(
    eventType: json['eventType']?.toString() ?? '',
    revenue: asNum(json['revenue']),
  );
}

/// One payment method's slice of the period's collections — a row of
/// [AnalyticsOverview.paymentMix].
class PaymentMixEntry {
  final String method;
  final num amount;

  const PaymentMixEntry({required this.method, this.amount = 0});

  factory PaymentMixEntry.fromJson(Map<String, dynamic> json) => PaymentMixEntry(
    method: json['method']?.toString() ?? '',
    amount: asNum(json['amount']),
  );
}

/// One guest's spend over the period — a row of
/// [AnalyticsOverview.topGuests].
class TopGuest {
  final String? guestName;
  final String? guestPhone;
  final num totalSpend;
  final int bookingCount;

  const TopGuest({this.guestName, this.guestPhone, this.totalSpend = 0, this.bookingCount = 0});

  factory TopGuest.fromJson(Map<String, dynamic> json) => TopGuest(
    guestName: asStringOrNull(json['guestName']),
    guestPhone: asStringOrNull(json['guestPhone']),
    totalSpend: asNum(json['totalSpend']),
    bookingCount: asInt(json['bookingCount']),
  );
}

/// GET /reports/analytics-overview — the cross-stream payload behind the
/// Overview tab's revenue/occupancy trend and mix charts, and behind the
/// Events & functions and Food orders tabs' own venue-utilisation and
/// top-selling-items sections (fetched once and shared, same as the web's
/// AnalyticsOverview/FunctionsAnalytics/FoodAnalytics components).
class AnalyticsOverview {
  final List<DailyRevenuePoint> dailyTrend;
  final AnalyticsPriorPeriod priorPeriod;
  final List<RevenueByCategory> revenueByRoomCategory;
  final List<RevenueByFunctionType> revenueByFunctionType;
  final List<PaymentMixEntry> paymentMix;
  final List<TopGuest> topGuests;
  final List<VenueUtilization> venueUtilization;
  final List<OrdersByHour> ordersByHour;
  final List<TopFoodItem> topFoodItems;
  final SalesByStream salesByStream;
  final SalesByStream priorSalesByStream;
  // Room money only, without tax, over the room-nights of those same bills.
  final num adr;
  final num revpar;

  const AnalyticsOverview({
    this.dailyTrend = const [],
    this.priorPeriod = const AnalyticsPriorPeriod(),
    this.revenueByRoomCategory = const [],
    this.revenueByFunctionType = const [],
    this.paymentMix = const [],
    this.topGuests = const [],
    this.venueUtilization = const [],
    this.ordersByHour = const [],
    this.topFoodItems = const [],
    this.salesByStream = const SalesByStream(),
    this.priorSalesByStream = const SalesByStream(),
    this.adr = 0,
    this.revpar = 0,
  });

  factory AnalyticsOverview.fromJson(Map<String, dynamic> json) => AnalyticsOverview(
    salesByStream: SalesByStream.fromJson(json['salesByStream'] as Map<String, dynamic>?),
    priorSalesByStream: SalesByStream.fromJson(json['priorSalesByStream'] as Map<String, dynamic>?),
    adr: asNum((json['roomRate'] as Map<String, dynamic>?)?['adr']),
    revpar: asNum((json['roomRate'] as Map<String, dynamic>?)?['revpar']),
    dailyTrend:
        (json['dailyTrend'] as List?)
            ?.map((e) => DailyRevenuePoint.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    priorPeriod: AnalyticsPriorPeriod.fromJson(
      json['priorPeriod'] as Map<String, dynamic>? ?? const {},
    ),
    revenueByRoomCategory:
        (json['revenueByRoomCategory'] as List?)
            ?.map((e) => RevenueByCategory.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    revenueByFunctionType:
        (json['revenueByFunctionType'] as List?)
            ?.map((e) => RevenueByFunctionType.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    paymentMix:
        (json['paymentMix'] as List?)
            ?.map((e) => PaymentMixEntry.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    topGuests:
        (json['topGuests'] as List?)?.map((e) => TopGuest.fromJson(e as Map<String, dynamic>)).toList() ??
        const [],
    venueUtilization:
        (json['venueUtilization'] as List?)
            ?.map((e) => VenueUtilization.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    ordersByHour:
        (json['ordersByHour'] as List?)
            ?.map((e) => OrdersByHour.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    topFoodItems:
        (json['topFoodItems'] as List?)
            ?.map((e) => TopFoodItem.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
  );
}

/// GET /reports/rooms-analytics — the Rooms tab's own figures beyond the
/// booking register: RevPAR, average length of stay, cancellation rate, and
/// how occupancy splits by room category.
class RoomsAnalytics {
  final num revpar;
  final num alos;
  final num cancellationRate;
  final List<CategoryOccupancy> occupancyByCategory;

  const RoomsAnalytics({
    this.revpar = 0,
    this.alos = 0,
    this.cancellationRate = 0,
    this.occupancyByCategory = const [],
  });

  factory RoomsAnalytics.fromJson(Map<String, dynamic> json) => RoomsAnalytics(
    revpar: asNum(json['revpar']),
    alos: asNum(json['alos']),
    cancellationRate: asNum(json['cancellationRate']),
    occupancyByCategory:
        (json['occupancyByCategory'] as List?)
            ?.map((e) => CategoryOccupancy.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
  );
}

/// One document type's footed totals within the GST summary.
class GstDocumentTotals {
  final int count;
  final num taxableValue; // GST supplies, tax taken out
  final num nonGstValue; // liquor / drinks
  final num nonGstBillValue; // part of taxable value raised on non-GST bills
  final num cgstAmount;
  final num sgstAmount;
  final num roundOff;
  final num totalAmount;

  const GstDocumentTotals({
    this.count = 0,
    this.taxableValue = 0,
    this.nonGstValue = 0,
    this.nonGstBillValue = 0,
    this.cgstAmount = 0,
    this.sgstAmount = 0,
    this.roundOff = 0,
    this.totalAmount = 0,
  });

  factory GstDocumentTotals.fromJson(Map<String, dynamic> json) =>
      GstDocumentTotals(
        count: asInt(json['count']),
        taxableValue: asNum(json['taxableValue']),
        nonGstValue: asNum(json['nonGstValue']),
        nonGstBillValue: asNum(json['nonGstBillValue']),
        cgstAmount: asNum(json['cgstAmount']),
        sgstAmount: asNum(json['sgstAmount']),
        roundOff: asNum(json['roundOff']),
        totalAmount: asNum(json['totalAmount']),
      );
}

/// One issued bill, as listed in the GST summary.
class GstInvoiceRow {
  final int id;
  final String? invoiceNumber;
  final String? documentType;
  final String? guestName;
  final num taxableValue;
  final num nonGstValue;
  final num cgstAmount;
  final num sgstAmount;
  final num roundOff;
  final num totalAmount;
  final List<String> sections;
  final Map<String, num> sectionAmounts; // each section's share of totalAmount
  final String? createdAt;

  const GstInvoiceRow({
    required this.id,
    this.invoiceNumber,
    this.documentType,
    this.guestName,
    this.taxableValue = 0,
    this.nonGstValue = 0,
    this.cgstAmount = 0,
    this.sgstAmount = 0,
    this.roundOff = 0,
    this.totalAmount = 0,
    this.sections = const [],
    this.sectionAmounts = const {},
    this.createdAt,
  });

  factory GstInvoiceRow.fromJson(Map<String, dynamic> json) => GstInvoiceRow(
    id: asInt(json['id']),
    invoiceNumber: asStringOrNull(json['invoiceNumber']),
    documentType: asStringOrNull(json['documentType']),
    guestName: asStringOrNull(json['guestName']),
    taxableValue: asNum(json['taxableValue']),
    nonGstValue: asNum(json['nonGstValue']),
    cgstAmount: asNum(json['cgstAmount']),
    sgstAmount: asNum(json['sgstAmount']),
    roundOff: asNum(json['roundOff']),
    totalAmount: asNum(json['totalAmount']),
    sections: (json['sections'] as List? ?? const []).map((e) => e.toString()).toList(),
    sectionAmounts: (json['sectionAmounts'] as Map<String, dynamic>? ?? const {}).map((k, v) => MapEntry(k, asNum(v))),
    createdAt: asStringOrNull(json['createdAt']),
  );
}

/// One revenue stream's tax slice — an entry of
/// [GstSummaryReport.byRevenueStream] (keys: ROOMS, FUNCTIONS, FOOD).
class GstStreamTax {
  final num cgstAmount;
  final num sgstAmount;

  const GstStreamTax({this.cgstAmount = 0, this.sgstAmount = 0});

  num get totalTax => cgstAmount + sgstAmount;

  factory GstStreamTax.fromJson(Map<String, dynamic> json) => GstStreamTax(
    cgstAmount: asNum(json['cgstAmount']),
    sgstAmount: asNum(json['sgstAmount']),
  );
}

/// GET /reports/gst-summary.
class GstSummaryReport {
  final String fromDate;
  final String toDate;
  final GstDocumentTotals totals;
  final Map<String, GstDocumentTotals> byDocumentType;
  final Map<String, GstStreamTax> byRevenueStream;
  final List<GstInvoiceRow> invoices;
  final SalesByStream byStream;
  // Sale vouchers typed in Accounts: not part of the return.
  final int manualSalesCount;
  final num manualSalesAmount;
  final num manualSalesTax;

  const GstSummaryReport({
    required this.fromDate,
    required this.toDate,
    required this.totals,
    this.byDocumentType = const {},
    this.byRevenueStream = const {},
    this.invoices = const [],
    this.byStream = const SalesByStream(),
    this.manualSalesCount = 0,
    this.manualSalesAmount = 0,
    this.manualSalesTax = 0,
  });

  factory GstSummaryReport.fromJson(Map<String, dynamic> json) {
    final byDocJson = json['byDocumentType'] as Map<String, dynamic>? ?? {};
    final byStreamJson = json['byRevenueStream'] as Map<String, dynamic>? ?? {};
    final manual = json['manualSales'] as Map<String, dynamic>? ?? const {};
    return GstSummaryReport(
      byStream: SalesByStream.fromJson(json['byStream'] as Map<String, dynamic>?),
      manualSalesCount: asInt(manual['count']),
      manualSalesAmount: asNum(manual['amount']),
      manualSalesTax: asNum(manual['tax']),
      fromDate: json['fromDate']?.toString() ?? '',
      toDate: json['toDate']?.toString() ?? '',
      totals: GstDocumentTotals.fromJson(
        json['totals'] as Map<String, dynamic>? ?? const {},
      ),
      byDocumentType: byDocJson.map(
        (k, v) => MapEntry(k, GstDocumentTotals.fromJson(v as Map<String, dynamic>)),
      ),
      byRevenueStream: byStreamJson.map(
        (k, v) => MapEntry(k, GstStreamTax.fromJson(v as Map<String, dynamic>)),
      ),
      invoices:
          (json['invoices'] as List?)
              ?.map((e) => GstInvoiceRow.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }
}

/// Labels shared with the web dashboard's ReportsPanel.
const kBookingStatusLabel = <String, String>{
  'BOOKED': 'Booked',
  'CHECKED_IN': 'Checked in',
  'CHECKED_OUT': 'Checked out',
  'CANCELLED': 'Cancelled',
};

const kDocumentTypeLabel = <String, String>{
  'TAX_INVOICE': 'Tax invoice',
  'BILL_OF_SUPPLY': 'Bill of supply',
  'CASH_RECEIPT': 'Cash receipt',
};

const kRevenueStreamLabel = <String, String>{
  'ROOMS': 'Rooms',
  'FUNCTIONS': 'Functions',
  'FOOD': 'Restaurant',
  'SERVICES': 'Other services',
  'BAR': 'Bar (food GST)',
};

/// "Cash 2,000 + UPI 3,000" — mirrors bookingReportFile.js's tendersLabel.
String tendersLabel(List<TenderLine> tenders, String Function(num?) formatPrice) {
  if (tenders.isEmpty) return '';
  return tenders.map((t) => '${_methodLabel(t.method)} ${formatPrice(t.amount)}').join(' + ');
}

String _methodLabel(String method) {
  switch (method) {
    case 'CASH':
      return 'Cash';
    case 'UPI':
      return 'UPI';
    case 'CARD':
      return 'Card';
    default:
      return 'Unrecorded';
  }
}

// ── Events & functions report — GET /reports/events ────────────────────────

const kEventTypeLabel = <String, String>{
  'BIRTHDAY': 'Birthday',
  'WEDDING': 'Wedding',
  'RECEPTION': 'Reception',
  'ENGAGEMENT': 'Engagement',
  'CORPORATE': 'Corporate',
  'OTHER': 'Other',
};

const kEventStatusLabel = <String, String>{
  'DRAFT': 'Draft',
  'CONFIRMED': 'Confirmed',
  'SETTLED': 'Settled',
  'CANCELLED': 'Cancelled',
};

class ReportEventRow {
  final int id;
  final String eventType;
  final String title;
  final String? organiserName;
  final String? organiserPhone;
  final String? venueName;
  final String startAt;
  final String? endAt;
  final int expectedPax;
  final int guaranteedPax;
  final int? finalPax;
  final num venueCharge;
  final num cateringAmount;
  final num addonsTotal;
  final num discountAmount;
  final num totalAmount;
  final num advanceAmount;
  final String? advancePaymentMethod;
  final num balanceDue;

  /// Left on credit when the function was billed, and who owes it. Null until billed.
  final num creditAmount;
  final String? creditParty;
  final String status;
  final String? cancelReason;
  final num? refundAmount;
  final num? cancellationCharge;
  final String? invoiceNumber;
  final String? documentType;
  final String? invoiceDate;

  const ReportEventRow({
    required this.id,
    this.eventType = 'OTHER',
    this.title = '',
    this.organiserName,
    this.organiserPhone,
    this.venueName,
    required this.startAt,
    this.endAt,
    this.expectedPax = 0,
    this.guaranteedPax = 0,
    this.finalPax,
    this.venueCharge = 0,
    this.cateringAmount = 0,
    this.addonsTotal = 0,
    this.discountAmount = 0,
    this.totalAmount = 0,
    this.advanceAmount = 0,
    this.advancePaymentMethod,
    this.balanceDue = 0,
    this.creditAmount = 0,
    this.creditParty,
    this.status = 'DRAFT',
    this.cancelReason,
    this.refundAmount,
    this.cancellationCharge,
    this.invoiceNumber,
    this.documentType,
    this.invoiceDate,
  });

  /// Whichever pax figure is settled soonest — final, then guaranteed, then
  /// expected — mirrors the web's `ev.finalPax ?? ev.guaranteedPax ?? ev.expectedPax`.
  int get pax => finalPax ?? (guaranteedPax > 0 ? guaranteedPax : expectedPax);

  factory ReportEventRow.fromJson(Map<String, dynamic> json) => ReportEventRow(
    id: asInt(json['id']),
    eventType: json['eventType']?.toString() ?? 'OTHER',
    title: json['title']?.toString() ?? '',
    organiserName: asStringOrNull(json['organiserName']),
    organiserPhone: asStringOrNull(json['organiserPhone']),
    venueName: asStringOrNull(json['venueName']),
    startAt: json['startAt']?.toString() ?? '',
    endAt: asStringOrNull(json['endAt']),
    expectedPax: asInt(json['expectedPax']),
    guaranteedPax: asInt(json['guaranteedPax']),
    finalPax: json['finalPax'] == null ? null : asInt(json['finalPax']),
    venueCharge: asNum(json['venueCharge']),
    cateringAmount: asNum(json['cateringAmount']),
    addonsTotal: asNum(json['addonsTotal']),
    discountAmount: asNum(json['discountAmount']),
    totalAmount: asNum(json['totalAmount']),
    advanceAmount: asNum(json['advanceAmount']),
    advancePaymentMethod: asStringOrNull(json['advancePaymentMethod']),
    balanceDue: asNum(json['balanceDue']),
    creditAmount: asNum(json['creditAmount']),
    creditParty: asStringOrNull(json['creditParty']),
    status: json['status']?.toString() ?? 'DRAFT',
    cancelReason: asStringOrNull(json['cancelReason']),
    refundAmount: asNumOrNull(json['refundAmount']),
    cancellationCharge: asNumOrNull(json['cancellationCharge']),
    invoiceNumber: asStringOrNull(json['invoiceNumber']),
    documentType: asStringOrNull(json['documentType']),
    invoiceDate: asStringOrNull(json['invoiceDate']),
  );
}

class EventsReportTotals {
  final int count;
  final num venueCharge;
  final num cateringAmount;
  final num addonsTotal;
  final num discountAmount;
  final num totalAmount;
  final num advanceAmount;
  final num balanceDue;
  final num creditAmount;

  const EventsReportTotals({
    this.count = 0,
    this.venueCharge = 0,
    this.cateringAmount = 0,
    this.addonsTotal = 0,
    this.discountAmount = 0,
    this.totalAmount = 0,
    this.advanceAmount = 0,
    this.balanceDue = 0,
    this.creditAmount = 0,
  });

  factory EventsReportTotals.fromJson(Map<String, dynamic> json) => EventsReportTotals(
    count: asInt(json['count']),
    venueCharge: asNum(json['venueCharge']),
    cateringAmount: asNum(json['cateringAmount']),
    addonsTotal: asNum(json['addonsTotal']),
    discountAmount: asNum(json['discountAmount']),
    totalAmount: asNum(json['totalAmount']),
    advanceAmount: asNum(json['advanceAmount']),
    balanceDue: asNum(json['balanceDue']),
    creditAmount: asNum(json['creditAmount']),
  );
}

class EventsReportCancelled {
  final int count;
  final num advanceHeld;
  final num refunded;
  final num chargesKept;

  const EventsReportCancelled({
    this.count = 0,
    this.advanceHeld = 0,
    this.refunded = 0,
    this.chargesKept = 0,
  });

  factory EventsReportCancelled.fromJson(Map<String, dynamic> json) => EventsReportCancelled(
    count: asInt(json['count']),
    advanceHeld: asNum(json['advanceHeld']),
    refunded: asNum(json['refunded']),
    chargesKept: asNum(json['chargesKept']),
  );
}

class EventsReportSummary {
  final int totalEvents;
  final Map<String, int> byStatus;
  final EventsReportCancelled cancelled;
  final EventsReportTotals totals;
  final Map<String, EventsReportTotals> byEventType;

  const EventsReportSummary({
    this.totalEvents = 0,
    this.byStatus = const {},
    this.cancelled = const EventsReportCancelled(),
    this.totals = const EventsReportTotals(),
    this.byEventType = const {},
  });

  factory EventsReportSummary.fromJson(Map<String, dynamic> json) {
    final byStatusJson = json['byStatus'] as Map<String, dynamic>? ?? {};
    final byTypeJson = json['byEventType'] as Map<String, dynamic>? ?? {};
    return EventsReportSummary(
      totalEvents: asInt(json['totalEvents']),
      byStatus: byStatusJson.map((k, v) => MapEntry(k, asInt(v))),
      cancelled: EventsReportCancelled.fromJson(json['cancelled'] as Map<String, dynamic>? ?? const {}),
      totals: EventsReportTotals.fromJson(json['totals'] as Map<String, dynamic>? ?? const {}),
      byEventType: byTypeJson.map(
        (k, v) => MapEntry(k, EventsReportTotals.fromJson(v as Map<String, dynamic>)),
      ),
    );
  }

  int statusCount(String status) => byStatus[status] ?? 0;
}

/// GET /reports/events.
class EventsReport {
  final String fromDate;
  final String toDate;
  final String? generatedAt;
  final String lodgeName;
  final EventsReportSummary summary;
  final List<ReportEventRow> events;

  const EventsReport({
    required this.fromDate,
    required this.toDate,
    this.generatedAt,
    this.lodgeName = '',
    this.summary = const EventsReportSummary(),
    this.events = const [],
  });

  factory EventsReport.fromJson(Map<String, dynamic> json) => EventsReport(
    fromDate: json['fromDate']?.toString() ?? '',
    toDate: json['toDate']?.toString() ?? '',
    generatedAt: asStringOrNull(json['generatedAt']),
    lodgeName: json['lodgeName']?.toString() ?? '',
    summary: EventsReportSummary.fromJson(json['summary'] as Map<String, dynamic>? ?? const {}),
    events: (json['events'] as List?)
            ?.map((e) => ReportEventRow.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
  );
}

// ── Food orders report — GET /reports/food-orders ──────────────────────────

const kOrderStatusLabel = <String, String>{
  'PENDING': 'Pending',
  'QUEUED': 'Queued',
  'PREPARING': 'Preparing',
  'READY': 'Ready',
  'DELIVERED': 'Delivered',
  'CANCELLED': 'Cancelled',
};

const kOrderSourceLabel = <String, String>{
  'ROOM': 'Room',
  'TABLE': 'Table',
  'COUNTER': 'Counter',
};

class ReportFoodOrderRow {
  final int id;
  final String orderNumber;
  final String orderDate;
  final String source;
  final String? roomNumber;
  final String? tableLabel;
  final String? guestName;
  final String? guestPhone;
  final String status;
  final int itemCount;
  final num subtotal;
  final String placedAt;
  final String? deliveredAt;
  final String? cancelledAt;
  final String? cancelReason;
  final String? invoiceNumber;
  final String? documentType;
  final bool billed;

  const ReportFoodOrderRow({
    required this.id,
    this.orderNumber = '',
    this.orderDate = '',
    this.source = 'COUNTER',
    this.roomNumber,
    this.tableLabel,
    this.guestName,
    this.guestPhone,
    this.status = 'PENDING',
    this.itemCount = 0,
    this.subtotal = 0,
    this.placedAt = '',
    this.deliveredAt,
    this.cancelledAt,
    this.cancelReason,
    this.invoiceNumber,
    this.documentType,
    this.billed = false,
  });

  factory ReportFoodOrderRow.fromJson(Map<String, dynamic> json) => ReportFoodOrderRow(
    id: asInt(json['id']),
    orderNumber: json['orderNumber']?.toString() ?? '',
    orderDate: json['orderDate']?.toString() ?? '',
    source: json['source']?.toString() ?? 'COUNTER',
    roomNumber: asStringOrNull(json['roomNumber']),
    tableLabel: asStringOrNull(json['tableLabel']),
    guestName: asStringOrNull(json['guestName']),
    guestPhone: asStringOrNull(json['guestPhone']),
    status: json['status']?.toString() ?? 'PENDING',
    itemCount: asInt(json['itemCount']),
    subtotal: asNum(json['subtotal']),
    placedAt: json['placedAt']?.toString() ?? '',
    deliveredAt: asStringOrNull(json['deliveredAt']),
    cancelledAt: asStringOrNull(json['cancelledAt']),
    cancelReason: asStringOrNull(json['cancelReason']),
    invoiceNumber: asStringOrNull(json['invoiceNumber']),
    documentType: asStringOrNull(json['documentType']),
    billed: asBool(json['billed']),
  );
}

class FoodOrdersReportSummary {
  final int totalOrders;
  final Map<String, int> byStatus;
  final Map<String, int> bySource;
  final int deliveredCount;
  final num deliveredValue;
  final int cancelledCount;
  final int billedCount;
  final num billedValue;
  final num unbilledDeliveredValue;
  // Food ordered to a room rides on that stay's combined bill rather than
  // its own — the Room Bookings report excludes it from the room total, so
  // it needs a home here instead. Mirrors onStayBillValue in reports.service.js.
  final num onStayBillValue;

  const FoodOrdersReportSummary({
    this.totalOrders = 0,
    this.byStatus = const {},
    this.bySource = const {},
    this.deliveredCount = 0,
    this.deliveredValue = 0,
    this.cancelledCount = 0,
    this.billedCount = 0,
    this.billedValue = 0,
    this.unbilledDeliveredValue = 0,
    this.onStayBillValue = 0,
  });

  factory FoodOrdersReportSummary.fromJson(Map<String, dynamic> json) {
    final byStatusJson = json['byStatus'] as Map<String, dynamic>? ?? {};
    final bySourceJson = json['bySource'] as Map<String, dynamic>? ?? {};
    return FoodOrdersReportSummary(
      totalOrders: asInt(json['totalOrders']),
      byStatus: byStatusJson.map((k, v) => MapEntry(k, asInt(v))),
      bySource: bySourceJson.map((k, v) => MapEntry(k, asInt(v))),
      deliveredCount: asInt(json['deliveredCount']),
      deliveredValue: asNum(json['deliveredValue']),
      cancelledCount: asInt(json['cancelledCount']),
      billedCount: asInt(json['billedCount']),
      billedValue: asNum(json['billedValue']),
      unbilledDeliveredValue: asNum(json['unbilledDeliveredValue']),
      onStayBillValue: asNum(json['onStayBillValue']),
    );
  }

  int statusCount(String status) => byStatus[status] ?? 0;
}

/// One dish (and portion) sold over a period: quantity and sale amount.
class FoodItemSale {
  final String name;
  final String portion;
  final String category;
  final int orders;
  final int quantity;
  final double amount;

  const FoodItemSale({required this.name, this.portion = '', this.category = '', this.orders = 0, required this.quantity, required this.amount});

  factory FoodItemSale.fromJson(Map<String, dynamic> json) => FoodItemSale(
    name: json['name']?.toString() ?? '',
    portion: json['portion']?.toString() ?? '',
    category: json['category']?.toString() ?? '',
    orders: asInt(json['orders']),
    quantity: asInt(json['quantity']),
    amount: asNum(json['amount']).toDouble(),
  );
}

/// GET /reports/food-orders.
class FoodOrdersReport {
  final String fromDate;
  final String toDate;
  final String? generatedAt;
  final String lodgeName;
  final FoodOrdersReportSummary summary;
  final List<ReportFoodOrderRow> orders;
  final List<FoodItemSale> byItem;

  const FoodOrdersReport({
    required this.fromDate,
    required this.toDate,
    this.generatedAt,
    this.lodgeName = '',
    this.summary = const FoodOrdersReportSummary(),
    this.orders = const [],
    this.byItem = const [],
  });

  factory FoodOrdersReport.fromJson(Map<String, dynamic> json) => FoodOrdersReport(
    fromDate: json['fromDate']?.toString() ?? '',
    toDate: json['toDate']?.toString() ?? '',
    generatedAt: asStringOrNull(json['generatedAt']),
    lodgeName: json['lodgeName']?.toString() ?? '',
    summary: FoodOrdersReportSummary.fromJson(json['summary'] as Map<String, dynamic>? ?? const {}),
    orders: (json['orders'] as List?)
            ?.map((e) => ReportFoodOrderRow.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    byItem: (json['byItem'] as List?)?.map((e) => FoodItemSale.fromJson(Map<String, dynamic>.from(e as Map))).toList() ?? const [],
  );
}

// ── Other services — GET /reports/services ───────────────────────────────

class ServicesReportTotals {
  final int count;
  final int cancelledCount;
  final int voidedCount;
  final num completedValue;
  final num billedValue;
  final num unbilledValue;

  const ServicesReportTotals({
    this.count = 0,
    this.cancelledCount = 0,
    this.voidedCount = 0,
    this.completedValue = 0,
    this.billedValue = 0,
    this.unbilledValue = 0,
  });

  factory ServicesReportTotals.fromJson(Map<String, dynamic> json) => ServicesReportTotals(
    count: asInt(json['count']),
    cancelledCount: asInt(json['cancelledCount']),
    voidedCount: asInt(json['voidedCount']),
    completedValue: asNum(json['completedValue']),
    billedValue: asNum(json['billedValue']),
    unbilledValue: asNum(json['unbilledValue']),
  );
}

/// One service's totals for the period — the "By service" table row.
class ServicesByServiceRow {
  final String serviceName;
  final int uses;
  final num quantity;
  final num value;

  const ServicesByServiceRow({
    required this.serviceName,
    this.uses = 0,
    this.quantity = 0,
    this.value = 0,
  });

  factory ServicesByServiceRow.fromJson(Map<String, dynamic> json) => ServicesByServiceRow(
    serviceName: json['serviceName']?.toString() ?? '',
    uses: asInt(json['uses']),
    quantity: asNum(json['quantity']),
    value: asNum(json['value']),
  );
}

/// One use of a service — the "Every use" table row.
class ServiceUsageRow {
  final int id;
  final String serviceName;
  final String? unitLabel;
  final num unitPrice;
  final num quantity;
  final int headcount;
  final num lineTotal;
  final num gstRatePercent;
  final String? guestName;
  final String? roomNumber;
  final String status;
  final String startedAt;
  final String? completedAt;
  final String? invoiceNumber;
  final bool billed;
  final bool voided;
  final bool onRoomBill;

  const ServiceUsageRow({
    required this.id,
    required this.serviceName,
    this.unitLabel,
    this.unitPrice = 0,
    this.quantity = 0,
    this.headcount = 1,
    this.lineTotal = 0,
    this.gstRatePercent = 0,
    this.guestName,
    this.roomNumber,
    required this.status,
    required this.startedAt,
    this.completedAt,
    this.invoiceNumber,
    this.billed = false,
    this.voided = false,
    this.onRoomBill = false,
  });

  factory ServiceUsageRow.fromJson(Map<String, dynamic> json) => ServiceUsageRow(
    id: asInt(json['id']),
    serviceName: json['serviceName']?.toString() ?? '',
    unitLabel: asStringOrNull(json['unitLabel']),
    unitPrice: asNum(json['unitPrice']),
    quantity: asNum(json['quantity']),
    headcount: asInt(json['headcount'], fallback: 1),
    lineTotal: asNum(json['lineTotal']),
    gstRatePercent: asNum(json['gstRatePercent']),
    guestName: asStringOrNull(json['guestName']),
    roomNumber: asStringOrNull(json['roomNumber']),
    status: json['status']?.toString() ?? '',
    startedAt: json['startedAt']?.toString() ?? '',
    completedAt: asStringOrNull(json['completedAt']),
    invoiceNumber: asStringOrNull(json['invoiceNumber']),
    billed: asBool(json['billed']),
    voided: asBool(json['voided']),
    onRoomBill: asBool(json['onRoomBill']),
  );
}

/// GET /reports/services — pool, gaming, guest laundry and any other
/// service a property sells apart from rooms and food.
class ServicesReport {
  final String fromDate;
  final String toDate;
  final ServicesReportTotals totals;
  final List<ServicesByServiceRow> byService;
  final List<ServiceUsageRow> usages;

  const ServicesReport({
    required this.fromDate,
    required this.toDate,
    this.totals = const ServicesReportTotals(),
    this.byService = const [],
    this.usages = const [],
  });

  factory ServicesReport.fromJson(Map<String, dynamic> json) => ServicesReport(
    fromDate: json['fromDate']?.toString() ?? '',
    toDate: json['toDate']?.toString() ?? '',
    totals: ServicesReportTotals.fromJson(json['totals'] as Map<String, dynamic>? ?? const {}),
    byService: (json['byService'] as List?)
            ?.map((e) => ServicesByServiceRow.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    usages: (json['usages'] as List?)
            ?.map((e) => ServiceUsageRow.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
  );
}

// ── Laundry — GET /reports/laundry ────────────────────────────────────────

class LinenTotals {
  final num changed;
  final num sent;
  final num received;
  final num lost;
  final num damaged;
  final num inWashNow;

  const LinenTotals({
    this.changed = 0,
    this.sent = 0,
    this.received = 0,
    this.lost = 0,
    this.damaged = 0,
    this.inWashNow = 0,
  });

  factory LinenTotals.fromJson(Map<String, dynamic> json) => LinenTotals(
    changed: asNum(json['changed']),
    sent: asNum(json['sent']),
    received: asNum(json['received']),
    lost: asNum(json['lost']),
    damaged: asNum(json['damaged']),
    inWashNow: asNum(json['inWashNow']),
  );
}

/// One linen item's movement counts for the period — the "By linen item"
/// table row.
class LinenItemRow {
  final String name;
  final num changed;
  final num sent;
  final num received;
  final num lost;
  final num damaged;
  final num owned;
  final num inWashNow;

  const LinenItemRow({
    required this.name,
    this.changed = 0,
    this.sent = 0,
    this.received = 0,
    this.lost = 0,
    this.damaged = 0,
    this.owned = 0,
    this.inWashNow = 0,
  });

  factory LinenItemRow.fromJson(Map<String, dynamic> json) => LinenItemRow(
    name: json['name']?.toString() ?? '',
    changed: asNum(json['changed']),
    sent: asNum(json['sent']),
    received: asNum(json['received']),
    lost: asNum(json['lost']),
    damaged: asNum(json['damaged']),
    owned: asNum(json['owned']),
    inWashNow: asNum(json['inWashNow']),
  );
}

/// One washer's (in-house staff or outside laundry) totals — the "By who
/// washed it" table row.
class LinenWasherRow {
  final String washedBy;
  final num sent;
  final num received;
  final num lost;
  final num damaged;
  final num notBack;
  final num charge;

  const LinenWasherRow({
    required this.washedBy,
    this.sent = 0,
    this.received = 0,
    this.lost = 0,
    this.damaged = 0,
    this.notBack = 0,
    this.charge = 0,
  });

  factory LinenWasherRow.fromJson(Map<String, dynamic> json) => LinenWasherRow(
    washedBy: json['washedBy']?.toString() ?? '',
    sent: asNum(json['sent']),
    received: asNum(json['received']),
    lost: asNum(json['lost']),
    damaged: asNum(json['damaged']),
    notBack: asNum(json['notBack']),
    charge: asNum(json['charge']),
  );
}

class GuestLaundryTotals {
  final int takenIn;
  final int handedOver;
  final int cancelled;
  final int open;
  final num pieces;
  final num handedOverValue;
  final num openValue;
  final num vendorCharge;
  final num handedOverVendorCharge;
  final num profit;

  const GuestLaundryTotals({
    this.takenIn = 0,
    this.handedOver = 0,
    this.cancelled = 0,
    this.open = 0,
    this.pieces = 0,
    this.handedOverValue = 0,
    this.openValue = 0,
    this.vendorCharge = 0,
    this.handedOverVendorCharge = 0,
    this.profit = 0,
  });

  factory GuestLaundryTotals.fromJson(Map<String, dynamic> json) => GuestLaundryTotals(
    takenIn: asInt(json['takenIn']),
    handedOver: asInt(json['handedOver']),
    cancelled: asInt(json['cancelled']),
    open: asInt(json['open']),
    pieces: asNum(json['pieces']),
    handedOverValue: asNum(json['handedOverValue']),
    openValue: asNum(json['openValue']),
    vendorCharge: asNum(json['vendorCharge']),
    handedOverVendorCharge: asNum(json['handedOverVendorCharge']),
    profit: asNum(json['profit']),
  );
}

/// One guest laundry order — shown only when the property also has Other
/// services switched on, same gate the web applies.
class GuestLaundryOrderRow {
  final int id;
  final String tagNumber;
  final String status;
  final String? guestName;
  final String? roomNumber;
  final String receivedAt;
  final String? deliveredAt;
  final num pieces;
  final num total;
  final String? washedBy;
  final num? washCharge;
  final num? profit;

  const GuestLaundryOrderRow({
    required this.id,
    required this.tagNumber,
    required this.status,
    this.guestName,
    this.roomNumber,
    required this.receivedAt,
    this.deliveredAt,
    this.pieces = 0,
    this.total = 0,
    this.washedBy,
    this.washCharge,
    this.profit,
  });

  factory GuestLaundryOrderRow.fromJson(Map<String, dynamic> json) => GuestLaundryOrderRow(
    id: asInt(json['id']),
    tagNumber: json['tagNumber']?.toString() ?? '',
    status: json['status']?.toString() ?? '',
    guestName: asStringOrNull(json['guestName']),
    roomNumber: asStringOrNull(json['roomNumber']),
    receivedAt: json['receivedAt']?.toString() ?? '',
    deliveredAt: asStringOrNull(json['deliveredAt']),
    pieces: asNum(json['pieces']),
    total: asNum(json['total']),
    washedBy: asStringOrNull(json['washedBy']),
    washCharge: json['washCharge'] == null ? null : asNum(json['washCharge']),
    profit: json['profit'] == null ? null : asNum(json['profit']),
  );
}

class LinenReport {
  final LinenTotals totals;
  final List<LinenItemRow> byItem;
  final List<LinenWasherRow> byWasher;

  const LinenReport({
    this.totals = const LinenTotals(),
    this.byItem = const [],
    this.byWasher = const [],
  });

  factory LinenReport.fromJson(Map<String, dynamic> json) => LinenReport(
    totals: LinenTotals.fromJson(json['totals'] as Map<String, dynamic>? ?? const {}),
    byItem: (json['byItem'] as List?)?.map((e) => LinenItemRow.fromJson(e as Map<String, dynamic>)).toList() ??
        const [],
    byWasher: (json['byWasher'] as List?)
            ?.map((e) => LinenWasherRow.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
  );
}

class GuestLaundryReport {
  final GuestLaundryTotals totals;
  final List<GuestLaundryOrderRow> orders;

  const GuestLaundryReport({this.totals = const GuestLaundryTotals(), this.orders = const []});

  factory GuestLaundryReport.fromJson(Map<String, dynamic> json) => GuestLaundryReport(
    totals: GuestLaundryTotals.fromJson(json['totals'] as Map<String, dynamic>? ?? const {}),
    orders: (json['orders'] as List?)
            ?.map((e) => GuestLaundryOrderRow.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
  );
}

/// GET /reports/laundry — hotel linen through the wash, and (where the
/// property also takes guest laundry) their orders, shown for information.
class LaundryReport {
  final String fromDate;
  final String toDate;
  final LinenReport linen;
  final GuestLaundryReport guest;

  const LaundryReport({
    required this.fromDate,
    required this.toDate,
    this.linen = const LinenReport(),
    this.guest = const GuestLaundryReport(),
  });

  factory LaundryReport.fromJson(Map<String, dynamic> json) => LaundryReport(
    fromDate: json['fromDate']?.toString() ?? '',
    toDate: json['toDate']?.toString() ?? '',
    linen: LinenReport.fromJson(json['linen'] as Map<String, dynamic>? ?? const {}),
    guest: GuestLaundryReport.fromJson(json['guest'] as Map<String, dynamic>? ?? const {}),
  );
}

// ── Profit & Loss — GET /reports/profit-loss, /reports/profit-loss-history ─

class PLRevenue {
  final num roomRevenue;
  final num functionRevenue;
  final num foodRevenue;
  final num barRevenue;
  final num serviceRevenue;
  final num manualSales;
  final num totalRevenue;
  final SalesByStream byStream;

  const PLRevenue({
    this.roomRevenue = 0,
    this.functionRevenue = 0,
    this.foodRevenue = 0,
    this.barRevenue = 0,
    this.serviceRevenue = 0,
    this.manualSales = 0,
    this.totalRevenue = 0,
    this.byStream = const SalesByStream(),
  });

  factory PLRevenue.fromJson(Map<String, dynamic> json) => PLRevenue(
    roomRevenue: asNum(json['roomRevenue']),
    functionRevenue: asNum(json['functionRevenue']),
    foodRevenue: asNum(json['foodRevenue']),
    barRevenue: asNum(json['barRevenue']),
    serviceRevenue: asNum(json['serviceRevenue']),
    manualSales: asNum(json['manualSales']),
    totalRevenue: asNum(json['totalRevenue']),
    byStream: SalesByStream.fromJson(json['byStream'] as Map<String, dynamic>?),
  );
}

class PLCategoryAmount {
  final int categoryId;
  final String categoryName;
  final num amount;

  const PLCategoryAmount({this.categoryId = 0, this.categoryName = '', this.amount = 0});

  factory PLCategoryAmount.fromJson(Map<String, dynamic> json) => PLCategoryAmount(
    categoryId: asInt(json['categoryId']),
    categoryName: asStringOrNull(json['categoryName']) ?? '',
    amount: asNum(json['amount']),
  );
}

class PLExpenses {
  final List<PLCategoryAmount> byCategory;
  final num totalExpenses;

  const PLExpenses({this.byCategory = const [], this.totalExpenses = 0});

  factory PLExpenses.fromJson(Map<String, dynamic> json) => PLExpenses(
    byCategory: (json['byCategory'] as List? ?? const [])
        .map((e) => PLCategoryAmount.fromJson(e as Map<String, dynamic>))
        .toList(),
    totalExpenses: asNum(json['totalExpenses']),
  );
}

class PLOtherIncome {
  final List<PLCategoryAmount> byCategory;
  final num totalOtherIncome;

  const PLOtherIncome({this.byCategory = const [], this.totalOtherIncome = 0});

  factory PLOtherIncome.fromJson(Map<String, dynamic> json) => PLOtherIncome(
    byCategory: (json['byCategory'] as List? ?? const [])
        .map((e) => PLCategoryAmount.fromJson(e as Map<String, dynamic>))
        .toList(),
    totalOtherIncome: asNum(json['totalOtherIncome']),
  );
}

class PLDepreciationAsset {
  final int id;
  final String name;
  final String categoryName;
  final num periodDepreciation;
  final num bookValue;

  const PLDepreciationAsset({
    this.id = 0,
    this.name = '',
    this.categoryName = '',
    this.periodDepreciation = 0,
    this.bookValue = 0,
  });

  factory PLDepreciationAsset.fromJson(Map<String, dynamic> json) => PLDepreciationAsset(
    id: asInt(json['id']),
    name: asStringOrNull(json['name']) ?? '',
    categoryName: asStringOrNull(json['categoryName']) ?? '',
    periodDepreciation: asNum(json['periodDepreciation']),
    bookValue: asNum(json['bookValue']),
  );
}

class PLDepreciationSkipped {
  final String name;
  final String reason;

  const PLDepreciationSkipped({this.name = '', this.reason = ''});

  factory PLDepreciationSkipped.fromJson(Map<String, dynamic> json) => PLDepreciationSkipped(
    name: asStringOrNull(json['name']) ?? '',
    reason: asStringOrNull(json['reason']) ?? '',
  );
}

class PLDepreciation {
  final num totalDepreciation;
  final num totalBookValue;
  final List<PLDepreciationAsset> byAsset;
  final List<PLDepreciationSkipped> skipped;

  const PLDepreciation({
    this.totalDepreciation = 0,
    this.totalBookValue = 0,
    this.byAsset = const [],
    this.skipped = const [],
  });

  factory PLDepreciation.fromJson(Map<String, dynamic> json) => PLDepreciation(
    totalDepreciation: asNum(json['totalDepreciation']),
    totalBookValue: asNum(json['totalBookValue']),
    byAsset: (json['byAsset'] as List? ?? const [])
        .map((e) => PLDepreciationAsset.fromJson(e as Map<String, dynamic>))
        .toList(),
    skipped: (json['skipped'] as List? ?? const [])
        .map((e) => PLDepreciationSkipped.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

class PLCancellationCharges {
  final num roomsKept;
  final num functionsKept;
  final num total;

  const PLCancellationCharges({this.roomsKept = 0, this.functionsKept = 0, this.total = 0});

  factory PLCancellationCharges.fromJson(Map<String, dynamic> json) => PLCancellationCharges(
    roomsKept: asNum(json['roomsKept']),
    functionsKept: asNum(json['functionsKept']),
    total: asNum(json['total']),
  );
}

/// GET /reports/profit-loss — one period's statement.
class ProfitLossReport {
  final String fromDate;
  final String toDate;
  final String? generatedAt;
  final String lodgeName;
  final PLRevenue revenue;
  final PLCancellationCharges cancellationCharges;
  final PLOtherIncome otherIncome;
  final num totalIncome;
  final PLExpenses expenses;
  final PLDepreciation depreciation;
  final num netProfit;
  final num sales;
  final num operatingProfit;
  final num? interest; // null until an expense category is marked as interest
  final num profitBeforeTax;
  final num? tax;
  // From the Sales ledger total down to the P&L's sales.
  final List<({String label, num amount})> reconciliation;

  const ProfitLossReport({
    this.reconciliation = const [],
    required this.fromDate,
    required this.toDate,
    this.generatedAt,
    this.lodgeName = '',
    this.revenue = const PLRevenue(),
    this.cancellationCharges = const PLCancellationCharges(),
    this.otherIncome = const PLOtherIncome(),
    this.totalIncome = 0,
    this.expenses = const PLExpenses(),
    this.depreciation = const PLDepreciation(),
    this.netProfit = 0,
    this.sales = 0,
    this.operatingProfit = 0,
    this.interest,
    this.profitBeforeTax = 0,
    this.tax,
  });

  factory ProfitLossReport.fromJson(Map<String, dynamic> json) => ProfitLossReport(
    reconciliation: [
      for (final l in json['reconciliation'] as List? ?? const [])
        (label: (l as Map)['label']?.toString() ?? '', amount: asNum(l['amount'])),
    ],
    sales: asNum(json['sales']),
    operatingProfit: asNum(json['operatingProfit']),
    interest: asNumOrNull(json['interest']),
    profitBeforeTax: asNum(json['profitBeforeTax']),
    tax: asNumOrNull(json['tax']),
    fromDate: json['fromDate']?.toString() ?? '',
    toDate: json['toDate']?.toString() ?? '',
    generatedAt: asStringOrNull(json['generatedAt']),
    lodgeName: json['lodgeName']?.toString() ?? '',
    revenue: PLRevenue.fromJson(json['revenue'] as Map<String, dynamic>? ?? const {}),
    cancellationCharges: PLCancellationCharges.fromJson(
      json['cancellationCharges'] as Map<String, dynamic>? ?? const {},
    ),
    otherIncome: PLOtherIncome.fromJson(json['otherIncome'] as Map<String, dynamic>? ?? const {}),
    totalIncome: asNum(json['totalIncome']),
    expenses: PLExpenses.fromJson(json['expenses'] as Map<String, dynamic>? ?? const {}),
    depreciation: PLDepreciation.fromJson(json['depreciation'] as Map<String, dynamic>? ?? const {}),
    netProfit: asNum(json['netProfit']),
  );
}

/// One column of the Screener-style multi-year table — a full period's
/// figures (same computation as [ProfitLossReport], plus the handful of
/// extra roll-up numbers the history table alone shows: sales, operating
/// profit, OPM%, interest, tax, profit before tax).
class ProfitLossHistoryColumn {
  final String label;
  final String fromDate;
  final String toDate;
  final num sales;
  final PLRevenue revenue;
  final PLCancellationCharges cancellationCharges;
  final PLExpenses expenses;
  final num operatingProfit;
  final num? opmPercent;
  final PLOtherIncome otherIncome;
  final num totalOtherIncome;
  final num? interest;
  final PLDepreciation depreciation;
  final num profitBeforeTax;
  final num? tax;
  final num? taxPercent;
  final num netProfit;

  const ProfitLossHistoryColumn({
    this.label = '',
    this.fromDate = '',
    this.toDate = '',
    this.sales = 0,
    this.revenue = const PLRevenue(),
    this.cancellationCharges = const PLCancellationCharges(),
    this.expenses = const PLExpenses(),
    this.operatingProfit = 0,
    this.opmPercent,
    this.otherIncome = const PLOtherIncome(),
    this.totalOtherIncome = 0,
    this.interest,
    this.depreciation = const PLDepreciation(),
    this.profitBeforeTax = 0,
    this.tax,
    this.taxPercent,
    this.netProfit = 0,
  });

  factory ProfitLossHistoryColumn.fromJson(Map<String, dynamic> json) => ProfitLossHistoryColumn(
    label: json['label']?.toString() ?? '',
    fromDate: json['fromDate']?.toString() ?? '',
    toDate: json['toDate']?.toString() ?? '',
    sales: asNum(json['sales']),
    revenue: PLRevenue.fromJson(json['revenue'] as Map<String, dynamic>? ?? const {}),
    cancellationCharges: PLCancellationCharges.fromJson(
      json['cancellationCharges'] as Map<String, dynamic>? ?? const {},
    ),
    expenses: PLExpenses.fromJson(json['expenses'] as Map<String, dynamic>? ?? const {}),
    operatingProfit: asNum(json['operatingProfit']),
    opmPercent: asNumOrNull(json['opmPercent']),
    otherIncome: PLOtherIncome.fromJson(json['otherIncome'] as Map<String, dynamic>? ?? const {}),
    totalOtherIncome: asNum(json['totalOtherIncome']),
    interest: asNumOrNull(json['interest']),
    depreciation: PLDepreciation.fromJson(json['depreciation'] as Map<String, dynamic>? ?? const {}),
    profitBeforeTax: asNum(json['profitBeforeTax']),
    tax: asNumOrNull(json['tax']),
    taxPercent: asNumOrNull(json['taxPercent']),
    netProfit: asNum(json['netProfit']),
  );
}

/// GET /reports/profit-loss-history — one column per financial year (or
/// month) with data on file, oldest to newest, plus a trailing TTM column.
class ProfitLossHistory {
  final String? generatedAt;
  final String lodgeName;
  final List<ProfitLossHistoryColumn> columns;

  const ProfitLossHistory({this.generatedAt, this.lodgeName = '', this.columns = const []});

  factory ProfitLossHistory.fromJson(Map<String, dynamic> json) => ProfitLossHistory(
    generatedAt: asStringOrNull(json['generatedAt']),
    lodgeName: json['lodgeName']?.toString() ?? '',
    columns: (json['columns'] as List? ?? const [])
        .map((e) => ProfitLossHistoryColumn.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

/// The ten Screener-style P/L rows shown in the history table, in order —
/// mirrors PL_HISTORY_ROWS in ReportsPanel.jsx.
enum PLHistoryRowKind { money, percent }

class PLHistoryRowSpec {
  final String key;
  final String label;
  final PLHistoryRowKind kind;
  final bool emphasis;
  final num? Function(ProfitLossHistoryColumn) value;

  const PLHistoryRowSpec({
    required this.key,
    required this.label,
    this.kind = PLHistoryRowKind.money,
    this.emphasis = false,
    required this.value,
  });
}

final List<PLHistoryRowSpec> kPlHistoryRows = [
  PLHistoryRowSpec(key: 'sales', label: 'Sales', value: (c) => c.sales),
  PLHistoryRowSpec(key: 'expenses', label: 'Expenses', value: (c) => c.expenses.totalExpenses),
  PLHistoryRowSpec(
    key: 'operatingProfit',
    label: 'Operating Profit',
    emphasis: true,
    value: (c) => c.operatingProfit,
  ),
  PLHistoryRowSpec(
    key: 'opmPercent',
    label: 'OPM %',
    kind: PLHistoryRowKind.percent,
    value: (c) => c.opmPercent,
  ),
  PLHistoryRowSpec(key: 'totalOtherIncome', label: 'Other Income', value: (c) => c.totalOtherIncome),
  PLHistoryRowSpec(key: 'interest', label: 'Interest', value: (c) => c.interest),
  PLHistoryRowSpec(
    key: 'depreciation',
    label: 'Depreciation',
    value: (c) => c.depreciation.totalDepreciation,
  ),
  PLHistoryRowSpec(
    key: 'profitBeforeTax',
    label: 'Profit before tax',
    emphasis: true,
    value: (c) => c.profitBeforeTax,
  ),
  PLHistoryRowSpec(key: 'taxPercent', label: 'Tax %', kind: PLHistoryRowKind.percent, value: (c) => c.taxPercent),
  PLHistoryRowSpec(key: 'netProfit', label: 'Net Profit', emphasis: true, value: (c) => c.netProfit),
];
