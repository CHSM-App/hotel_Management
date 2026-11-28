import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/food_order.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/receipt_doc.dart';
import '../printing/thermal_print_action.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/orders_viewmodel.dart';
import '../../widgets/compact_date_picker.dart';
import '../../widgets/format.dart';
import '../../widgets/h_scroll_table.dart';
import '../../widgets/neu.dart';
import '../billing/invoice_preview_screen.dart';
import '../billing/issue_food_bill_screen.dart';
import '../../widgets/pill_tabs.dart';
import '../theme.dart';
import 'counter_order_screen.dart';

/// The kitchen queue, and the day behind it.
///
/// Split the same way the web's OrdersPanel.jsx is: `orders.manage` is the
/// queue (view, accept, cancel), `orders.cook` is ticking dishes off, and
/// `orders.take` is placing a counter order. A CAPTAIN login (orders.take
/// only) never sees the Kitchen queue tab or its actions — it lands on "My
/// orders" with the "+ Take an order" button instead, exactly like the web.
class OrdersScreen extends ConsumerStatefulWidget {
  /// True when a parent (food_billing_screen.dart) already renders the
  /// Kitchen queue/History switch itself, alongside a Numbering tab neither
  /// enum here knows about — the same `hideTabs` OrdersPanel.jsx takes from
  /// FoodSection.jsx so one strip can cover both halves of the merged "Food
  /// orders & Billing" section.
  final bool hideTabs;

  const OrdersScreen({super.key, this.hideTabs = false});

