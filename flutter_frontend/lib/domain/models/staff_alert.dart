import 'json.dart';

/// One row in the staff alerts bell — the Flutter mirror of the alert shape
/// every web hook (useCheckinAlerts, useCoverageAlerts, useOpenIssues, …)
/// settles on before handing it to StaffAlertsBell.jsx. `category` is one of
/// enquiry | checkin | checkout | order | workOrder | coverage | housekeeping | reports
/// — same keys as CATEGORY_META/CATEGORY_ORDER there, so the two clients
/// group and order alerts the same way.
class StaffAlert {
  final String id;
  final String category;
  final String message;
  final bool urgent;

  /// A small button on the row that takes staff to the screen where the alert
  /// is handled (an enquiry's "View"). Null on alerts with nowhere to go.
  final String? actionLabel;

  const StaffAlert({
    required this.id,
    required this.category,
    required this.message,
    this.urgent = false,
    this.actionLabel,
  });
}

/// GET /bookings/checkin-alerts and /bookings/checkout-alerts — a room's
/// stay, overdue or not, before it's folded into a [StaffAlert].
class CheckAlert {
  final int bookingRoomId;
  final String message;
  final bool overdue;

  const CheckAlert({
    required this.bookingRoomId,
    required this.message,
    this.overdue = false,
  });

  factory CheckAlert.fromJson(Map<String, dynamic> json) => CheckAlert(
    bookingRoomId: asInt(json['bookingRoomId']),
    message: asStringOrNull(json['message']) ?? '',
    overdue: asBool(json['overdue']),
  );
}

/// GET /bookings/overstay-conflicts — a guest still in a room past check-out
/// while the next guest booked into that room is due (today, overdue or
/// tomorrow). Shown once per login to booking staff.
class OverstayConflict {
  final int bookingRoomId;
  final String roomNumber;
  final String guestName;
  final String checkOutDate;
  final int overstayNights;
  final String nextGuestName;
  final String nextCheckInDate;

  const OverstayConflict({
    required this.bookingRoomId,
    required this.roomNumber,
    required this.guestName,
    required this.checkOutDate,
    required this.overstayNights,
    required this.nextGuestName,
    required this.nextCheckInDate,
  });

  factory OverstayConflict.fromJson(Map<String, dynamic> json) => OverstayConflict(
    bookingRoomId: asInt(json['bookingRoomId']),
    roomNumber: asStringOrNull(json['roomNumber']) ?? '',
    guestName: asStringOrNull(json['guestName']) ?? 'Guest',
    checkOutDate: asStringOrNull(json['checkOutDate']) ?? '',
    overstayNights: asInt(json['overstayNights']),
    nextGuestName: asStringOrNull(json['nextGuestName']) ?? 'Guest',
    nextCheckInDate: asStringOrNull(json['nextCheckInDate']) ?? '',
  );
}
