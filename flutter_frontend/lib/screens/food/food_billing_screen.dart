import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/orders_viewmodel.dart';
import '../billing/billing_screen.dart';
import '../rooms/quotation_screen.dart';
import '../../widgets/pill_tabs.dart';
import '../theme.dart';
import 'orders_screen.dart';

/// One sidebar entry for the restaurant — orders and billing merged under a
/// single flat tab strip, the same merge FoodSection.jsx makes of
/// OrdersPanel.jsx and `<Billing stream="restaurant" />`
/// (propertyProfile.js's 'food' row is now titled "Food orders & Billing").
///
/// The strip mirrors FoodSection.jsx's own `strip` exactly: Kitchen queue and
/// History show for a login holding orders.manage/orders.take. A login with
/// only billing.manage (an accountant) never reaches the orders tabs: it
/// gets Billing (the full restaurant Billing screen, Food to bill/Bills
/// included) instead.
class FoodBillingScreen extends ConsumerStatefulWidget {
  const FoodBillingScreen({super.key});

  @override
  ConsumerState<FoodBillingScreen> createState() => _FoodBillingScreenState();
}

class _FoodBillingScreenState extends ConsumerState<FoodBillingScreen> {
  bool _showBills = false;
  bool _showQuotation = false;

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authViewModelProvider).me;
    final permissions = me?.user.permissions ?? const [];
    final canOrders =
        permissions.contains('orders.manage') ||
        permissions.contains('orders.take');
    final canBill = permissions.contains('billing.manage');
    // Same permission that gates taking an order — the old floating Quotation
    // button on this screen used it too.
    final canQuote = permissions.contains('orders.take');
    // Same gate as the backend's GET /billing/invoices.
    final canSeeBills = canBill || permissions.contains('reports.view');

    final ordersState = ref.watch(ordersViewModelProvider);
    final ordersVm = ref.read(ordersViewModelProvider.notifier);

    final segments = <_Segment>[
      if (canOrders) ...[
        _Segment(
          // Same label OrdersPanel.jsx's tab keeps even for a captain, whose
          // "queue" is really just their own still-open orders.
          label: ordersState.needsAccepting > 0
              ? 'Kitchen (${ordersState.needsAccepting} new)'
              : 'Kitchen queue',
          selected: !_showBills && !_showQuotation && ordersState.tab == OrdersTab.queue,
          onTap: () {
            setState(() {
              _showBills = false;
              _showQuotation = false;
            });
            ordersVm.setTab(OrdersTab.queue);
          },
        ),
        _Segment(
          label: 'History',
          selected: !_showBills && !_showQuotation && ordersState.tab == OrdersTab.history,
          onTap: () {
            setState(() {
              _showBills = false;
              _showQuotation = false;
            });
            ordersVm.setTab(OrdersTab.history);
          },
        ),
        if (canSeeBills)
          _Segment(
            label: 'Bills',
            selected: _showBills && !_showQuotation,
            onTap: () => setState(() {
              _showBills = true;
              _showQuotation = false;
            }),
          ),
        if (canQuote)
          _Segment(
            label: 'Quotation',
            selected: _showQuotation,
            onTap: () => setState(() => _showQuotation = true),
          ),
      ] else if (canBill)
        _Segment(label: 'Billing', selected: true, onTap: () {}),
    ];

    return Column(
      children: [
        if (segments.length > 1)
          Padding(
            padding: PillTabs.stripPadding(context, top: AppTheme.s8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: double.infinity),
                child: _TabStrip(segments: segments),
              ),
            ),
          ),
        Expanded(
          child: canOrders
              ? (_showQuotation && canQuote
                    ? const QuotationsBody(kind: 'FOOD')
                    : _showBills && canSeeBills
                    ? const BillingScreen(restaurantOnly: true, issuedOnly: true)
                    : const OrdersScreen(hideTabs: true))
              : const BillingScreen(restaurantOnly: true),
        ),
      ],
    );
  }
}

class _Segment {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _Segment({required this.label, required this.selected, required this.onTap});
}

class _TabStrip extends StatelessWidget {
  final List<_Segment> segments;

  const _TabStrip({required this.segments});

  static IconData _iconFor(String label) {
    if (label.startsWith('Kitchen')) return Icons.soup_kitchen_rounded;
    if (label == 'History') return Icons.history_rounded;
    if (label == 'Quotation') return Icons.request_quote_outlined;
    return Icons.receipt_long_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final selected = segments.indexWhere((s) => s.selected).clamp(0, segments.length - 1);
    return PillTabs(
      inset: AppTheme.gutter(context),
      selected: '$selected',
      onSelect: (k) => segments[int.parse(k)].onTap(),
      tabs: [
        for (var i = 0; i < segments.length; i++)
          PillTab('$i', segments[i].label, _iconFor(segments[i].label)),
      ],
    );
  }
}
