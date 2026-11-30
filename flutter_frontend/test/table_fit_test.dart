import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:checkin_karo/widgets/desk_table.dart';

void main() {
  testWidgets('a slightly narrow window shrinks the table instead of scrolling it', (tester) async {
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const table = DeskTable(
      minScale: 0.85,
      columns: [DeskColumn('A', 630), DeskColumn('B', 630)],
      rows: [DeskRow(cells: [Text('a'), Text('b')])],
    );
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DeskTablePage(top: [], table: table))));
    final sideways = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .firstWhere((s) => s.position.axis == Axis.horizontal);
    expect(sideways.position.maxScrollExtent, 0);
    expect(tester.takeException(), isNull);
  });
}
