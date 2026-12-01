import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/printing/receipt_raster.dart';

/// A line of text that has to be drawn as a picture, and the picture.
typedef _Line = ({String text, double size, bool bold, int color});
typedef _Picture = ({pw.MemoryImage image, double width, double height});

/// Shared look for every report PDF — mirrors bookingReportFile.js's
/// createLayout(): the same greys (a document that gets printed on a mono
/// laser, so a tint chosen for a screen would wash out), the same headings,
/// tiles and tables, so Bookings/Occupancy/GST read as one family even
/// though only Bookings has a web original to match exactly.
class ReportPdfStyle {
  ReportPdfStyle._();

  static const ink = PdfColor.fromInt(0xFF191919);
  static const muted = PdfColor.fromInt(0xFF737373);
  static const rule = PdfColor.fromInt(0xFFAAAAAA);
  static const band = PdfColor.fromInt(0xFFEEEEEE);
  static const zebra = PdfColor.fromInt(0xFFF7F7F7);

  static const margin = 24.0;

  /// A4 content width (page width minus [margin] on both sides), portrait and
  /// landscape — what [tiles] needs to size its columns in real points. A4 is
  /// 595 x 842pt; hardcoded rather than read off `PdfPageFormat.a4` so this
  /// stays a compile-time constant.
  static const contentWidthPortrait = 595.0 - margin * 2;
  static const contentWidthLandscape = 842.0 - margin * 2;

  /// jsPDF's built-in Helvetica has no Unicode glyphs and package:pdf's base14
  /// fonts are the same standard 14 — so the few non-Latin-1 characters the
  /// app's own strings carry (₹, en/em-dash, curly quotes) still have to be
  /// folded down. Mirrors BillPdf.ascii.
  static String ascii(String s) => s
      .replaceAll('₹', 'Rs.')
      .replaceAll(RegExp('[–—]'), '-')
      .replaceAll('·', '.')
      .replaceAll(RegExp('[‘’]'), "'")
      .replaceAll(RegExp('[“”]'), '"');

  /// Indian grouping, two decimals, "—" for null — mirrors formatAmount() in
  /// bookingReportFile.js.
  static String amount(num? n) {
    if (n == null) return '—';
    return NumberFormat('#,##,##0.00', 'en_IN').format(n);
  }

  static String count(num? n) => n == null ? '—' : n.toString();

  static String dateOnly(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    final datePart = iso.split('T').first;
    final parts = datePart.split('-');
    if (parts.length != 3) return iso;
    final m = int.tryParse(parts[1]);
    if (m == null || m < 1 || m > 12) return iso;
    return '${parts[2]}/${parts[1]}/${parts[0]}';
  }

  static String dateTime(DateTime value) {
    final months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final local = value.toLocal();
    final time = DateFormat('h:mm a').format(local);
    return '${local.day.toString().padLeft(2, '0')} ${months[local.month - 1]} ${local.year}, $time';
  }

  /// The whole calendar month, or a from/to span — mirrors
  /// reportPeriodLabel()/wholeMonthLabel() in bookingReportFile.js.
  static String periodLabel(String fromDate, String toDate) {
    final whole = _wholeMonthLabel(fromDate, toDate);
    if (whole != null) return whole;
    return '${dateOnly(fromDate)} to ${dateOnly(toDate)}';
  }

