import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/report.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'booking_register_rows.dart';
import 'report_insights.dart';
import 'report_widgets.dart';

/// The booking register: the same stat grid and data table the web
/// dashboard's Reports > Bookings tab shows — a horizontally scrollable
/// grid rather than the web's fixed-width one, since a phone has no room for
/// this many columns side by side. The column set and cell values are shared
/// with [BookingReportPdf]'s register (see booking_register_rows.dart), so
/// the screen and the downloaded PDF never disagree.
class BookingsReportPanel extends ConsumerWidget {
  const BookingsReportPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).bookings;
    final analytics = ref.watch(reportsViewModelProvider).roomsAnalytics?.valueOrNull;

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppTheme.s16, AppTheme.s4, AppTheme.s16, AppTheme.s32),
      physics: const AlwaysScrollableScrollPhysics(),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Two bases, same split the PDF/Excel export prints as Part 1 and
        // Part 2 — one card grid mixing them read as a single total that
        // should foot, when it never was one. Labelling each half what it
        // actually is stops that expectation before it forms.
        Text('Stays checking in this period', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppTheme.s4),
        Text(
          'Counted by check-in date. Cancelled stays are excluded except for the cancellation '
          'charge kept on them, which belongs to the money received below instead.',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
        ),
        const SizedBox(height: AppTheme.s8),
        StatGrid(
          items: [
            StatItem(label: 'Bookings', value: '${s.totalBookings}'),
            StatItem(label: 'Checked out', value: '${s.statusCount('CHECKED_OUT')}'),
            StatItem(label: 'Cancelled', value: '$cancelled'),
            StatItem(label: 'Room nights', value: '${s.roomNights}'),
            StatItem(label: 'Room billed', value: formatPrice(s.billedAmount), accent: true),
          ],
        ),
        const SizedBox(height: AppTheme.s16),
        Text('Money received this period', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppTheme.s4),
        Text(
          'Cash basis — dated by when the payment came in, whichever stay it was for. '
          'Not expected to match the figures above.',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
        ),
        const SizedBox(height: AppTheme.s8),
        StatGrid(
          items: [
            StatItem(label: 'Advances received', value: formatPrice(s.advanceCollected)),
            // The other half of what foots to the total below — same figure
            // the PDF/Excel export prints as "Final payments received",
            // missing here before even though the money was always counted
            // into Total collected.
            StatItem(label: 'Final payments received', value: formatPrice(s.balanceCollected)),
            if (s.cancellationChargesCollected > 0)
              StatItem(label: 'Cancellation fees collected', value: formatPrice(s.cancellationChargesCollected)),
            if (s.refundsPaid > 0)
              StatItem(label: 'Less: refunds paid', value: formatPrice(s.refundsPaid)),
            if (s.creditRecovered > 0)
              StatItem(label: 'Credit recovered', value: formatPrice(s.creditRecovered)),
            StatItem(label: 'Total received', value: formatPrice(s.totalCashReceived), accent: true),
            if (s.creditGiven > 0)
              StatItem(label: 'Billed on credit (not received)', value: formatPrice(s.creditGiven)),
          ],
        ),
        const SizedBox(height: AppTheme.s16),
        ReportFindings(bookingInsights(report, occupancy)),
        if ((occupancy?.days.length ?? 0) > 1 && (occupancy?.totalRooms ?? 0) > 0) ...[
          ReportTrendChart(
            title: 'Occupancy by day (${occupancy!.occupancyPercent}% on average)',
            values: [for (final d in occupancy!.days) d.occupancyPercent],
            formatValue: (v) => '${v.round()}%',
            firstLabel: formatShortDate(occupancy!.days.first.date),
            midLabel: formatShortDate(occupancy!.days[(occupancy!.days.length - 1) ~/ 2].date),
            lastLabel: formatShortDate(occupancy!.days.last.date),
          ),
          const SizedBox(height: AppTheme.s16),
        ],
        if (billedByCategory(report).isNotEmpty) ...[
          ReportBarList(
            title: 'Room billing by category',
            rows: [for (final c in billedByCategory(report).take(5)) (c.key, c.value)],
            formatValue: formatPrice,
          ),
          const SizedBox(height: AppTheme.s16),
        ],
        if (categoryRows.isNotEmpty) ...[
          ReportBarList(title: 'Occupancy by room category', rows: categoryRows),
          const SizedBox(height: AppTheme.s16),
        ],
        ReportDetails(
          title: 'Booking register',
          child: report.bookings.isEmpty
              ? const NeuNotice(
                  icon: Icons.receipt_long_rounded,
                  message: 'No bookings arrived in this period.',
                )
              : ReportDataTable(
                  columns: [
                    for (final c in kRegisterColumns)
                      ReportTableColumn(
                        c.label,
                        width: c.width,
                        align: c.rightAlign ? TextAlign.right : TextAlign.left,
                      ),
                  ],
                  rows: [for (final b in report.bookings) registerRow(b)],
                  totals: registerTotalsRow(s, s.bills, report.bookings),
                ),
        ),
      ],
    );
  }
}
