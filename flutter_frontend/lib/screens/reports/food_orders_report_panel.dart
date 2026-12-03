import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/report.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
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
    final ranked = sellers(report.byItem);
    List<(String, String, String)> rank(List<FoodItemSale> items) => [
      for (final i in items)
        (i.portion.isEmpty ? i.name : '${i.name} (${i.portion})', '${i.quantity} sold', formatPrice(i.amount)),
    ];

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
          if (ranked.top.isNotEmpty) ReportRankList(title: 'Best sellers', rows: rank(ranked.top)),
          if (ranked.bottom.isNotEmpty) ReportRankList(title: 'Sold least (among items that sold)', rows: rank(ranked.bottom)),
        ]),
        ReportFindings(foodInsights(report, analytics?.ordersByHour ?? const [])),
        const RegisterLinks(['food']),
      ],
    );
  }
}
