import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/report.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../theme.dart';
import 'report_insights.dart';
import 'report_kit.dart';
import 'report_widgets.dart';

/// Reports > Other services: what pool, gaming, laundry and the rest earn.
class ServicesReportPanel extends ConsumerWidget {
  const ServicesReportPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).services;

    return InsightPage(
      children: [
        switch (async) {
          null || AsyncLoading() => const ReportLoading(),
          AsyncError(:final error) => ReportError(message: error.toString()),
          AsyncData(:final value) => _Loaded(report: value),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }
}

class _Loaded extends StatelessWidget {
  final ServicesReport report;

  const _Loaded({required this.report});

  @override
  Widget build(BuildContext context) {
    final t = report.totals;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MetricGrid([
          Metric(label: 'Billed', value: formatPrice(t.billedValue), icon: Icons.room_service_rounded, hero: true, link: 'otherServices'),
          Metric(label: 'Uses', value: '${t.count}', icon: Icons.repeat_rounded, link: 'otherServices'),
          Metric(label: 'Completed, not billed', value: formatPrice(t.unbilledValue), icon: Icons.hourglass_bottom_rounded, color: AppTheme.checkout, link: 'otherServices'),
          if (t.voidedCount > 0) Metric(label: 'Voided bills', value: '${t.voidedCount}', icon: Icons.block_rounded, color: AppTheme.reserved),
        ]),
        const SizedBox(height: AppTheme.s16),
        ChartGrid([
          if (report.byService.isNotEmpty) PieCard(title: 'Share of value by service', entries: [for (final s in report.byService) (s.serviceName, s.value)]),
          if (report.byService.isNotEmpty)
            BarsCard(title: 'Value and uses', rows: [for (final s in report.byService.take(8)) ('${s.serviceName} · ${s.uses} uses', s.value)]),
        ]),
        ReportFindings(serviceInsights(report)),
        const RegisterLinks(['services-orders', 'services-items', 'otherServices']),
      ],
    );
  }
}
