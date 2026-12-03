import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/report.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../theme.dart';
import 'report_insights.dart';
import 'report_kit.dart';
import 'report_widgets.dart';

/// Reports > Rooms: occupancy, room billing and money received. The register
/// itself is under Guest Register and in the downloads.
class BookingsReportPanel extends ConsumerWidget {
  const BookingsReportPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).bookings;
    final analytics = ref.watch(reportsViewModelProvider).roomsAnalytics?.valueOrNull;

    return InsightPage(
      children: [
        switch (async) {
          null || AsyncLoading() => const ReportLoading(),
          AsyncError(:final error) => ReportError(message: error.toString()),
          AsyncData(:final value) => _Loaded(occupancy: ref.watch(reportsViewModelProvider).occupancy?.valueOrNull, report: value, analytics: analytics),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }
}

class _Loaded extends StatelessWidget {
  final BookingsReport report;
  final RoomsAnalytics? analytics;

  final OccupancyReport? occupancy;

  const _Loaded({required this.report, this.analytics, this.occupancy});

  @override
  Widget build(BuildContext context) {
    final s = report.summary;
    final cancelled = s.statusCount('CANCELLED');
    final categoryRows = [
      for (final c in analytics?.occupancyByCategory ?? const <CategoryOccupancy>[])
        (c.categoryName, c.occupancyPercent),
    ];

    final days = occupancy?.days ?? const <OccupancyDay>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Two bases, the same split the PDF/Excel export prints as Part 1 and
        // Part 2: stays by check-in date, then money by the day it came in.
        const _Heading('Stays checking in', 'By check-in date. Cancelled stays are left out.'),
        MetricGrid([
          Metric(label: 'Room billed', value: formatPrice(s.billedAmount), icon: Icons.bed_rounded, hero: true, link: 'register'),
          Metric(label: 'Bookings', value: '${s.totalBookings}', icon: Icons.event_available_rounded, note: '${s.statusCount('CHECKED_OUT')} checked out', link: 'register'),
          Metric(label: 'Room nights', value: '${s.roomNights}', icon: Icons.nights_stay_rounded),
          if ((occupancy?.totalRooms ?? 0) > 0)
            Metric(label: 'Occupancy', value: '${occupancy!.occupancyPercent}%', icon: Icons.donut_large_rounded, color: AppTheme.edit),
          Metric(label: 'Cancelled', value: '$cancelled', icon: Icons.event_busy_rounded, color: AppTheme.reserved),
          Metric(label: 'Not yet billed', value: formatPrice(s.unbilledValue), icon: Icons.hourglass_bottom_rounded, color: AppTheme.checkout, link: 'billing'),
        ]),
        const SizedBox(height: AppTheme.s24),
        const _Heading('Money received', 'By the day the money came in, whichever stay it was for.'),
        MetricGrid([
          Metric(label: 'Total received', value: formatPrice(s.totalCashReceived), icon: Icons.south_west_rounded, color: AppTheme.vacant, link: 'acc-money'),
          Metric(label: 'Advances', value: formatPrice(s.advanceCollected), icon: Icons.savings_rounded, link: 'acc-money'),
          Metric(label: 'Final payments', value: formatPrice(s.balanceCollected), icon: Icons.payments_rounded, link: 'acc-money'),
          if (s.cancellationChargesCollected > 0)
            Metric(label: 'Cancellation fees', value: formatPrice(s.cancellationChargesCollected), icon: Icons.event_busy_rounded),
          if (s.refundsPaid > 0) Metric(label: 'Less: refunds', value: formatPrice(s.refundsPaid), icon: Icons.undo_rounded, color: AppTheme.reserved),
          if (s.creditRecovered > 0) Metric(label: 'Credit recovered', value: formatPrice(s.creditRecovered), icon: Icons.replay_rounded, link: 'credit'),
          if (s.creditGiven > 0) Metric(label: 'Billed on credit', value: formatPrice(s.creditGiven), icon: Icons.groups_rounded, color: AppTheme.checkout, link: 'credit'),
        ]),
        const SizedBox(height: AppTheme.s16),
        if (days.length > 1 && (occupancy?.totalRooms ?? 0) > 0) ...[
          ReportTrendChart(
            title: 'Occupancy by day (${occupancy!.occupancyPercent}% on average)',
            values: [for (final d in days) d.occupancyPercent],
            formatValue: (v) => '${v.round()}%',
            firstLabel: formatShortDate(days.first.date),
            midLabel: formatShortDate(days[(days.length - 1) ~/ 2].date),
            lastLabel: formatShortDate(days.last.date),
          ),
          const SizedBox(height: AppTheme.s16),
        ],
        ChartGrid([
          if (billedByCategory(report).isNotEmpty)
            PieCard(title: 'Room billing by category', link: 'register', entries: [for (final c in billedByCategory(report)) (c.key, c.value)]),
          if (categoryRows.isNotEmpty)
            BarsCard(title: 'Occupancy by room category', rows: categoryRows, max: 100, format: (v) => '${v.round()}%', color: AppTheme.edit),
        ]),
        ReportFindings(bookingInsights(report, occupancy)),
        const RegisterLinks(['register', 'billing']),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  final String title;
  final String sub;

  const _Heading(this.title, this.sub);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppTheme.s8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        Text(sub, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted)),
      ],
    ),
  );
}
