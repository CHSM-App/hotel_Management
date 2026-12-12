import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/report.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../theme.dart';
import 'report_insights.dart';
import 'report_kit.dart';
import 'report_widgets.dart';

/// Reports > Events & functions: value, venues and what is still due.
class EventsReportPanel extends ConsumerWidget {
  const EventsReportPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).events;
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
  final EventsReport report;
  final AnalyticsOverview? analytics;

  const _Loaded({required this.report, this.analytics});

  @override
  Widget build(BuildContext context) {
    final s = report.summary;
    final venueRows = [
      for (final v in analytics?.venueUtilization ?? const <VenueUtilization>[]) (v.venueName, v.eventCount),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MetricGrid([
          Metric(label: 'Total value', value: formatPrice(s.totals.totalAmount), icon: Icons.celebration_rounded, hero: true, link: 'eventRegister'),
          Metric(label: 'Functions', value: '${s.totalEvents}', icon: Icons.event_rounded, note: '${s.statusCount('SETTLED')} settled · ${s.statusCount('CONFIRMED')} confirmed', link: 'eventRegister'),
          Metric(label: 'Advance held', value: formatPrice(s.totals.advanceAmount), icon: Icons.savings_rounded, color: AppTheme.vacant, link: 'acc-money'),
          Metric(label: 'Balance due', value: formatPrice(s.totals.balanceDue), icon: Icons.hourglass_bottom_rounded, color: AppTheme.checkout, link: 'eventBilling'),
          Metric(label: 'Cancelled', value: '${s.cancelled.count}', icon: Icons.event_busy_rounded, color: AppTheme.reserved),
        ]),
        const SizedBox(height: AppTheme.s16),
        ChartGrid([
          if (liveEvents(report).isNotEmpty) ...[
            PieCard(
              title: 'Value by event type',
              entries: [
                for (final e in totalsBy(liveEvents(report), (e) => kEventTypeLabel[e.eventType] ?? e.eventType, (e) => e.totalAmount))
                  (e.key, e.value),
              ],
            ),
            BarsCard(
              title: 'Value by venue',
              rows: [
                for (final e in totalsBy(liveEvents(report), (e) => e.venueName ?? 'Not set', (e) => e.totalAmount).take(6))
                  (e.key, e.value),
              ],
            ),
          ],
          if (venueRows.isNotEmpty)
            BarsCard(
              title: 'Venue utilisation',
              rows: venueRows,
              color: AppTheme.checkout,
              format: (v) => '${v.round()} booking${v.round() == 1 ? '' : 's'}',
            ),
        ]),
        ReportFindings(eventInsights(report)),
        const RegisterLinks(['events-orders', 'events-items', 'eventRegister', 'eventBilling']),
      ],
    );
  }
}
