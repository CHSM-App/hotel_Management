import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../domain/models/bar.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'report_kit.dart';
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

/// Reports > Bar: sales, sellers and what to reorder, for the range above.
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

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.only(bottom: AppTheme.s8),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  List<Widget> _sales(BarSales s, int counterBills) => [
    MetricGrid([
      Metric(label: 'Total bar sales', value: formatPrice(s.total), icon: Icons.local_bar_rounded, hero: true, link: 'acc-sales'),
      Metric(label: 'Bills', value: '${s.bills}', icon: Icons.receipt_long_rounded, note: '$counterBills at the counter', link: 'billing'),
      Metric(label: 'Drinks', value: formatPrice(s.drinks), icon: Icons.wine_bar_rounded),
      Metric(label: 'Food', value: formatPrice(s.food), icon: Icons.restaurant_rounded),
      Metric(label: 'Drinks tax', value: formatPrice(s.tax), icon: Icons.percent_rounded, link: 'acc-gst'),
      Metric(label: 'On room bills', value: formatPrice(s.roomTotal), icon: Icons.bed_rounded),
    ]),
    if (s.byDay.length > 1)
      ReportTrendChart(
        title: 'Sales by day',
        values: [for (final d in s.byDay) d.total],
        formatValue: formatPrice,
        firstLabel: formatShortDate(s.byDay.first.date),
        midLabel: formatShortDate(s.byDay[(s.byDay.length - 1) ~/ 2].date),
        lastLabel: formatShortDate(s.byDay.last.date),
      ),
    ChartGrid([
      // The last settlement line is the total, which the pie shows in its middle.
      PieCard(title: 'How sales were settled', link: 'acc-money', entries: [for (final (label, amount) in barSettlement(s)) if (label != 'Total sales') (label, amount)]),
      if (s.byCategory.isNotEmpty)
        PieCard(title: 'Sales by category', entries: [for (final c in s.byCategory) ('${c.category}${c.ml > 0 ? ' · ${c.ml} ml' : ''}', c.amount)]),
    ]),
  ];

  /// Sellers on one side of the counter: drinks (`DRINK`) or the dishes
  /// ordered on bar orders (`FOOD`).
  List<Widget> _items(BarSales s, String kind) {
    final drinks = kind == 'DRINK';
    // The same item can arrive from counter and room bills: add them together.
    final merged = <String, (int, double)>{};
    for (final i in s.byItem.where((i) => i.kind == kind)) {
      final key = i.size.isEmpty ? i.name : '${i.name} (${i.size})';
      final have = merged[key] ?? (0, 0.0);
      merged[key] = (have.$1 + i.quantity, have.$2 + i.amount);
    }
    if (merged.isEmpty) return const [];
    final ranked = merged.entries.toList()..sort((a, b) => b.value.$1.compareTo(a.value.$1));
    List<(String, String, String)> rank(Iterable<MapEntry<String, (int, double)>> list) =>
        [for (final e in list) (e.key, '${e.value.$1} sold', formatPrice(e.value.$2))];
    return [
      _heading(drinks ? 'Drinks' : 'Restaurant'),
      ChartGrid([
        PieCard(title: drinks ? 'Drinks sales' : 'Dish sales', entries: [for (final e in ranked) (e.key, e.value.$2)]),
        ReportRankList(title: 'Best sellers', rows: rank(ranked.take(5))),
        if (ranked.length >= 10) ReportRankList(title: 'Sold least (among items that sold)', rows: rank(ranked.reversed.take(5))),
      ]),
    ];
  }

  List<Widget> _stock(List<BarStockRow> rows) {
    final low = rows.where((p) => p.isLow).toList();
    return [
      _heading('Stock'),
      MetricGrid([
        Metric(label: 'Products', value: '${rows.length}', icon: Icons.inventory_2_rounded, link: 'barMenu'),
        Metric(label: 'Running low', value: '${low.length}', icon: Icons.warning_amber_rounded, color: AppTheme.checkout, link: 'barMenu'),
        Metric(label: 'With wastage', value: '${rows.where((p) => p.wastage.stockMl > 0).length}', icon: Icons.delete_outline_rounded, color: AppTheme.reserved),
      ]),
      const SizedBox(height: AppTheme.s16),
      // The ones to reorder stay on the page: this is the decision.
      ReportFindings([
        for (final p in low.take(8)) ReportInsight(tone: 'warn', title: 'Reorder ${p.name}', body: '${p.current.text} left.'),
      ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return InsightPage(
      children: [
        if (_loading && d == null)
          const ReportLoading()
        else if (_error != null && d == null)
          NeuNotice(icon: Icons.error_outline_rounded, message: _error!)
        else if (d != null) ...[
          ..._sales(d.sales, d.bills.length),
          ..._items(d.sales, 'DRINK'),
          ..._items(d.sales, 'FOOD'),
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _stock(d.stock)),
          const RegisterLinks(['bar-orders', 'bar-items', 'billing', 'barMenu']),
        ],
      ],
    );
  }
}
