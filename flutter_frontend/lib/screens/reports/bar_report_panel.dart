import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../domain/models/bar.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../bar/bar_common.dart';
import '../theme.dart';
import 'item_sales_table.dart';
import 'report_widgets.dart';

/// Loads all three bar reports for a period in one go.
Future<BarReport> loadBarReport(WidgetRef ref, String from, String to) async {
  final uc = ref.read(barUsecaseProvider);
  final sales = await uc.salesReport(from, to);
  final stock = await uc.stockReport(from, to);
  final bills = await uc.bills(from, to);
  return BarReport(sales: sales, stock: stock, bills: bills);
}

const _kBarMethod = {'CASH': 'Cash', 'UPI': 'UPI', 'CARD': 'Card'};

/// Every way the total sales were settled, so the lines add up to the total:
/// counter payments, counter credit, and what went onto guests' room bills.
List<(String, double)> barSettlement(BarSales s) => [
  for (final e in s.byPayment.entries) ('Counter: ${_kBarMethod[e.key] ?? e.key}', e.value),
  if (s.creditGiven > 0) ('Counter: on credit', s.creditGiven),
  if (s.roomTotal > 0) ('On room bills', s.roomTotal),
  ('Total sales', s.total),
];

/// Bar report: sales, stock and bills on one page for the range chosen above.
class BarReportPanel extends ConsumerStatefulWidget {
  final String fromDate;
  final String toDate;

  const BarReportPanel({super.key, required this.fromDate, required this.toDate});

  @override
  ConsumerState<BarReportPanel> createState() => _BarReportPanelState();
}