  static String? _wholeMonthLabel(String fromDate, String toDate) {
    final f = fromDate.split('-').map(int.tryParse).toList();
    final t = toDate.split('-').map(int.tryParse).toList();
    if (f.length != 3 || t.length != 3 || f.any((e) => e == null) || t.any((e) => e == null)) {
      return null;
    }
    final fy = f[0]!, fm = f[1]!, fd = f[2]!;
    final ty = t[0]!, tm = t[1]!, td = t[2]!;
    if (fy != ty || fm != tm || fd != 1) return null;
    final lastDay = DateTime.utc(ty, tm + 1, 0).day;
    if (td != lastDay) return null;
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[fm - 1]} $fy';
  }

  // ── Marathi / Hindi text ───────────────────────────────────────────────

  // ponytail: kept for the app's lifetime; clear per file if memory ever matters.
  static final Map<_Line, _Picture> _drawn = {};
  static final Set<_Line> _wanted = {};

  /// Use in place of [pw.Text] for anything that can hold a name or free text.
  /// Marathi and Hindi come out as a picture drawn by Flutter: embedding the
  /// font is not enough, as the pdf package does not shape Devanagari, so matras
  /// and joined letters would land in the wrong order. The document must be
  /// saved through [save], which draws those pictures. Same approach as the
  /// advance receipt.
  static pw.Widget text(
    String value, {
    pw.TextStyle? style,
    pw.TextAlign? textAlign,
    int? maxLines,
    pw.TextOverflow? overflow,
  }) {
    final folded = ascii(value);
    if (!folded.runes.any((c) => c > 0xFF)) {
      return pw.Text(folded, style: style, textAlign: textAlign, maxLines: maxLines, overflow: overflow);
    }
    final _Line line = (
      text: value,
      size: style?.fontSize ?? 8,
      bold: style?.fontWeight == pw.FontWeight.bold,
      color: (style?.color ?? ink).toInt(),
    );
    final picture = _drawn[line];
    if (picture == null) {
      _wanted.add(line);
      return pw.SizedBox();
    }
    // A new widget each time (a pdf widget remembers where it was laid out); the
    // image itself is shared. Both sides are pinned, or the box takes all the
    // room its row will give; text too long for its slot shrinks, not clips.
    return pw.SizedBox(
      width: picture.width,
      height: picture.height,
      child: pw.FittedBox(
        fit: pw.BoxFit.scaleDown,
        alignment: switch (textAlign) {
          pw.TextAlign.right => pw.Alignment.centerRight,
          pw.TextAlign.center => pw.Alignment.center,
          _ => pw.Alignment.centerLeft,
        },
        child: pw.Image(picture.image, width: picture.width, height: picture.height),
      ),
    );
  }

  /// Saves the document [compose] builds. If it asked for text not yet drawn,
  /// draws it and builds once more; an all-English file is built only once.
  static Future<Uint8List> save(pw.Document Function() compose) async {
    _wanted.clear();
    final bytes = await compose().save();
    if (_wanted.isEmpty) return bytes;
    for (final line in _wanted.toList()) {
      _drawn[line] = await _draw(line);
    }
    return compose().save();
  }

  static Future<_Picture> _draw(_Line line) async {
    const scale = 5.0; // pixels per point: 360 dpi, crisp in print
    final painter = TextPainter(
      text: TextSpan(
        text: line.text.replaceAll('\n', ' '),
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
    return (image: pw.MemoryImage(png!.buffer.asUint8List()), width: width / scale, height: height / scale);
  }

  // ── Widgets ────────────────────────────────────────────────────────────

  /// Property on the left, document title/period/generated-at on the right —
  /// the same masthead shape every report PDF opens with.
  static pw.Widget masthead({
    required String name,
    String? gstin,
    required String title,
    required String subtitle,
    required DateTime generatedAt,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  ReportPdfStyle.text(
                    ascii(name.isEmpty ? 'Report' : name),
                    style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: ink),
                  ),
                  if (gstin != null) ...[
                    pw.SizedBox(height: 3),
                    text('GSTIN  ${ascii(gstin)}', style: pw.TextStyle(fontSize: 8, color: muted)),
                  ],
                ],
              ),
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                ReportPdfStyle.text(
                  ascii(title.toUpperCase()),
                  style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: ink),
                ),
                pw.SizedBox(height: 3),
                ReportPdfStyle.text(ascii(subtitle), style: pw.TextStyle(fontSize: 8, color: muted)),
                pw.SizedBox(height: 2),
                text('Generated ${dateTime(generatedAt)}', style: pw.TextStyle(fontSize: 8, color: muted)),
              ],
            ),
          ],
        ),
        pw.SizedBox(height: 10),
        pw.Container(height: 1.2, color: ink),
        pw.SizedBox(height: 12),
      ],
    );
  }

  static pw.Widget note(String text) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 10),
    child: ReportPdfStyle.text(
      ascii(text),
      style: pw.TextStyle(fontSize: 7, fontStyle: pw.FontStyle.italic, color: muted),
    ),
  );

  static pw.Widget heading(String text, {String? subtitle}) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Expanded(
            child: ReportPdfStyle.text(
              ascii(text.toUpperCase()),
              style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: ink),
            ),
          ),
          if (subtitle != null)
            ReportPdfStyle.text(ascii(subtitle), style: pw.TextStyle(fontSize: 7.5, color: muted)),
        ],
      ),
      pw.SizedBox(height: 4),
      pw.Container(height: 0.8, color: ink),
      pw.SizedBox(height: 10),
    ],
  );

  static pw.Widget subheading(String text) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 6),
    child: ReportPdfStyle.text(ascii(text), style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: ink)),
  );

  /// Label-above-value tiles — a handful of short facts where a full table
  /// would be all frame and no content. `width` must be the page's real
  /// content width in points (see [contentWidthPortrait]/[contentWidthLandscape])
  /// — a tile is sized as a genuine fraction of it, not a bare percentage
  /// number, which is not a valid point width and clipped every label.
  static pw.Widget tiles(List<(String, String)> entries, {required double width, int perRow = 3}) {
    final spacing = 4.0;
    final tileWidth = (width - spacing * (perRow - 1)) / perRow;
    return pw.Wrap(
      spacing: spacing,
      runSpacing: 10,
      children: [
        for (final (label, value) in entries)
          pw.SizedBox(
            width: tileWidth,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                ReportPdfStyle.text(
                  ascii(label.toUpperCase()),
                  style: pw.TextStyle(fontSize: 6.5, color: muted),
                  maxLines: 1,
                  overflow: pw.TextOverflow.clip,
                ),
                pw.SizedBox(height: 2),
                ReportPdfStyle.text(
                  ascii(value),
                  style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: ink),
                  maxLines: 1,
                  overflow: pw.TextOverflow.clip,
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// A short arithmetic statement — "gross - discount = net" — as
  /// label/amount lines, the result ruled off from its parts. Mirrors
  /// layout.equation() in bookingReportFile.js.
  static pw.Widget equation(List<(String, String, bool)> lines, {double width = 260}) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        for (final (label, value, result) in lines)
          pw.Container(
            width: width,
            padding: const pw.EdgeInsets.symmetric(vertical: 2),
            decoration: result
                ? const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: 0.6, color: rule)))
                : null,
            child: pw.Row(
              children: [
                pw.Expanded(
                  child: pw.Padding(
                    padding: pw.EdgeInsets.only(left: result ? 0 : 8),
                    child: ReportPdfStyle.text(
                      ascii(label),
                      style: pw.TextStyle(
                        fontSize: 8,
                        fontWeight: result ? pw.FontWeight.bold : pw.FontWeight.normal,
                        color: ink,
                      ),
                    ),
                  ),
                ),
                ReportPdfStyle.text(
                  ascii(value),
                  style: pw.TextStyle(
                    fontSize: 8,
                    fontWeight: result ? pw.FontWeight.bold : pw.FontWeight.normal,
                    color: ink,
                  ),
                ),
              ],
            ),
          ),
        pw.SizedBox(height: 6),
      ],
    );
  }

  /// A ruled table with a shaded header row, optional zebra striping and an
  /// optional bold totals row — mirrors layout.table() in
  /// bookingReportFile.js, built on pw.Table rather than a manual canvas.
  static pw.Widget table({
    required List<ReportPdfColumn> columns,
    required List<List<String>> rows,
    List<String>? totals,
    double fontSize = 8,
    // Off, as on the web: a shaded row's fill would paint over the grid line
    // above it, and the full grid is what the design wants.
    bool zebra = false,
  }) {
    pw.TableRow headerRow() => pw.TableRow(
      decoration: const pw.BoxDecoration(color: band),
      children: [
        for (final c in columns)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 4),
            child: ReportPdfStyle.text(
              ascii(c.label),
              textAlign: c.align,
              style: pw.TextStyle(fontSize: fontSize, fontWeight: pw.FontWeight.bold, color: ink),
            ),
          ),
      ],
    );

    pw.TableRow bodyRow(List<String> cells, {bool shade = false, bool bold = false}) => pw.TableRow(
      decoration: shade ? const pw.BoxDecoration(color: zebraColor) : null,
      children: [
        for (var i = 0; i < columns.length; i++)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
            child: ReportPdfStyle.text(
              ascii(i < cells.length ? cells[i] : ''),
              textAlign: columns[i].align,
              maxLines: 1,
              overflow: pw.TextOverflow.clip,
              style: pw.TextStyle(
                fontSize: fontSize,
                fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: ink,
              ),
            ),
          ),
      ],
    );

    return pw.Table(
      columnWidths: {
        for (var i = 0; i < columns.length; i++) i: pw.FlexColumnWidth(columns[i].flex),
      },
      // A full grid — every cell boxed, not just ruled between rows.
      border: const pw.TableBorder(
        left: pw.BorderSide(width: 0.6, color: rule),
        right: pw.BorderSide(width: 0.6, color: rule),
        top: pw.BorderSide(width: 0.6, color: rule),
        bottom: pw.BorderSide(width: 0.6, color: rule),
        horizontalInside: pw.BorderSide(width: 0.3, color: rule),
        verticalInside: pw.BorderSide(width: 0.3, color: rule),
      ),
      children: [
        headerRow(),
        for (var i = 0; i < rows.length; i++) bodyRow(rows[i], shade: zebra && i.isOdd),
        if (totals != null) bodyRow(totals, bold: true),
      ],
    );
  }

  static const zebraColor = zebra;
}

class ReportPdfColumn {
  final String label;
  final double flex;
  final pw.TextAlign align;

  const ReportPdfColumn(this.label, {this.flex = 1, this.align = pw.TextAlign.left});
}
