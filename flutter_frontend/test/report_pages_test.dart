// A report page shows figures and findings; the rows open on request. Drawn at
// phone size, so an overflow or a broken layout fails here.
import 'package:checkin_karo/domain/models/bar.dart';
import 'package:checkin_karo/domain/models/invoice.dart';
import 'package:checkin_karo/screens/reports/bills_report_panel.dart';
import 'package:checkin_karo/screens/reports/report_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the Bills page shows figures, and the list only on request', (tester) async {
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
    expect(find.textContaining('billed on credit'), findsOneWidget);

    await tester.ensureVisible(find.text('View details: all bills'));
    await tester.tap(find.text('View details: all bills'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportDataTable), findsOneWidget);
    expect(find.text('INV-77'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
