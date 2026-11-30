import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/report.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'item_sales_table.dart';
import 'report_insights.dart';
import 'report_widgets.dart';

/// Food orders register — mirrors the web's Reports > Food orders tab.
class FoodOrdersReportPanel extends ConsumerWidget {
  const FoodOrdersReportPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).foodOrders;
    final analytics = ref.watch(reportsViewModelProvider).analyticsOverview?.valueOrNull;

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppTheme.s16, AppTheme.s4, AppTheme.s16, AppTheme.s32),
      physics: const AlwaysScrollableScrollPhysics(),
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
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StatGrid(
          items: [
            StatItem(label: 'Orders', value: '${s.totalOrders}'),
            StatItem(label: 'Delivered', value: '${s.deliveredCount}'),
            StatItem(label: 'Cancelled', value: '${s.cancelledCount}'),
            StatItem(
              label: 'Billed',
              value: formatPrice(s.billedValue),
              accent: true,
            ),
            // Food ordered to a room rides on that stay's combined bill
            // rather than its own — the Room Bookings report excludes it
            // from the room total, so it needs a home here instead.
            if (s.onStayBillValue > 0)
              StatItem(
                label: 'Room service',
                value: formatPrice(s.onStayBillValue),
                note: "on a room's bill",
              ),
          ],
        ),
        const SizedBox(height: AppTheme.s16),
        ReportFindings(foodInsights(report, analytics?.ordersByHour ?? const [])),
        if (analytics != null) ...[
          ReportHourlyBars(title: 'Orders by hour of day', hours: analytics!.ordersByHour),
          const SizedBox(height: AppTheme.s16),
          ReportBilledRing(
            title: 'Billed vs. unbilled',
            billedValue: s.billedValue,
            deliveredValue: s.deliveredValue,
            formatValue: formatPrice,
          ),
          const SizedBox(height: AppTheme.s16),
        ],
        if (ranked.top.isNotEmpty) ...[
          ReportRankList(title: 'Best sellers', rows: rank(ranked.top)),
          const SizedBox(height: AppTheme.s16),
        ],
        if (ranked.bottom.isNotEmpty) ...[
          ReportRankList(title: 'Sold least (among items that sold)', rows: rank(ranked.bottom)),
          const SizedBox(height: AppTheme.s16),
        ],
        ReportDetails(
          title: 'Items sold',
          child: ItemSalesTable(
            variantLabel: 'Portion',
            emptyMessage: 'No dishes sold in this period.',
            rows: [for (final i in report.byItem) (name: i.name, variant: i.portion, quantity: i.quantity, amount: i.amount)],
          ),
        ),
        const SizedBox(height: AppTheme.s16),
        ReportDetails(
          title: 'Food orders',
          child: report.orders.isEmpty
              ? const NeuNotice(
                  icon: Icons.room_service_rounded,
                  message: 'No food orders in this period.',
                )
              : ReportDataTable(
                  columns: const [
                    ReportTableColumn('Order', width: 66),
                    ReportTableColumn('Placed', width: 90),
                    ReportTableColumn('Source', width: 90),
                    ReportTableColumn('Guest', width: 110),
                    ReportTableColumn('Items', width: 50, align: TextAlign.right),
                    ReportTableColumn('Status', width: 90),
                    ReportTableColumn('Bill no.', width: 80),
                    ReportTableColumn('Amount', width: 84, align: TextAlign.right),
                  ],
                  rows: [for (final o in report.orders) _orderRow(o)],
                  totals: [
                    'Total', '${s.totalOrders} orders', '', '',
                    '${report.orders.fold<num>(0, (n, o) => o.status == 'CANCELLED' ? n : n + o.itemCount)}', '', '',
                    // Cancelled orders are never billed, so the footed total
                    // excludes them — matches the summary's deliveredValue/
                    // billedValue, and the PDF/Excel exports' own totals rows.
                    formatPrice(
                      report.orders.fold<num>(0, (sum, o) => o.status == 'CANCELLED' ? sum : sum + o.subtotal),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  List<String> _orderRow(ReportFoodOrderRow o) => [
    '#${o.orderNumber}',
    formatDateTime(o.placedAt),
    '${kOrderSourceLabel[o.source] ?? o.source}${_place(o)}',
    o.guestName ?? '—',
    '${o.itemCount}',
    kOrderStatusLabel[o.status] ?? o.status,
    o.invoiceNumber ?? '—',
    formatPrice(o.subtotal),
  ];

  String _place(ReportFoodOrderRow o) {
    final place = o.roomNumber ?? o.tableLabel;
    return place == null ? '' : ' · $place';
  }
}
