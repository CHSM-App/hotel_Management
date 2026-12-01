import 'dart:io';

import 'package:checkin_karo/domain/models/invoice.dart';
import 'package:checkin_karo/screens/billing/bill_pdf.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Helvetica has no Devanagari, so a Marathi name must reach the page as a
/// picture; drawn as text it prints as empty boxes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a Marathi guest name is drawn as a picture', () async {
    await (FontLoader('NotoSansDevanagari')..addFont(rootBundle.load('assets/fonts/NotoSansDevanagari-Regular.ttf'))).load();
    Future<String> render(String name) async {
      final bytes = await BillPdf.build(
        Invoice.fromJson({'id': '1', 'invoiceNumber': '50', 'billingSide': 'GST', 'guestName': name, 'totalAmount': 200}),
        compress: false,
      );
      File('build/bill-marathi.pdf')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      return String.fromCharCodes(bytes).replaceAll(' ', '');
    }

    expect(await render('Sagar'), isNot(contains('/Subtype/Image')));
    expect(await render('सागर मेस्त्री'), contains('/Subtype/Image'));
  });
}
