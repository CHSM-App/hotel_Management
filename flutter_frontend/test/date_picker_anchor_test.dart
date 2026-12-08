import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:checkin_karo/widgets/compact_date_picker.dart';

void main() {
  testWidgets('a calendar opens under the field that was tapped', (t) async {
    trackTapsForDatePickers();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Align(
              alignment: Alignment.topRight,
              child: InkWell(
                onTap: () => showAppDatePicker(
                  context: context,
                  initialDate: DateTime(2026, 12, 8),
                  firstDate: DateTime(2026),
                  lastDate: DateTime(2027),
                ),
                child: const SizedBox(width: 200, height: 48, child: Text('From')),
              ),
            ),
          ),
        ),
      ),
    );
    final field = t.getRect(find.byType(InkWell));
    await t.tap(find.text('From'));
    await t.pumpAndSettle();

    final month = t.getRect(find.text('December 2026'));
    expect(month.top, greaterThan(field.bottom));
    expect(month.top, lessThan(field.bottom + 40));
    expect(find.byType(Dialog), findsNothing);
  });
}
