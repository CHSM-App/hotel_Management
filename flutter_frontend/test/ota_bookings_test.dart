import 'package:checkin_karo/domain/models/booking.dart';
import 'package:checkin_karo/domain/models/channel_manager.dart';
import 'package:checkin_karo/domain/models/me.dart';
import 'package:checkin_karo/domain/models/tape_chart.dart';
import 'package:checkin_karo/widgets/ota_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// What the server sends for an online booking (see backend mapBooking and the
// tape chart select).
Map<String, dynamic> _otaStay() => {
  'id': '544',
  'roomId': '7',
  'guestName': 'Test Guest',
  'checkInDate': '2027-01-10',
  'checkOutDate': '2027-01-12',
  'status': 'BOOKED',
  'totalPrice': 3000,
  'source': 'OTA',
  'channel': 'booking.com',
  'externalBookingId': 'BDC-7001',
  'cmBookingId': 'CM-BDC-7001',
};

void main() {
  group('models', () {
    test('a tape chart stay from a platform carries its source and ids', () {
      final b = TapeChartBooking.fromJson(_otaStay());
      expect(b.isOta, isTrue);
      expect(b.channel, 'booking.com');
      expect(b.externalBookingId, 'BDC-7001');
    });

    test('a desk stay is DIRECT and has no platform ids', () {
      final b = TapeChartBooking.fromJson({'id': 1, 'roomId': 2, 'guestName': 'Walk In'});
      expect(b.isOta, isFalse);
      expect(b.source, 'DIRECT');
      expect(b.externalBookingId, isNull);
    });

    test('the chart search reaches the platform booking number, in any case', () {
      final fields = TapeChartBooking.fromJson(_otaStay()).searchFields;
      expect(fields, contains('bdc-7001'));
      expect(fields, contains('cm-bdc-7001'));
    });

    test('a booking carries everything the platform sent with it', () {
      final b = Booking.fromJson({
        ..._otaStay(),
        'specialRequests': 'late arrival',
        'payAtHotel': false,
        'otaCommission': 450,
        'otaPrepaidAmount': 3000,
        'mealPlan': 'CP',
        'guestEmail': 'a@b.c',
        'guestAddress': '12 MG Road, Pune',
        'otaBookedOn': '2026-12-02 15:30:00',
        'otaTax': 321.43,
        'otaTcs': 5.38,
        'otaTds': 1.08,
      });
      expect(b.isOta, isTrue);
      expect(b.payAtHotel, isFalse);
      expect(b.mealPlan, 'CP');
      expect(b.guestAddress, '12 MG Road, Pune');
      expect(b.otaTcs, 5.38);
    });

    test('a prepaid booking is not asked for the room money again', () {
      final prepaid = Booking.fromJson({..._otaStay(), 'otaPrepaidAmount': 3000});
      final atHotel = Booking.fromJson({..._otaStay(), 'payAtHotel': true});
      expect(prepaid.outstandingBeforeTax, 0);
      expect(atHotel.outstandingBeforeTax, 3000);
    });

    test('extras bought at the hotel stay due on a prepaid booking', () {
      final b = Booking.fromJson({..._otaStay(), 'otaPrepaidAmount': 3000, 'lateCheckoutCharge': 300});
      expect(b.outstandingBeforeTax, 300);
    });

    test('the add-on switch is read from the property settings, off by default', () {
      Lodge lodge(Map<String, dynamic> extra) => Lodge.fromJson({'id': 1, 'name': 'Renuka Palace', ...extra});
      expect(lodge({}).channelManager, isFalse);
      expect(lodge({'settings': <String, dynamic>{}}).channelManager, isFalse);
      expect(lodge({'settings': {'channelManager': true}}).channelManager, isTrue);
    });

    test('the owner screen state parses, and its badge counts a failing push', () {
      final s = ChannelState.fromJson({
        'configured': true,
        'connection': {'hotelCode': 'HRP', 'isEnabled': true, 'errorCount': 2, 'lastError': 'Aiosell is down'},
        'maps': [
          {'roomCode': '1', 'categoryId': '2', 'rateplanCodes': 'std-d-ep'},
        ],
        'categories': [
          {'id': '2', 'name': 'Standard'},
        ],
        'attention': [
          {'id': '9', 'channel': 'goibibo', 'bookingId': 'G1', 'action': 'book', 'message': 'No free room'},
        ],
      });
      expect(s.connection!.hotelCode, 'HRP');
      expect(s.connection!.errorCount, 2);
      expect(s.maps.single.categoryId, 2);
      expect(s.attention.single.bookingId, 'G1');
      expect(const ChannelAttentionCount(count: 2, pushFailing: true).badge, 3);
      expect(const ChannelAttentionCount().badge, 0);
    });

    test('a room map is sent without surrounding spaces', () {
      expect(const ChannelRoomMap(roomCode: ' 1 ', categoryId: 2).toJson()['roomCode'], '1');
    });
  });

  group('platform names', () {
    test('known platforms have their desk name, letter and colour', () {
      expect(channelInfo('booking.com').name, 'Booking.com');
      expect(channelInfo('GOMMT').name, 'MakeMyTrip');
      expect(channelInfo('goibibo').letter, 'G');
    });

    test('an unknown platform still gets a chip: its first letter', () {
      final info = channelInfo('akbartravels.com');
      expect(info.name, 'akbartravels.com');
      expect(info.letter, 'A');
      expect(channelInfo(null).name, 'Online');
    });

    test('the meal plan reads in words', () {
      expect(mealPlanLabel('CP'), 'Breakfast included');
      expect(mealPlanLabel('EP'), 'Room only');
      expect(mealPlanLabel(null), isNull);
    });
  });

  group('widgets', () {
    Widget host(Widget child) => MaterialApp(home: Scaffold(body: Center(child: child)));

    testWidgets('the chart chip shows the platform letter', (tester) async {
      await tester.pumpWidget(host(const OtaChip(channel: 'goibibo')));
      expect(find.text('G'), findsOneWidget);
    });

    testWidgets('the pill names the platform, and draws nothing for a desk booking', (tester) async {
      await tester.pumpWidget(host(const OtaPill(isOta: true, channel: 'gommt')));
      expect(find.text('MakeMyTrip'), findsOneWidget);
      await tester.pumpWidget(host(const OtaPill(isOta: false, channel: 'gommt')));
      expect(find.text('MakeMyTrip'), findsNothing);
    });

    testWidgets('tapping the reference copies the platform booking number', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      await tester.pumpWidget(
        host(const OtaRef(channel: 'booking.com', externalBookingId: 'BDC-7001', cmBookingId: 'CM-1', withItinerary: true)),
      );
      expect(find.text('Booking.com ref'), findsOneWidget);
      expect(find.text('Itinerary CM-1'), findsOneWidget);

      await tester.tap(find.text('BDC-7001'));
      await tester.pump();
      expect(copied, 'BDC-7001');
      expect(find.text('Copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2)); // let the "Copied" timer finish
    });

    testWidgets('no reference is drawn for a booking with no platform id', (tester) async {
      await tester.pumpWidget(host(const OtaRef(channel: 'booking.com', externalBookingId: null)));
      expect(find.byType(InkWell), findsNothing);
    });
  });
}
