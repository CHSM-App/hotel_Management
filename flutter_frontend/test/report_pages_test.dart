// A report page shows figures, charts and findings, never the rows. Drawn at
// phone and desktop sizes, so an overflow or a broken layout fails here.
import 'package:checkin_karo/domain/models/bar.dart';
import 'package:checkin_karo/domain/models/invoice.dart';
import 'package:checkin_karo/screens/reports/bills_report_panel.dart';
import 'package:checkin_karo/screens/reports/overview_report_panel.dart';
import 'package:checkin_karo/screens/reports/report_kit.dart';
import 'package:checkin_karo/screens/reports/report_links.dart';
import 'package:checkin_karo/screens/reports/report_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the Bills page shows figures and no rows', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final bill = Invoice.fromJson({
      'id': 1, 'invoiceNumber': 'INV-77', 'status': 'ISSUED', 'totalAmount': 1500, 'creditAmount': 500,
      'documentType': 'TAX_INVOICE', 'createdAt': '2026-09-02T10:00:00.000Z', 'guestName': 'Asha', 'kind': 'STAY',
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          billRegisterProvider(('2026-09-01', '2026-09-30'))
              .overrideWith((ref) async => (invoices: [bill], barBills: const <BarBillRow>[], barError: null)),
        ],
        child: const MaterialApp(home: Scaffold(body: BillsReportPanel(fromDate: '2026-09-01', toDate: '2026-09-30'))),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ReportDataTable), findsNothing);
    expect(find.text('INV-77'), findsNothing);
    expect(find.textContaining('billed on credit'), findsWidgets);
    expect(find.text('Total billed'), findsOneWidget);
    // No link layer here, so no figure pretends to be one.
    expect(find.textContaining('Open '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('indirect sales are the issued bills of online bookings, by platform', () {
    Invoice bill(String status, num total, String? channel) =>
        Invoice.fromJson({'id': 1, 'status': status, 'totalAmount': total, 'otaChannel': channel});
    expect(
      indirectSales([bill('ISSUED', 100, 'agoda'), bill('ISSUED', 50, 'agoda'), bill('VOID', 9, 'agoda'), bill('ISSUED', 70, null)]),
      {'Agoda': 150},
    );
  });

  test('a pie keeps six slices at most, the rest as Others', () {
    final slices = topSlices([for (var i = 1; i <= 9; i++) ('c$i', i), ('none', 0)]);
    expect(slices.length, 6);
    expect(slices.first, ('c9', 9));
    expect(slices.last, ('Others', 10));
  });

  for (final width in [375.0, 1440.0]) {
    testWidgets('figures and a pie fit at ${width.round()}px, linking only where allowed', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? opened;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ReportLinks(
            allowed: const {'expenses'},
            open: (k) => opened = k,
            child: const InsightPage(children: [
              MetricGrid([
                Metric(label: 'Direct sales', value: '₹12,34,56,789', icon: Icons.sell, hero: true, link: 'acc-sales', current: 5, prior: 4),
                Metric(label: 'Expenses', value: '₹900', icon: Icons.sell, link: 'expenses', note: 'A longer note that has to wrap onto a second line'),
              ]),
              ChartGrid([
                PieCard(title: 'Expenses by category', entries: [('Electricity and water charges', 123456789), ('Salaries', 5)]),
                BarsCard(title: 'Costs', rows: [('Salaries', 5)]),
                ColumnsCard(title: 'Over time', firstName: 'Sales', secondName: 'Expenses', columns: [('2025', 5, 4), ('2026', 7, 2)]),
              ]),
              RegisterLinks(['acc-sales', 'expenses']),
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Open Sales'), findsNothing);
      expect(find.text('Open Expenses'), findsOneWidget);
      await tester.ensureVisible(find.text('Expenses').first);
      await tester.tap(find.text('Expenses').first);
      expect(opened, 'expenses');
    });
  }
}
