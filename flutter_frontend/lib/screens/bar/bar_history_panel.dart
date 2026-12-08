import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/compact_date_picker.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../food/orders_screen.dart' show OrdersSearchField, PeriodChipsRow;
import '../theme.dart';
import 'bar_bill_screen.dart';
import 'bar_common.dart';

/// Issued bills (`bills: true`) or every billed / cancelled order, over a
/// date range — the bar's two look-back lists share one screen.
class BarHistoryPanel extends ConsumerStatefulWidget {
  final bool bills;

  /// Laid out at full height with no scrolling of its own, for a parent page
  /// that stacks it with another section (Orders & Billing's "All").
  final bool embedded;

  const BarHistoryPanel({super.key, required this.bills, this.embedded = false});

  @override
  ConsumerState<BarHistoryPanel> createState() => _BarHistoryPanelState();
}

class _BarHistoryPanelState extends ConsumerState<BarHistoryPanel> {
  final _search = TextEditingController();
  String _period = 'today';
  late DateTimeRange _range = _periodRange('today');

  static DateTimeRange _periodRange(String period) {
    final today = DateUtils.dateOnly(DateTime.now());
    return DateTimeRange(
      start: switch (period) {
        'month' => DateTime(today.year, today.month),
        'year' => DateTime(today.year),
        _ => today,
      },
      end: today,
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() {
    final vm = ref.read(barViewModelProvider.notifier);
    final f = barIso(_range.start), t = barIso(_range.end);
    return widget.bills ? vm.loadBills(f, t) : vm.loadHistory(f, t);
  }

  Future<void> _select(String period) async {
    var range = _periodRange(period);
    if (period == 'custom') {
      final now = DateTime.now();
      final picked = await showAppDateRangePicker(
        context: context,
        initialDateRange: _range,
        firstDate: DateTime(now.year - 3),
        lastDate: now,
      );
      if (picked == null) return;
      range = picked;
    }
    setState(() {
      _period = period;
      _range = range;
    });
    _load();
  }

  bool _matches(Iterable<String?> fields) {
    final q = _search.text.trim().toLowerCase();
    return q.isEmpty || fields.any((f) => (f ?? '').toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    final bar = ref.watch(barViewModelProvider);
    final bills = bar.bills.where((b) => _matches([b.billNumber, b.customerName])).toList();
    final history = bar.history
        .where((o) => _matches([
              '#${o.orderNumber}',
              o.label,
              o.guestName,
              o.guestPhone,
              o.billNumber,
              o.roomInvoiceNumber,
              ...o.items.map((i) => i.name),
              ...o.foodItems.map((f) => f.name),
            ]))
        .toList();
    final rows = widget.bills ? bills.length : history.length;
    final total = widget.bills ? bar.bills.length : bar.history.length;
    Widget fill(Widget child) => widget.embedded ? child : Expanded(child: RefreshIndicator(onRefresh: _load, child: child));
    return Column(
      // Stretch, or the narrow search/chips block gets centred on a wide window.
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(AppTheme.gutter(context), AppTheme.s8, AppTheme.gutter(context), 0),
          // One row on a wide window; the chips drop underneath on a phone.
          child: Wrap(
            spacing: AppTheme.s12,
            runSpacing: AppTheme.s8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: OrdersSearchField(
                  controller: _search,
                  hint: widget.bills ? 'Bill #, customer…' : 'Order #, room/table, guest, drink…',
                  onChanged: (_) => setState(() {}),
                ),
              ),
              PeriodChipsRow(period: _period, from: _range.start, to: _range.end, onSelect: _select),
            ],
          ),
        ),
        fill(
            bar.isLoading && total == 0
                ? const Center(child: CircularProgressIndicator())
                : rows == 0
                ? ListView(shrinkWrap: widget.embedded, physics: widget.embedded ? const NeverScrollableScrollPhysics() : null, children: [NeuNotice(icon: Icons.history_rounded, message: bar.error ?? (total > 0 ? 'Nothing matches that search.' : widget.bills ? 'No bills in this period.' : 'No orders in this period.'))])
                : ListView(
                    shrinkWrap: widget.embedded,
                    physics: widget.embedded ? const NeverScrollableScrollPhysics() : null,
                    padding: EdgeInsets.all(AppTheme.gutter(context)),
                    children: widget.bills
                        ? [
                            for (final b in bills)
                              NeuCard(
                                margin: const EdgeInsets.only(bottom: AppTheme.s8),
                                onTap: () async {
                                  final bill = await ref.read(barViewModelProvider.notifier).loadBill(b.id);
                                  if (bill != null && context.mounted) {
                                    Navigator.push(context, MaterialPageRoute(builder: (_) => BarBillScreen(bill: bill)));
                                  }
                                },
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('Bill ${b.billNumber}', style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.heading)),
                                          Text('${formatIsoDate((b.billDate ?? '').split('T').first)}${(b.customerName ?? '').isEmpty ? '' : ' · ${b.customerName}'}', style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
                                        ],
                                      ),
                                    ),
                                    Text(formatPrice(b.total), style: const TextStyle(fontWeight: FontWeight.w700)),
                                  ],
                                ),
                              ),
                          ]
                        : [
                            for (final o in history)
                              NeuCard(
                                margin: const EdgeInsets.only(bottom: AppTheme.s8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        // Labels wrap, so a long room-bill number never pushes the price off a phone.
                                        Expanded(
                                          child: Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            crossAxisAlignment: WrapCrossAlignment.center,
                                            children: [
                                              Text('#${o.orderNumber}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                              BarChip(o.label),
                                              BarChip(
                                                o.status == 'CANCELLED' ? 'Cancelled' : o.roomInvoiceNumber != null ? 'On room bill · ${o.roomInvoiceNumber}' : 'Bill ${o.billNumber ?? ''}',
                                                color: o.status == 'CANCELLED' ? AppTheme.danger : AppTheme.vacant,
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(formatPrice(o.subtotal), style: const TextStyle(fontWeight: FontWeight.w700)),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      [...o.items.map((i) => '${i.name} ${i.size} × ${i.quantity}'), ...o.foodItems.map((f) => '${f.name} × ${f.quantity}')].join(', '),
                                      style: const TextStyle(color: AppTheme.muted, fontSize: 13),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                  ),
        ),
      ],
    );
  }
}
