// The findings a report page shows, and exports big enough to need many pages
// (the lists now live only there, so they must never fail on a busy month).
import 'package:checkin_karo/domain/models/report.dart';
import 'package:checkin_karo/screens/reports/bills_report_export.dart';
import 'package:checkin_karo/screens/reports/food_order_report_excel.dart';
import 'package:checkin_karo/screens/reports/food_order_report_pdf.dart';
import 'package:checkin_karo/screens/reports/report_insights.dart';
import 'package:excel/excel.dart' as xl;
import 'package:flutter_test/flutter_test.dart';

BillRegisterLine line(int n, {bool isVoid = false, num amount = 100, num credit = 0, String source = 'Room'}) => (
  number: '$n', sortKey: '$n', date: '1 Sept 2026', source: source, stream: 'room', party: 'Guest $n', room: '101',
  document: 'Tax invoice', isVoid: isVoid, amount: amount, credit: credit, creditParty: '', search: '',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('void bills are listed but never counted', () {
    final stats = billStats([line(1, credit: 40), line(2, source: 'Bar counter', amount: 300), line(3, isVoid: true)]);
    expect((stats.count, stats.voided, stats.total, stats.credit), (2, 1, 400, 40));
    expect(stats.bySource.first.key, 'Bar counter');
  });

  test('a period is compared with the same number of days before it', () {
    final c = comparePeriods(
      [
        (date: '2026-09-05', category: 'Power', amount: 900),
        (date: '2026-09-10', category: 'Soap', amount: 100),
        (date: '2026-08-20', category: 'Power', amount: 500), // inside the 30 days before
        (date: '2026-08-01', category: 'Power', amount: 9999), // older than that
      ],
      '2026-09-01',
      '2026-09-30',
    );
    expect((c.current, c.prior, c.topRise, c.topRiseBy), (1000, 500, 'Power', 400));
    expect(trendInsights(c, spending: true).first.tone, 'warn');
    expect(trendInsights(c, spending: false).first.tone, 'good');
  });

  test('nothing to compare against says nothing rather than guessing', () {
    final c = comparePeriods([(date: '2026-09-05', category: 'Power', amount: 900)], '2026-09-01', '2026-09-30');
    expect(trendInsights(c, spending: true), isEmpty);
  });

  test('a short sales list is not split into best and worst', () {
    FoodItemSale item(int n) => FoodItemSale.fromJson({'name': 'Dish $n', 'quantity': n, 'amount': n * 10});
    expect(sellers([for (var n = 1; n <= 6; n++) item(n)]).bottom, isEmpty);
    final many = sellers([for (var n = 1; n <= 12; n++) item(n)]);
    expect(many.top.first.name, 'Dish 12');
    expect(many.bottom.first.name, 'Dish 1');
  });

  test('exports hold every row, however many pages that takes', () async {
    final bills = [for (var n = 0; n < 1500; n++) line(n)];
    expect(await BillsReportPdf.build(bills, '2026-09-01', '2026-09-30'), isNotEmpty);
    final book = xl.Excel.decodeBytes(BillsReportExcel.build(bills, '2026-09-01', '2026-09-30'));
    expect(book['All bills'].maxRows, 1501); // heading + every bill

    final food = FoodOrdersReport.fromJson({
      'fromDate': '2026-09-01', 'toDate': '2026-09-30', 'lodgeName': 'Test', 'summary': <String, dynamic>{},
      'orders': [for (var n = 0; n < 1200; n++) {'id': n, 'orderNumber': n, 'status': 'DELIVERED', 'source': 'TABLE', 'placedAt': '2026-09-02T10:00:00Z', 'subtotal': 50}],
      'byItem': [for (var n = 0; n < 40; n++) {'name': 'Dish $n', 'quantity': 1, 'amount': 50}],
    });
    expect(await FoodOrderReportPdf.build(food), isNotEmpty);
    expect(xl.Excel.decodeBytes(FoodOrderReportExcel.build(food))['Items sold'].maxRows, 41);
  });
}
