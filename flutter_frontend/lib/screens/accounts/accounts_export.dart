import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../bookings/receipt_download.dart';
import '../reports/report_pdf_style.dart';
import '../theme.dart';

/// A column of a downloaded Accounts table; [flex] is its relative PDF width.
typedef AccExportColumn = ({String label, double flex, bool money});

/// What an Accounts page downloads. A money cell is a [num] (or '' when blank),
/// so Excel gets real numbers it can add up; every other cell is a [String].
class AccExportTable {
  final String title;
  final String period;
  final String fileName; // without extension
  final String? lodgeName;
  final List<AccExportColumn> columns;
  final List<List<Object>> rows;
  final List<Object> totals;

  const AccExportTable({
    required this.title,
    required this.period,
    required this.fileName,
    this.lodgeName,
    required this.columns,
    required this.rows,
    required this.totals,
  });

  Future<Uint8List> pdf() {
    String text(Object v) => v is num ? ReportPdfStyle.amount(v) : ReportPdfStyle.ascii('$v');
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
              name: (lodgeName ?? '').isEmpty ? title : lodgeName!,
              title: title,
              subtitle: period,
              generatedAt: DateTime.now(),
            ),
            ReportPdfStyle.table(
              columns: [
                for (final c in columns)
                  ReportPdfColumn(c.label, flex: c.flex, align: c.money ? pw.TextAlign.right : pw.TextAlign.left),
              ],
              fontSize: 7,
              rows: [for (final r in rows) [for (final v in r) text(v)]],
              totals: [for (final v in totals) text(v)],
            ),
          ],
        ),
      );
      return doc;
    });
  }

  Uint8List excel() {
    final book = xl.Excel.createExcel();
    final first = book.getDefaultSheet();
    final sheet = book[title.replaceAll('&', 'and')];
    xl.CellValue cell(Object v) => v is num ? xl.DoubleCellValue(v.toDouble()) : xl.TextCellValue('$v');
    sheet.appendRow([cell(lodgeName ?? ''), cell(title), cell(period)]);
    sheet.appendRow([]);
    sheet.appendRow([for (final c in columns) cell(c.label)]);
    for (final r in [...rows, totals]) {
      sheet.appendRow([for (final v in r) cell(v)]);
    }
    if (first != null) book.delete(first);
    final bytes = book.encode();
    if (bytes == null) throw StateError('Could not build the workbook.');
    return Uint8List.fromList(bytes);
  }
}

/// The PDF and Excel download buttons of an Accounts page: two equal,
/// full-width buttons on a phone, compact and right-aligned on a wider window.
class AccExportButtons extends StatefulWidget {
  /// Null while there is nothing to download, which disables both buttons.
  final AccExportTable Function()? table;

  const AccExportButtons({super.key, required this.table});

  @override
  State<AccExportButtons> createState() => _AccExportButtonsState();
}

class _AccExportButtonsState extends State<AccExportButtons> {
  String? _busy; // 'pdf' | 'xlsx'

  Future<void> _download(String ext) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = ext);
    try {
      final t = widget.table!();
      final bytes = ext == 'pdf' ? await t.pdf() : t.excel();
      final name = '${t.fileName}.$ext';
      final path = await saveBytesToDevice(bytes, name);
      messenger.showSnackBar(
        SnackBar(
          content: Text(ext == 'pdf' ? 'PDF saved.' : 'Excel file saved.'),
          action: canOpenSavedFile ? SnackBarAction(label: 'Open', onPressed: () => openSavedFile(path, name)) : null,
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not build the file: $e')));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Widget _button(String ext, String label, IconData icon, Color color) => OutlinedButton.icon(
    onPressed: widget.table == null || _busy != null ? null : () => _download(ext),
    icon: _busy == ext
        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
        : Icon(icon, size: 18),
    label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    style: OutlinedButton.styleFrom(
      foregroundColor: color,
      backgroundColor: AppTheme.card,
      minimumSize: const Size(0, 44),
      side: const BorderSide(color: AppTheme.border2),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final phone = AppTheme.isPhone(context);
    final pdf = _button('pdf', phone ? 'PDF' : 'Download PDF', Icons.picture_as_pdf_rounded, AppTheme.accent);
    final excel = _button('xlsx', phone ? 'Excel' : 'Download Excel', Icons.table_chart_rounded, AppTheme.edit);
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (phone) Expanded(child: pdf) else pdf,
        const SizedBox(width: AppTheme.s8),
        if (phone) Expanded(child: excel) else excel,
      ],
    );
  }
}
