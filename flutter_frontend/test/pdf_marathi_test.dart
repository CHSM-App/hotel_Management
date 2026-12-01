import 'package:checkin_karo/screens/accounts/accounts_export.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Marathi in a report PDF is drawn as a picture, even when repeated', (tester) async {
    const table = AccExportTable(
      title: 'Sales',
      period: 'Nov 2026',
      fileName: 'x',
      lodgeName: 'आनंद होम स्टे',
      columns: [(label: 'Customer', flex: 1, money: false)],
      rows: [
        ['अनिकेत मेस्त्री'],
        ['अनिकेत मेस्त्री'],
      ],
      totals: ['Total'],
    );
    final bytes = (await tester.runAsync(table.pdf))!;
    final pdf = String.fromCharCodes(bytes);
    expect(pdf.startsWith('%PDF'), isTrue);
    expect(pdf.contains('/Image'), isTrue);
  });
}
