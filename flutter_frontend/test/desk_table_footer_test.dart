import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:checkin_karo/widgets/desk_table.dart';

void main() {
  testWidgets('footer follows a short list and sticks to the bottom of a long one', (tester) async {
    tester.view.physicalSize = const Size(1200, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<Rect> footer(int rows) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: DeskTablePage(
            top: const [],
            table: DeskTable(
              columns: const [DeskColumn('Name', 200)],
              rows: [for (var i = 0; i < rows; i++) const DeskRow(cells: [DeskText('row')])],
              footer: const DeskRow(cells: [DeskText('Total')]),
            ),
          ),
        ),
      ));
      return tester.getRect(find.text('Total'));
    }

    expect((await footer(1)).bottom, lessThan(150));
    expect((await footer(100)).bottom, greaterThan(560));
    expect(tester.takeException(), isNull);
  });
}
