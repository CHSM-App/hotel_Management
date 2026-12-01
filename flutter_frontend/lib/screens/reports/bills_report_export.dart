import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../widgets/format.dart';
import '../bookings/receipt_download.dart';
import 'report_insights.dart';
import 'report_pdf_style.dart';

/// One line of the bill register, whichever kind of bill it came from.
typedef BillRegisterLine = ({
  String number,
  String sortKey,
  String date,
  String source,
  String stream,
  String party,
  String room,
  String document,
  bool isVoid,
  num amount,
  num credit,
  String creditParty,
  String search,
});

/// The figures of a bill list. Void bills are listed but never counted.
({int count, int voided, num total, num credit, List<MapEntry<String, num>> bySource}) billStats(List<BillRegisterLine> lines) {
  final live = lines.where((l) => !l.isVoid).toList();
  return (
    count: live.length,
    voided: lines.length - live.length,
    total: live.fold<num>(0, (t, l) => t + l.amount),
    credit: live.fold<num>(0, (t, l) => t + l.credit),
    bySource: totalsBy(live, (BillRegisterLine l) => l.source, (BillRegisterLine l) => l.amount),
  );
}

const _headings = ['Bill no.', 'Date', 'Billed for', 'Guest / Table', 'Room', 'Document', 'Status', 'Amount', 'On credit'];

List<BillRegisterLine> _newestFirst(List<BillRegisterLine> lines) => [...lines]..sort((a, b) => b.sortKey.compareTo(a.sortKey));

class BillsReportPdf {
  static Future<String> download(List<BillRegisterLine> lines, String from, String to, {String? lodgeName}) async =>
      saveBytesToDevice(await build(lines, from, to, lodgeName: lodgeName), 'Bills-$from-to-$to.pdf');

  static Future<Uint8List> build(List<BillRegisterLine> lines, String from, String to, {String? lodgeName}) async {
    final stats = billStats(lines);
    String money(num v) => ReportPdfStyle.amount(v);
    return ReportPdfStyle.save(() {
      final doc = pw.Document();
      doc.addPage(
        pw.MultiPage(
          maxPages: 2000,
          pageFormat: PdfPageFormat.a4.landscape.copyWith(
            marginLeft: ReportPdfStyle.margin,
            marginRight: ReportPdfStyle.margin,
            marginTop: ReportPdfStyle.margin,
            marginBottom: ReportPdfStyle.margin,
          ),
          build: (_) => [
            ReportPdfStyle.masthead(
              name: (lodgeName ?? '').isEmpty ? 'Bills' : lodgeName!,
              title: 'Bills report',
              subtitle: ReportPdfStyle.periodLabel(from, to),
              generatedAt: DateTime.now(),
            ),
            ReportPdfStyle.tiles([
              ('Bills', '${stats.count}'),
              ('Total billed', money(stats.total)),
              ('On credit', money(stats.credit)),
              ('Void (not counted)', '${stats.voided}'),
            ], width: ReportPdfStyle.contentWidthLandscape, perRow: 4),
            pw.SizedBox(height: 12),
            ReportPdfStyle.table(
              columns: [
                for (var i = 0; i < _headings.length; i++)
                  ReportPdfColumn(_headings[i], flex: i == 3 ? 2 : 1, align: i >= 7 ? pw.TextAlign.right : pw.TextAlign.left),
              ],
              fontSize: 7,
              rows: [
                for (final l in _newestFirst(lines))
                  [
                    l.number, ReportPdfStyle.ascii(l.date), l.source, ReportPdfStyle.ascii(l.party), l.room, l.document,
                    l.isVoid ? 'Void' : 'Issued', money(l.amount), money(l.credit),
                  ],
              ],
              totals: ['Total', '', '', '', '', '', '', money(stats.total), money(stats.credit)],
            ),
          ],
        ),
      );
      return doc;
    });
  }
}

class BillsReportExcel {
  static Future<String> download(List<BillRegisterLine> lines, String from, String to) async =>
      saveBytesToDevice(build(lines, from, to), 'Bills-$from-to-$to.xlsx');

  static Uint8List build(List<BillRegisterLine> lines, String from, String to) {
    final stats = billStats(lines);
    final excel = xl.Excel.createExcel();
    final first = excel.getDefaultSheet();
    xl.CellValue t(String v) => xl.TextCellValue(v);
    xl.CellValue n(num v) => xl.DoubleCellValue(v.toDouble());

    final summary = excel['Summary'];
    summary.appendRow([t('Period'), t('$from to $to')]);
    summary.appendRow([t('Bills'), n(stats.count)]);
    summary.appendRow([t('Total billed'), n(stats.total)]);
    summary.appendRow([t('On credit'), n(stats.credit)]);
    summary.appendRow([t('Void (not counted)'), n(stats.voided)]);
    summary.appendRow([]);
    summary.appendRow([t('Billed for'), t('Amount (${formatPrice(stats.total)} in all)')]);
    for (final e in stats.bySource) {
      summary.appendRow([t(e.key), n(e.value)]);
    }

    final sheet = excel['All bills'];
    sheet.appendRow([for (final h in _headings) t(h)]);
    for (final l in _newestFirst(lines)) {
      sheet.appendRow([
        t(l.number), t(l.date), t(l.source), t(l.party), t(l.room), t(l.document), t(l.isVoid ? 'Void' : 'Issued'),
        n(l.amount), n(l.credit),
      ]);
    }
    if (first != null) excel.delete(first);
    final bytes = excel.encode();
    if (bytes == null) throw StateError('Could not build the workbook.');
    return Uint8List.fromList(bytes);
  }
}
