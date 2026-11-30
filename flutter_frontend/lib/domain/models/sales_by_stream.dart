import 'json.dart';

/// One section's sales for a period: Room, Restaurant, Bar, Events &
/// functions or Other services. Computed on the server, so Overview, Tax & GST
/// and Profit & Loss always agree.
class SalesSectionRow {
  final String stream;
  final String label;
  final int bills;
  final num taxable;
  final num gst;
  final num nonGst; // liquor / drinks, the bar's own tax inside
  final num billed; // taxable + gst + nonGst
  final num netRevenue; // billed less every tax

  const SalesSectionRow({
    this.stream = '',
    this.label = '',
    this.bills = 0,
    this.taxable = 0,
    this.gst = 0,
    this.nonGst = 0,
    this.billed = 0,
    this.netRevenue = 0,
  });

  factory SalesSectionRow.fromJson(Map<String, dynamic> json) => SalesSectionRow(
    stream: asStringOrNull(json['stream']) ?? '',
    label: asStringOrNull(json['label']) ?? '',
    bills: asInt(json['bills']),
    taxable: asNum(json['taxable']),
    gst: asNum(json['gst']),
    nonGst: asNum(json['nonGst']),
    billed: asNum(json['billed']),
    netRevenue: asNum(json['netRevenue']),
  );
}

class SalesByStream {
  final List<SalesSectionRow> rows;
  final SalesSectionRow totals;
  final num roundOff;
  final num totalBilled; // the sum of the bills' own totals

  const SalesByStream({
    this.rows = const [],
    this.totals = const SalesSectionRow(),
    this.roundOff = 0,
    this.totalBilled = 0,
  });

  factory SalesByStream.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const SalesByStream();
    return SalesByStream(
      rows: (json['rows'] as List? ?? const [])
          .map((e) => SalesSectionRow.fromJson(e as Map<String, dynamic>))
          .toList(),
      totals: SalesSectionRow.fromJson(json['totals'] as Map<String, dynamic>? ?? const {}),
      roundOff: asNum(json['roundOff']),
      totalBilled: asNum(json['totalBilled']),
    );
  }

  /// Sections that had at least one bill.
  List<SalesSectionRow> get active => rows.where((r) => r.bills > 0).toList();
}
