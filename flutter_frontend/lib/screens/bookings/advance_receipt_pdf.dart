import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/printing/receipt_raster.dart';
import '../../domain/models/invoice.dart';
import '../../widgets/format.dart' show formatHeadCount;
import 'receipt_download.dart';
import 'receipt_share.dart';

/// The stock this receipt can print onto — the same table the web app's own
/// paper picker offers (billPaper.js), so a desk that has learned the sizes
/// there finds the same names and dimensions here.
class ReceiptPaperSize {
  final String id;
  final String label;
  final String hint;
  final PdfPageFormat format;

  /// The sheet margin, in points — 5mm/8mm/12mm converted, matching the web
  /// table's own margins for the same stock.
  final double margin;

  const ReceiptPaperSize(this.id, this.label, this.hint, this.format, this.margin);

  /// A6 — the slip size a desk actually prints on, same default as the web
  /// app: a bill or receipt on A4 comes out a quarter-filled sheet that gets
  /// folded, so the smallest legible stock is what both apps reach for first.
  static const defaultId = 'a6';

  static const List<ReceiptPaperSize> all = [
    ReceiptPaperSize('a4', 'A4', '210 × 297 mm', PdfPageFormat.a4, 34),
    ReceiptPaperSize('a5', 'A5', '148 × 210 mm', PdfPageFormat.a5, 23),
    ReceiptPaperSize('a6', 'A6', '105 × 148 mm', PdfPageFormat.a6, 14),
    ReceiptPaperSize('letter', 'Letter', '8.5 × 11 in', PdfPageFormat.letter, 34),
    ReceiptPaperSize(
      'half-letter',
      'Half Letter',
      '8.5 × 5.5 in',
      PdfPageFormat(612, 396),
      23,
    ),
  ];

  static ReceiptPaperSize byId(String id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return byId(defaultId);
  }
}

/// The slip handed to a guest who pays an advance — deliberately the same
/// printed form [BillPdf] draws (same masthead, same ruled register strip,
/// same Rs./Ps. money column), because it comes off the same pad and the
/// same printer. What differs is what a receipt is *for*: a bill states what
/// was sold and what is owed, this states what was received and what is
/// left, so the body carries no charge lines and the money column ends at
/// "Balance Due" instead of "Net Payment".
/// The words that change with the receipt's language. Only the ones the web's
/// AdvanceReceiptDocument translates; the rest of the form stays English there
/// too.
class _Words {
  final Map<String, String> doc;
  final Map<String, String> pay;
  final String mob, bookingId, sumOfRupees, by, txnNo, againstBill, dated;
  final String adult, adults, child, children;

  const _Words({
    required this.doc,
    required this.pay,
    required this.mob,
    required this.bookingId,
    required this.sumOfRupees,
    required this.by,
    required this.txnNo,
    required this.againstBill,
    required this.dated,
    required this.adult,
    required this.adults,
    required this.child,
    required this.children,
  });

  static const en = _Words(
    doc: {'RECEIPT_VOUCHER': 'Receipt Voucher', 'ADVANCE_RECEIPT': 'Advance Receipt'},
    pay: {'CASH': 'Cash', 'UPI': 'UPI', 'CARD': 'Card'},
    mob: 'Mob.',
    bookingId: 'Booking ID',
    sumOfRupees: 'the sum of Rupees',
    by: 'by',
    txnNo: 'Txn No.',
    againstBill: 'against full/part payment of our Bill No.',
    dated: 'Dated',
    adult: 'Adult',
    adults: 'Adults',
    child: 'Child',
    children: 'Children',
  );

  static const mr = _Words(
    doc: {'RECEIPT_VOUCHER': 'पावती व्हाउचर', 'ADVANCE_RECEIPT': 'आगाऊ रक्कम पावती'},
    pay: {'CASH': 'रोख', 'UPI': 'यूपीआय', 'CARD': 'कार्ड'},
    mob: 'मो.',
    bookingId: 'बुकिंग आयडी',
    sumOfRupees: 'रक्कम रुपये',
    by: 'द्वारे',
    txnNo: 'व्यवहार क्र.',
    againstBill: 'आमच्या बिल क्र. च्या पूर्ण/अंशतः भरण्यापोटी',
    dated: 'दिनांक',
    adult: 'प्रौढ',
    adults: 'प्रौढ',
    child: 'मूल',
    children: 'मुले',
  );
}

