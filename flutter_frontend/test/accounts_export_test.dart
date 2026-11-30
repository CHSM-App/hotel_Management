import 'package:checkin_karo/screens/accounts/accounts_export.dart';
import 'package:excel/excel.dart' as xl;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('accounts download builds a PDF and an Excel with numeric money', () async {
    const table = AccExportTable(
      title: 'Money In & Out',
      period: '1 Nov – 30 Nov 2026',
      fileName: 'x',
      columns: [(label: 'Party', flex: 2, money: false), (label: 'Amount', flex: 1, money: true)],
      rows: [
        ['Asha', 1234.5],
        ['Ravi', ''],
      ],
      totals: ['Total', 1234.5],
    );
    expect(String.fromCharCodes((await table.pdf()).take(4)), '%PDF');
    final sheet = xl.Excel.decodeBytes(table.excel()).tables['Money In and Out']!;
    expect(sheet.rows.last[1]!.value, isA<xl.DoubleCellValue>());
  });
}
