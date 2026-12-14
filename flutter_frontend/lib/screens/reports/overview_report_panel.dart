import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/accounts.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/report.dart';
import '../../presentation/providers/accounts_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/reports_viewmodel.dart';
import '../../widgets/format.dart';
import '../../widgets/ota_widgets.dart';
import '../theme.dart';
import 'bills_report_panel.dart' show billRegisterProvider;
import 'report_kit.dart';
import 'report_widgets.dart';

const _kPaymentMethodLabel = <String, String>{
  'CASH': 'Cash',
  'UPI': 'UPI',
  'CARD': 'Card',
  'UNRECORDED': 'Other',
  'ADVANCE': 'Paid by earlier advance',
  'CREDIT': 'On credit',
};

/// Indirect sales: the issued bills of bookings an online platform sent in,
/// by platform. They are part of the direct (all bills) total, never extra.
Map<String, num> indirectSales(Iterable<Invoice> invoices) {
  final byPlatform = <String, num>{};
  for (final i in invoices) {
    if (i.status != 'ISSUED' || (i.otaChannel ?? '').isEmpty) continue;
    final name = channelInfo(i.otaChannel).name;
    byPlatform[name] = (byPlatform[name] ?? 0) + i.totalAmount;
  }
  return byPlatform;
}

enum OverviewView { summary, revenue, payments }

/// Reports > Overview: the whole property's figures for the chosen dates, each
/// one opening the page that holds its rows.
class OverviewReportPanel extends ConsumerWidget {
  final OverviewView view;

