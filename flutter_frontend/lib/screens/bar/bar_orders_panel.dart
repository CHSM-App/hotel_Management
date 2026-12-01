import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/bar.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/bar_viewmodel.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../../widgets/ticket_card.dart';
import '../theme.dart';
import 'bar_billing_panel.dart';
import 'bar_common.dart';
import 'bar_take_order_screen.dart';

/// The bar's live orders: deliver, add, issue the bill, add to a room bill.
class BarOrdersPanel extends ConsumerStatefulWidget {
  /// True when the parent owns the one "Take order" button for both sides.
  final bool hideTake;

  /// Laid out at full height with no scrolling of its own, for a parent page
  /// that stacks it with another section (Orders & Billing's "All").
  final bool embedded;

  const BarOrdersPanel({super.key, this.hideTake = false, this.embedded = false});

  @override
  ConsumerState<BarOrdersPanel> createState() => _BarOrdersPanelState();
}

class _BarOrdersPanelState extends ConsumerState<BarOrdersPanel> {
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(barViewModelProvider.notifier).loadOrders());
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) ref.read(barViewModelProvider.notifier).loadOrders(silent: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _take([BarOrder? existing]) async {
    await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => BarTakeOrderScreen(existing: existing)));
    if (mounted) ref.read(barViewModelProvider.notifier).loadOrders(silent: true);
  }

  Future<void> _act(Future<bool> Function() run, String done) async {
    final ok = await run();
    if (!mounted) return;
    barSnack(context, ok ? done : (ref.read(barViewModelProvider).error ?? 'Something went wrong.'));
  }

  Future<void> _toRoom(BarOrder o) async {
    final vm = ref.read(barViewModelProvider.notifier);
    BarGuest? g;
    if (o.source == 'ROOM' && o.roomId != null && o.bookingId != null) {
      g = BarGuest(roomId: o.roomId!, roomNumber: o.roomNumber ?? '', bookingId: o.bookingId!);
    } else {
      await vm.loadTargets();
      if (!mounted) return;
      g = await pickBarRoom(context, ref.read(barViewModelProvider).targets.guests);
    }
    if (g == null || !mounted) return;
    final guest = g;
    final discount = await askBarDiscount(context);
    if (discount == null || !mounted) return;
    await _act(() => vm.addToRoom([o.id], guest.bookingId, guest.roomId, discount: discount), 'Added to Room ${guest.roomNumber} bill.');
  }

  /// Bill the tab this order sits on (a table's customer bills together).
  Future<void> _bill(BarOrder o) async {
    final vm = ref.read(barViewModelProvider.notifier);
    await vm.loadTabs();
    if (!mounted) return;
    final tab = ref.read(barViewModelProvider).tabs.where((t) => t.orderIds.contains(o.id)).firstOrNull;
    if (tab == null) return barSnack(context, ref.read(barViewModelProvider).error ?? 'This order can no longer be billed.');
    await Navigator.push(context, MaterialPageRoute(builder: (_) => BarIssueBillScreen(tab: tab)));
    if (mounted) vm.loadOrders(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final bar = ref.watch(barViewModelProvider);
    final me = ref.watch(authViewModelProvider).me;
    final canTake = me?.user.can('bar.take') ?? false;
    final canBill = me?.user.can('bar.bill') ?? false;
    final orders = bar.openOrders;
    // A notice scrolls (for pull-to-refresh) unless the parent page does.
    Widget notice(Widget child) => widget.embedded ? child : ListView(children: [child]);

    final body = bar.isLoading && bar.orders.isEmpty
        ? const Center(child: Padding(padding: EdgeInsets.all(AppTheme.s24), child: CircularProgressIndicator()))
        : bar.error != null && bar.orders.isEmpty
        ? notice(NeuNotice(icon: Icons.error_outline_rounded, message: bar.error!))
        : orders.isEmpty
        ? notice(const NeuNotice(icon: Icons.local_bar_rounded, message: 'No open bar orders.\nTap “Take order” to start one.'))
        : LayoutBuilder(builder: (context, pane) {
            // By the pane's own width: a phone stays one column, a
            // tablet/laptop two, a roomy window three.
            final cols = AppTheme.isPhone(context) ? 1 : (pane.maxWidth >= 1140 ? 3 : (pane.maxWidth >= 700 ? 2 : 1));
            final gutter = AppTheme.gutter(context);
            final gap = AppTheme.s12;
            final width = (pane.maxWidth - gutter * 2 - gap * (cols - 1)) / cols;
            final cards = Padding(
              padding: EdgeInsets.fromLTRB(gutter, AppTheme.s8, gutter, widget.embedded ? AppTheme.s8 : 96),
              child: Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final o in orders)
                    SizedBox(
                      width: width,
                      child: _OrderCard(
                        order: o,
                        canTake: canTake,
                        canBill: canBill,
                        onBill: () => _bill(o),
                        onAdd: () => _take(o),
                        onToRoom: () => _toRoom(o),
                        onAct: _act,
                      ),
                    ),
                ],
              ),
            );
            // Embedded in a page that scrolls itself; otherwise scrolls here so
            // pull-to-refresh still has something to pull.
            return widget.embedded ? cards : SingleChildScrollView(physics: const AlwaysScrollableScrollPhysics(), child: cards);
          });
    if (widget.embedded) return body;

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: canTake && !widget.hideTake
          ? FloatingActionButton.extended(
              onPressed: _take,
              backgroundColor: AppTheme.sidebarBrand,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Take order', style: TextStyle(fontWeight: FontWeight.w600)),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () => ref.read(barViewModelProvider.notifier).loadOrders(),
        child: body,
      ),
    );
  }
}

