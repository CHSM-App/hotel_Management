import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:checkin_karo/domain/models/scanned_guest.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:checkin_karo/domain/models/booking.dart';
import 'package:checkin_karo/domain/models/draft.dart';
import 'package:checkin_karo/domain/models/guest_match.dart';
import 'package:checkin_karo/domain/models/invoice_window.dart';
import 'package:checkin_karo/domain/models/overstay.dart';
import 'package:checkin_karo/domain/models/quote.dart';
import 'package:checkin_karo/domain/models/room.dart';
import 'package:checkin_karo/domain/models/staff_alert.dart';
import 'package:checkin_karo/domain/models/tape_chart.dart';
import 'package:checkin_karo/domain/repository/booking_repo.dart';
import 'package:checkin_karo/presentation/providers/repository_provider.dart';
import 'package:checkin_karo/presentation/providers/view_model_provider.dart';
import 'package:checkin_karo/screens/bookings/tape_chart.dart';
import 'package:checkin_karo/domain/models/booking_edit.dart';

/// A repository that hands back a few rooms in one category and counts every
/// `tapeChart` fetch, so the test can tell whether dragging near the far edge
/// actually asks the server for a wider window rather than just relying on
/// it.
class _FakeBookingRepository implements BookingRepository {
  int tapeChartCalls = 0;

  @override
  Future<TapeChartData> tapeChart({
    required String startDate,
    required String endDate,
  }) async {
    tapeChartCalls++;
    return TapeChartData(
      rooms: [
        for (var i = 1; i <= 6; i++)
          TapeChartRoom(
            id: i,
            roomNumber: '10$i',
            floor: '1',
            categoryName: 'Standard',
          ),
      ],
      bookings: const [],
    );
  }

  @override
  Future<List<Room>> availableRooms(String checkInDate, String? checkOutDate) =>
      throw UnimplementedError();

  @override
  Future<Quote> priceQuote({
    required int roomId,
    required String checkInDate,
    required String? checkOutDate,
    String? chargeIds,
    num? basePriceOverride,
    num? discountAmount,
    List<int>? bedIds,
  }) => throw UnimplementedError();

  @override
  Future<MultiRoomQuote> multiRoomPriceQuote({
    required List<Map<String, dynamic>> rooms,
    required String checkInDate,
    required String? checkOutDate,
    num? discountAmount,
  }) => throw UnimplementedError();

  @override
  Future<AvailableBeds> availableBeds({
    required int roomId,
    required String checkInDate,
    required String? checkOutDate,
  }) => throw UnimplementedError();

  @override
  Future<List<Booking>> bookings({String? fromDate, String? toDate}) =>
      throw UnimplementedError();

  @override
  Future<Booking> booking(int id) => throw UnimplementedError();

  @override
  Future<List<CheckAlert>> checkinAlerts() async => const [];

  @override
  Future<List<CheckAlert>> checkoutAlerts() async => const [];

  @override
  Future<List<OverstayConflict>> overstayConflicts() async => const [];

  @override
  Future<List<ScannedGuest>> scanIds(List<XFile> photos) async => const [];

  @override
  Future<List<GuestMatch>> searchGuests(String query) =>
      throw UnimplementedError();

  @override
  Future<Response<List<int>>> idProof(int bookingId) =>
      throw UnimplementedError();

  @override
  Future<Response<List<int>>> guestIdProof(int bookingId, int guestId) =>
      throw UnimplementedError();

  @override
  Future<Booking> createBooking(FormData form) => throw UnimplementedError();

  @override
  Future<Booking> checkIn(int id, FormData form) => throw UnimplementedError();

  @override
  Future<List<Room>> availableRoomsForBooking(
    int bookingId, {
    required String? checkOutDate,
    String? checkInDate,
  }) => throw UnimplementedError();

  @override
  Future<Booking> updateBooking(int id, FormData form) =>
      throw UnimplementedError();

  @override
  Future<BookingRevision> reviseBooking(int id, FormData form) =>
      throw UnimplementedError();

  @override
  Future<InvoiceEditWindow?> invoiceEditWindow(int id) =>
      throw UnimplementedError();

  @override
  Future<PastWindow> pastWindow(String billingSide) =>
      throw UnimplementedError();

  @override
  Future<int> createPastBooking(FormData form) => throw UnimplementedError();

  @override
  Future<Overstay> overstay(int id) => throw UnimplementedError();

  @override
  Future<List<BookingEdit>> bookingEdits(int id) async => const [];

  @override
  Future<void> extendOverstay(int id, int roomId, String checkOutDate) => throw UnimplementedError();

  @override
  Future<Booking> checkOut(int id, Map<String, dynamic> body) =>
      throw UnimplementedError();

  @override
  Future<Booking> cancel(int id, [Map<String, dynamic>? body]) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> sendWhatsApp(int id) =>
      throw UnimplementedError();

  @override
  Future<Overstay> roomOverstay(int id, int roomId) =>
      throw UnimplementedError();

  @override
  Future<Booking> checkOutRoom(int id, int roomId, Map<String, dynamic> body) =>
      throw UnimplementedError();

  @override
  Future<List<BookingDraft>> drafts() => throw UnimplementedError();

  @override
  Future<BookingDraft> draft(int id) => throw UnimplementedError();

  @override
  Future<BookingDraft> createDraft(Map<String, dynamic> form) =>
      throw UnimplementedError();

  @override
  Future<BookingDraft> updateDraft(int id, Map<String, dynamic> form) =>
      throw UnimplementedError();

  @override
  Future<void> deleteDraft(int id) => throw UnimplementedError();
}

/// A horizontally scrollable strip that a desk could actually drag: not the
/// date header or the decorative scrollbar strip (both `NeverScrollableScrollPhysics`,
/// or too narrow to have anything to scroll), and not some unrelated strip
/// elsewhere on the screen with nothing to overflow into.
Finder _findDraggableRoomRow(WidgetTester tester) {
  final candidates = find.byWidgetPredicate(
    (w) =>
        w is Scrollable &&
        w.axisDirection == AxisDirection.right &&
        w.physics is! NeverScrollableScrollPhysics,
  );
  for (var i = 0; i < candidates.evaluate().length; i++) {
    final state = tester.state<ScrollableState>(candidates.at(i));
    if (state.position.maxScrollExtent > 0) return candidates.at(i);
  }
  throw StateError('no draggable room row found');
}

void main() {
  testWidgets(
    'dragging a room row near the far edge grows the chart window',
    (tester) async {
      final repo = _FakeBookingRepository();
      final container = ProviderContainer(
        overrides: [bookingRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: TapeChart())),
        ),
      );
      await tester.pumpAndSettle();

      final before = container.read(bookingViewModelProvider);
      expect(before.chart.hasValue, isTrue, reason: 'initial fetch should land');
      expect(before.chartTo.difference(before.chartFrom).inDays, 30);

      final row = _findDraggableRoomRow(tester);

      // A drag hard enough, and long enough, to cross several near-edge
      // thresholds in a row — the same as a desk dragging their thumb across
      // the chart rather than nudging it once.
      for (var i = 0; i < 6; i++) {
        await tester.drag(row, const Offset(-500, 0));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();

      final after = container.read(bookingViewModelProvider);
      expect(
        after.chartTo.difference(after.chartFrom).inDays,
        greaterThan(30),
        reason: 'dragging near the far edge should have grown the window '
            'past its initial 30 days',
      );
      expect(repo.tapeChartCalls, greaterThan(1));
    },
  );
}