  @override
  ConsumerState<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends ConsumerState<OrdersScreen> {
  final _historySearch = TextEditingController();

  /// The Kitchen queue's own search — client-side over whatever the poll
  /// already holds, same as History's own search box but with nothing to
  /// fetch: the live queue is already the whole list.
  final _queueSearch = TextEditingController();
  String _queueSearchText = '';

  @override
  void dispose() {
    _historySearch.dispose();
    _queueSearch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ordersViewModelProvider);
    final vm = ref.read(ordersViewModelProvider.notifier);
    final me = ref.watch(authViewModelProvider).me;
    final permissions = me?.user.permissions ?? const [];
    final canWorkQueue = permissions.contains('orders.manage');
    final canTakeOrders = permissions.contains('orders.take');
    final canCook = permissions.contains('orders.cook');
    final canBill = permissions.contains('billing.manage');
    // A cook-only login (orders.manage + orders.cook, no orders.take — the
    // kitchen role) never accepts a guest's own order: that is front-of-
    // house's job. Same formula as OrdersPanel.jsx's own canAccept.
    final canAccept = canWorkQueue && !(canCook && !canTakeOrders);
    // The owner watches the kitchen and the queue but doesn't physically
    // hand food to a guest — same canHandOver() the web checks by role.
    final canHandOver = me?.user.role != 'OWNER';
    // Issuing a bill straight from an order needs orders.manage AND
    // orders.take AND billing.manage in the Kitchen queue (OrdersPanel.jsx's
    // own `canBillHere`), but only orders.take AND billing.manage in History
    // (its own `canViewBill`/`canDeliver` pair, no orders.manage required) —
    // the two differ because History is reachable without the queue at all.
    final canIssueBillQueue = canWorkQueue && canTakeOrders && canBill;
    final canIssueBillHistory = canTakeOrders && canBill;

    // A captain with no queue access lands on "My orders" instead — the
    // Kitchen tab is never shown to them, mirroring OrdersPanel.jsx. This
    // also switches the viewmodel into myOrdersMode: a month-wide, live,
    // "still open" list rather than a single picked day, which would be
    // empty on any day the captain hasn't personally placed an order yet.
    //
    // Called every build rather than once — configureForRole only acts when
    // canWorkQueue actually changed, so this is cheap, and it means a stale
    // decision (taken before `me` finished loading, or left over from this
    // screen briefly showing a different login) always self-corrects on the
    // next rebuild instead of sticking for the rest of this screen's life.
    // Skipped while `me` itself is still loading — permissions read as
    // empty then, which is not this login's real answer to hold onto.
    if (me != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => vm.configureForRole(canWorkQueue: canWorkQueue),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        RefreshIndicator(
          // In table view the scroll is the rows', a level below the
          // table's horizontal scroller.
          notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
          onRefresh: () => (!state.myOrdersMode && state.tab == OrdersTab.queue)
              ? vm.loadQueue()
              : vm.loadHistory(),
          color: AppTheme.accent,
          child: TablePageBody(
            table: _useSheet(context, state),
            padding: EdgeInsets.fromLTRB(
              AppTheme.gutter(context),
              AppTheme.s8,
              AppTheme.gutter(context),
              // Table view fills the screen and its rows scroll under the
              // FAB (a trailing spacer clears it); card view scrolls as a page.
              _useSheet(context, state) ? AppTheme.s8 : 88,
            ),
            children: [
              if (!widget.hideTabs) ...[
                _TabRow(
                  state: state,
                  canWorkQueue: canWorkQueue,
                  onSelect: vm.setTab,
                ),
                const SizedBox(height: AppTheme.s12),
              ],
              if (state.tab == OrdersTab.queue && canWorkQueue)
                ..._queue(
                  context,
                  ref,
                  state,
                  canCook: canCook,
                  canDeliver: canTakeOrders,
                  canAccept: canAccept,
                  canHandOver: canHandOver,
                  canIssueBill: canIssueBillQueue,
                )
              else
                ..._history(
                  context,
                  ref,
                  state,
                  canBillFood: canTakeOrders,
                  canCook: canCook,
                  canDeliver: canTakeOrders,
                  canHandOver: canHandOver,
                  canIssueBill: canIssueBillHistory,
                  canViewBill: canBill,
                ),
            ],
          ),
        ),
        if (canTakeOrders)
          Positioned(
            right: AppTheme.s16,
            bottom: AppTheme.s16,
            child: FloatingActionButton.extended(
              heroTag: 'food-take-order',
              backgroundColor: AppTheme.sidebarBrand,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_rounded),
              label: const Text(
                'Take order',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              onPressed: () async {
                final placed = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(builder: (_) => const CounterOrderScreen()),
                );
                if (placed == true) await vm.loadQueue();
              },
            ),
          ),
      ],
    );
  }

  // ── The queue ─────────────────────────────────────────────────────────────

  List<Widget> _queue(
    BuildContext context,
    WidgetRef ref,
    OrdersState state, {
    required bool canCook,
    required bool canDeliver,
    required bool canAccept,
    required bool canHandOver,
    required bool canIssueBill,
  }) {
    return state.queue.when(
      loading: () => const [
        SizedBox(height: 120),
        Center(child: CircularProgressIndicator()),
      ],
      error: (e, _) => [
        NeuNotice(
          icon: Icons.cloud_off_rounded,
          message: state.error ?? 'Could not reach the kitchen queue.',
          action: NeuButton(
            onPressed: () =>
                ref.read(ordersViewModelProvider.notifier).loadQueue(),
            child: const Text('Try again'),
          ),
        ),
      ],
      data: (all) {
        // A cook-only login (orders.manage + orders.cook, no orders.take —
        // the kitchen role) never accepts a guest's own order, so an
        // unaccepted one isn't shown to them at all — same filter
        // OrdersPanel.jsx's own `queue` applies.
        final orders = all
            .where((o) => canAccept || o.status != 'PENDING')
            .toList();
        if (orders.isEmpty) {
          return const [
            SizedBox(height: 80),
            NeuNotice(
              icon: Icons.restaurant_rounded,
              message: 'Nothing is cooking.',
            ),
          ];
        }

        // One flat list, oldest first — same as OrdersPanel.jsx's own
        // `queue`/`groups`, which stopped sectioning by stage: every live
        // ticket (including an old delivered-but-unbilled one still
        // waiting on "Issue bill") sits under one "Live orders" heading,
        // card view and spreadsheet alike.
        final sorted = [...orders]
          ..sort((a, b) => (a.placedAt ?? '').compareTo(b.placedAt ?? ''));
        final pending = orders.where((o) => o.status == 'PENDING').length;
        final filtered = _queueSearchText.trim().isEmpty
            ? sorted
            : sorted.where((o) => o.matchesSearch(_queueSearchText)).toList();

        return [
          _ToolbarRow(search: _SearchField(
                  controller: _queueSearch,
                  hint: 'Order #, room/table, guest, dish…',
                  onChanged: (v) => setState(() => _queueSearchText = v),
                ), toggle: OrdersViewToggle(
                view: state.listView,
                onChanged: ref
                    .read(ordersViewModelProvider.notifier)
                    .setListView,
              )),
          const SizedBox(height: AppTheme.s8),
          if (pending > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s8),
              child: NeuNotice(
                icon: Icons.notifications_active_rounded,
                message:
                    '$pending guest QR order${pending == 1 ? '' : 's'} '
                    'are waiting to be accepted — nobody has checked them yet.',
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s8),
            child: _SectionHeader(
              label: 'Live orders',
              count: filtered.length,
              icon: Icons.soup_kitchen_rounded,
            ),
          ),
          if (filtered.isEmpty)
            const NeuNotice(
              icon: Icons.search_off_rounded,
              message: 'Nothing matches that search.',
            )
          else if (_useSheet(context, state))
            _OrdersSheet(
              orders: filtered,
              now: state.now,
              live: true,
              canBillFood: canDeliver, // enables Reprint KOT in the queue
              canCook: canCook,
              canDeliver: canDeliver,
              canAccept: canAccept,
              canHandOver: canHandOver,
              canIssueBill: canIssueBill,
              isRealQueue: true,
            )
          else
            _ResponsiveCards(
              cards: [
                for (final order in filtered)
                  _OrderCard(
                    order: order,
                    now: state.now,
                    live: true,
                    canBillFood: canDeliver, // enables Reprint KOT in the queue
                    canCook: canCook,
                    canDeliver: canDeliver,
                    canAccept: canAccept,
                    canHandOver: canHandOver,
                    canIssueBill: canIssueBill,
                    isRealQueue: true,
                  ),
              ],
            ),
        ];
      },
    );
  }

  // ── The day ───────────────────────────────────────────────────────────────

  List<Widget> _history(
    BuildContext context,
    WidgetRef ref,
    OrdersState state, {
    required bool canBillFood,
    required bool canCook,
    required bool canDeliver,
    required bool canHandOver,
    required bool canIssueBill,
    required bool canViewBill,
  }) {
    final vm = ref.read(ordersViewModelProvider.notifier);

    // Only the captain's own "Kitchen queue" tab is compact — a live,
    // month-wide "still open" list with no day to pick and no status to
    // narrow, same as OrdersPanel.jsx's own `compact` (scope === 'active').
    // Their History tab is not compact: it falls through to the same
    // period-picker-and-list body everyone else's History uses.
    if (state.myOrdersMode && state.tab == OrdersTab.queue) {
      return _myOrdersBody(
        context,
        ref,
        state,
        canBillFood: canBillFood,
        canCook: canCook,
        canDeliver: canDeliver,
        canHandOver: canHandOver,
        canIssueBill: canIssueBill,
        canViewBill: canViewBill,
      );
    }

    final head = <Widget>[
      _ToolbarRow(search: _SearchField(
              controller: _historySearch,
              hint: 'Order #, room/table, guest, dish…',
              onChanged: vm.setHistorySearch,
            ), toggle: OrdersViewToggle(view: state.listView, onChanged: vm.setListView),
        below: _PeriodChipsRow(
        period: state.historyPeriod,
        from: state.historyCustomFrom,
        to: state.historyCustomTo,
        onSelect: (period) async {
          if (period != 'custom') {
            await vm.setHistoryPeriod(period);
            return;
          }
          final now = DateTime.now();
          final range = await showAppDateRangePicker(
            context: context,
            initialDateRange: DateTimeRange(
              start: state.historyCustomFrom,
              end: state.historyCustomTo,
            ),
            firstDate: DateTime(now.year - 2),
            lastDate: now,
          );
          if (range != null) {
            await vm.setHistoryCustomRange(range.start, range.end);
          }
        },
      ),
      ),
      const SizedBox(height: AppTheme.s12),
    ];

    final body = state.history.when(
      loading: () => const [
        SizedBox(height: 80),
        Center(child: CircularProgressIndicator()),
      ],
      error: (e, _) => [
        NeuNotice(
          icon: Icons.cloud_off_rounded,
          message: state.error ?? 'Could not load that day.',
          action: NeuButton(
            onPressed: vm.loadHistory,
            child: const Text('Try again'),
          ),
        ),
      ],
      data: (all) {
        final orders = all
            .where((o) => o.matchesSearch(state.historySearch))
            .toList();
        if (orders.isEmpty) {
          return [
            const SizedBox(height: 60),
            NeuNotice(
              icon: Icons.receipt_long_rounded,
              message: all.isEmpty
                  ? 'No orders in this period.'
                  : 'Nothing matches that search.',
            ),
          ];
        }
        if (_useSheet(context, state)) {
          return [
            _OrdersSheet(
              orders: orders,
              now: state.now,
              live: false,
              canBillFood: canBillFood,
              canDeliver: canDeliver,
              canAccept: canDeliver && canHandOver,
              canHandOver: canHandOver,
              canIssueBill: canIssueBill,
              canViewBill: canViewBill,
            ),
          ];
        }
        return [
          _ResponsiveCards(
            cards: [
              for (final order in orders)
                _OrderCard(
                  order: order,
                  now: state.now,
                  live: false,
                  canBillFood: canBillFood,
                  canDeliver: canDeliver,
                  // Same as OrdersPanel.jsx's renderHistoryRow: Accept and
                  // Deliver both ride on orders.take here, not the Kitchen
                  // tab's own canWorkQueue-based canAccept — History has no
                  // separate front-of-house/kitchen split, just whoever holds
                  // orders.take.
                  canAccept: canDeliver && canHandOver,
                  canHandOver: canHandOver,
                  canIssueBill: canIssueBill,
                  canViewBill: canViewBill,
                ),
            ],
          ),
        ];
      },
    );

    return [...head, ...body];
  }

  // ── "My orders" — a captain's own live queue ────────────────────────────

  List<Widget> _myOrdersBody(
    BuildContext context,
    WidgetRef ref,
    OrdersState state, {
    required bool canBillFood,
    required bool canCook,
    required bool canDeliver,
    required bool canHandOver,
    required bool canIssueBill,
    required bool canViewBill,
  }) {
    final vm = ref.read(ordersViewModelProvider.notifier);

    return state.history.when(
      loading: () => const [
        SizedBox(height: 80),
        Center(child: CircularProgressIndicator()),
      ],
      error: (e, _) => [
        NeuNotice(
          icon: Icons.cloud_off_rounded,
          message: state.error ?? 'Could not load your orders.',
          action: NeuButton(
            onPressed: vm.loadHistory,
            child: const Text('Try again'),
          ),
        ),
      ],
      data: (all) {
        // Same split as the tab itself: "Kitchen queue" is what's still
        // open, "History" is what's been settled — so the empty state reads
        // right for whichever one is actually showing nothing.
        final onQueueTab = state.tab == OrdersTab.queue;
        final head = <Widget>[
          _ToolbarRow(search: _SearchField(
                  controller: _historySearch,
                  hint: 'Order #, room/table, guest, dish…',
                  onChanged: vm.setHistorySearch,
                ), toggle: OrdersViewToggle(view: state.listView, onChanged: vm.setListView)),
          const SizedBox(height: AppTheme.s12),
        ];

        if (all.isEmpty) {
          return [
            ...head,
            const SizedBox(height: 48),
            NeuNotice(
              icon: Icons.receipt_long_rounded,
              message: onQueueTab
                  ? 'Nothing open — every order is delivered and billed.'
                  : 'Nothing settled yet this month.',
            ),
          ];
        }

        final orders = all
            .where((o) => o.matchesSearch(state.historySearch))
            .toList();
        if (orders.isEmpty) {
          return [
            ...head,
            const SizedBox(height: 48),
            const NeuNotice(
              icon: Icons.search_off_rounded,
              message: 'Nothing matches that search.',
            ),
          ];
        }

        if (_useSheet(context, state)) {
          return [
            ...head,
            _OrdersSheet(
              orders: orders,
              now: state.now,
              live: onQueueTab,
              canCook: canCook,
              canBillFood: canBillFood,
              canDeliver: canDeliver,
              canAccept: canDeliver && canHandOver,
              canHandOver: canHandOver,
              canIssueBill: canIssueBill,
              canViewBill: canViewBill,
            ),
          ];
        }
        return [
          ...head,
          _ResponsiveCards(
            cards: [
              for (final order in orders)
                _OrderCard(
                  order: order,
                  now: state.now,
                  live: onQueueTab,
                  canCook: canCook,
                  canBillFood: canBillFood,
                  canDeliver: canDeliver,
                  // A captain accepts a guest's own order on their own
                  // orders.take, not the Kitchen tab's canWorkQueue-based
                  // canAccept — same as OrdersPanel.jsx's renderCaptainCard.
                  canAccept: canDeliver && canHandOver,
                  canHandOver: canHandOver,
                  canIssueBill: canIssueBill,
                  canViewBill: canViewBill,
                ),
            ],
          ),
        ];
      },
    );
  }
}

/// The spreadsheet is a desktop/tablet view: a phone always gets cards (no
/// sideways scrolling), whatever view was last picked on a wider window.
bool _useSheet(BuildContext context, OrdersState state) =>
    state.listView == 'sheet' && !AppTheme.isPhone(context);

