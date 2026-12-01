import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../domain/models/report.dart';
import '../bookings/receipt_download.dart';
import 'report_pdf_style.dart';
import 'sales_by_section.dart';

/// One line of the statement. [value] is signed (a deduction is negative) and
/// null where nothing is set up to measure it.
typedef PlLine = ({String label, num? value, bool strong});

/// The whole statement, so net profit can be re-added by hand. The screen, the
/// PDF and the Excel file all print exactly these lines.
List<PlLine> plStatement(ProfitLossReport r) {
  PlLine line(String label, num? value, [bool strong = false]) => (label: label, value: value, strong: strong);
  final income = [
    line('Room', r.revenue.roomRevenue),
    line('Restaurant', r.revenue.foodRevenue),
    line('Bar', r.revenue.barRevenue),
    line('Events & functions', r.revenue.functionRevenue),
    line('Other services', r.revenue.serviceRevenue),
    line('Sale vouchers typed in Accounts', r.revenue.manualSales),
    line('Cancellation charges kept', r.cancellationCharges.total),
  ].where((l) => l.value != 0);
  num? minus(num? v) => v == null ? null : -v;
  return [
    ...income,
    line('Total sales (without tax)', r.sales, true),
    line('Less: expenses', -r.expenses.totalExpenses),
    line('Operating profit', r.operatingProfit, true),
    line('Add: other income', r.otherIncome.totalOtherIncome),
    line('Less: interest', minus(r.interest)),
    line('Less: depreciation', -r.depreciation.totalDepreciation),
    line('Profit before tax', r.profitBeforeTax, true),
    line('Less: income tax paid', minus(r.tax)),
    line(r.netProfit < 0 ? 'Net loss' : 'Net profit', r.netProfit, true),
  ];
}

String _name(ProfitLossReport r, String extension) => 'Profit-and-loss-${r.fromDate}-to-${r.toDate}.$extension';

class ProfitLossPdf {
  static Future<String> download(ProfitLossReport r, {ProfitLossHistory? history}) async =>
      saveBytesToDevice(await build(r, history: history), _name(r, 'pdf'));

  static Future<Uint8List> build(ProfitLossReport r, {ProfitLossHistory? history}) async {
    String money(num? v) => v == null ? 'Not set up' : ReportPdfStyle.amount(v);
    return ReportPdfStyle.save(() {
      final doc = pw.Document();
      doc.addPage(
        pw.MultiPage(
          maxPages: 2000,
          pageFormat: PdfPageFormat.a4.copyWith(
            marginLeft: ReportPdfStyle.margin,
            marginRight: ReportPdfStyle.margin,
            marginTop: ReportPdfStyle.margin,
            marginBottom: ReportPdfStyle.margin,
          ),
          build: (_) => [
            ReportPdfStyle.masthead(
              name: r.lodgeName.isEmpty ? 'Profit & Loss' : r.lodgeName,
              title: 'Profit & Loss',
              subtitle: ReportPdfStyle.periodLabel(r.fromDate, r.toDate),
              generatedAt: DateTime.now(),
            ),
            ReportPdfStyle.table(
              columns: const [
                ReportPdfColumn('Particulars', flex: 3),
                ReportPdfColumn('Amount', flex: 1.2, align: pw.TextAlign.right),
              ],
              rows: [for (final l in plStatement(r)) [l.label, money(l.value)]],
            ),
            pw.SizedBox(height: 14),
            if (r.reconciliation.isNotEmpty) ...[
              ReportPdfStyle.heading('Reconciliation with the Sales ledger'),
              ReportPdfStyle.table(
                columns: const [
                  ReportPdfColumn('Step', flex: 3),
                  ReportPdfColumn('Amount', flex: 1.2, align: pw.TextAlign.right),
                ],
                rows: [for (final l in r.reconciliation) [ReportPdfStyle.ascii(l.label), money(l.amount)]],
              ),
              pw.SizedBox(height: 14),
            ],
            if (r.expenses.byCategory.isNotEmpty) ...[
              ReportPdfStyle.heading('Expenses by category'),
              ReportPdfStyle.table(
                columns: const [
                  ReportPdfColumn('Category', flex: 3),
                  ReportPdfColumn('Amount', flex: 1.2, align: pw.TextAlign.right),
                ],
                rows: [for (final c in r.expenses.byCategory) [c.categoryName, money(c.amount)]],
              ),
            ],
            if (r.revenue.byStream.active.isNotEmpty) ...[
              pw.SizedBox(height: 14),
              ReportPdfStyle.heading('Where the sales came from'),
              ReportPdfStyle.table(
                columns: [
                  for (var i = 0; i < kSectionHeadings.length; i++)
                    ReportPdfColumn(kSectionHeadings[i], flex: i == 0 ? 2 : 1.2, align: i == 0 ? pw.TextAlign.left : pw.TextAlign.right),
                ],
                fontSize: 7,
                rows: sectionRows(r.revenue.byStream, ReportPdfStyle.amount),
                totals: sectionTotalRow(r.revenue.byStream, ReportPdfStyle.amount),
              ),
            ],
            if (r.depreciation.byAsset.isNotEmpty) ...[
              pw.SizedBox(height: 14),
              ReportPdfStyle.heading('Depreciation by asset'),
              ReportPdfStyle.table(
                columns: const [
                  ReportPdfColumn('Asset', flex: 2),
                  ReportPdfColumn('Category', flex: 1.5),
                  ReportPdfColumn('This period', flex: 1, align: pw.TextAlign.right),
                  ReportPdfColumn('Book value', flex: 1, align: pw.TextAlign.right),
                ],
                rows: [
                  for (final a in r.depreciation.byAsset)
                    [ReportPdfStyle.ascii(a.name), ReportPdfStyle.ascii(a.categoryName), money(a.periodDepreciation), money(a.bookValue)],
                ],
              ),
            ],
            if (history != null && history.columns.isNotEmpty) ...[
              pw.SizedBox(height: 14),
              ReportPdfStyle.heading('Period by period'),
              ReportPdfStyle.table(
                columns: const [
                  ReportPdfColumn('Period', flex: 1.2),
                  ReportPdfColumn('Sales', flex: 1, align: pw.TextAlign.right),
                  ReportPdfColumn('Expenses', flex: 1, align: pw.TextAlign.right),
                  ReportPdfColumn('Operating profit', flex: 1.2, align: pw.TextAlign.right),
                  ReportPdfColumn('Profit before tax', flex: 1.2, align: pw.TextAlign.right),
                  ReportPdfColumn('Net profit', flex: 1, align: pw.TextAlign.right),
                ],
                fontSize: 7,
                rows: [
                  for (final c in history.columns)
                    [
                      c.label, money(c.sales), money(c.expenses.totalExpenses), money(c.operatingProfit),
                      money(c.profitBeforeTax), money(c.netProfit),
                    ],
                ],
              ),
            ],
          ],
        ),
      );
      return doc;
    });
  }
}