/// Text the PDF's own font cannot print. [AdvanceReceiptPdf._text] notes what
/// it meets in [wanted]; each is then drawn once into [drawn].
class _Regional {
  final wanted = <_Line>{};
  final drawn = <_Line, pw.Widget>{};
}

typedef _Line = ({String text, double size, bool bold, int color, bool right});

class AdvanceReceiptPdf {
  /// The design width the memo itself is laid out at, in points — the A5
  /// pad's content column, unaffected by which stock this actually prints
  /// to. [build] scales this whole thing onto whatever [ReceiptPaperSize]
  /// was chosen, the same way the web's own paper picker scales one fixed
  /// capture onto whichever sheet the desk selects.
  static const double _designWidth = 419.53 - 36;

  static Future<bool> share(AdvanceReceipt receipt, {String paperId = ReceiptPaperSize.defaultId, String lang = 'en'}) async {
    final bytes = await build(receipt, paperId: paperId, lang: lang);
    final safe = (receipt.receiptNumber ?? '${receipt.id}').replaceAll(
      RegExp(r'[\\/]'),
      '-',
    );
    await shareBytesFromDevice(bytes, '$safe.pdf');
    return true;
  }

  /// Hand the finished file straight to the OS print dialog, distinct from
  /// [share] and [download] — the desk's third way to get the receipt off
  /// the phone.
  static Future<void> print(AdvanceReceipt receipt, {String paperId = ReceiptPaperSize.defaultId, String lang = 'en'}) async {
    final bytes = await build(receipt, paperId: paperId, lang: lang);
    await Printing.layoutPdf(onLayout: (_) async => bytes);
  }

  /// Save the file to the device itself — a real download, distinct from
  /// handing it to the printer or to the share sheet (which, on a browser
  /// with no share target of its own, otherwise looks identical to this).
  /// Returns where it landed: a filesystem path off the web, and a plain
  /// description of the browser's own downloads on it.
  static Future<String> download(AdvanceReceipt receipt, {String paperId = ReceiptPaperSize.defaultId, String lang = 'en'}) async {
    final bytes = await build(receipt, paperId: paperId, lang: lang);
    final safe = (receipt.receiptNumber ?? '${receipt.id}').replaceAll(
      RegExp(r'[\\/]'),
      '-',
    );
    return saveBytesToDevice(bytes, '$safe.pdf');
  }

