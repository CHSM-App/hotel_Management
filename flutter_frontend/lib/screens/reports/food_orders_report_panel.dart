import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/report.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/h_scroll_table.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'report_insights.dart';
import 'report_kit.dart';
import 'report_widgets.dart';

/// Reports > Restaurant: orders, busy hours and what sells.
class FoodOrdersReportPanel extends ConsumerWidget {
  const FoodOrdersReportPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).foodOrders;
    final analytics = ref.watch(reportsViewModelProvider).analyticsOverview?.valueOrNull;

    return InsightPage(
      children: [
        switch (async) {
          null || AsyncLoading() => const ReportLoading(),
          AsyncError(:final error) => ReportError(message: error.toString()),
          AsyncData(:final value) => _Loaded(report: value, analytics: analytics),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }
}

class _Loaded extends StatelessWidget {
  final FoodOrdersReport report;
  final AnalyticsOverview? analytics;

  const _Loaded({required this.report, this.analytics});

  @override
  Widget build(BuildContext context) {
    final s = report.summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MetricGrid([
          Metric(label: 'Billed', value: formatPrice(s.billedValue), icon: Icons.restaurant_rounded, hero: true, link: 'food'),
          Metric(label: 'Orders', value: '${s.totalOrders}', icon: Icons.receipt_long_rounded, note: '${s.deliveredCount} delivered', link: 'food'),
          // Food ordered to a room rides on that stay's combined bill, so the
          // room report leaves it out and it needs a home here.
          if (s.onStayBillValue > 0)
            Metric(label: 'Room service', value: formatPrice(s.onStayBillValue), icon: Icons.room_service_rounded, note: "On a room's bill"),
          Metric(label: 'Delivered, not billed', value: formatPrice(s.unbilledDeliveredValue), icon: Icons.hourglass_bottom_rounded, color: AppTheme.checkout, link: 'food'),
          Metric(label: 'Cancelled', value: '${s.cancelledCount}', icon: Icons.cancel_rounded, color: AppTheme.reserved),
        ]),
        const SizedBox(height: AppTheme.s16),
        ChartGrid([
          if (analytics != null) ReportHourlyBars(title: 'Orders by hour of day', hours: analytics!.ordersByHour),
          if (analytics != null)
            ReportBilledRing(title: 'Billed vs. unbilled', billedValue: s.billedValue, deliveredValue: s.deliveredValue, formatValue: formatPrice),
          if (report.byItem.isNotEmpty)
            PieCard(
              title: 'Sales by dish',
              entries: [for (final i in report.byItem) (i.portion.isEmpty ? i.name : '${i.name} (${i.portion})', i.amount)],
            ),
        ]),
        if (report.byItem.isNotEmpty) ...[
          const SizedBox(height: AppTheme.s16),
          _ItemsSheet(items: report.byItem),
        ],
        ReportFindings(foodInsights(report, analytics?.ordersByHour ?? const [])),
        const RegisterLinks(['food-orders', 'food-items']),
      ],
    );
  }
}

/// Top selling items for the period as a sheet: item, portion, total orders,
/// qty sold, sale amount and share of the period's sales.
class _ItemsSheet extends StatelessWidget {
  final List<FoodItemSale> items;
  const _ItemsSheet({required this.items});

  static const _w = [190.0, 80.0, 90.0, 80.0, 110.0, 70.0];

  @override
  Widget build(BuildContext context) {
    Widget cell(int c, String t, {bool bold = false, TextAlign align = TextAlign.left}) => TableCol(
      width: _w[c],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: 10),
        child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: align, style: TextStyle(fontSize: 13, fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
      ),
    );
    Widget row(List<String> v, {bool bold = false, bool shaded = false}) => Container(
      color: shaded ? Colors.black.withValues(alpha: 0.03) : null,
      child: Row(children: [
        cell(0, v[0], bold: bold),
        cell(1, v[1], bold: bold),
        for (var c = 2; c < 6; c++) cell(c, v[c], bold: bold, align: TextAlign.right),
      ]),
    );
    // Top 10 by sale amount; the share is of everything sold in the period.
    final total = items.fold<double>(0, (t, i) => t + i.amount);
    final top = ([...items]..sort((a, b) => b.amount.compareTo(a.amount))).take(10).toList();
    return NeuCard(
      padding: EdgeInsets.zero,
      radius: AppTheme.rMedium,
      shadow: AppTheme.subtle,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        child: HScrollTable(
          rowsScrollbar: true,
          child: TableSheet(
            width: _w.fold<double>(0, (a, b) => a + b),
            child: StickyHeaderTable(
              header: Container(
                color: AppTheme.sidebarBrandWash,
                child: Row(children: [
                  for (final (i, l) in ['ITEM', 'PORTION', 'TOTAL ORDERS', 'QTY SOLD', 'SALE AMOUNT', 'SHARE'].indexed)
                    cell(i, l, bold: true, align: i > 1 ? TextAlign.right : TextAlign.left),
                ]),
              ),
              rows: [
                for (final (n, i) in top.indexed)
                  row([
                    i.name, i.portion.isEmpty ? '-' : i.portion, '${i.orders}', '${i.quantity}', formatPrice(i.amount),
                    '${total > 0 ? (i.amount / total * 100).round() : 0}%',
                  ], shaded: n.isOdd),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
