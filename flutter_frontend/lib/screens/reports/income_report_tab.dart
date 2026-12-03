import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/income.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../theme.dart';
import 'report_insights.dart';
import 'report_kit.dart';
import 'report_widgets.dart';

/// Reports > Other Income — mirrors IncomeReportPanel.jsx's read-only view
/// over the full income history, filtered to [fromDate]/[toDate] — held by
/// [ReportsScreen] and shown in the same header spot as the server-ranged
/// tabs' picker, just filtering the already-loaded list instead of
/// triggering a refetch. There is no separate Income feature elsewhere in
/// this app yet (unlike Expenses/Assets), so this tab is also the first
/// place income entries show up on the Flutter side — read-only, same as
/// the web report it mirrors (opened with `onClose={null}`).
///
/// PDF/Excel export is IncomeReportPdf/IncomeReportExcel
/// (income_report_pdf.dart/income_report_excel.dart), wired up in
/// reports_screen.dart.
class IncomeReportTab extends ConsumerWidget {
  final String fromDate;
  final String toDate;

  const IncomeReportTab({super.key, required this.fromDate, required this.toDate});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).incomeReport;

    return InsightPage(
      children: [
        switch (async) {
          null || AsyncLoading() => const ReportLoading(),
          AsyncError(:final error) => ReportError(message: error.toString()),
          AsyncData(:final value) => _Loaded(
            // The whole history, to compare these dates with the ones before.
            comparison: comparePeriods(
              [for (final e in value) (date: e.incomeDate, category: e.categoryName, amount: e.amount)],
              fromDate,
              toDate,
            ),
            // The chart's year follows the dates chosen above.
            year: DateTime.tryParse(toDate)?.year ?? DateTime.now().year,
            income: [
              for (final e in value)
                if (e.incomeDate.compareTo(fromDate) >= 0 && e.incomeDate.compareTo(toDate) <= 0) e,
            ],
          ),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }
}

class _Loaded extends StatelessWidget {
  final List<IncomeEntry> income;
  final int year;
  final ({num current, num prior, String? topRise, num topRiseBy}) comparison;

  const _Loaded({required this.income, required this.year, required this.comparison});

  @override
  Widget build(BuildContext context) {
    final total = income.fold<num>(0, (sum, e) => sum + e.amount);
    final received = income.fold<num>(0, (sum, e) => sum + (e.amountReceived ?? 0));
    final byCategory = <String, num>{};
    for (final e in income) {
      byCategory[e.categoryName] = (byCategory[e.categoryName] ?? 0) + e.amount;
    }
    final categoryEntries = byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final topCategory = categoryEntries.isEmpty ? null : categoryEntries.first;

    final byPayer = <String, (num amount, int count)>{};
    for (final e in income) {
      final payer = e.payerName;
      if (payer == null) continue;
      final entry = byPayer[payer] ?? (0, 0);
      byPayer[payer] = (entry.$1 + e.amount, entry.$2 + 1);
    }
    final payerEntries = byPayer.entries.toList()..sort((a, b) => b.value.$1.compareTo(a.value.$1));

    // Income by month for the current calendar year — same shape as
    // ExpensesReportTab's monthlyTotals, mirroring IncomeReportPanel.jsx's
    // own monthlyTrend.
    final monthlyTotals = List<num>.filled(12, 0);
    for (final e in income) {
      final d = DateTime.tryParse(e.incomeDate);
      if (d != null && d.year == year) monthlyTotals[d.month - 1] += e.amount;
    }
    final monthDates = [for (var m = 1; m <= 12; m++) '$year-${m.toString().padLeft(2, '0')}-01'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MetricGrid([
          Metric(
            label: 'Total income', value: formatPrice(total), icon: Icons.savings_rounded, hero: true, link: 'income',
            current: comparison.current, prior: comparison.prior, riseIsBad: false,
          ),
          Metric(label: 'Received so far', value: formatPrice(received), icon: Icons.check_circle_rounded, color: AppTheme.vacant, link: 'acc-money'),
          Metric(label: 'Outstanding', value: formatPrice(total - received), icon: Icons.hourglass_bottom_rounded, color: AppTheme.checkout, link: 'income'),
          Metric(label: 'Top category', value: topCategory?.key ?? '—', icon: Icons.category_rounded, note: topCategory == null ? null : formatPrice(topCategory.value)),
        ]),
        const SizedBox(height: AppTheme.s16),
        if (income.isEmpty)
          const Padding(padding: EdgeInsets.only(bottom: AppTheme.s16), child: Text('Nothing recorded for these dates.'))
        else ...[
          SplitRow(
            main: ReportTrendChart(
              title: 'Income by month, $year',
              values: monthlyTotals,
              firstLabel: formatShortDate(monthDates.first),
              midLabel: formatShortDate(monthDates[5]),
              lastLabel: formatShortDate(monthDates.last),
              formatValue: formatPrice,
            ),
            side: PieCard(title: "Where it's coming from", link: 'income', entries: [for (final c in categoryEntries) (c.key, c.value)]),
          ),
          const SizedBox(height: AppTheme.s16),
          ChartGrid([
            BarsCard(title: 'Top categories', link: 'income', rows: [for (final c in categoryEntries.take(8)) (c.key, c.value)]),
            if (payerEntries.isNotEmpty)
              ReportRankList(
                title: 'Top payers',
                rows: [for (final v in payerEntries.take(8)) (v.key, '${v.value.$2} time${v.value.$2 == 1 ? '' : 's'}', formatPrice(v.value.$1))],
              ),
          ]),
        ],
        ReportFindings([
          ...trendInsights(comparison, spending: false),
          if (total - received > 0)
            ReportInsight(tone: 'warn', title: '${formatPrice(total - received)} not received yet', body: 'Follow up with the payers.'),
        ]),
        const RegisterLinks(['income', 'acc-money']),
      ],
    );
  }
}