  const OverviewReportPanel({super.key, this.view = OverviewView.summary});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(reportsViewModelProvider);
    final analytics = state.analyticsOverview?.valueOrNull;
    if (analytics == null) {
      final async = state.analyticsOverview;
      return InsightPage(children: [async is AsyncError<AnalyticsOverview> ? ReportError(message: '${async.error}') : const ReportLoading()]);
    }
    return InsightPage(
      children: switch (view) {
        OverviewView.summary => _summary(ref, state, analytics),
        OverviewView.revenue => _revenue(ref, state, analytics),
        OverviewView.payments => _payments(analytics),
      },
    );
  }

  List<Widget> _summary(WidgetRef ref, ReportsState state, AnalyticsOverview analytics) {
    final me = ref.watch(authViewModelProvider).me;
    final lodge = me?.lodge;
    final books = me?.user.can('expenses.manage') ?? false;
    final from = state.fromDate;
    final to = state.toDate;

    // The same ledgers the Accounts pages show, so a figure and the page it opens agree.
    final salesBook = books ? ref.watch(accountsLedgerProvider(LedgerQuery(kind: 'sales', from: from, to: to))).valueOrNull : null;
    final moneyBook = books ? ref.watch(accountsLedgerProvider(LedgerQuery(kind: 'money', from: from, to: to))).valueOrNull : null;
    final bills = books ? ref.watch(billRegisterProvider((from, to))).valueOrNull : null;
    final platforms = bills == null ? null : indirectSales(bills.invoices);
    final indirect = platforms == null || platforms.isEmpty ? null : platforms.values.fold<num>(0, (a, b) => a + b);

    final billed = analytics.salesByStream.totalBilled;
    final prior = analytics.priorSalesByStream.totalBilled;
    final direct = salesBook?.totals['amount'] ?? billed;

    final expenses = (books && (lodge?.hasExpenses ?? false)) ? state.expensesReport?.valueOrNull : null;
    final spent = expenses == null
        ? null
        : [for (final e in expenses) if (e.expenseDate.compareTo(from) >= 0 && e.expenseDate.compareTo(to) <= 0) e]
              .fold<num>(0, (sum, e) => sum + e.amount);
    final pl = (books && (me?.user.can('profitLoss.view') ?? false)) ? state.profitLoss?.valueOrNull : null;
    final occupancy = state.occupancy?.valueOrNull;
    final bookings = state.bookings?.valueOrNull;
    final events = state.events?.valueOrNull;
    final food = state.foodOrders?.valueOrNull;

    num unbilled = bookings?.summary.unbilledValue ?? 0;
    if ((lodge?.hasEvents ?? false) && events != null) {
      for (final e in events.events) {
        if (e.status != 'CANCELLED' && e.status != 'DRAFT' && e.invoiceNumber == null) unbilled += e.totalAmount;
      }
    }
    if (lodge?.servesFood ?? false) unbilled += food?.summary.unbilledDeliveredValue ?? 0;

    final insights = <ReportInsight>[
      if (unbilled > 0)
        ReportInsight(tone: 'warn', title: '${formatPrice(unbilled)} sitting unbilled', body: 'Completed stays, functions or orders without a bill. Clear them before the month closes.'),
      if (prior > 0 && billed != prior)
        ReportInsight(
          tone: billed > prior ? 'good' : 'info',
          title: 'Billed sales ${billed > prior ? 'up' : 'down'} ${((billed - prior).abs() / prior * 100).round()}% on the prior period',
          body: '${formatPrice(billed)} against ${formatPrice(prior)} in the same number of days before.',
        ),
      if (spent != null && spent > direct && spent > 0)
        ReportInsight(tone: 'warn', title: 'Spending is ahead of sales', body: '${formatPrice(spent)} spent against ${formatPrice(direct)} sold.'),
    ];

    final days = analytics.dailyTrend;
    final priorValues = [for (final d in analytics.priorPeriod.dailyTrend) d.totalRevenue];
    final mix = PieCard(
      title: 'Sales mix by section',
      link: 'acc-sales',
      entries: [for (final r in analytics.salesByStream.active) (r.label, r.billed)],
    );

    return [
      MetricGrid([
        Metric(label: 'Direct sales', value: formatPrice(direct), icon: Icons.sell_rounded, hero: true, link: 'acc-sales', note: 'Every sale in the Sales register', current: direct == billed ? billed : null, prior: prior),
        if (indirect != null)
          Metric(label: 'Indirect sales', value: formatPrice(indirect), icon: Icons.public_rounded, color: AppTheme.edit, link: 'acc-online', note: 'Online bookings, part of direct sales'),
        if (spent != null) Metric(label: 'Expenses', value: formatPrice(spent), icon: Icons.receipt_long_rounded, color: AppTheme.checkout, link: 'expenses'),
        if (pl != null)
          Metric(label: 'Net profit', value: formatPrice(pl.netProfit), icon: Icons.trending_up_rounded, color: pl.netProfit >= 0 ? AppTheme.vacant : AppTheme.reserved, link: 'acc-pnl'),
        if (moneyBook != null)
          Metric(label: 'Money received', value: formatPrice(moneyBook.totals['in'] ?? 0), icon: Icons.south_west_rounded, color: AppTheme.vacant, link: 'acc-money'),
        if ((lodge?.hasRooms ?? false) && occupancy != null)
          Metric(label: 'Occupancy', value: '${occupancy.occupancyPercent}%', icon: Icons.donut_large_rounded, link: 'register', note: '${occupancy.occupiedRoomNights} of ${occupancy.totalRoomNights} room-nights'),
        Metric(label: 'Not yet billed', value: formatPrice(unbilled), icon: Icons.hourglass_bottom_rounded, color: AppTheme.checkout, link: 'billing'),
      ]),
      if (days.isNotEmpty)
        SplitRow(
          main: ReportTrendChart(
            title: 'Daily billed sales',
            values: [for (final d in days) d.totalRevenue],
            priorValues: priorValues.isEmpty ? null : priorValues,
            showComparison: priorValues.isNotEmpty,
            formatValue: formatPrice,
            firstLabel: formatShortDate(days.first.date),
            midLabel: formatShortDate(days[(days.length - 1) ~/ 2].date),
            lastLabel: formatShortDate(days.last.date),
          ),
          side: mix,
        )
      else
        mix,
      if (platforms != null && platforms.isNotEmpty)
        ChartGrid([PieCard(title: 'Indirect sales by platform', link: 'acc-online', entries: [for (final e in platforms.entries) (e.key, e.value)])]),
      ReportFindings(insights),
      const RegisterLinks(['acc-sales', 'acc-online', 'expenses', 'acc-money', 'acc-pnl', 'acc-gst']),
    ];
  }

  List<Widget> _revenue(WidgetRef ref, ReportsState state, AnalyticsOverview a) {
    final lodge = ref.watch(authViewModelProvider).me?.lodge;
    final sales = a.salesByStream;
    final totals = sales.totals;
    return [
      MetricGrid([
        Metric(label: 'Total billed', value: formatPrice(sales.totalBilled), icon: Icons.receipt_long_rounded, hero: true, link: 'acc-sales', current: sales.totalBilled, prior: a.priorSalesByStream.totalBilled),
        Metric(label: 'Earned, without tax', value: formatPrice(totals.netRevenue), icon: Icons.account_balance_wallet_rounded, color: AppTheme.vacant),
        Metric(label: 'GST in sales', value: formatPrice(totals.gst), icon: Icons.percent_rounded, color: AppTheme.edit, link: 'acc-gst'),
        if (lodge?.hasRooms ?? false) ...[
          Metric(label: 'Average daily rate', value: formatPrice(a.adr), icon: Icons.bed_rounded, note: 'Room only, no tax', link: 'register'),
          Metric(label: 'RevPAR', value: formatPrice(a.revpar), icon: Icons.insights_rounded, note: 'Per available room-night'),
        ],
      ]),
      ChartGrid([
        PieCard(title: 'Billed by section', link: 'acc-sales', entries: [for (final r in sales.active) (r.label, r.billed)]),
        BarsCard(title: 'Earned by section, without tax', rows: [for (final r in sales.active) (r.label, r.netRevenue)], color: AppTheme.vacant),
        if (a.revenueByRoomCategory.isNotEmpty)
          BarsCard(title: 'Room sales by category', link: 'register', rows: [for (final c in a.revenueByRoomCategory) (c.categoryName, c.revenue)]),
        if ((lodge?.hasEvents ?? false) && a.revenueByFunctionType.isNotEmpty)
          BarsCard(
            title: 'Top function types',
            link: 'eventRegister',
            color: AppTheme.checkout,
            rows: [for (final f in a.revenueByFunctionType) (kEventTypeLabel[f.eventType] ?? f.eventType, f.revenue)],
          ),
      ]),
      const RegisterLinks(['acc-sales', 'acc-gst']),
    ];
  }

  List<Widget> _payments(AnalyticsOverview a) => [
    ChartGrid([
      PieCard(
        title: 'How the bills were settled',
        link: 'acc-money',
        entries: [for (final p in a.paymentMix) (_kPaymentMethodLabel[p.method] ?? p.method, p.amount)],
      ),
      if (a.topGuests.isNotEmpty)
        ReportRankList(
          title: 'Top guests',
          rows: [
            for (final g in a.topGuests.take(8))
              (g.guestName ?? 'A guest', '${g.bookingCount} ${g.bookingCount == 1 ? 'stay' : 'stays'} · booked value', formatPrice(g.totalSpend)),
          ],
        ),
      if (a.topFoodItems.isNotEmpty)
        ReportRankList(
          title: 'Most ordered food',
          rows: [for (final f in a.topFoodItems.take(8)) (f.itemName, '${f.quantity} sold', formatPrice(f.revenue))],
        ),
    ]),
    if (a.paymentMix.isEmpty && a.topGuests.isEmpty && a.topFoodItems.isEmpty) const Text('Nothing billed for these dates.'),
    const RegisterLinks(['acc-money', 'credit', 'customers']),
  ];
}