/// Search + list-view toggle. Phone: search fills the row. Desktop: search at a
/// readable 460 px with the toggle beside it, not pinned to the far edge.
class _ToolbarRow extends StatelessWidget {
  final Widget search;
  final Widget toggle;

  /// Period chips (History). Desktop: same row as the search, after the
  /// toggle. Phone: on their own row underneath, as before.
  final Widget? below;

  const _ToolbarRow({required this.search, required this.toggle, this.below});

  @override
  Widget build(BuildContext context) {
    if (AppTheme.isDesktop(context)) {
      // One tidy row: search then the view toggle; History's period chips sit
      // on a second row underneath.
      return LayoutBuilder(
        builder: (context, c) {
          const toggleW = 84.0;
          final searchW = (c.maxWidth - toggleW - AppTheme.s12).clamp(220.0, 420.0);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SizedBox(width: searchW, child: search),
                  const SizedBox(width: AppTheme.s12),
                  SizedBox(width: toggleW, child: toggle),
                ],
              ),
              if (below != null) ...[
                const SizedBox(height: AppTheme.s8),
                below!,
              ],
            ],
          );
        },
      );
    }
    final phone = AppTheme.isPhone(context);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: search),
        if (!phone) ...[const SizedBox(width: AppTheme.s8), toggle],
      ],
    );
    if (below == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [row, const SizedBox(height: AppTheme.s8), below!],
    );
  }
}

// ── Section header ───────────────────────────────────────────────────────────

/// A small icon badge, a label, and a pill count — replaces the old bare
/// "Live orders (N)" text with something that reads as a stat rather than a
/// caption, matching the richer card look below it.
class _SectionHeader extends StatelessWidget {
  final String label;
  final int count;
  final IconData icon;

  const _SectionHeader({
    required this.label,
    required this.count,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppTheme.accent.withValues(alpha: 0.85),
                AppTheme.sidebarBrand.withValues(alpha: 0.85),
              ],
            ),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 15, color: Colors.white),
        ),
        const SizedBox(width: AppTheme.s8),
        Text(label, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(width: AppTheme.s8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: AppTheme.accent.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '$count',
            style: const TextStyle(
              color: AppTheme.accent,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

// ── Responsive card grid ─────────────────────────────────────────────────────

/// Lays [cards] out in a single column on a phone, and wraps them into two or
/// three even columns once there's room — the tablet/desktop width this app
/// already defines in [AppTheme.bpMedium]/[AppTheme.bpExpanded] but which the
/// order cards never used, leaving a wide screen as one long, half-empty
/// column of full-width tickets.
class _ResponsiveCards extends StatelessWidget {
  final List<Widget> cards;

  const _ResponsiveCards({required this.cards});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= AppTheme.bpExpanded
            ? 3
            : width >= AppTheme.bpMedium
            ? 2
            : 1;

        if (columns == 1) {
          return Column(
            children: [
              for (final card in cards)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.s8),
                  child: card,
                ),
            ],
          );
        }

        const spacing = AppTheme.s8;
        final itemWidth = (width - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final card in cards) SizedBox(width: itemWidth, child: card),
          ],
        );
      },
    );
  }
}

// ── Queue / history switch ──────────────────────────────────────────────────

class _TabRow extends StatelessWidget {
  final OrdersState state;
  final bool canWorkQueue;
  final ValueChanged<OrdersTab> onSelect;

  const _TabRow({
    required this.state,
    required this.canWorkQueue,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    // The new-order count rides on the Kitchen tab so a cook (or captain)
    // looking at History still sees something has come in.
    final waiting = state.needsAccepting;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: double.infinity),
        child: PillTabs(
          selected: state.tab == OrdersTab.queue ? 'queue' : 'history',
          onSelect: (k) => onSelect(k == 'queue' ? OrdersTab.queue : OrdersTab.history),
          tabs: [
            PillTab('queue', 'Kitchen', Icons.soup_kitchen_rounded, count: waiting > 0 ? waiting : null),
            const PillTab('history', 'History', Icons.history_rounded),
          ],
        ),
      ),
    );
  }
}

// ── Search ───────────────────────────────────────────────────────────────────

/// The same pill-shaped search field every other list screen in the app uses
/// (assets_list_panel.dart, events_list_panel.dart, expenses_list_panel.dart,
/// income_list_panel.dart) — a circular accent-tinted icon badge, a borderless
/// field, and a clear (×) button once there is something to clear — rather
/// than the plain boxed [NeuField] this screen's search used before.
class _SearchField extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  const _SearchField({
    required this.controller,
    required this.hint,
    required this.onChanged,
  });

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final focused = _focusNode.hasFocus;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s4),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: focused ? AppTheme.accent : AppTheme.shadowDark,
          width: focused ? 1.6 : 1.3,
        ),
        boxShadow: focused
            ? [
                BoxShadow(
                  color: AppTheme.accent.withValues(alpha: 0.16),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : AppTheme.subtle,
      ),
      child: Row(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppTheme.accent.withValues(alpha: focused ? 0.95 : 0.12),
                  AppTheme.sidebarBrand.withValues(
                    alpha: focused ? 0.95 : 0.08,
                  ),
                ],
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.search_rounded,
              size: 15,
              color: focused ? Colors.white : AppTheme.accent,
            ),
          ),
          const SizedBox(width: AppTheme.s8),
          Expanded(
            child: TextField(
              controller: widget.controller,
              focusNode: _focusNode,
              onChanged: (v) {
                setState(() {});
                widget.onChanged(v);
              },
              style: const TextStyle(
                color: AppTheme.heading,
                fontSize: 14,
                fontWeight: FontWeight.w400,
              ),
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle: const TextStyle(color: AppTheme.muted, fontSize: 13),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          if (widget.controller.text.isNotEmpty)
            GestureDetector(
              onTap: () {
                widget.controller.clear();
                setState(() {});
                widget.onChanged('');
              },
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 26,
                height: 26,
                margin: const EdgeInsets.only(right: 2),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppTheme.danger.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: AppTheme.danger,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Spreadsheet / cards ──────────────────────────────────────────────────────

/// Same `ViewToggle` OrdersPanel.jsx renders for the kitchen queue and
/// History: a dense spreadsheet (every ticket as one row) or the cards
/// everywhere else on this screen already used before this switch existed.
///
/// Public (not `_ViewToggle`) so food_billing_screen.dart can place it
/// itself, in the corner of its own tab strip, when it hides this screen's
/// own one.
class OrdersViewToggle extends StatelessWidget {
  final String view;
  final ValueChanged<String> onChanged;

  const OrdersViewToggle({
    super.key,
    required this.view,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    Widget button(String value, IconData icon, String tooltip) {
      final on = view == value;
      return Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: () => onChanged(value),
          borderRadius: BorderRadius.circular(AppTheme.rSmall),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8),
            decoration: BoxDecoration(
              color: on ? AppTheme.accent.withValues(alpha: 0.1) : null,
              borderRadius: BorderRadius.circular(AppTheme.rSmall),
            ),
            child: Icon(
              icon,
              size: 16,
              color: on ? AppTheme.accent : AppTheme.muted,
            ),
          ),
        ),
      );
    }

    return Align(
      alignment: Alignment.centerRight,
      // Same 40px height as _SearchField so the two sit level in a row.
      child: SizedBox(
        height: 40,
        child: NeuCard(
          radius: AppTheme.rSmall,
          shadow: AppTheme.subtle,
          padding: const EdgeInsets.all(2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              button('sheet', Icons.table_rows_rounded, 'Spreadsheet view'),
              button('cards', Icons.view_agenda_rounded, 'Card view'),
            ],
          ),
        ),
      ),
    );
  }
}

/// History's own period picker — Today, This month, This year, or a custom
/// range, as always-visible chips, same as OrdersPanel.jsx's own
/// `order-history__filters` period row — not folded behind a funnel icon.
class _PeriodChipsRow extends StatelessWidget {
  final String period;
  final DateTime from;
  final DateTime to;
  final ValueChanged<String> onSelect;

  const _PeriodChipsRow({
    required this.period,
    required this.from,
    required this.to,
    required this.onSelect,
  });

  String get _customLabel =>
      from == to ? formatDate(from) : '${formatDate(from)} – ${formatDate(to)}';

  @override
  Widget build(BuildContext context) {
    Widget chip(String key, String label) {
      final on = period == key;
      return Padding(
        padding: const EdgeInsets.only(right: AppTheme.s8),
        child: InkWell(
          onTap: () => onSelect(key),
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.s12,
              vertical: 5,
            ),
            decoration: BoxDecoration(
              color: on
                  ? AppTheme.accent.withValues(alpha: 0.1)
                  : AppTheme.card,
              border: Border.all(color: on ? AppTheme.accent : AppTheme.border),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: on ? FontWeight.w700 : FontWeight.w400,
                color: on ? AppTheme.accent : AppTheme.text,
              ),
            ),
          ),
        ),
      );
    }

    final chips = [
      chip('today', 'Today'),
      chip('month', 'This month'),
      chip('year', 'This year'),
      chip('custom', period == 'custom' ? _customLabel : 'Custom'),
    ];
    // Desktop: wrap onto a second line when the window is narrow instead of
    // scrolling sideways.
    if (AppTheme.isDesktop(context)) {
      return Wrap(runSpacing: AppTheme.s8, children: chips);
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: chips),
    );
  }
}