class ProfitLossExcel {
  static Future<String> download(ProfitLossReport r, {ProfitLossHistory? history}) async =>
      saveBytesToDevice(build(r, history: history), _name(r, 'xlsx'));

  static Uint8List build(ProfitLossReport r, {ProfitLossHistory? history}) {
    final excel = xl.Excel.createExcel();
    final first = excel.getDefaultSheet();
    final sheet = excel['Profit & Loss'];
    xl.CellValue t(String v) => xl.TextCellValue(v);
    xl.CellValue n(num v) => xl.DoubleCellValue(v.toDouble());

    sheet.appendRow([t(r.lodgeName), t('${r.fromDate} to ${r.toDate}')]);
    sheet.appendRow([]);
    sheet.appendRow([t('Particulars'), t('Amount')]);
    for (final l in plStatement(r)) {
      sheet.appendRow([t(l.label), l.value == null ? t('Not set up') : n(l.value!)]);
    }
    sheet.appendRow([]);
    sheet.appendRow([for (final h in kSectionHeadings) t(h)]);
    final sales = r.revenue.byStream;
    for (final row in [...sectionRows(sales, (v) => v.toStringAsFixed(2)), sectionTotalRow(sales, (v) => v.toStringAsFixed(2))]) {
      sheet.appendRow([for (final (i, cell) in row.indexed) i > 0 && num.tryParse(cell) != null ? n(num.parse(cell)) : t(cell)]);
    }
    sheet.appendRow([]);
    sheet.appendRow([t('Reconciliation with the Sales ledger'), t('Amount')]);
    for (final l in r.reconciliation) {
      sheet.appendRow([t(l.label), n(l.amount)]);
    }
    sheet.appendRow([]);
    sheet.appendRow([t('Expense category'), t('Amount')]);
    for (final c in r.expenses.byCategory) {
      sheet.appendRow([t(c.categoryName), n(c.amount)]);
    }
    final assets = excel['Depreciation'];
    assets.appendRow([t('Asset'), t('Category'), t('This period'), t('Book value')]);
    for (final a in r.depreciation.byAsset) {
      assets.appendRow([t(a.name), t(a.categoryName), n(a.periodDepreciation), n(a.bookValue)]);
    }
    for (final skipped in r.depreciation.skipped) {
      assets.appendRow([t(skipped.name), t('Not depreciated: ${skipped.reason}')]);
    }
    if (history != null && history.columns.isNotEmpty) {
      final periods = excel['Period by period'];
      periods.appendRow([t('Particulars'), for (final c in history.columns) t(c.label)]);
      for (final row in kPlHistoryRows) {
        periods.appendRow([
          t(row.label),
          for (final c in history.columns) row.value(c) == null ? t('-') : n(row.value(c)!),
        ]);
      }
    }
    if (first != null) excel.delete(first);
    final bytes = excel.encode();
    if (bytes == null) throw StateError('Could not build the workbook.');
    return Uint8List.fromList(bytes);
  }
}
