import 'json.dart';

/// Whether a guest has stayed past the nights they were booked for —
/// GET /bookings/:id/overstay.
///
/// Asked before every checkout: a guest who left on time never sees the
/// question. There is no late-checkout fee; an overstay is billed as ordinary
/// nights (the desk answers yes) or left as booked (no).
class Overstay {
  final int bookingId;

  /// The instant the room was due back — checkout time on the departure date,
  /// or 24h-per-night from arrival on an HOUR_24 property.
  final DateTime? deadline;

  final int plannedNights;

  /// The booked check-out date and today, both YYYY-MM-DD at the property, and
  /// the rate the extra nights are priced at (the stay's last night).
  final String? checkOutDate;
  final String? today;

  /// The property's check-out time, HH:MM:SS.
  final String? checkOutTime;
  final num lastNightRate;

  /// Whole nights stayed past the booked check-out (0 = no overstay), what they
  /// come to at the last night's rate, and a stay already booked into the room.
  final int overstayNights;
  final num overstayAmount;
  final int? roomId;
  final String? roomNumber;
  final String? conflictGuest;
  final String? conflictFrom;

  const Overstay({
    required this.bookingId,
    this.deadline,
    this.plannedNights = 0,
    this.checkOutDate,
    this.today,
    this.checkOutTime,
    this.lastNightRate = 0,
    this.overstayNights = 0,
    this.overstayAmount = 0,
    this.roomId,
    this.roomNumber,
    this.conflictGuest,
    this.conflictFrom,
  });

  factory Overstay.fromJson(Map<String, dynamic> json) => Overstay(
    bookingId: asInt(json['bookingId']),
    deadline: DateTime.tryParse(asStringOrNull(json['deadline']) ?? ''),
    plannedNights: asInt(json['plannedNights']),
    checkOutDate: asStringOrNull(json['checkOutDate']),
    today: asStringOrNull(json['today']),
    checkOutTime: asStringOrNull(json['checkOutTime']),
    lastNightRate: asNum(json['lastNightRate']),
    overstayNights: asInt(json['overstayNights']),
    overstayAmount: asNum(json['overstayAmount']),
    roomId: asIntOrNull(json['roomId']),
    roomNumber: asStringOrNull(json['roomNumber']),
    conflictGuest: asStringOrNull((json['overstayConflict'] as Map?)?['guestName']),
    conflictFrom: asStringOrNull((json['overstayConflict'] as Map?)?['checkInDate']),
  );
}