// ── One ticket ──────────────────────────────────────────────────────────────

class _OrderCard extends ConsumerWidget {
  final FoodOrder order;
  final DateTime now;

  /// A live ticket carries its actions; a historical one is a record.
  final bool live;

  /// Whether this login may actually cook — gates the item ticks and the
  /// preparing/ready/deliver actions, same as OrdersPanel.jsx's `canCook`.
  /// A front-of-house role (orders.manage without orders.cook, e.g. OWNER or
  /// RECEPTION) only ever gets Accept and Cancel.
  final bool canCook;

  /// Whether this login may mark a delivered order ready to bill — same
  /// `orders.take` permission that gates placing a counter order.
  final bool canBillFood;

  /// Whether this login may carry a ready dish out to the guest — same
  /// `orders.take` permission that gates placing a counter order and
  /// marking an order ready to bill.
  final bool canDeliver;

  /// Whether this login may accept a PENDING (guest QR) order in this
  /// context — the Kitchen queue tab's own `canAccept`, or a captain's own
  /// `orders.take`; see the two call sites for which.
  final bool canAccept;

  /// Whether this login may physically hand food to a guest — false only
  /// for OWNER, same as OrdersPanel.jsx's `canHandOver()`.
  final bool canHandOver;

  /// Whether this login may issue the bill directly from here — same
  /// `canBillHere`/`canViewBill && canDeliver` OrdersPanel.jsx computes per
  /// screen. When true, a delivered order offers "Issue bill" (which opens
  /// the bill straight away) instead of merely "Ready to bill".
  final bool canIssueBill;

  /// Whether this login may open an already-issued bill from here — History
  /// only; the Kitchen queue never shows "View bill".
  final bool canViewBill;

  /// True only for the real Kitchen queue (Owner/Kitchen/Reception's own
  /// cooking pipeline) — the one place OrdersPanel.jsx's renderOrder never
  /// offers Edit or View bill at all. A captain's own "Kitchen" tab is not
  /// this: it is myOrdersMode's own live list, and OrdersPanel.jsx's
  /// renderCaptainCard (used there too) offers both regardless of whether
  /// the order is still open — same as this screen's own History tab.
  final bool isRealQueue;

  const _OrderCard({
    required this.order,
    required this.now,
    required this.live,
    this.canCook = false,
    this.canBillFood = false,
    this.canDeliver = false,
    this.canAccept = false,
    this.canHandOver = true,
    this.canIssueBill = false,
    this.canViewBill = false,
    this.isRealQueue = false,
  });

  /// Semantic stage colour. Red is reserved for "overdue" and "Cancel" so a
  /// genuinely late ticket is the only thing on the screen that shouts.
  static Color _statusColourOf(FoodOrder order) {
    if (order.billed || order.onRoomBill) return AppTheme.vacant;
    switch (order.status) {
      case 'PENDING':
        return AppTheme.checkout;
      case 'PREPARING':
        return AppTheme.checkedIn;
      case 'READY':
        return AppTheme.accent;
      case 'DELIVERED':
        return AppTheme.stayed;
      case 'CANCELLED':
        return AppTheme.muted;
      default: // QUEUED — accepted, not started
        return AppTheme.warningInk;
    }
  }

  /// A glyph for the status pill — status is never carried by colour alone.
  static IconData _statusIcon(FoodOrder order) {
    if (order.billed || order.onRoomBill) return Icons.receipt_rounded;
    if (order.readyToBill) return Icons.point_of_sale_rounded;
    switch (order.status) {
      case 'PENDING':
        return Icons.notifications_active_rounded;
      case 'PREPARING':
        return Icons.soup_kitchen_rounded;
      case 'READY':
        return Icons.check_circle_rounded;
      case 'DELIVERED':
        return Icons.room_service_rounded;
      case 'CANCELLED':
        return Icons.cancel_rounded;
      default:
        return Icons.hourglass_top_rounded;
    }
  }

  static String _statusText(FoodOrder order) => order.billed
      ? 'Billed'
      : order.onRoomBill
      ? 'On room bill'
      : order.readyToBill
      ? 'Ready to bill'
      : order.statusLabel;

  /// Late only while the kitchen/floor still owes the guest something — a
  /// delivered, billed or cancelled ticket lingering in the queue isn't late.
  static bool _isOverdue(FoodOrder order, Duration? waited) =>
      waited != null &&
      waited.inMinutes >= 20 &&
      !order.billed &&
      !order.onRoomBill &&
      order.status != 'DELIVERED' &&
      order.status != 'CANCELLED';

  /// A small glyph for where the ticket is from — same vocabulary
  /// [_OrdersSheetState._whereCell] reads off `order.source`.
  static IconData _sourceIcon(FoodOrder order) {
    switch (order.source) {
      case 'ROOM':
        return Icons.hotel_rounded;
      case 'TABLE':
        return Icons.table_restaurant_rounded;
      default:
        return Icons.storefront_rounded;
    }
  }

  /// A colour to match [_sourceIcon] — room stays, table service and counter
  /// walk-ins each get their own tint so the badge reads at a glance instead
  /// of every ticket showing the same neutral circle.
  static Color _sourceColour(FoodOrder order) {
    switch (order.source) {
      case 'ROOM':
        return AppTheme.checkedIn;
      case 'TABLE':
        return AppTheme.sidebarBrand;
      default:
        return AppTheme.checkout;
    }
  }

