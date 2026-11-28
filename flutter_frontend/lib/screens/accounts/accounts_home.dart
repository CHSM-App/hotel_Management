import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_provider.dart';
import '../../domain/models/accounts.dart';
import '../../domain/models/credit.dart';
import '../../domain/models/expense.dart' show kPaymentMethodLabel;
import '../../presentation/providers/accounts_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../../widgets/page_kit.dart';
import '../credit/credit_screen.dart';
import '../rooms/room_form_pieces.dart' show ModeToggle;
import '../theme.dart';
import 'accounts_kit.dart';
import 'ledger_page.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// What the owner is owed by credit customers: the total and the biggest few.
/// Needs the credit permissions; a login without them simply sees no tile.
final _duesProvider = FutureProvider.autoDispose<({num total, List<CreditParty> top})>((ref) async {
  final api = ref.watch(apiServiceProvider);
  final results = await Future.wait([api.creditAging(), api.creditParties()]);
  final parties = (results[1] as List<CreditParty>).where((p) => p.outstanding > 0).toList()
    ..sort((a, b) => b.outstanding.compareTo(a.outstanding));
  return (total: (results[0] as CreditAging).total, top: parties.take(3).toList());
});

/// The first page of Accounts: today's or this month's numbers, where the
/// money came in, what is still to collect and what is still to pay. Every
/// figure comes from the same ledgers the other pages show, so they agree.
class AccountsHome extends ConsumerStatefulWidget {
  const AccountsHome({super.key});

  @override
  ConsumerState<AccountsHome> createState() => _AccountsHomeState();
}

class _AccountsHomeState extends ConsumerState<AccountsHome> {
  bool _today = false;

  LedgerQuery _q(String kind) {
    final now = DateTime.now();
    final from = _today ? now : DateTime(now.year, now.month, 1);
    return LedgerQuery(kind: kind, from: _iso(from), to: _iso(now));
  }

