import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import '../models/booking_edit.dart';
import '../models/booking.dart';
import '../models/draft.dart';
import '../models/guest_match.dart';
import '../models/invoice_window.dart';
import '../models/overstay.dart';
import '../models/quote.dart';
import '../models/room.dart';
import '../models/scanned_guest.dart';
import '../models/staff_alert.dart';
import '../models/tape_chart.dart';

abstract class BookingRepository {
  Future<List<Room>> availableRooms(String checkInDate, String? checkOutDate);

  /// The tape chart's own fetch — every active room plus every stay, draft
  /// and cancellation touching [startDate, endDate).
  Future<TapeChartData> tapeChart({
    required String startDate,
    required String endDate,
  });

  Future<Quote> priceQuote({
    required int roomId,
    required String checkInDate,
    required String? checkOutDate,
    String? chargeIds,
    num? basePriceOverride,
    num? discountAmount,
    List<int>? bedIds,
  });

  /// The multi-room variant — one call for every room on the booking, each
  /// possibly with its own dates, discount apportioned across them
  /// server-side.
  Future<MultiRoomQuote> multiRoomPriceQuote({
    required List<Map<String, dynamic>> rooms,
    required String checkInDate,
    required String? checkOutDate,
    num? discountAmount,
  });

  /// The bed picker's own fetch for a dormitory room and a chosen stay.
  Future<AvailableBeds> availableBeds({
    required int roomId,
    required String checkInDate,
    required String? checkOutDate,
  });

  /// The register over a date range. Both ends optional; omitting them asks
  /// for the server's own default window.
  Future<List<Booking>> bookings({String? fromDate, String? toDate});

  Future<Booking> booking(int id);
  Future<List<BookingEdit>> bookingEdits(int id);

  /// Today's arrivals, due soon or already overdue.
  Future<List<CheckAlert>> checkinAlerts();

  /// Rooms whose check-out is due soon or already overdue.
  Future<List<CheckAlert>> checkoutAlerts();

  /// Rooms where a guest overstays into the next guest's booking.
  Future<List<OverstayConflict>> overstayConflicts();

  /// Guests this property has had before, matched on a partly-typed name.
  Future<List<GuestMatch>> searchGuests(String query);

  /// AI reads ID card photos. Online only — never queued by the offline desk.
  Future<List<ScannedGuest>> scanIds(List<XFile> photos);

  /// The primary guest's uploaded ID proof, raw bytes plus content type.
  Future<Response<List<int>>> idProof(int bookingId);

  Future<Response<List<int>>> guestIdProof(int bookingId, int guestId);

  Future<Booking> createBooking(FormData form);

  Future<Booking> checkIn(int id, FormData form);

  /// Rooms free for an edit — this booking's own occupancy excluded, so the
  /// room it is already in reads as free rather than conflicting with
  /// itself.
  Future<List<Room>> availableRoomsForBooking(
    int bookingId, {
    required String? checkOutDate,
    String? checkInDate,
  });

  /// Correct a booking already on file.
  Future<Booking> updateBooking(int id, FormData form);

  /// [updateBooking] that also reports the invoice restatement.
  Future<BookingRevision> reviseBooking(int id, FormData form);

  /// Dates a billed stay may move within; null if it has no issued invoice.
  Future<InvoiceEditWindow?> invoiceEditWindow(int id);

  Future<PastWindow> pastWindow(String billingSide);

  /// Record a stay that already happened; returns the new booking id.
  Future<int> createPastBooking(FormData form);

  /// Whether the guest has stayed past the booked nights.
  Future<Overstay> overstay(int id);

  Future<Booking> checkOut(int id, Map<String, dynamic> body);

  /// Bill an overstay's extra nights: the room's check-out moves to
  /// [checkOutDate] (YYYY-MM-DD).
  Future<void> extendOverstay(int id, int roomId, String checkOutDate);

  /// One room of a multi-room stay, checked out on its own while the rest
  /// stay in.
  Future<Overstay> roomOverstay(int id, int roomId);

  Future<Booking> checkOutRoom(int id, int roomId, Map<String, dynamic> body);

  /// Call off a reservation. Only a BOOKED stay can be cancelled. [body]
  /// settles whatever advance was on file.
  Future<Booking> cancel(int id, [Map<String, dynamic>? body]);

  /// Send the guest their booking confirmation on WhatsApp; the map carries
  /// the server's `status` ('sent' / 'failed' / 'skipped') and any `error`.
  Future<Map<String, dynamic>> sendWhatsApp(int id);

  /// Every parked booking on this property.
  Future<List<BookingDraft>> drafts();

  Future<BookingDraft> draft(int id);

  Future<BookingDraft> createDraft(Map<String, dynamic> form);

  Future<BookingDraft> updateDraft(int id, Map<String, dynamic> form);

  Future<void> deleteDraft(int id);
}
