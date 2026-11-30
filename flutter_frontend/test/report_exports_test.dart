// Builds the report files from sample server data. A table whose rows or totals
// do not match its columns fails here, not on the owner's screen.
import 'package:flutter_test/flutter_test.dart';
import 'package:checkin_karo/domain/models/report.dart';
import 'package:checkin_karo/screens/reports/booking_register_rows.dart';
import 'package:checkin_karo/screens/reports/booking_report_pdf.dart';
import 'package:checkin_karo/screens/reports/gst_report_excel.dart';
import 'package:checkin_karo/screens/reports/gst_report_pdf.dart';
import 'package:checkin_karo/screens/reports/profit_loss_export.dart';

const _section = {'stream': 'BAR', 'label': 'Bar', 'bills': 1, 'taxable': 100, 'gst': 5, 'nonGst': 50, 'billed': 155, 'netRevenue': 145};
const _sales = {'rows': [_section], 'totals': _section, 'roundOff': 0.5, 'totalBilled': 155.5};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the P&L statement re-adds to net profit', () async {
    final report = ProfitLossReport.fromJson({
      'fromDate': '2026-09-01', 'toDate': '2026-09-30', 'lodgeName': 'Test',
      'revenue': {'roomRevenue': 500, 'barRevenue': 145, 'serviceRevenue': 55, 'totalRevenue': 700, 'byStream': _sales},
      'cancellationCharges': {'total': 100}, 'sales': 800, 'expenses': {'totalExpenses': 300}, 'operatingProfit': 500,
      'otherIncome': {'totalOtherIncome': 40}, 'interest': 20, 'depreciation': {'totalDepreciation': 60},
      'profitBeforeTax': 460, 'tax': null, 'netProfit': 460,
    });
    final lines = plStatement(report);
    final income = lines.takeWhile((l) => !l.strong).fold<num>(0, (s, l) => s + l.value!);
    expect(income, report.sales);
    final bridge = lines.skipWhile((l) => !l.strong).where((l) => !l.strong).fold<num>(report.sales, (s, l) => s + (l.value ?? 0));
    expect(bridge, report.netProfit);
    expect(await ProfitLossPdf.build(report), isNotEmpty);
    expect(ProfitLossExcel.build(report), isNotEmpty);
  });

  test('GST files carry the taxable value the server sends', () async {
    const totals = {'count': 1, 'taxableValue': 100, 'nonGstValue': 50, 'nonGstBillValue': 10, 'cgstAmount': 2.5, 'sgstAmount': 2.5, 'roundOff': 0.5, 'totalAmount': 155.5};
    final report = GstSummaryReport.fromJson({
      'fromDate': '2026-09-01', 'toDate': '2026-09-30', 'totals': totals, 'byDocumentType': {'TAX_INVOICE': totals},
      'byStream': _sales, 'manualSales': {'count': 1, 'amount': 118, 'tax': 18},
      'invoices': [{'id': -1, 'invoiceNumber': 'BAR-1', 'taxableValue': 100, 'nonGstValue': 50, 'sections': ['Bar'], 'totalAmount': 155.5}],
    });
    expect(report.totals.taxableValue, 100);
    expect(await GstReportPdf.build(report), isNotEmpty);
    expect(GstReportExcel.build(report), isNotEmpty);
  });

  test('booking register rows and totals match its columns', () async {
    final report = BookingsReport.fromJson({
      'fromDate': '2026-09-01', 'toDate': '2026-09-30', 'lodgeName': 'Test',
      'bookings': [{'id': 1, 'status': 'CHECKED_OUT', 'checkInDate': '2026-09-01', 'checkOutDate': '2026-09-03', 'nights': 2, 'roomNights': 4,
        'invoiceNumber': '1', 'billedAmount': 4200, 'advanceAmount': 3000, 'advancePaid': 3000, 'balanceCollected': 500, 'creditAmount': 700, 'balanceDue': 0}],
      'summary': {'roomNights': 4},
    });
    expect(registerRow(report.bookings.first).length, kRegisterColumns.length);
    expect(registerTotalsRow(report.summary, report.summary.bills, report.bookings).length, kRegisterColumns.length);
    expect(await BookingReportPdf.build(report), isNotEmpty);
  });
}
