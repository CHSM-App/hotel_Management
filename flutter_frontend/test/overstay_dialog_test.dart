import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:checkin_karo/domain/models/overstay.dart';
import 'package:checkin_karo/screens/bookings/overstay_dialog.dart';

void main() {
  testWidgets('overstay dialog: fits a phone, closes only by button, answers', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    OverstayAnswer? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await showDialog<OverstayAnswer>(
              context: context,
              barrierDismissible: false,
              builder: (_) => OverstayDialog(
                late: const Overstay(
                  bookingId: 1,
                  plannedNights: 1,
                  checkOutDate: '2020-12-16',
                  checkOutTime: '11:00:00',
                  lastNightRate: 1300,
                  roomNumber: '4',
                ),
                booked: DateTime(2020, 12, 16),
                today: DateTime(2020, 12, 30),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(2, 2));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Charge 14 extra nights'), findsOneWidget);

    await tester.ensureVisible(find.text('Charge booked nights only'));
    await tester.tap(find.text('Charge booked nights only'));
    await tester.pump();
    await tester.ensureVisible(find.text('Make bill'));
    await tester.tap(find.text('Make bill'));
    await tester.pumpAndSettle();
    expect(answer?.addNights, false);
    expect(answer?.leftOn, '2020-12-30');
  });
}
