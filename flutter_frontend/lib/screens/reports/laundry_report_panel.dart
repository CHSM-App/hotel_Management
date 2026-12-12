import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/report.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../theme.dart';
import 'report_insights.dart';
import 'report_kit.dart';
import 'report_widgets.dart';

/// Reports > Laundry: linen through the wash and guest laundry.
class LaundryReportPanel extends ConsumerWidget {
  const LaundryReportPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).laundry;
    final hasOtherServices = ref.watch(authViewModelProvider).me?.lodge.hasOtherServices ?? false;

    return InsightPage(
      children: [
        switch (async) {
          null || AsyncLoading() => const ReportLoading(),
          AsyncError(:final error) => ReportError(message: error.toString()),
          AsyncData(:final value) => _Loaded(report: value, hasOtherServices: hasOtherServices),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }
}

class _Loaded extends StatelessWidget {
  final LaundryReport report;
  final bool hasOtherServices;

  const _Loaded({required this.report, required this.hasOtherServices});

  @override
  Widget build(BuildContext context) {
    final linen = report.linen;
    final guest = report.guest;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Hotel laundry', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppTheme.s8),
        MetricGrid([
          Metric(label: 'Sent for washing', value: '${linen.totals.sent}', icon: Icons.local_laundry_service_rounded, hero: true, link: 'laundry'),
          Metric(label: 'Received washed', value: '${linen.totals.received}', icon: Icons.check_circle_rounded, color: AppTheme.vacant),
          Metric(label: 'In wash now', value: '${linen.totals.inWashNow}', icon: Icons.autorenew_rounded, link: 'laundry'),
          Metric(label: 'Lost', value: '${linen.totals.lost}', icon: Icons.help_outline_rounded, color: AppTheme.reserved),
          Metric(label: 'Damaged', value: '${linen.totals.damaged}', icon: Icons.broken_image_rounded, color: AppTheme.checkout),
        ]),
        if (hasOtherServices) ...[
          const SizedBox(height: AppTheme.s24),
          Text('Guest laundry', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: AppTheme.s8),
          MetricGrid([
            Metric(label: 'Handed over', value: formatPrice(guest.totals.handedOverValue), icon: Icons.dry_cleaning_rounded, link: 'laundry'),
            Metric(label: 'Orders taken in', value: '${guest.totals.takenIn}', icon: Icons.shopping_bag_rounded, note: '${guest.totals.pieces} pieces'),
            Metric(label: 'Still open', value: formatPrice(guest.totals.openValue), icon: Icons.hourglass_bottom_rounded, color: AppTheme.checkout),
            if (guest.totals.vendorCharge > 0)
              Metric(label: 'Vendor prices', value: formatPrice(guest.totals.vendorCharge), icon: Icons.storefront_rounded, link: 'expenses'),
            Metric(label: 'Profit', value: formatPrice(guest.totals.profit), icon: Icons.trending_up_rounded, color: guest.totals.profit >= 0 ? AppTheme.vacant : AppTheme.reserved),
          ]),
          const SizedBox(height: AppTheme.s8),
          Text(
            'Handed over, Still open and Vendor prices are already counted in Other services and on the bills. '
            'The vendor price is also logged under the Laundry expense category.',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
          ),
        ],
        const SizedBox(height: AppTheme.s16),
        ChartGrid([
          if (linen.byItem.any((i) => i.sent > 0))
            PieCard(title: 'Pieces sent, by linen item', format: (v) => '${v.round()}', entries: [for (final i in linen.byItem) (i.name, i.sent)]),
          if (linen.byWasher.isNotEmpty)
            BarsCard(
              title: 'Pieces sent, by who washed',
              format: (v) => '${v.round()}',
              rows: [for (final w in linen.byWasher.take(8)) (w.washedBy.isEmpty ? 'Not recorded' : w.washedBy, w.sent)],
            ),
        ]),
        ReportFindings(laundryInsights(report)),
        const RegisterLinks(['laundry-orders', 'laundry-items', 'laundry']),
      ],
    );
  }
}