  void _open(String kind, String title, String hint) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => LedgerPage(kind: kind, title: title, hint: hint)),
    );
  }

  void _refresh() {
    ref.invalidate(accountsLedgerProvider);
    ref.invalidate(_duesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final sales = ref.watch(accountsLedgerProvider(_q('sales')));
    final money = ref.watch(accountsLedgerProvider(_q('money')));
    final expenses = ref.watch(accountsLedgerProvider(_q('expenses')));
    final dues = ref.watch(_duesProvider);

    final failed = sales.hasError && money.hasError && expenses.hasError;
    final loading = sales.isLoading || money.isLoading || expenses.isLoading;
    final now = DateTime.now();
    final range = _today ? formatDate(now) : '1 – ${formatDate(now)}';

    return RefreshIndicator(
      onRefresh: () async => _refresh(),
      color: AppTheme.accent,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(AppTheme.gutter(context), AppTheme.s16, AppTheme.gutter(context), AppTheme.s32),
        children: [
          LayoutBuilder(
            builder: (context, c) {
              final heading = AccHeading(_today ? 'Today' : 'This month', subtitle: range);
              final toggle = ModeToggle(
                options: const {'today': 'Today', 'month': 'This month'},
                selected: _today ? 'today' : 'month',
                onSelect: (v) => setState(() => _today = v == 'today'),
              );
              return c.maxWidth < 480
                  ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, const SizedBox(height: AppTheme.s12), toggle])
                  : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(child: heading), toggle]);
            },
          ),
          const SizedBox(height: AppTheme.s16),
          if (failed)
            StateView(
              icon: Icons.cloud_off_rounded,
              title: 'Could not load the numbers',
              action: NeuButton(primary: true, onPressed: _refresh, child: const Text('Try again')),
            )
          else if (loading && !sales.hasValue && !money.hasValue && !expenses.hasValue)
            const Padding(padding: EdgeInsets.all(AppTheme.s32), child: Center(child: CircularProgressIndicator()))
          else ...[
            _stats(sales.valueOrNull, money.valueOrNull, expenses.valueOrNull),
            const SizedBox(height: AppTheme.s16),
            _Panels([
              if (money.valueOrNull != null) _modes(money.valueOrNull!),
              if (expenses.valueOrNull != null) _pendingExpenses(expenses.valueOrNull!),
              if (dues.valueOrNull != null) _duesCard(dues.valueOrNull!),
            ]),
          ],
        ],
      ),
    );
  }

  Widget _stats(LedgerResponse? sales, LedgerResponse? money, LedgerResponse? expenses) {
    final soldAmount = sales?.totals['amount'] ?? 0;
    final spent = expenses?.totals['amount'] ?? 0;
    void moneyPage() => _open('money', 'Money In & Out', 'Every payment');
    return AccGrid(children: [
      AccStat(
        label: 'Sales',
        value: formatPrice(soldAmount),
        icon: Icons.sell_rounded,
        onTap: () => _open('sales', 'Sales', 'What you sold'),
      ),
      AccStat(label: 'Money in', value: formatPrice(money?.totals['in'] ?? 0), icon: Icons.south_west_rounded, color: accIn, onTap: moneyPage),
      AccStat(label: 'Money out', value: formatPrice(money?.totals['out'] ?? 0), icon: Icons.north_east_rounded, color: accOut, onTap: moneyPage),
      AccStat(
        label: 'Expenses',
        value: formatPrice(spent),
        icon: Icons.receipt_long_rounded,
        color: accWait,
        onTap: () => _open('expenses', 'Expense book', 'What you spent'),
      ),
      // Billed minus spent: a quick read, not an accounting profit.
      AccStat(label: 'Sales less expenses', value: formatPrice(soldAmount - spent), icon: Icons.trending_up_rounded, color: AppTheme.edit),
    ]);
  }

  /// Money in, split by how it was paid.
  Widget _modes(LedgerResponse money) {
    final byMode = <String, num>{};
    for (final day in money.days) {
      for (final e in day.entries) {
        if (e.cancelled || e.direction != 'IN') continue;
        byMode[e.mode ?? 'UNRECORDED'] = (byMode[e.mode ?? 'UNRECORDED'] ?? 0) + e.amount;
      }
    }
    final rows = byMode.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return _Panel(
      title: 'Money in by mode',
      icon: Icons.account_balance_wallet_rounded,
      color: AppTheme.accent,
      empty: rows.isEmpty ? 'No money received in this period.' : null,
      rows: [for (final r in rows) (kPaymentMethodLabel[r.key] ?? 'Not recorded', formatPrice(r.value))],
    );
  }

  /// Expenses not yet fully paid, oldest first.
  Widget _pendingExpenses(LedgerResponse expenses) {
    final open = [
      for (final day in expenses.days.reversed)
        for (final e in day.entries)
          if (!e.cancelled && (e.paid ?? 0) < e.amount) e,
    ];
    return _Panel(
      title: 'Still to pay · ${formatPrice(expenses.totals['due'] ?? 0)}',
      icon: Icons.hourglass_bottom_rounded,
      color: accWait,
      empty: open.isEmpty ? 'Nothing pending in this period.' : null,
      onTap: () => _open('expenses', 'Expense book', 'What you spent'),
      rows: [
        for (final e in open.take(3))
          (
            [e.party, e.description].whereType<String>().where((s) => s.isNotEmpty).join(' · ').ifEmpty(e.category),
            formatPrice(e.amount - (e.paid ?? 0)),
          ),
      ],
    );
  }

  Widget _duesCard(({num total, List<CreditParty> top}) d) => _Panel(
    title: 'To collect · ${formatPrice(d.total)}',
    icon: Icons.groups_rounded,
    color: accOut,
    empty: d.top.isEmpty ? 'No customer owes you money.' : null,
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(appBar: AppBar(title: const Text('Credit accounts')), body: const CreditScreen()),
      ),
    ),
    rows: [for (final p in d.top) (p.name, formatPrice(p.outstanding))],
  );
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// The detail panels: equal-width columns of equal height on a wide window,
/// stacked on a phone.
class _Panels extends StatelessWidget {
  final List<Widget> children;

  const _Panels(this.children);

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < 760) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: AppTheme.s12), children[i]]],
          );
        }
        final cols = c.maxWidth < 1100 ? 2 : 3;
        final rows = <Widget>[];
        for (var i = 0; i < children.length; i += cols) {
          final slice = children.sublist(i, i + cols > children.length ? children.length : i + cols);
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var j = 0; j < cols; j++) ...[
                    if (j > 0) const SizedBox(width: AppTheme.s12),
                    Expanded(child: j < slice.length ? slice[j] : const SizedBox.shrink()),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(
          children: [for (var i = 0; i < rows.length; i++) ...[if (i > 0) const SizedBox(height: AppTheme.s12), rows[i]]],
        );
      },
    );
  }
}

class _Panel extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color color;
  final List<(String, String)> rows;
  final String? empty;
  final VoidCallback? onTap;

  const _Panel({
    required this.title,
    required this.icon,
    required this.color,
    required this.rows,
    this.empty,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: NeuCard(
        radius: AppTheme.rMedium,
        shadow: AppTheme.subtle,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                AccIconTile(icon, color: color, size: 34),
                const SizedBox(width: AppTheme.s12),
                Expanded(
                  child: Text(title, style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w700)),
                ),
                if (onTap != null) const Icon(Icons.chevron_right_rounded, color: AppTheme.muted, size: 20),
              ],
            ),
            const SizedBox(height: AppTheme.s8),
            if (empty != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppTheme.s8),
                child: Text(empty!, style: const TextStyle(color: AppTheme.text, fontSize: 13)),
              ),
            for (var i = 0; i < rows.length; i++)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: AppTheme.border.withValues(alpha: i == 0 ? 0 : 1))),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        rows[i].$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppTheme.text, fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    Text(rows[i].$2, style: accAmountStyle),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