class _BarReportPanelState extends ConsumerState<BarReportPanel> {
  BarReport? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant BarReportPanel old) {
    super.didUpdateWidget(old);
    if (old.fromDate != widget.fromDate || old.toDate != widget.toDate) _load();
  }

  Future<void> _load() async {
    if (widget.toDate.compareTo(widget.fromDate) < 0) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await loadBarReport(ref, widget.fromDate, widget.toDate);
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = apiErrorMessage(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _kpi(String label, String value) => Expanded(
    child: NeuCard(
      padding: const EdgeInsets.all(AppTheme.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
          const SizedBox(height: 2),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: AppTheme.heading)),
        ],
      ),
    ),
  );

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.only(top: AppTheme.s24, bottom: AppTheme.s8),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _sales(BarSales s) => Column(
    children: [
      Row(children: [_kpi('Total sales', formatPrice(s.total)), const SizedBox(width: 8), _kpi('Bills', '${s.bills}')]),
      const SizedBox(height: 8),
      Row(children: [_kpi('Drinks', formatPrice(s.drinks)), const SizedBox(width: 8), _kpi('Food', formatPrice(s.food))]),
      const SizedBox(height: 8),
      Row(children: [_kpi('Drinks tax', formatPrice(s.tax)), const SizedBox(width: 8), _kpi('On room bills', formatPrice(s.roomTotal))]),
      const SizedBox(height: AppTheme.s12),
      BarSection(
        title: 'How total sales were settled',
        child: Column(children: [for (final (label, amount) in barSettlement(s)) _row(label, formatPrice(amount))]),
      ),
      if (s.byCategory.isNotEmpty) ...[
        const SizedBox(height: AppTheme.s8),
        BarSection(title: 'By category', child: Column(children: [for (final c in s.byCategory) _row('${c.category}${c.ml > 0 ? ' · ${c.ml} ml' : ''}', formatPrice(c.amount))])),
      ],
      if (s.byDay.length > 1) ...[
        const SizedBox(height: AppTheme.s8),
        ReportTrendChart(
          title: 'Sales by day',
          values: [for (final d in s.byDay) d.total],
          formatValue: formatPrice,
          firstLabel: formatShortDate(s.byDay.first.date),
          midLabel: formatShortDate(s.byDay[(s.byDay.length - 1) ~/ 2].date),
          lastLabel: formatShortDate(s.byDay.last.date),
        ),
        const SizedBox(height: AppTheme.s8),
        BarSection(
          title: 'Best days',
          child: Column(children: [
            for (final d in ([...s.byDay]..sort((a, b) => b.total.compareTo(a.total))).take(3))
              _row(formatIsoDate(d.date), formatPrice(d.total)),
          ]),
        ),
      ],
    ],
  );

  /// Item-wise table for one side of the counter: drinks (`DRINK`) or the
  /// dishes ordered on bar orders (`FOOD`).
  Widget _items(BarSales s, String kind) {
    final drinks = kind == 'DRINK';
    final items = s.byItem.where((i) => i.kind == kind).toList();
    final units = items.fold<int>(0, (a, i) => a + i.quantity);
    final amount = items.fold<double>(0, (a, i) => a + i.amount);
    // The same item can arrive from counter and room bills: add them together.
    final merged = <String, (int, double)>{};
    for (final i in items) {
      final key = i.size.isEmpty ? i.name : '${i.name} (${i.size})';
      final have = merged[key] ?? (0, 0.0);
      merged[key] = (have.$1 + i.quantity, have.$2 + i.amount);
    }
    final ranked = merged.entries.toList()..sort((a, b) => b.value.$1.compareTo(a.value.$1));
    List<(String, String, String)> rank(Iterable<MapEntry<String, (int, double)>> list) =>
        [for (final e in list) (e.key, '${e.value.$1} sold', formatPrice(e.value.$2))];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          _kpi(drinks ? 'Drinks sales' : 'Restaurant sales', formatPrice(amount)),
          const SizedBox(width: 8),
          _kpi(drinks ? 'Units sold' : 'Dishes sold', '$units'),
        ]),
        const SizedBox(height: AppTheme.s12),
        if (ranked.isNotEmpty) ReportRankList(title: 'Best sellers', rows: rank(ranked.take(5))),
        if (ranked.length >= 10) ...[
          const SizedBox(height: AppTheme.s8),
          ReportRankList(title: 'Sold least (among items that sold)', rows: rank(ranked.reversed.take(5))),
        ],
        ReportDetails(
          title: drinks ? 'All drinks sold' : 'All dishes sold',
          child: ItemSalesTable(
            variantLabel: drinks ? 'Size' : 'Portion',
            emptyMessage: drinks ? 'No drinks sold in this period.' : 'No dishes sold on bar orders in this period.',
            rows: [for (final i in items) (name: i.name, variant: i.size, quantity: i.quantity, amount: i.amount)],
          ),
        ),
      ],
    );
  }

  Widget _row(String l, String r) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(children: [Expanded(child: Text(l)), Text(r, style: const TextStyle(fontWeight: FontWeight.w700))]),
  );

  Widget _stockCard(BarStockRow p) => NeuCard(
    margin: const EdgeInsets.only(bottom: AppTheme.s8),
    padding: const EdgeInsets.all(AppTheme.s12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [Expanded(child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700))), if (p.isLow) const BarChip('Low', color: AppTheme.danger)]),
        const SizedBox(height: 4),
        Text('Opening ${p.opening.text} · In ${p.purchased.text} · Sold ${p.sold.text}', style: const TextStyle(fontSize: 13, color: AppTheme.text)),
        Text('Wastage ${p.wastage.text} · Closing ${p.closing.text} · Now ${p.current.text}', style: const TextStyle(fontSize: 13, color: AppTheme.text)),
      ],
    ),
  );

  Widget _stock(List<BarStockRow> rows) {
    final low = rows.where((p) => p.isLow).toList();
    final wasted = rows.where((p) => p.wastage.stockMl > 0).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          _kpi('Products', '${rows.length}'),
          const SizedBox(width: 8),
          _kpi('Running low', '${low.length}'),
          const SizedBox(width: 8),
          _kpi('With wastage', '$wasted'),
        ]),
        const SizedBox(height: AppTheme.s12),
        // The ones to reorder stay on the page: this is the decision.
        if (low.isEmpty)
          const Text('Nothing is running low.')
        else
          BarSection(
            title: 'Reorder now',
            child: Column(children: [for (final p in low) _row(p.name, p.current.text)]),
          ),
        ReportDetails(title: 'Full stock movement', child: Column(children: [for (final p in rows) _stockCard(p)])),
      ],
    );
  }

  Widget _bills(List<BarBillRow> rows) {
    final total = rows.fold<double>(0, (t, b) => t + b.total);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          _kpi('Counter bills', '${rows.length}'),
          const SizedBox(width: 8),
          _kpi('Billed', formatPrice(total)),
          const SizedBox(width: 8),
          _kpi('Average bill', formatPrice(rows.isEmpty ? 0 : (total / rows.length).round())),
        ]),
        ReportDetails(title: 'Counter bills', child: _billCards(rows)),
      ],
    );
  }

  Widget _billCards(List<BarBillRow> rows) => Column(
    children: [
      for (final b in rows)
        NeuCard(
          margin: const EdgeInsets.only(bottom: AppTheme.s8),
          padding: const EdgeInsets.all(AppTheme.s12),
          child: Row(
            children: [
              Expanded(child: Text('Bill ${b.billNumber} · ${formatIsoDate((b.billDate ?? '').split('T').first)}${(b.customerName ?? '').isEmpty ? '' : ' · ${b.customerName}'}')),
              Text(formatPrice(b.total), style: const TextStyle(fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      if (rows.isEmpty) const NeuNotice(icon: Icons.receipt_long_rounded, message: 'No bills in this period.'),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(AppTheme.gutter(context), 0, AppTheme.gutter(context), AppTheme.s24),
      children: [
        if (_loading && d == null)
          const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
        else if (_error != null && d == null)
          NeuNotice(icon: Icons.error_outline_rounded, message: _error!)
        else if (d != null) ...[
          _sales(d.sales),
          _heading('Drinks'),
          _items(d.sales, 'DRINK'),
          _heading('Restaurant'),
          _items(d.sales, 'FOOD'),
          _heading('Stock'),
          _stock(d.stock),
          _heading('Counter bills'),
          _bills(d.bills),
        ],
      ],
    );
  }
}