class _OrderCard extends ConsumerWidget {
  final BarOrder order;
  final bool canTake;
  final bool canBill;
  final VoidCallback onBill;
  final VoidCallback onAdd;
  final VoidCallback onToRoom;
  final Future<void> Function(Future<bool> Function() run, String done) onAct;

  const _OrderCard({required this.order, required this.canTake, required this.canBill, required this.onBill, required this.onAdd, required this.onToRoom, required this.onAct});

  static String _elapsed(Duration d) {
    if (d.inMinutes < 1) return 'Just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m';
    if (d.inHours >= 24) return '${d.inDays}d ${d.inHours % 24}h';
    return d.inMinutes % 60 == 0 ? '${d.inHours}h' : '${d.inHours}h ${d.inMinutes % 60}m';
  }

  Future<void> _askCustomer(BuildContext context, BarViewModel vm) async {
    final o = order;
    final c = TextEditingController(text: o.customerTag ?? '');
    final next = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Customer for order #${o.orderNumber}'),
        content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'Name (blank = shared table bill)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (!context.mounted) return;
    if (next != null) onAct(() => vm.setCustomer(o.id, next.isEmpty ? null : next), 'Customer updated.');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(barViewModelProvider.notifier);
    final o = order;
    final busy = ref.watch(barViewModelProvider.select((s) => s.submitting));
    final placed = DateTime.tryParse(o.createdAt ?? '')?.toLocal();
    final waited = placed == null ? null : DateTime.now().difference(placed);
    final late = waited != null && waited.inMinutes >= 20 && o.undelivered > 0;
    final named = [o.customerTag ?? o.guestName, o.guestPhone].where((e) => (e ?? '').isNotEmpty).join(' · ');
    final canAssign = canTake && o.source == 'TABLE';
    final count = o.items.fold<int>(0, (n, i) => n + i.quantity) + o.foodItems.fold<int>(0, (n, f) => n + f.quantity);

    return TicketCard(
      stage: o.undelivered > 0 ? TicketStage.queued : TicketStage.ready,
      headIcon: switch (o.source) {
        'TABLE' => Icons.table_restaurant_rounded,
        'ROOM' => Icons.hotel_rounded,
        _ => Icons.storefront_rounded,
      },
      title: o.label,
      elapsed: waited == null ? null : _elapsed(waited),
      late: late,
      number: '#${o.orderNumber}',
      statusText: o.undelivered > 0 ? '${o.undelivered} to deliver' : 'All delivered',
      statusIcon: o.undelivered > 0 ? Icons.hourglass_top_rounded : Icons.check_circle_rounded,
      customer: named.isNotEmpty ? named : (canAssign ? 'Assign customer' : null),
      onCustomer: canAssign ? () => _askCustomer(context, vm) : null,
      items: [
        for (final i in o.items)
          _Line(
            text: '${i.name} · ${i.size} × ${i.quantity}',
            amount: i.lineTotal,
            done: i.delivered,
            onDeliver: canTake && !i.delivered ? () => onAct(() => vm.deliverItem(o.id, i.id), 'Delivered.') : null,
            onRemove: canTake
                ? () async {
                    if (await barConfirm(context, title: 'Remove ${i.name}?', message: 'Removes the item and returns its stock.', confirmLabel: 'Remove')) {
                      onAct(() => vm.cancelItem(o.id, i.id), 'Removed.');
                    }
                  }
                : null,
          ),
        for (final f in o.foodItems)
          _Line(
            text: '${f.name}${f.portion == null ? '' : ' · ${f.portion}'} × ${f.quantity}  (${f.kitchenStatus.toLowerCase()})',
            amount: f.lineTotal,
            done: f.delivered,
            onDeliver: canTake && f.ready && !f.delivered ? () => onAct(() => vm.deliverFoodItem(f.foodOrderId, f.id), 'Delivered.') : null,
          ),
      ],
      countLabel: '$count item${count == 1 ? '' : 's'}',
      total: formatPrice(o.subtotal),
      actions: [
        if (canBill) TicketAction('Issue bill', Icons.receipt_long_rounded, busy ? null : onBill, primary: true),
        if (canTake && o.undelivered > 0)
          TicketAction('Deliver all', Icons.room_service_rounded, busy ? null : () => onAct(() => vm.deliverOrder(o.id), 'Delivered.'), primary: !canBill),
        if (canTake) TicketAction('Add to room bill', Icons.hotel_rounded, onToRoom),
        if (canTake) TicketAction('Add items', Icons.edit_outlined, onAdd),
        if (canTake)
          TicketAction('Cancel order', Icons.cancel_outlined, () async {
            if (await barConfirm(context, title: 'Cancel order #${o.orderNumber}?', message: 'Stock is returned and the order is closed.', confirmLabel: 'Cancel order')) {
              onAct(() => vm.cancelOrder(o.id), 'Order cancelled.');
            }
          }, danger: true),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  final String text;
  final double amount;
  final bool done;
  final VoidCallback? onDeliver;
  final VoidCallback? onRemove;

  const _Line({required this.text, required this.amount, required this.done, this.onDeliver, this.onRemove});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 1),
    child: Row(
      children: [
        Icon(done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, size: 18, color: done ? AppTheme.vacant : AppTheme.muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: done ? AppTheme.muted : AppTheme.heading),
          ),
        ),
        // Fixed-width amount + action slots so prices line up down the card
        // whether or not a row has buttons.
        SizedBox(
          width: 64,
          child: Text(formatPrice(amount), textAlign: TextAlign.right, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTheme.heading)),
        ),
        SizedBox(width: 40, child: onDeliver == null ? null : _LineAction(icon: Icons.room_service_rounded, tooltip: 'Mark delivered', color: AppTheme.sidebarBrand, onTap: onDeliver!)),
        SizedBox(width: 40, child: onRemove == null ? null : _LineAction(icon: Icons.close_rounded, tooltip: 'Remove item', color: AppTheme.danger, onTap: onRemove!)),
      ],
    ),
  );
}

/// A small tinted round action on an order line.
class _LineAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onTap;

  const _LineAction({required this.icon, required this.tooltip, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 6),
    child: Tooltip(
      message: tooltip,
      child: Material(
        color: color.withValues(alpha: 0.1),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 34, height: 34, child: Icon(icon, size: 18, color: color)),
        ),
      ),
    ),
  );
}
