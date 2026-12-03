import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/report.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/reports_viewmodel.dart';
import '../../widgets/format.dart';
import '../theme.dart';
import 'report_insights.dart';
import 'report_kit.dart';
import 'report_widgets.dart';

/// Reports > Finance > Financial report: income against expenses, where each
/// came from and went, and how the periods compare. Built on the same profit
/// and loss figures as Accounts > Profit & Loss.
class FinanceSummaryPanel extends ConsumerWidget {
  const FinanceSummaryPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(authViewModelProvider).me;
    final state = ref.watch(reportsViewModelProvider);
    final user = me?.user;
    final canProfit = (me?.lodge.hasExpenses ?? false) && (user?.can('profitLoss.view') ?? false) && (user?.can('expenses.manage') ?? false);
    if (!canProfit) return InsightPage(children: _withoutProfit(state));

    return InsightPage(
      children: switch (state.profitLoss) {
        AsyncData(:final value) => _report(value, state),
        AsyncError(:final error) => [ReportError(message: '$error')],
        _ => const [ReportLoading()],
      },
    );
  }

  /// For a login without the profit figures: sales and where they came from.
  List<Widget> _withoutProfit(ReportsState state) {
    final sales = state.analyticsOverview?.valueOrNull?.salesByStream;
    if (sales == null) return const [ReportLoading()];
    return [
      MetricGrid([
        Metric(label: 'Billed sales', value: formatPrice(sales.totalBilled), icon: Icons.sell_rounded, hero: true, link: 'acc-sales'),
        Metric(label: 'GST in sales', value: formatPrice(sales.totals.gst), icon: Icons.percent_rounded, link: 'acc-gst'),
      ]),
      ChartGrid([PieCard(title: 'Sales by section', link: 'acc-sales', entries: [for (final r in sales.active) (r.label, r.billed)])]),
      const Text('Profit figures need the Profit & Loss permission.'),
      const RegisterLinks(['acc-sales']),
    ];
  }

  List<Widget> _report(ProfitLossReport r, ReportsState state) {
    final spent = r.expenses.totalExpenses;
    final other = r.otherIncome.totalOtherIncome;
    final gst = state.analyticsOverview?.valueOrNull?.salesByStream.totals.gst;
    final history = state.plHistory?.valueOrNull?.columns ?? const <ProfitLossHistoryColumn>[];
    return [
      MetricGrid([
        Metric(label: 'Net profit', value: formatPrice(r.netProfit), icon: Icons.trending_up_rounded, hero: true, link: 'acc-pnl', note: r.sales > 0 ? '${percentOf(r.netProfit, r.sales)}% of sales' : null),
        Metric(label: 'Sales', value: formatPrice(r.sales), icon: Icons.sell_rounded, link: 'acc-sales', note: 'Without tax'),
        Metric(label: 'Other income', value: formatPrice(other), icon: Icons.savings_rounded, color: AppTheme.edit, link: 'income'),
        Metric(label: 'Expenses', value: formatPrice(spent), icon: Icons.receipt_long_rounded, color: AppTheme.checkout, link: 'expenses'),
        Metric(label: 'Operating profit', value: formatPrice(r.operatingProfit), icon: Icons.speed_rounded, color: r.operatingProfit >= 0 ? AppTheme.vacant : AppTheme.reserved, link: 'acc-pnl'),
        if (gst != null) Metric(label: 'GST in sales', value: formatPrice(gst), icon: Icons.percent_rounded, link: 'acc-gst'),
      ]),
      SplitRow(
        main: BarsCard(
          title: 'Income against spending',
          subtitle: 'For the chosen dates',
          link: 'acc-pnl',
          rows: [('Total income', r.totalIncome), ('Expenses', spent), (r.netProfit < 0 ? 'Net loss' : 'Net profit', r.netProfit)],
        ),
        side: PieCard(title: 'Expenses by category', link: 'expenses', entries: [for (final c in r.expenses.byCategory) (c.categoryName, c.amount)]),
      ),
      if (history.isNotEmpty)
        ColumnsCard(
          title: 'Sales and expenses over time',
          subtitle: 'Hover or hold a bar for its amount',
          link: 'acc-pnl',
          firstName: 'Sales',
          secondName: 'Expenses',
          columns: [for (final c in history) (c.label, c.sales, c.expenses.totalExpenses)],
        ),
      ChartGrid([
        PieCard(
          title: 'Where income came from',
          link: 'acc-sales',
          entries: [
            ('Rooms', r.revenue.roomRevenue),
            ('Events', r.revenue.functionRevenue),
            ('Restaurant', r.revenue.foodRevenue),
            ('Bar', r.revenue.barRevenue),
            ('Other services', r.revenue.serviceRevenue),
            ('Manual sales', r.revenue.manualSales),
            ('Other income', other),
          ],
        ),
        BarsCard(
          title: 'Biggest costs',
          link: 'expenses',
          color: AppTheme.checkout,
          rows: [for (final c in ([...r.expenses.byCategory]..sort((a, b) => b.amount.compareTo(a.amount))).take(8)) (c.categoryName, c.amount)],
        ),
      ]),
      ReportFindings(profitInsights(r)),
      const RegisterLinks(['acc-pnl', 'acc-sales', 'expenses', 'income', 'acc-gst']),
    ];
  }
}
