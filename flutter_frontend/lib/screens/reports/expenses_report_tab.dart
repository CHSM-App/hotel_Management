import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/expense.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../theme.dart';
import 'report_insights.dart';
import 'report_kit.dart';
import 'report_widgets.dart';

/// Reports > Expenses — mirrors ExpensesReportPanel.jsx's read-only view over
/// the full expense history, filtered to [fromDate]/[toDate] — held by
/// [ReportsScreen] and shown in the same header spot as the server-ranged
/// tabs' picker, just filtering the already-loaded list instead of
/// triggering a refetch.
///
/// The app already has a full Expenses feature elsewhere (screens/expenses/)
/// with its own detail screens; this tab is the report-shaped summary the
/// web's Reports page adds on top, not a second place to manage expenses.
/// PDF/Excel export is ExpenseReportPdf/ExpenseReportExcel
/// (expense_report_pdf.dart/expense_report_excel.dart), wired up in
/// reports_screen.dart.
class ExpensesReportTab extends ConsumerWidget {
  final String fromDate;
  final String toDate;

  const ExpensesReportTab({super.key, required this.fromDate, required this.toDate});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).expensesReport;

    return InsightPage(
      children: [
        switch (async) {
          null || AsyncLoading() => const ReportLoading(),
          AsyncError(:final error) => ReportError(message: error.toString()),
          AsyncData(:final value) => _Loaded(
            // The whole history, to compare these dates with the ones before.
            comparison: comparePeriods(
              [for (final e in value) (date: e.expenseDate, category: e.categoryName, amount: e.amount)],
              fromDate,
              toDate,
            ),
            // The chart's year follows the dates chosen above.
            year: DateTime.tryParse(toDate)?.year ?? DateTime.now().year,
            expenses: [
              for (final e in value)
                if (e.expenseDate.compareTo(fromDate) >= 0 && e.expenseDate.compareTo(toDate) <= 0) e,
            ],
          ),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }
}

class _Loaded extends StatelessWidget {
  final List<Expense> expenses;
  final int year;
  final ({num current, num prior, String? topRise, num topRiseBy}) comparison;

  const _Loaded({required this.expenses, required this.year, required this.comparison});

  @override
  Widget build(BuildContext context) {
    final total = expenses.fold<num>(0, (sum, e) => sum + e.amount);
    final paid = expenses.fold<num>(0, (sum, e) => sum + (e.amountPaid ?? 0));
    final byCategory = <String, num>{};
    for (final e in expenses) {
      byCategory[e.categoryName] = (byCategory[e.categoryName] ?? 0) + e.amount;
    }
    final categoryEntries = byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final topCategory = categoryEntries.isEmpty ? null : categoryEntries.first;

    final byVendor = <String, (num amount, int count)>{};
    for (final e in expenses) {
      final vendor = e.vendorName;
      if (vendor == null) continue;
      final entry = byVendor[vendor] ?? (0, 0);
      byVendor[vendor] = (entry.$1 + e.amount, entry.$2 + 1);
    }
    final vendorEntries = byVendor.entries.toList()..sort((a, b) => b.value.$1.compareTo(a.value.$1));

    // Spend by month for the current calendar year — the same "12 points,
    // one per month" shape ReportTrendChart already draws for revenue, so
    // this reads as the same chart language rather than a new one invented
    // for expenses. Mirrors ExpensesReportPanel.jsx's monthlyTrend.
    final monthlyTotals = List<num>.filled(12, 0);
    for (final e in expenses) {
      final d = DateTime.tryParse(e.expenseDate);
      if (d != null && d.year == year) monthlyTotals[d.month - 1] += e.amount;
    }
    final monthDates = [for (var m = 1; m <= 12; m++) '$year-${m.toString().padLeft(2, '0')}-01'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MetricGrid([
          Metric(
            label: 'Total spend', value: formatPrice(total), icon: Icons.receipt_long_rounded, hero: true, link: 'expenses',
            current: comparison.current, prior: comparison.prior, riseIsBad: true,
          ),
          Metric(label: 'Paid so far', value: formatPrice(paid), icon: Icons.check_circle_rounded, color: AppTheme.vacant, link: 'acc-money'),
          Metric(label: 'Outstanding', value: formatPrice(total - paid), icon: Icons.hourglass_bottom_rounded, color: AppTheme.checkout, link: 'expenses'),
          Metric(label: 'Top category', value: topCategory?.key ?? '—', icon: Icons.category_rounded, note: topCategory == null ? null : formatPrice(topCategory.value)),
          // Pay has its own page under Accounts.
          if (categoryEntries.any((c) => _isPay(c.key)))
            Metric(
              label: 'Salaries and wages',
              value: formatPrice(categoryEntries.where((c) => _isPay(c.key)).fold<num>(0, (n, c) => n + c.value)),
              icon: Icons.badge_rounded,
              link: 'acc-payroll',
            ),
        ]),
        const SizedBox(height: AppTheme.s16),
        if (expenses.isEmpty)
          const Padding(padding: EdgeInsets.only(bottom: AppTheme.s16), child: Text('Nothing recorded for these dates.'))
        else ...[
          SplitRow(
            main: ReportTrendChart(
              title: 'Spend by month, $year',
              values: monthlyTotals,
              firstLabel: formatShortDate(monthDates.first),
              midLabel: formatShortDate(monthDates[5]),
              lastLabel: formatShortDate(monthDates.last),
              formatValue: formatPrice,
            ),
            side: PieCard(title: "Where it's going", link: 'expenses', entries: [for (final c in categoryEntries) (c.key, c.value)]),
          ),
          const SizedBox(height: AppTheme.s16),
          ChartGrid([
            BarsCard(title: 'Top categories', link: 'expenses', rows: [for (final c in categoryEntries.take(8)) (c.key, c.value)]),
            if (vendorEntries.isNotEmpty)
              ReportRankList(
                title: 'Top vendors',
                rows: [for (final v in vendorEntries.take(8)) (v.key, '${v.value.$2} time${v.value.$2 == 1 ? '' : 's'}', formatPrice(v.value.$1))],
              ),
          ]),
        ],
        ReportFindings([
          ...trendInsights(comparison, spending: true),
          if (total - paid > 0)
            ReportInsight(tone: 'warn', title: '${formatPrice(total - paid)} still to pay', body: 'Open Accounts, Expenses, to pay it.'),
        ]),
        const RegisterLinks(['expenses', 'acc-money']),
      ],
    );
  }
}

bool _isPay(String category) {
  final c = category.toLowerCase();
  return c.contains('salar') || c.contains('wage');
}
