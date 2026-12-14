import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:checkin_karo/widgets/id_proof_fields.dart';

void main() {
  testWidgets('a captured card can be removed before reading', (tester) async {
    final cards = [XFile('a.jpg'), XFile('b.jpg')];
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final more = reviewScanCards(context, cards);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pumpAndSettle();
    expect(cards.map((c) => c.path), ['b.jpg']);
    expect(find.text('1 card captured'), findsOneWidget);

    await tester.tap(find.text('Read ID'));
    await tester.pumpAndSettle();
    expect(await more, false);
  });
}