  /// The ticket's dishes, grouped by menu section when it spans more than
  /// one — collapsed behind its own summary (name, count, how many are
  /// ready) same as OrdersPanel.jsx's own renderSections, so a long ticket
  /// reads by course instead of one flat list. A single-section order (most
  /// of them) renders flat, same as the web does when there's nothing to
  /// group.
  List<Widget> _itemRows() {
    final sorted = [...order.items]
      ..sort((a, b) => a.categorySort.compareTo(b.categorySort));
    final groups = <String, List<FoodOrderItem>>{};
    for (final item in sorted) {
      final name = (item.category ?? '').isNotEmpty ? item.category! : 'Other';
      (groups[name] ??= []).add(item);
    }
    if (groups.length <= 1) {
      return [
        for (final item in order.items)
          _ItemLine(
            order: order,
            item: item,
            live: live,
            canCook: canCook,
            canDeliver: canDeliver,
          ),
      ];
    }
    return [
      for (final entry in groups.entries)
        _ItemSection(
          name: entry.key,
          items: entry.value,
          order: order,
          live: live,
          canCook: canCook,
          canDeliver: canDeliver,
        ),
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waited = order.waitingFor(now);
    final overdue = _isOverdue(order, waited);
    final itemCount = order.items.fold<int>(0, (n, i) => n + i.quantity);
    final acts = _orderActs(
      context,
      ref,
      order,
      canCook: canCook,
      canBillFood: canBillFood,
      canDeliver: canDeliver,
      canAccept: canAccept,
      canHandOver: canHandOver,
      canIssueBill: canIssueBill,
      canViewBill: canViewBill,
      isRealQueue: isRealQueue,
    );
    final radius = BorderRadius.circular(AppTheme.rMedium + 2);
    final handled = (order.handledBy ?? '').isNotEmpty
        ? '${order.guestOrder ? 'Accepted' : 'Taken'} by ${order.handledBy}'
        : null;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: radius,
        border: Border.all(
          color: overdue
              ? AppTheme.danger.withValues(alpha: 0.45)
              : AppTheme.border,
          width: overdue ? 1.4 : 1,
        ),
        boxShadow: AppTheme.subtle,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Container(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header: where it's for, who it's for, and its stage.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SourceBadge(order: order, size: 38),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '#${order.orderNumber}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.muted,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                order.target,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.heading,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        if (order.customerLabel != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            order.customerLabel!,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.text,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        if (handled != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            handled,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.muted,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  _StatusChip(order: order),
                ],
              ),

              if (live && waited != null) ...[
                const SizedBox(height: AppTheme.s8),
                _WaitingPill(order: order, waited: waited),
              ],

              const SizedBox(height: AppTheme.s12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.s12,
                  vertical: AppTheme.s4,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.bg,
                  borderRadius: BorderRadius.circular(AppTheme.rMedium),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, child) in _itemRows().indexed) ...[
                      if (i > 0)
                        Divider(
                          height: AppTheme.s8,
                          thickness: 1,
                          color: AppTheme.border.withValues(alpha: 0.9),
                        ),
                      child,
                    ],
                  ],
                ),
              ),

              if ((order.note ?? '').isNotEmpty) ...[
                const SizedBox(height: AppTheme.s8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.sticky_note_2_rounded,
                      size: 14,
                      color: AppTheme.muted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        order.note!,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.text,
                          fontStyle: FontStyle.italic,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: AppTheme.s12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '$itemCount item${itemCount == 1 ? '' : 's'}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.muted,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    formatPrice(order.subtotal),
                    style: const TextStyle(
                      color: AppTheme.heading,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                ],
              ),

              if (order.status == 'CANCELLED' &&
                  (order.cancelReason ?? '').isNotEmpty) ...[
                const SizedBox(height: AppTheme.s8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.s8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.danger.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(AppTheme.rSmall),
                  ),
                  child: Text(
                    'Cancelled: ${order.cancelReason}',
                    style: TextStyle(
                      fontSize: 13,
                      color: _ink(AppTheme.danger),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],

              if (acts.isNotEmpty) ...[
                const SizedBox(height: AppTheme.s12),
                _RowActions(acts: acts, phone: true),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _elapsed(Duration d) {
    if (d.inMinutes < 1) return 'less than a minute';
    if (d.inMinutes < 60) return '${d.inMinutes}m';
    if (d.inHours >= 24) return '${d.inDays}d ${d.inHours % 24}h';
    final hours = d.inHours;
    final minutes = d.inMinutes % 60;
    return minutes == 0 ? '${hours}h' : '${hours}h ${minutes}m';
  }
}

/// One menu section's dishes on a ticket that spans more than one — folded
/// shut behind its own name, count and ready tally, same as
/// OrdersPanel.jsx's `<details>`/`<summary>` renderSections. Starts
/// collapsed; tapping the summary opens it to the dishes underneath.
class _ItemSection extends StatefulWidget {
  final String name;
  final List<FoodOrderItem> items;
  final FoodOrder order;
  final bool live;
  final bool canCook;
  final bool canDeliver;

  const _ItemSection({
    required this.name,
    required this.items,
    required this.order,
    required this.live,
    required this.canCook,
    required this.canDeliver,
  });

  @override
  State<_ItemSection> createState() => _ItemSectionState();
}

class _ItemSectionState extends State<_ItemSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final total = widget.items.fold<int>(0, (n, i) => n + i.quantity);
    final ready = widget.items
        .where((i) => i.isReady)
        .fold<int>(0, (n, i) => n + i.quantity);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppTheme.s4),
            child: Row(
              children: [
                Icon(
                  _open
                      ? Icons.keyboard_arrow_down_rounded
                      : Icons.keyboard_arrow_right_rounded,
                  size: 16,
                  color: AppTheme.muted,
                ),
                Expanded(
                  child: Text(
                    '${widget.name} · $total',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.text,
                    ),
                  ),
                ),
                if (ready > 0)
                  Text(
                    ready == total
                        ? 'All $total ready'
                        : '$ready of $total ready',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.accent,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(left: AppTheme.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in widget.items)
                  _ItemLine(
                    order: widget.order,
                    item: item,
                    live: widget.live,
                    canCook: widget.canCook,
                    canDeliver: widget.canDeliver,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// One dish on the ticket, with the kitchen's tick and the captain's own
/// "Deliver" — a dish leaves the kitchen's hands and the captain's in two
/// separate steps, same as OrdersPanel.jsx's ready tick and `deliverItem`.
class _ItemLine extends ConsumerWidget {
  final FoodOrder order;
  final FoodOrderItem item;
  final bool live;
  final bool canCook;
  final bool canDeliver;

  const _ItemLine({
    required this.order,
    required this.item,
    required this.live,
    this.canCook = false,
    this.canDeliver = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final done = item.isReady;
    final delivered = item.isDelivered;
    // The tick appears only while the order is being cooked, and only for a
    // login that may actually cook — same as OrdersPanel.jsx's `tickable`.
    // Outside that, the line is a plain record, same as a historical order.
    final tickable = live && order.status == 'PREPARING' && canCook;

    // Carried out to the guest once the kitchen has ticked it ready and
    // nobody has delivered it yet — same as OrdersPanel.jsx showing a
    // "Deliver" button on every ready, undelivered line.
    final deliverable = live && canDeliver && done && !delivered;

    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTheme.s4 - 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (tickable)
            Padding(
              padding: const EdgeInsets.only(right: AppTheme.s4),
              child: Icon(
                done
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 15,
                color: done ? AppTheme.accent : AppTheme.muted,
              ),
            ),
          Container(
            margin: const EdgeInsets.only(right: AppTheme.s8),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: delivered
                  ? AppTheme.muted.withValues(alpha: 0.1)
                  : AppTheme.accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '${item.quantity}×',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: delivered ? AppTheme.muted : AppTheme.accent,
              ),
            ),
          ),
          Expanded(
            child: Text(
              item.name,
              style: TextStyle(
                fontSize: 13,
                color: delivered ? AppTheme.muted : AppTheme.text,
                decoration: delivered ? TextDecoration.lineThrough : null,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (deliverable)
            Padding(
              padding: const EdgeInsets.only(left: AppTheme.s8),
              child: GestureDetector(
                onTap: () => ref
                    .read(ordersViewModelProvider.notifier)
                    .deliverItem(order.id, item.id),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'Deliver',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(left: AppTheme.s8),
              child: Text(
                formatPrice(item.lineTotal),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: AppTheme.heading,
                ),
              ),
            ),
        ],
      ),
    );

    if (!tickable) return row;

    // Tappable both ways: a cook on a wall tablet mis-taps, and the server
    // takes a boolean precisely so the tick can be taken back.
    return GestureDetector(
      onTap: () => ref
          .read(ordersViewModelProvider.notifier)
          .setItemReady(order.id, item.id, !done),
      child: row,
    );
  }
}

// ── Shared building blocks (card + table) ────────────────────────────────────

/// A darker shade of a status colour, for text on its own light tint — the
/// raw hues are too pale to hold 4.5:1 as 11-12px labels.
Color _ink(Color c) => Color.lerp(c, Colors.black, 0.3)!;

/// Where the ticket is for — room, table or counter — as a tinted tile.
class _SourceBadge extends StatelessWidget {
  final FoodOrder order;
  final double size;

  const _SourceBadge({required this.order, this.size = 34});

  @override
  Widget build(BuildContext context) {
    final c = _OrderCard._sourceColour(order);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        _OrderCard._sourceIcon(order),
        size: size * 0.5,
        color: _ink(c),
      ),
    );
  }
}

/// Stage pill: glyph + label (never colour alone).
class _StatusChip extends StatelessWidget {
  final FoodOrder order;

  const _StatusChip({required this.order});

  @override
  Widget build(BuildContext context) {
    final c = _OrderCard._statusColourOf(order);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_OrderCard._statusIcon(order), size: 13, color: _ink(c)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              _OrderCard._statusText(order),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _ink(c),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How long the ticket has waited — neutral until it is genuinely late, then
/// red with a warning glyph.
class _WaitingPill extends StatelessWidget {
  final FoodOrder order;
  final Duration waited;

  /// In the table the column header already says "Waiting", so the pill is
  /// just the duration.
  final bool compact;

  const _WaitingPill({
    required this.order,
    required this.waited,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final overdue = _OrderCard._isOverdue(order, waited);
    final c = overdue ? AppTheme.danger : AppTheme.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: overdue ? 0.1 : 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            overdue ? Icons.warning_amber_rounded : Icons.schedule_rounded,
            size: 14,
            color: _ink(c),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              waited.inMinutes < 1
                  ? 'Just now'
                  : compact
                  ? _OrderCard._elapsed(waited)
                  : 'Waiting ${_OrderCard._elapsed(waited)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: overdue ? FontWeight.w700 : FontWeight.w600,
                color: _ink(c),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Actions: one primary, one side action, the rest in a ⋮ menu ──────────────

enum _ActKind { primary, secondary, danger }

class _OrderAct {
  final String label;
  final _ActKind kind;
  final IconData icon;
  final VoidCallback onTap;

  const _OrderAct(this.label, this.kind, this.icon, this.onTap);
}

IconData _statusActionIcon(String status) => switch (status) {
  'QUEUED' => Icons.check_rounded,
  'PREPARING' => Icons.local_fire_department_rounded,
  'READY' => Icons.done_all_rounded,
  'DELIVERED' => Icons.room_service_rounded,
  'CANCELLED' => Icons.close_rounded,
  _ => Icons.arrow_forward_rounded,
};

/// Every action this login may take on [order], in priority order — the one
/// permission split the card and the spreadsheet row now share: next-status
/// buttons (Accept / Start cooking / Ready / Delivered), Issue bill, Edit,
/// View bill, Add to room, Reprint KOT, and Cancel last.
List<_OrderAct> _orderActs(
  BuildContext context,
  WidgetRef ref,
  FoodOrder order, {
  required bool canCook,
  required bool canBillFood,
  required bool canDeliver,
  required bool canAccept,
  required bool canHandOver,
  required bool canIssueBill,
  required bool canViewBill,
  required bool isRealQueue,
}) {
  final statuses = order.nextStatuses.where((s) {
    switch (s) {
      case 'QUEUED':
        return canAccept;
      case 'CANCELLED':
        return canDeliver && order.items.any((i) => !i.isReady);
      case 'DELIVERED':
        return canDeliver && canHandOver;
      default:
        return canCook;
    }
  }).toList();

  final acts = <_OrderAct>[
    for (final s in statuses)
      if (s != 'CANCELLED')
        _OrderAct(
          kOrderActionLabels[s] ?? s,
          _ActKind.primary,
          _statusActionIcon(s),
          () => _advanceOrderStatus(context, ref, order, s),
        ),
  ];

  // No source/bookingId gate: a room order can still get its own standalone
  // food bill instead of going on the room.
  if (canIssueBill && order.isDeliveredUnbilled) {
    acts.add(
      _OrderAct(
        'Issue bill',
        _ActKind.primary,
        Icons.receipt_long_rounded,
        () => _issueBillForOrder(context, ref, order),
      ),
    );
  }

  if (canDeliver && order.isEditable) {
    acts.add(
      _OrderAct(
        'Edit order',
        _ActKind.secondary,
        Icons.edit_outlined,
        () => _openEditOrder(context, order),
      ),
    );
  }

  // Never on the real Kitchen queue (same as OrdersPanel.jsx's renderOrder).
  if (!isRealQueue && canViewBill && order.invoiceId != null) {
    acts.add(
      _OrderAct(
        'View bill',
        _ActKind.secondary,
        Icons.receipt_rounded,
        () => _viewOrderBill(context, ref, order.invoiceId!),
      ),
    );
  }

  if ((canIssueBill || canBillFood) &&
      order.isDeliveredUnbilled &&
      (order.source != 'ROOM' || order.bookingId != null) &&
      (ref.watch(authViewModelProvider).me?.lodge.hasRooms ?? false)) {
    acts.add(
      _OrderAct(
        'Add to room',
        _ActKind.secondary,
        Icons.hotel_rounded,
        () => _addOrderToRoom(context, ref, order),
      ),
    );
  }

  if (canBillFood && order.status != 'CANCELLED') {
    acts.add(
      _OrderAct('Reprint KOT', _ActKind.secondary, Icons.print_outlined, () async {
        final messenger = ScaffoldMessenger.of(context);
        final r = await runThermalPrint(
          context,
          ref,
          ReceiptDocs.kot(
            lodgeName: ref.read(authViewModelProvider).me?.lodge.name ?? '',
            where: order.target,
            orderNo: order.orderNumber,
            guest: order.guestName,
            note: order.note,
            time: order.placedAt,
            title: 'KOT (REPRINT)',
            items: [
              for (final i in order.items) (name: i.name, qty: i.quantity),
            ],
          ),
        );
        if (r != null) messenger.showSnackBar(SnackBar(content: Text(r)));
      }),
    );
  }

  if (statuses.contains('CANCELLED')) {
    acts.add(
      _OrderAct(
        'Cancel order',
        _ActKind.danger,
        Icons.cancel_outlined,
        () => _advanceOrderStatus(context, ref, order, 'CANCELLED'),
      ),
    );
  }
  return acts;
}

/// Lays [acts] out as: a filled primary button, one outlined side button, and
/// a ⋮ menu for whatever is left (Cancel always lives there, never loud).
/// [phone] gives full-width, 44px-tall touch targets; otherwise a compact
/// inline group for a table row.
class _RowActions extends StatelessWidget {
  final List<_OrderAct> acts;
  final bool phone;

  const _RowActions({required this.acts, this.phone = false});

  @override
  Widget build(BuildContext context) {
    _OrderAct? main;
    for (final a in acts) {
      if (main == null && a.kind == _ActKind.primary) main = a;
    }
    final h = phone ? 44.0 : 32.0;
    if (!phone) {
      // Table row: every action is a small icon-only button (label on
      // hover) — no ⋮ menu to hunt through.
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final a in acts)
            _ActBtn(
              act: a,
              filled: a == main,
              danger: a.kind == _ActKind.danger,
              height: h,
              iconOnly: true,
            ),
        ],
      );
    }

    // Phone: no hidden menu — every action is a visible 44px button, in
    // rows: [next step / Issue bill + Add to room], [Edit order + Cancel
    // order], then anything else (View bill, Reprint KOT). Buttons in a row
    // share the width evenly; a lone one spans it.
    bool billRow(_OrderAct a) =>
        a.kind == _ActKind.primary || a.label == 'Add to room';
    bool editRow(_OrderAct a) =>
        a.label == 'Edit order' || a.kind == _ActKind.danger;
    final groups = [
      acts.where(billRow).toList(),
      acts.where((a) => !billRow(a) && editRow(a)).toList(),
      acts.where((a) => !billRow(a) && !editRow(a)).toList(),
    ];
    final lines = <List<_OrderAct>>[
      for (final g in groups)
        for (var i = 0; i < g.length; i += 2)
          g.sublist(i, i + 2 > g.length ? g.length : i + 2),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < lines.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : AppTheme.s8),
            child: Row(
              children: [
                for (var j = 0; j < lines[i].length; j++) ...[
                  if (j > 0) const SizedBox(width: AppTheme.s8),
                  Expanded(
                    child: _ActBtn(
                      act: lines[i][j],
                      filled: lines[i][j].kind == _ActKind.primary,
                      danger: lines[i][j].kind == _ActKind.danger,
                      height: h,
                      expand: true,
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _ActBtn extends StatelessWidget {
  final _OrderAct act;
  final bool filled;
  final double height;
  final bool expand;
  final bool danger;
  final bool iconOnly;

  const _ActBtn({
    required this.act,
    required this.filled,
    required this.height,
    this.expand = false,
    this.danger = false,
    this.iconOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    final tone = danger ? _ink(AppTheme.danger) : AppTheme.accent;
    final fg = filled ? Colors.white : tone;
    const r = BorderRadius.all(Radius.circular(AppTheme.rSmall));
    final btn = Material(
      color: filled ? AppTheme.accent : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: r,
        side: filled
            ? BorderSide.none
            : BorderSide(color: tone.withValues(alpha: danger ? 0.55 : 0.45)),
      ),
      child: InkWell(
        onTap: act.onTap,
        borderRadius: r,
        child: SizedBox(
          height: height,
          width: iconOnly ? height : null,
          child: iconOnly
              ? Center(child: Icon(act.icon, size: 16, color: fg))
              : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(act.icon, size: 16, color: fg),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    act.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: height > 40 ? 14 : 12.5,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return iconOnly ? Tooltip(message: act.label, child: btn) : btn;
  }
}

// ── The spreadsheet ──────────────────────────────────────────────────────────

/// One ticket per row: Order (where + who took it), Customer, Dishes with
/// per-course progress, Status, Waiting, Total, and a compact action group.
/// History swaps Waiting for Placed and adds Took.
class _OrdersSheet extends ConsumerStatefulWidget {
  final List<FoodOrder> orders;
  final DateTime now;

  /// A live ticket shows how long it has been waiting; a settled one shows
  /// when it was placed instead.
  final bool live;

  final bool canCook;
  final bool canBillFood;
  final bool canDeliver;
  final bool canAccept;
  final bool canHandOver;
  final bool canIssueBill;

  /// History only — the Kitchen queue never offers "View bill".
  final bool canViewBill;

  /// True only for the real Kitchen queue — see `_OrderCard.isRealQueue`.
  final bool isRealQueue;

  const _OrdersSheet({
    required this.orders,
    required this.now,
    required this.live,
    this.canCook = false,
    this.canBillFood = false,
    this.canDeliver = false,
    this.canAccept = false,
    this.canHandOver = true,
    this.canIssueBill = false,
    this.canViewBill = false,
    this.isRealQueue = false,
  });

  @override
  ConsumerState<_OrdersSheet> createState() => _OrdersSheetState();
}

class _OrdersSheetState extends ConsumerState<_OrdersSheet> {
  /// Tickets whose dishes are open, by order id.
  final Set<int> _open = {};

  // Order, Customer, Dishes, Status, Waiting, Total, Actions.
  static const _liveWidths = [226.0, 136.0, 210.0, 150.0, 116.0, 92.0, 250.0];
  // Order, Placed, Customer, Dishes, Status, Total, Took, Actions.
  static const _historyWidths = [
    226.0,
    80.0,
    136.0,
    210.0,
    150.0,
    92.0,
    80.0,
    250.0,
  ];

  /// "Total" sits at the same index in both layouts.
  static const _totalIndex = 5;

  /// The status-coloured strip down the left of every data row.
  static const double _railWidth = 4;

  List<double> get _widths => widget.live ? _liveWidths : _historyWidths;
  double get _totalWidth => _widths.reduce((a, b) => a + b) + _railWidth;

  @override
  Widget build(BuildContext context) {
    Widget head(String label) => Text(
      label.toUpperCase(),
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
        color: AppTheme.sidebarBrandInk,
      ),
    );

    final headerCells = widget.live
        ? [
            head('Order'),
            head('Customer'),
            head('Dishes'),
            head('Status'),
            head('Waiting'),
            head('Total'),
            head('Actions'),
          ]
        : [
            head('Order'),
            head('Placed'),
            head('Customer'),
            head('Dishes'),
            head('Status'),
            head('Total'),
            head('Took'),
            head('Actions'),
          ];

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium + 2),
        border: Border.all(color: AppTheme.border),
        boxShadow: AppTheme.subtle,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.rMedium + 2),
        child: HScrollTable(
          rowsScrollbar: true,
          child: TableSheet(
            width: _totalWidth,
            child: StickyHeaderTable(
              header: _SheetRow(
                header: true,
                widths: _widths,
                rail: _railWidth,
                totalIndex: _totalIndex,
                cells: headerCells,
              ),
              rows: [
                for (final order in widget.orders) ...[
                  _SheetRow(
                    widths: _widths,
                    rail: _railWidth,
                    totalIndex: _totalIndex,
                    cells: _rowCells(context, order),
                  ),
                  if (_open.contains(order.id)) _dishesExpanded(order),
                ],
                _sheetFooter(),
                const SizedBox(height: 80), // lets the last row scroll clear of the FAB
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "N orders", and what they add up to.
  Widget _sheetFooter() {
    final total = widget.orders.fold<num>(0, (sum, o) => sum + o.subtotal);
    final labelWidth = _widths
        .sublist(0, _totalIndex)
        .reduce((a, b) => a + b);
    final amountWidth = _widths[_totalIndex];
    final trailingWidth = _widths
        .sublist(_totalIndex + 1)
        .fold<double>(0, (a, b) => a + b);

    Widget pad(Widget child, {Alignment a = Alignment.centerLeft}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Align(alignment: a, child: child),
    );

    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.sidebarBrandWash,
        border: Border(top: BorderSide(color: AppTheme.sidebarBrandWashEdge)),
      ),
      child: Row(
        children: [
          const SizedBox(width: _railWidth),
          TableCol(
            width: labelWidth,
            child: pad(
              Text(
                '${widget.orders.length} order'
                '${widget.orders.length == 1 ? '' : 's'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          TableCol(
            width: amountWidth,
            child: pad(
              Text(
                formatPrice(total),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.heading,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              a: Alignment.centerRight,
            ),
          ),
          TableCol(width: trailingWidth),
        ],
      ),
    );
  }

  /// Dishes grouped by menu section, in menu order.
  static List<MapEntry<String, List<FoodOrderItem>>> _groups(FoodOrder order) {
    final sorted = [...order.items]
      ..sort((a, b) => a.categorySort.compareTo(b.categorySort));
    final groups = <String, List<FoodOrderItem>>{};
    for (final item in sorted) {
      final name = (item.category ?? '').isNotEmpty ? item.category! : 'Other';
      (groups[name] ??= []).add(item);
    }
    return groups.entries.toList();
  }

  /// Order: where it's for, its number, and who is working it.
  Widget _orderCell(FoodOrder order) {
    final place = order.source == 'ROOM'
        ? 'Room'
        : order.source == 'TABLE'
        ? 'Table'
        : 'Counter';
    final guest = order.guestOrder;
    final tagColour = guest ? AppTheme.accent : AppTheme.muted;
    return Row(
      children: [
        _SourceBadge(order: order, size: 34),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    '#${order.orderNumber}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.muted,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      order.target,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.heading,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: tagColour.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      guest ? '$place QR' : 'Staff',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _ink(tagColour),
                      ),
                    ),
                  ),
                  if ((order.handledBy ?? '').isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        order.handledBy!,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.muted,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _customerCell(FoodOrder order) {
    final name = order.guestName ?? '';
    final phone = order.guestPhone ?? '';
    if (name.isEmpty && phone.isEmpty) {
      return const Text(
        '—',
        style: TextStyle(fontSize: 13, color: AppTheme.muted),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name.isNotEmpty ? name : '—',
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppTheme.heading,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        if (phone.isNotEmpty)
          Text(
            phone,
            style: const TextStyle(fontSize: 12, color: AppTheme.muted),
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }

  /// Dishes: one line per course with a ready/total tally and a thin progress
  /// bar. The whole cell toggles [_dishesExpanded].
  Widget _dishesCell(FoodOrder order) {
    final isOpen = _open.contains(order.id);
    final groups = _groups(order);
    const maxShown = 3;
    return InkWell(
      borderRadius: BorderRadius.circular(AppTheme.rSmall),
      onTap: () => setState(() {
        if (!_open.remove(order.id)) _open.add(order.id);
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                isOpen
                    ? Icons.keyboard_arrow_down_rounded
                    : Icons.keyboard_arrow_right_rounded,
                size: 18,
                color: AppTheme.muted,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final g in groups.take(maxShown))
                    _courseLine(g.key, g.value),
                  if (groups.length > maxShown)
                    Text(
                      '+${groups.length - maxShown} more',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.muted,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _courseLine(String name, List<FoodOrderItem> items) {
    final ready = items.where((i) => i.isReady).length;
    final done = ready == items.length;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.heading,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$ready/${items.length}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: done ? _ink(AppTheme.vacant) : AppTheme.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 6),
          Container(
            width: 30,
            height: 4,
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: AppTheme.border,
              borderRadius: BorderRadius.circular(2),
            ),
            child: FractionallySizedBox(
              widthFactor: items.isEmpty ? 0 : ready / items.length,
              child: Container(
                decoration: BoxDecoration(
                  color: done ? AppTheme.vacant : AppTheme.accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Every dish by name — opens under a ticket when its Dishes cell is tapped:
  /// each course's dishes as pills, tinted once the kitchen has ticked them.
  Widget _dishesExpanded(FoodOrder order) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      padding: const EdgeInsets.fromLTRB(_railWidth + 58, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final g in _groups(order))
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    g.key.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                      color: AppTheme.sidebarBrandInk,
                    ),
                  ),
                  for (final item in g.value)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: item.isReady
                            ? AppTheme.accent.withValues(alpha: 0.12)
                            : AppTheme.card,
                        border: item.isReady
                            ? null
                            : Border.all(color: AppTheme.border2),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (item.isReady) ...[
                            const Icon(
                              Icons.check_rounded,
                              size: 13,
                              color: AppTheme.accent,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Text(
                            '${item.quantity}× ${item.name}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: item.isReady
                                  ? AppTheme.accent
                                  : AppTheme.heading,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          if (order.note != null && order.note!.isNotEmpty)
            Text(
              '"${order.note}"',
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.text,
                fontStyle: FontStyle.italic,
              ),
            ),
        ],
      ),
    );
  }

  Widget _statusCell(FoodOrder order) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _StatusChip(order: order),
        if ((order.invoiceNumber ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 3, left: 2),
            child: Text(
              'Bill ${order.invoiceNumber}',
              style: const TextStyle(fontSize: 12, color: AppTheme.muted),
            ),
          ),
      ],
    );
  }

  List<Widget> _rowCells(BuildContext context, FoodOrder order) {
    final totalCell = Text(
      formatPrice(order.subtotal),
      textAlign: TextAlign.right,
      style: const TextStyle(
        fontWeight: FontWeight.w700,
        fontSize: 14,
        color: AppTheme.heading,
      ),
    );
    final actionsCell = _RowActions(
      acts: _orderActs(
        context,
        ref,
        order,
        canCook: widget.canCook,
        canBillFood: widget.canBillFood,
        canDeliver: widget.canDeliver,
        canAccept: widget.canAccept,
        canHandOver: widget.canHandOver,
        canIssueBill: widget.canIssueBill,
        canViewBill: widget.canViewBill,
        isRealQueue: widget.isRealQueue,
      ),
    );

    if (widget.live) {
      final waited = order.waitingFor(widget.now);
      return [
        _orderCell(order),
        _customerCell(order),
        _dishesCell(order),
        _statusCell(order),
        waited == null
            ? const Text('—', style: TextStyle(color: AppTheme.muted))
            : _WaitingPill(order: order, waited: waited, compact: true),
        totalCell,
        actionsCell,
      ];
    }

    final took = order.took;
    return [
      _orderCell(order),
      Text(
        formatTimeOfDay(order.placedAt),
        style: const TextStyle(fontSize: 13, color: AppTheme.text),
      ),
      _customerCell(order),
      _dishesCell(order),
      _statusCell(order),
      totalCell,
      Text(
        took == null ? '—' : _OrderCard._elapsed(took),
        style: const TextStyle(fontSize: 13, color: AppTheme.muted),
      ),
      actionsCell,
    ];
  }
}

/// One header or data row of the sheet: a status rail, fixed-width cells
/// centred vertically, a hairline underneath, and a soft hover wash.
class _SheetRow extends StatefulWidget {
  final List<Widget> cells;
  final List<double> widths;
  final double rail;
  final int totalIndex;
  final bool header;

  const _SheetRow({
    required this.cells,
    required this.widths,
    required this.rail,
    required this.totalIndex,
    this.header = false,
  });

  @override
  State<_SheetRow> createState() => _SheetRowState();
}

class _SheetRowState extends State<_SheetRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final header = widget.header;
    return MouseRegion(
      onEnter: header ? null : (_) => setState(() => _hover = true),
      onExit: header ? null : (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: header
              ? AppTheme.sidebarBrandWash
              : _hover
              ? AppTheme.sidebarBrandWash.withValues(alpha: 0.55)
              : AppTheme.card,
          border: Border(
            bottom: BorderSide(
              color: header ? AppTheme.sidebarBrandWashEdge : AppTheme.border,
              width: header ? 1.4 : 1,
            ),
          ),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: header ? 0 : 64),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: widget.rail),
                for (var i = 0; i < widget.cells.length; i++)
                  TableCol(
                    width: widget.widths[i],
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: header ? 11 : 9,
                      ),
                      child: Align(
                        alignment: i == widget.totalIndex
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: widget.cells[i],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Issue the bill for [order] straight away — same flow as OrdersPanel.jsx's
/// own `issueBill`: marks it ready-to-bill first if nothing has yet (a
/// captain may already have queued it), then opens the bill for that order's
/// own table/room/counter tab. Used by both the card and the spreadsheet row,
/// from the Kitchen queue and from History alike.
Future<void> _issueBillForOrder(
  BuildContext context,
  WidgetRef ref,
  FoodOrder order,
) async {
  final ordersVm = ref.read(ordersViewModelProvider.notifier);
  if (!order.readyToBill) {
    final ok = await ordersVm.markReadyToBill(order.id);
    if (!context.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ref.read(ordersViewModelProvider).error ??
                'Could not open the bill.',
          ),
          backgroundColor: AppTheme.heading,
        ),
      );
      return;
    }
  }

  await ref
      .read(billingViewModelProvider.notifier)
      .openFood(
        FoodTab(
          tab: order.billingTabKey,
          tableLabel: order.source == 'ROOM'
              ? 'Room ${order.roomNumber ?? ''}'
              : order.tableLabel,
          guestName: order.guestName,
          subtotal: order.subtotal,
        ),
      );
  if (!context.mounted) return;
  await Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const IssueFoodBillScreen()));
  if (!context.mounted) return;
  await ordersVm.loadQueue();
  await ordersVm.loadHistory();
}

/// A guest staying in the property asks for a table or takeaway to go on
/// their room bill instead of being paid for here — same flow as
/// OrdersPanel.jsx's own `AddToRoomDialog`: picks the checked-in guest,
/// marks the order ready to bill if it is not yet, and moves it onto that
/// stay's bill.
Future<void> _addOrderToRoom(
  BuildContext context,
  WidgetRef ref,
  FoodOrder order,
) async {
  final added = await showDialog<bool>(
    context: context,
    builder: (_) => _AddToRoomDialog(order: order),
  );
  if (added != true || !context.mounted) return;
  final ordersVm = ref.read(ordersViewModelProvider.notifier);
  await ordersVm.loadQueue();
  await ordersVm.loadHistory();
}

class _AddToRoomDialog extends ConsumerStatefulWidget {
  final FoodOrder order;

  const _AddToRoomDialog({required this.order});

  @override
  ConsumerState<_AddToRoomDialog> createState() => _AddToRoomDialogState();
}

class _AddToRoomDialogState extends ConsumerState<_AddToRoomDialog> {
  List<InHouseGuest>? _guests;
  int? _bookingId;
  bool _busy = false;
  String? _error;
  final _discount = TextEditingController();

  @override
  void dispose() {
    _discount.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    ref
        .read(billingUsecaseProvider)
        .inHouseGuests()
        .then((guests) {
          if (!mounted) return;
          setState(() => _guests = guests);
        })
        .catchError((_) {
          if (!mounted) return;
          setState(() {
            _guests = const [];
            _error = 'Could not load the guests who are staying.';
          });
        });
  }

  Future<void> _confirm() async {
    if (_bookingId == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final order = widget.order;
    final ordersVm = ref.read(ordersViewModelProvider.notifier);
    try {
      if (!order.readyToBill) {
        final ok = await ordersVm.markReadyToBill(order.id);
        if (!ok) {
          throw ref.read(ordersViewModelProvider).error ??
              'Could not add this to the room bill.';
        }
      }
      await ref
          .read(billingUsecaseProvider)
          .addFoodTabToRoom(
            order.billingTabKey,
            _bookingId!,
            discountAmount: num.tryParse(_discount.text.trim()) ?? 0,
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not add this to the room bill.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final label = order.source == 'TABLE'
        ? (order.tableLabel ?? 'Table')
        : 'Takeaway #${order.orderNumber}';

    return AlertDialog(
      backgroundColor: AppTheme.bg,
      title: const Text(
        'Add to room bill',
        style: TextStyle(color: AppTheme.heading),
      ),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$label · ${formatPrice(order.subtotal)}',
              style: const TextStyle(color: AppTheme.muted, fontSize: 13),
            ),
            const SizedBox(height: AppTheme.s12),
            if (_error != null) ...[
              Text(_error!, style: const TextStyle(color: AppTheme.danger)),
              const SizedBox(height: AppTheme.s8),
            ],
            if (_guests == null)
              const Text(
                'Loading guests…',
                style: TextStyle(color: AppTheme.muted),
              )
            else if (_guests!.isEmpty)
              const Text(
                'Nobody is checked in right now.',
                style: TextStyle(color: AppTheme.muted),
              )
            else
              DropdownButtonFormField<int>(
                value: _bookingId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Guest'),
                items: [
                  for (final g in _guests!)
                    DropdownMenuItem(
                      value: g.bookingId,
                      child: Text(
                        'Room ${g.roomNumber ?? ''} · ${g.guestName ?? ''}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _busy ? null : (v) => setState(() => _bookingId = v),
              ),
            const SizedBox(height: AppTheme.s12),
            // Shown under Restaurant on the room bill.
            TextField(
              controller: _discount,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Discount (optional)',
                prefixText: '₹ ',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy || _bookingId == null ? null : _confirm,
          child: Text(_busy ? 'Adding…' : 'Add to room bill'),
        ),
      ],
    );
  }
}

/// Opens the bill already issued for [invoiceId] — History's own "View
/// bill", fetched fresh since an order only carries the bare id.
Future<void> _viewOrderBill(
  BuildContext context,
  WidgetRef ref,
  int invoiceId,
) async {
  try {
    final invoice = await ref.read(billingUsecaseProvider).invoice(invoiceId);
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => InvoicePreviewScreen(invoice: invoice)),
    );
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not load that bill.'),
        backgroundColor: AppTheme.heading,
      ),
    );
  }
}

/// Opens the editor for [order] — the spreadsheet row's own "Edit", same
/// push `_OrderCard._editOrder` makes.
Future<void> _openEditOrder(BuildContext context, FoodOrder order) async {
  await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => CounterOrderScreen(editingOrder: order)),
  );
}

/// Moves [order] on, same flow as `_OrderCard._advance` — a standalone
/// function rather than a method so the spreadsheet row (which has no
/// `_OrderCard` instance of its own) can trigger exactly the same
/// cancel-reason prompt and error handling.
Future<void> _advanceOrderStatus(
  BuildContext context,
  WidgetRef ref,
  FoodOrder order,
  String next,
) async {
  final vm = ref.read(ordersViewModelProvider.notifier);

  String? reason;
  if (next == 'CANCELLED') {
    reason = await _askCancelReason(context, order);
    if (reason == null || !context.mounted) return;
  }

  final ok = await vm.advance(order.id, next, cancelReason: reason);
  if (!context.mounted) return;
  if (!ok) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ref.read(ordersViewModelProvider).error ??
              'Could not update that order.',
        ),
        backgroundColor: AppTheme.heading,
      ),
    );
  }
}

Future<String?> _askCancelReason(BuildContext context, FoodOrder order) {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppTheme.bg,
      title: const Text(
        'Cancel this order?',
        style: TextStyle(color: AppTheme.heading),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Order #${order.orderNumber} for ${order.target}.',
            style: const TextStyle(color: AppTheme.text, fontSize: 13),
          ),
          const SizedBox(height: AppTheme.s16),
          NeuField(
            controller: controller,
            label: 'Why (optional)',
            maxLength: 200,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Keep it'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: const Text('Cancel order'),
        ),
      ],
    ),
  );
}