  static Future<Uint8List> build(AdvanceReceipt receipt, {String paperId = ReceiptPaperSize.defaultId, String lang = 'en'}) async {
    final paper = ReceiptPaperSize.byId(paperId);
    final regional = _Regional();
    // A first pass only to find the text that has to be drawn as a picture.
    _memo(receipt, regional, lang);
    for (final line in regional.wanted) {
      regional.drawn[line] = await _picture(line);
    }
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: paper.format.copyWith(
          marginTop: paper.margin,
          marginBottom: paper.margin,
          marginLeft: paper.margin,
          marginRight: paper.margin,
        ),
        build: (context) => pw.FittedBox(
          fit: pw.BoxFit.contain,
          alignment: pw.Alignment.topCenter,
          child: pw.SizedBox(width: _designWidth, child: _memo(receipt, regional, lang)),
        ),
      ),
    );
    return doc.save();
  }

  static String _ascii(String s) => s
      .replaceAll('₹', 'Rs.')
      .replaceAll(RegExp('[–—]'), '-')
      .replaceAll('·', '.')
      .replaceAll(RegExp('[‘’]'), "'")
      .replaceAll(RegExp('[“”]'), '"');

  /// Every piece of text on the receipt. Marathi and Hindi come back as a
  /// picture drawn by Flutter: embedding the font instead is not enough, as the
  /// pdf package does not shape Devanagari, so matras and joined letters would
  /// come out in the wrong order.
  static pw.Widget _text(_Regional g, String value, pw.TextStyle style, {bool right = false}) {
    final ascii = _ascii(value);
    if (!ascii.runes.any((c) => c > 0xFF)) {
      return pw.Text(ascii, style: style, textAlign: right ? pw.TextAlign.right : null);
    }
    final _Line line = (
      text: value,
      size: style.fontSize ?? 8,
      bold: style.fontWeight == pw.FontWeight.bold,
      color: (style.color ?? PdfColors.black).toInt(),
      right: right,
    );
    final picture = g.drawn[line];
    if (picture != null) return picture;
    g.wanted.add(line);
    return pw.SizedBox();
  }

  static Future<pw.Widget> _picture(_Line line) async {
    const scale = 8.0; // pixels per point: about 580 dpi, crisp in print
    final painter = TextPainter(
      text: TextSpan(
        text: line.text,
        style: TextStyle(
          fontFamily: ReceiptRaster.regionalFont,
          fontSize: line.size * scale,
          fontWeight: line.bold ? FontWeight.w700 : FontWeight.w400,
          color: Color(line.color),
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    final width = painter.width.ceil();
    final height = painter.height.ceil();
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), Offset.zero);
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    image.dispose();
    painter.dispose();
    // Both sides are pinned, or the box takes all the room its row will give.
    // Text too long for its slot shrinks instead of being clipped.
    return pw.SizedBox(
      width: width / scale,
      height: height / scale,
      child: pw.FittedBox(
        fit: pw.BoxFit.scaleDown,
        alignment: line.right ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
        child: pw.Image(pw.MemoryImage(png!.buffer.asUint8List()), width: width / scale, height: height / scale),
      ),
    );
  }

  static String _jurisdictionOf(AdvanceReceipt r) => 'Subject to ${r.lodgeCity ?? 'local'} Jurisdiction.';

  static String? _filledIn(String? s) => (s ?? '').trim().isEmpty ? null : s;

  static String _addressOf(AdvanceReceipt r) =>
      [r.lodgeAddress, r.lodgeCity, r.lodgeState].whereType<String>().join(', ');

  static pw.Widget _memo(AdvanceReceipt r, _Regional g, String lang) {
    final mr = lang == 'mr';
    final w = mr ? _Words.mr : _Words.en;
    final lodgeName = (mr ? _filledIn(r.lodgeNameMr) : null) ?? r.lodgeName ?? '';
    final addressMr = mr ? _filledIn(r.lodgeAddressMr) : null;
    // City and state ride along only with the English address, as on the web.
    final address = addressMr ?? _addressOf(r);
    var heads = r.numGuests == null ? null : formatHeadCount(r.numGuests, r.childCount);
    if (mr && heads != null) {
      heads = heads
          .replaceAll('Adults', w.adults)
          .replaceAll('Adult', w.adult)
          .replaceAll('Children', w.children)
          .replaceAll('Child', w.child);
    }
    final isGst = r.billingSide == 'GST';
    final tenders = r.tenders;
    final split = tenders.length > 1;
    final paidBy = tenders.map((t) => t.method).toSet();
    final nights = _nightsOf(r);
    final stayLine = [
      if (r.roomNumber != null) 'Room No. ${r.roomNumber}',
      if (r.checkInDate != null) 'dt. ${_date(r.checkInDate)}',
      if (nights != null) '($nights ${nights == 1 ? 'Day' : 'Days'})',
      if (r.numGuests != null)
        'Persons - ${heads ?? r.numGuests}',
    ].join('  ');
    // Same rule and same strings as bill_pdf.dart's bed line — said plainly
    // on its own line, or a guest reading "Room No. 002" has no way to tell
    // the advance was taken against a shared dormitory room rather than the
    // whole room.
    final bedLine = r.isDormitory
        ? (r.bedLabel != null
            ? 'Dormitory bed — ${r.bedLabel}'
            : 'Dormitory (whole room)')
        : null;

    return pw.Container(
      decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.8)),
      padding: const pw.EdgeInsets.all(6),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          // The masthead, laid out the same way the website's own
          // `AdvanceReceiptDocument` does: the phone numbers pinned to the
          // top-right corner rather than sitting in the reading flow, the
          // property's name the dominant line, and no GSTIN line here — the
          // GSTIN only ever appears against "Place of Supply" further down,
          // never repeated in the masthead itself.
          pw.Stack(
            children: [
              pw.Column(
                children: [
                  pw.Center(
                    child: _text(
                      g,
                      w.doc[r.documentType] ?? w.doc['ADVANCE_RECEIPT']!,
                      pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
                    ),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Center(
                    child: _text(
                      g,
                      lodgeName.toUpperCase(),
                      pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, letterSpacing: 0.3),
                    ),
                  ),
                ],
              ),
              if (r.lodgePhone != null)
                pw.Positioned(
                  right: 0,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      for (final p in r.lodgePhone!.split(RegExp('[,/]')))
                        if (p.trim().isNotEmpty)
                          _text(g, '${w.mob} ${p.trim()}', const pw.TextStyle(fontSize: 6.5)),
                    ],
                  ),
                ),
            ],
          ),
          if (r.lodgeAddress != null || addressMr != null)
            pw.Container(
              margin: const pw.EdgeInsets.only(top: 3),
              padding: const pw.EdgeInsets.only(top: 2),
              decoration: const pw.BoxDecoration(
                border: pw.Border(top: pw.BorderSide(width: 0.4)),
              ),
              child: pw.Center(
                child: _text(g, address, pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
              ),
            ),

          _rule(),
          _strip([
            _label(g, 'No.-'),
            _filled(g, r.receiptNumber ?? '${r.id}', width: 60),
            _label(g, 'Date -'),
            _filled(g, _date(r.createdAt), width: 90),
          ]),
          _rule(),
          if (r.bookingNumber != null) ...[
            _strip([
              _label(g, w.bookingId),
              _filled(g, r.bookingNumber!, flex: 2),
            ]),
            _rule(),
          ],
          _strip([
            _label(g, 'Received with thanks from'),
            _filled(g, r.guestName ?? '', flex: 3),
            _label(g, 'Mob. No.'),
            _filled(g, r.guestPhone ?? '', width: 80),
          ]),
          _rule(),
          if ((r.guestAddress ?? '').isNotEmpty) ...[
            _strip([
              _label(g, 'Address'),
              _filled(g, r.guestAddress!, flex: 1),
            ]),
            _rule(),
          ],
          _strip([_filled(g, stayLine, flex: 1)]),
          _rule(),
          if (bedLine != null) ...[
            _strip([_label(g, 'Bed'), _filled(g, bedLine, flex: 3)]),
            _rule(),
          ],
          _strip([
            _label(g, w.sumOfRupees),
            _filled(g, _ascii(_inWords(r.amountReceived)), flex: 1),
          ]),
          _rule(),
          _strip([
            _label(g, w.by),
            for (final m in w.pay.entries)
              pw.Padding(
                padding: const pw.EdgeInsets.only(right: 6),
                child: pw.Row(
                  mainAxisSize: pw.MainAxisSize.min,
                  children: [
                    pw.Container(
                      width: 7,
                      height: 7,
                      margin: const pw.EdgeInsets.only(right: 2),
                      decoration: pw.BoxDecoration(
                        border: pw.Border.all(width: 0.6),
                        color: paidBy.contains(m.key)
                            ? PdfColors.black
                            : PdfColors.white,
                      ),
                    ),
                    _text(g, m.value, const pw.TextStyle(fontSize: 7)),
                  ],
                ),
              ),
            if (split)
              pw.Expanded(
                child: _underline(
                  g,
                  tenders
                      .map((t) => '${w.pay[t.method] ?? t.method} ${t.amount}')
                      .join(' · '),
                ),
              )
            else ...[
              _label(g, w.txnNo),
              _filled(g, r.paymentReference ?? '', width: 70),
            ],
          ]),
          _rule(),
          _strip([
            _label(g, w.againstBill),
            _filled(g, '', width: 60),
            _label(g, w.dated),
            _filled(g, '', width: 60),
          ]),
          if (isGst) ...[
            _rule(),
            _strip([
              _label(g, 'Place of Supply'),
              _filled(g, _placeOfSupply(r) ?? '', width: 90, fine: true),
              _label(g, 'Reverse Charge'),
              _filled(g, 'No', width: 26, fine: true),
            ]),
          ],
          _rule(),

          if (r.stayTotal > 0)
            pw.Table(
              columnWidths: const {
                0: pw.FlexColumnWidth(),
                1: pw.FixedColumnWidth(52),
                2: pw.FixedColumnWidth(26),
              },
              children: [
                for (final c in _chargeRows(r)) _moneyRow(g, c.$1, c.$2),
                if (r.roundOff != 0)
                  _moneyRow(g, 'Sub Total', _round2(r.stayTotal - r.roundOff)),
                if (r.roundOff != 0) _moneyRow(g, 'Round off', r.roundOff),
                _moneyRow(g, 'Stay Total', r.stayTotal, rule: true),
                if (r.servicesTotal > 0) _moneyRow(g, 'Services used', r.servicesTotal),
                _moneyRow(g, 'Less: Advance Received', r.amountReceived),
                _moneyRow(g, 'BALANCE DUE', r.balanceDue, strong: true, rule: true),
              ],
            ),

          pw.SizedBox(height: 6),
          pw.Align(
            alignment: pw.Alignment.centerLeft,
            child: pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.8)),
              child: pw.Text(
                _ascii(_amountBoxed(r.amountReceived)),
                style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
              ),
            ),
          ),

          pw.SizedBox(height: 6),
          pw.Text(
            _ascii(
              r.paidInFull
                  ? 'This payment settles the stay named above in full. '
                        'Please present this receipt at check-in.'
                  : 'This advance is adjusted against the final bill for the '
                        'stay named above. Please present this receipt at '
                        'check-in.',
            ),
            style: const pw.TextStyle(fontSize: 6),
          ),
          if (isGst)
            pw.Text(
              'This is a receipt voucher for an advance, not a tax invoice.',
              style: const pw.TextStyle(fontSize: 6),
            ),
          _text(g, _jurisdictionOf(r), const pw.TextStyle(fontSize: 6)),

          if (r.isVoid) ...[
            pw.SizedBox(height: 4),
            pw.Center(
              child: _text(
                g,
                'VOID${r.voidReason == null ? '' : ' — ${r.voidReason}'}',
                pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.red,
                ),
              ),
            ),
          ],

          pw.SizedBox(height: 14),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              _sign("Guest's Sign."),
              pw.Expanded(
                child: pw.Center(
                  child: pw.Text(
                    'THANK YOU!',
                    style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
                  ),
                ),
              ),
              _sign('For Prop. / Manager'),
            ],
          ),
        ],
      ),
    );
  }

  // ── Pieces, the same shapes BillPdf draws with ───────────────────────────

  static pw.Widget _rule() => pw.Container(
    height: 0.5,
    margin: const pw.EdgeInsets.symmetric(vertical: 2),
    color: PdfColors.black,
  );

  static pw.Widget _strip(List<pw.Widget> children) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
    child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: children),
  );

  static pw.Widget _label(_Regional g, String text) =>
      _text(g, text, const pw.TextStyle(fontSize: 7, color: PdfColors.grey900));

  static pw.Widget _filled(_Regional g, String value, {double? width, int? flex, bool fine = false}) {
    final field = _underline(g, value, fine: fine);
    if (flex != null) return pw.Expanded(flex: flex, child: field);
    return pw.SizedBox(width: width, child: field);
  }

  static pw.Widget _underline(_Regional g, String value, {bool fine = false}) => pw.Container(
    margin: const pw.EdgeInsets.symmetric(horizontal: 3),
    padding: const pw.EdgeInsets.only(bottom: 1),
    decoration: const pw.BoxDecoration(
      border: pw.Border(bottom: pw.BorderSide(width: 0.4)),
    ),
    child: _text(g, value, pw.TextStyle(fontSize: fine ? 6.5 : 8, fontWeight: pw.FontWeight.bold)),
  );

  /// What the stay total is made of — room rent, then each extra — as the web
  /// receipt prints it, plus a remainder line for discounts and the like.
  static List<(String, num)> _chargeRows(AdvanceReceipt r) {
    if (r.roomCharges.isEmpty) return const [];
    final sections = roomBillSections(r.roomCharges) ??
        [
          RoomBillSection(
            room: '',
            base: r.roomCharges.first,
            extras: r.roomCharges.skip(1).toList(),
          ),
        ];
    final rows = <(String, num)>[];
    for (final s in sections) {
      final prefix = s.room.isEmpty ? '' : 'Room ${s.room} - ';
      final n = s.base.nights;
      final rate = _round2(s.base.amount / (n < 1 ? 1 : n));
      final rateText = rate % 1 == 0 ? rate.toInt().toString() : rate.toStringAsFixed(2);
      rows.add(('${prefix}Room rent Rs.$rateText x $n ${n == 1 ? 'day' : 'days'}', s.base.amount));
      for (final e in s.extras) {
        rows.add(('$prefix${e.label}', e.amount));
      }
    }
    final rest = _round2(r.stayTotal - r.roundOff - rows.fold<num>(0, (t, e) => t + e.$2));
    if (rest.abs() > 0.005) rows.add(('Discount / adjustment', rest));
    return rows;
  }

  static (String, String) _split(num value) {
    final sign = value < 0 ? '-' : '';
    final paiseTotal = (value.abs() * 100).round();
    final whole = paiseTotal ~/ 100;
    final paise = paiseTotal % 100;
    return (
      '$sign${NumberFormat.decimalPattern('en_IN').format(whole)}',
      paise.toString().padLeft(2, '0'),
    );
  }

  static pw.TableRow _moneyRow(
    _Regional g,
    String label,
    num value, {
    bool strong = false,
    bool rule = false,
  }) {
    final (rs, ps) = _split(value);
    return pw.TableRow(
      decoration: rule
          ? const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: 0.5)))
          : null,
      children: [
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 1.5),
          child: pw.Align(
            alignment: pw.Alignment.centerRight,
            child: _text(
              g,
              label,
              pw.TextStyle(
                fontSize: strong ? 10 : 8,
                fontWeight: strong ? pw.FontWeight.bold : pw.FontWeight.normal,
              ),
              right: true,
            ),
          ),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 1.5),
          child: pw.Text(
            rs,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              fontSize: strong ? 10 : 8,
              fontWeight: strong ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 1.5),
          child: pw.Text(
            ps,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              fontSize: strong ? 10 : 8,
              fontWeight: strong ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        ),
      ],
    );
  }

  static pw.Widget _sign(String caption) => pw.SizedBox(
    width: 88,
    child: pw.Column(
      children: [
        pw.Container(height: 0.5, color: PdfColors.black),
        pw.SizedBox(height: 1),
        pw.Text(_ascii(caption), style: const pw.TextStyle(fontSize: 6)),
      ],
    ),
  );

  static num _round2(num n) => (n * 100).round() / 100;

  static String? _placeOfSupply(AdvanceReceipt r) {
    if (r.lodgeState == null) return null;
    final match = RegExp(r'^\d{2}').firstMatch(r.gstin ?? '');
    return match == null ? r.lodgeState : '${r.lodgeState} (${match.group(0)})';
  }

  static int? _nightsOf(AdvanceReceipt r) {
    final from = DateTime.tryParse(r.checkInDate ?? '');
    final to = DateTime.tryParse(r.checkOutDate ?? '');
    if (from == null || to == null) return null;
    final n = to.difference(from).inDays;
    return n > 0 ? n : 1;
  }

  static String _date(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    final d = DateTime.tryParse(iso);
    return d == null ? iso : DateFormat('dd/MM/yyyy').format(d.toLocal());
  }

  static String _amountBoxed(num amount) {
    final whole = amount.truncate();
    final paise = ((amount - whole) * 100).round();
    return '₹${NumberFormat.decimalPattern('en_IN').format(whole)}'
        '${paise == 0 ? '/-' : '.${paise.toString().padLeft(2, '0')}'}';
  }

  static String _inWords(num amount) {
    final rupees = amount.round();
    if (rupees == 0) return 'Zero Only';
    return '${_words(rupees)} Only';
  }

  static const _ones = [
    '', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine',
    'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen',
    'Seventeen', 'Eighteen', 'Nineteen',
  ];
  static const _tens = [
    '', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety',
  ];

  static String _words(int n) {
    if (n < 0) return 'Minus ${_words(-n)}';
    if (n < 20) return _ones[n];
    if (n < 100) {
      return '${_tens[n ~/ 10]}${n % 10 == 0 ? '' : ' ${_ones[n % 10]}'}';
    }
    if (n < 1000) {
      return '${_ones[n ~/ 100]} Hundred${n % 100 == 0 ? '' : ' ${_words(n % 100)}'}';
    }
    if (n < 100000) {
      return '${_words(n ~/ 1000)} Thousand${n % 1000 == 0 ? '' : ' ${_words(n % 1000)}'}';
    }
    if (n < 10000000) {
      return '${_words(n ~/ 100000)} Lakh${n % 100000 == 0 ? '' : ' ${_words(n % 100000)}'}';
    }
    return '${_words(n ~/ 10000000)} Crore${n % 10000000 == 0 ? '' : ' ${_words(n % 10000000)}'}';
  }
}
