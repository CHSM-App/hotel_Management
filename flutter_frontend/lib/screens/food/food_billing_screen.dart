import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/orders_viewmodel.dart';
import '../../widgets/neu.dart';
import '../../widgets/pill_tabs.dart';
import '../bar/bar_history_panel.dart';
import '../bar/bar_orders_panel.dart';
import '../bar/bar_take_order_screen.dart';
import '../billing/billing_screen.dart';
import '../rooms/quotation_screen.dart';
import '../theme.dart';
import 'counter_order_screen.dart';
import 'orders_screen.dart';

/// "Orders & Billing" for the restaurant and the bar in one place, mirroring
/// OrdersBilling.jsx: one tab row (Open orders / History / Bills / Quotation),
/// an All | Restaurant | Bar filter, and one Take order button. A side exists
/// only if the property has it and the login may work it.
class FoodBillingScreen extends ConsumerStatefulWidget {
  const FoodBillingScreen({super.key});

  @override
  ConsumerState<FoodBillingScreen> createState() => _FoodBillingScreenState();
}

class _FoodBillingScreenState extends ConsumerState<FoodBillingScreen> {
  String _tab = 'open';
  String _side = 'all';

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authViewModelProvider).me;
    final user = me?.user;
    bool can(String p) => user?.can(p) ?? false;

    final canWork = can('orders.manage');
    final canOrders = canWork || can('orders.take');
    final canBill = can('billing.manage');
    final hasRest = (me?.lodge.servesFood ?? false) && (canOrders || canBill);
    final barBill = can('bar.bill');
    final hasBar = (me?.lodge.hasBar ?? false) && (can('bar.take') || barBill);
    if (!hasRest && !hasBar) {
      return const NeuNotice(icon: Icons.lock_outline_rounded, message: 'This login cannot take or bill orders here.');
    }

    final both = hasRest && hasBar;
    final side = both ? _side : (hasRest ? 'restaurant' : 'bar');
    final showRest = hasRest && side != 'bar';
    final showBar = hasBar && side != 'restaurant';

    // Which tabs each side has. An accountant's "Open orders" is Food to bill.
    final rest = {
      'open',
      if (canOrders) 'history',
      // Same gate as the backend's GET /billing/invoices.
      if (canBill || can('reports.view')) 'bills',
      if (can('orders.take')) 'quotation',
    };
    final bar = {'open', 'history', if (barBill) 'bills', 'quotation'};
    bool has(String t) => (showRest && rest.contains(t)) || (showBar && bar.contains(t));

    final ordersState = ref.watch(ordersViewModelProvider);
    final openLabel = showBar ? 'Open orders' : (canWork ? 'Kitchen queue' : canOrders ? 'Open orders' : 'Food to bill');
    final newCount = showRest && canOrders ? ordersState.needsAccepting : 0;
    final tabs = <PillTab>[
      PillTab('open', openLabel, Icons.soup_kitchen_rounded, count: newCount > 0 ? newCount : null, countColor: AppTheme.danger),
      if (has('history')) const PillTab('history', 'History', Icons.history_rounded),
      if (has('bills')) const PillTab('bills', 'Bills', Icons.receipt_long_rounded),
      if (has('quotation')) const PillTab('quotation', 'Quotation', Icons.request_quote_outlined),
    ];
    final tab = has(_tab) ? _tab : 'open';

    // The kitchen queue and its history share one view model; keep it on the tab showing.
    final wanted = tab == 'history' ? OrdersTab.history : OrdersTab.queue;
    if (showRest && canOrders && (tab == 'open' || tab == 'history') && ordersState.tab != wanted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(ordersViewModelProvider.notifier).setTab(wanted);
      });
    }

    final takeRest = hasRest && can('orders.take');
    final takeBar = hasBar && can('bar.take');
    final canTake = tab == 'open' && ((showRest && takeRest) || (showBar && takeBar));

    // Both on screen: one scrolling page, so neither side scrolls on its own.
    final stacked = showRest && showBar && rest.contains(tab) && bar.contains(tab);
    final Widget? r = !showRest || !rest.contains(tab)
        ? null
        : switch (tab) {
            'quotation' => QuotationsBody(key: const ValueKey('q-food'), kind: 'FOOD', embedded: stacked),
            'bills' => BillingScreen(key: const ValueKey('rest-bills'), restaurantOnly: true, issuedOnly: true, embedded: stacked),
            _ => canOrders
                ? OrdersScreen(hideTabs: true, hideTake: true, embedded: stacked)
                : BillingScreen(key: const ValueKey('rest-to-bill'), restaurantOnly: true, embedded: stacked),
          };
    final Widget? b = !showBar || !bar.contains(tab)
        ? null
        : switch (tab) {
            'quotation' => QuotationsBody(key: const ValueKey('q-bar'), kind: 'BAR', embedded: stacked),
            'bills' => BarHistoryPanel(key: const ValueKey('bar-bills'), bills: true, embedded: stacked),
            'history' => BarHistoryPanel(key: const ValueKey('bar-history'), bills: false, embedded: stacked),
            _ => BarOrdersPanel(hideTake: true, embedded: stacked),
          };

    final strip = PillTabs(
      inset: AppTheme.gutter(context),
      tabs: tabs,
      selected: tab,
      onSelect: (k) => setState(() => _tab = k),
    );
    final filter = !both
        ? null
        : Padding(
            padding: EdgeInsets.symmetric(horizontal: AppTheme.gutter(context)),
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                selectedBackgroundColor: AppTheme.accent,
                selectedForegroundColor: Colors.white,
              ),
              segments: const [
                ButtonSegment(value: 'all', label: Text('All')),
                ButtonSegment(value: 'restaurant', label: Text('Restaurant')),
                ButtonSegment(value: 'bar', label: Text('Bar')),
              ],
              selected: {_side},
              onSelectionChanged: (v) => setState(() => _side = v.first),
            ),
          );

    return Column(
      children: [
        Padding(
          padding: PillTabs.stripPadding(context, top: AppTheme.s8, bottom: 0),
          child: LayoutBuilder(
            builder: (context, c) => filter != null && c.maxWidth >= 800
                ? Row(children: [Expanded(child: Align(alignment: Alignment.centerLeft, child: strip)), filter])
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      strip,
                      if (filter != null) Padding(padding: const EdgeInsets.only(top: AppTheme.s8), child: filter),
                    ],
                  ),
          ),
        ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (stacked) _Stacked(restaurant: r!, bar: b!) else r ?? b ?? const SizedBox.shrink(),
              if (canTake)
                Positioned(
                  right: AppTheme.s16,
                  bottom: AppTheme.s16,
                  child: FloatingActionButton.extended(
                    heroTag: 'take-order',
                    backgroundColor: AppTheme.sidebarBrand,
                    foregroundColor: Colors.white,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Take order', style: TextStyle(fontWeight: FontWeight.w600)),
                    onPressed: () => _take(takeRest: takeRest, takeBar: takeBar),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Both sides: the one form with its Restaurant | Bar switch. One side only:
  /// that side's own form.
  Future<void> _take({required bool takeRest, required bool takeBar}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => takeRest && takeBar
            ? BarTakeOrderScreen(initialSide: _side == 'bar' ? 'bar' : 'restaurant')
            : takeBar
            ? const BarTakeOrderScreen()
            : const CounterOrderScreen(),
      ),
    );
    if (!mounted) return;
    if (takeRest) {
      final vm = ref.read(ordersViewModelProvider.notifier);
      ref.read(ordersViewModelProvider).myOrdersMode ? vm.loadHistory() : vm.loadQueue();
    }
    if (takeBar) ref.read(barViewModelProvider.notifier).loadOrders(silent: true);
  }
}

/// "All": the restaurant first, then the bar below it, as one page (like web).
class _Stacked extends StatelessWidget {
  final Widget restaurant;
  final Widget bar;

  const _Stacked({required this.restaurant, required this.bar});

  Widget _heading(BuildContext context, String label) => Padding(
    padding: EdgeInsets.fromLTRB(AppTheme.gutter(context), AppTheme.s12, AppTheme.gutter(context), 0),
    child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: AppTheme.heading)),
  );

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    // Room to scroll the last card clear of the Take order button.
    padding: const EdgeInsets.only(bottom: 96),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(context, 'Restaurant'),
        restaurant,
        const Divider(height: 32),
        _heading(context, 'Bar'),
        bar,
      ],
    ),
  );
}
