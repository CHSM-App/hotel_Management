import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/bar.dart';
import '../../domain/models/credit.dart';
import '../../domain/models/draft.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/credit_section.dart';
import '../../core/network/dio_provider.dart';
import '../../widgets/extra_charges_editor.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../../widgets/payment_row.dart';
import '../theme.dart';
import 'bar_bill_screen.dart';
import 'bar_common.dart';

/// Bill one open tab: receipt lines, customer, split payments — or post it to
/// a room's bill instead.
class BarIssueBillScreen extends ConsumerStatefulWidget {
  final BarTab tab;

  const BarIssueBillScreen({super.key, required this.tab});

  @override
  ConsumerState<BarIssueBillScreen> createState() => _BarIssueBillScreenState();
}

class _BarIssueBillScreenState extends ConsumerState<BarIssueBillScreen> {
  late final _customer = TextEditingController(text: widget.tab.guestName ?? '');
  final _discount = TextEditingController();
  late final List<PaymentDraft> _pay = [PaymentDraft(method: 'CASH', amount: widget.tab.subtotal.toStringAsFixed(2))];
  final _credit = CreditDraft();
  // Free-text extras ("Ice", 250): billed with the drinks, at the bar's tax rate.
  List<Map<String, dynamic>> _extras = [];
  String? _error;

  @override
  void dispose() {
    _customer.dispose();
    _discount.dispose();
    super.dispose();
  }

  /// What the desk takes off, never more than the bill.
  double get _extrasTotal => (_extras.fold<double>(0, (s, c) => s + (c['amount'] as num).toDouble()) * 100).round() / 100;
  double get _gross => ((widget.tab.subtotal + _extrasTotal) * 100).round() / 100;
  double get _off => ((num.tryParse(_discount.text.trim()) ?? 0).toDouble()).clamp(0, _gross).toDouble();
  double get _total => ((_gross - _off) * 100).round() / 100;

  /// What goes on credit, and so what the payment rows must add up to.
  double get _creditAmt => _credit.amountOf(_total);
  double get _payDue => ((_total - _creditAmt) * 100).round() / 100;
  bool get _noPay => _payDue <= 0.009;

  /// A single payment row follows the new target until the desk edits it.
  void _discountChanged() {
    _syncSingleRow();
    setState(() {});
  }

  void _syncSingleRow() {
    if (_pay.length == 1) _pay.first.amount = _payDue > 0 ? _payDue.toStringAsFixed(2) : '';
  }

  Future<void> _issue() async {
    final creditBad = _credit.error(_total);
    if (creditBad != null) return setState(() => _error = creditBad);
    final bad = _noPay ? null : paymentLinesError(_pay);
    if (bad != null) return setState(() => _error = bad);
    final paid = _noPay ? 0 : sumPayments(_pay);
    if ((paid - _payDue).abs() > 0.009) {
      return setState(() => _error = 'Payments add up to ${formatPrice(paid)}, but ${formatPrice(_payDue)} is due now.');
    }
    setState(() => _error = null);
    final vm = ref.read(barViewModelProvider.notifier);
    final bill = await vm.issueBill(
      orderIds: widget.tab.orderIds,
      customerName: _customer.text,
      discountAmount: _off,
      extraCharges: _extras,
      payments: [
        if (!_noPay)
          for (final p in _pay) (method: p.method!, amount: p.value.toDouble(), reference: p.reference.trim().isEmpty ? null : p.reference.trim()),
      ],
      credit: _credit.toJson(_total),
    );
    if (!mounted) return;
    if (bill != null) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => BarBillScreen(bill: bill)));
    } else {
      setState(() => _error = ref.read(barViewModelProvider).error);
    }
  }

  Future<void> _toRoom() async {
    final vm = ref.read(barViewModelProvider.notifier);
    final t = widget.tab;
    BarGuest? g;
    if (t.source == 'ROOM' && t.roomId != null && t.bookingId != null) {
      g = BarGuest(roomId: t.roomId!, roomNumber: t.label.replaceFirst('Room ', ''), bookingId: t.bookingId!);
    } else {
      await vm.loadTargets();
      if (!mounted) return;
      g = await pickBarRoom(context, ref.read(barViewModelProvider).targets.guests);
    }
    if (g == null || !mounted) return;
    final guest = g;
    final discount = await askBarDiscount(context);
    if (discount == null || !mounted) return;
    final ok = await vm.addToRoom(t.orderIds, guest.bookingId, guest.roomId, discount: discount);
    if (!mounted) return;
    if (ok) {
      await vm.loadTabs();
      if (!mounted) return;
      barSnack(context, 'Added to Room ${guest.roomNumber} bill.');
      Navigator.pop(context);
    } else {
      setState(() => _error = ref.read(barViewModelProvider).error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tab;
    final bar = ref.watch(barViewModelProvider);
    final tax = bar.taxPercent;
    // Drinks and food give up the discount in proportion, so tax is on what is left.
    final netDrinks = _gross > 0 ? (t.drinksTotal + _extrasTotal) * _total / _gross : 0.0;
    final drinkTax = netDrinks - netDrinks / (1 + tax / 100);
    final paid = _noPay ? 0 : sumPayments(_pay);
    final diff = _payDue - paid;
    Widget line(String l, double v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [Expanded(child: Text(l)), Text(formatPrice(v), style: const TextStyle(fontWeight: FontWeight.w600))]),
    );
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(title: Text(t.label)),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: AppTheme.formMaxWidth(context)),
          child: ListView(
            padding: EdgeInsets.all(AppTheme.gutter(context)),
            children: [
              BarSection(
                title: 'Bill',
                child: Column(
                  children: [
                    for (final i in t.items) line('${i.name} · ${i.size} × ${i.quantity}', i.lineTotal),
                    for (final f in t.foodItems) line('${f.name}${f.portion == null ? '' : ' · ${f.portion}'} × ${f.quantity}', f.lineTotal),
                    for (final c in _extras) line(c['label'] as String, (c['amount'] as num).toDouble()),
                    const Divider(),
                    if (t.drinksTotal > 0 || _extras.isNotEmpty) line('Drinks include tax (${tax.toStringAsFixed(tax % 1 == 0 ? 0 : 2)}%)', drinkTax),
                    if (t.foodTotal > 0) line('Food total (GST added if registered)', t.foodTotal),
                    if (_off > 0) line('Discount', -_off),
                    Row(children: [const Expanded(child: Text('Total', style: TextStyle(fontWeight: FontWeight.w700))), Text(formatPrice(_total), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))]),
                  ],
                ),
              ),
              const SizedBox(height: AppTheme.s12),
              BarSection(
                title: 'Extra charges',
                child: ExtraChargesEditor(
                  charges: _extras,
                  busy: bar.submitting,
                  loadSuggestions: () => ref.read(apiServiceProvider).extraChargeSuggestions(bar: true),
                  onChanged: (v) => setState(() {
                    _extras = v;
                    _syncSingleRow();
                  }),
                ),
              ),
              const SizedBox(height: AppTheme.s12),
              BarSection(
                title: 'Payment',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NeuField(controller: _customer, label: 'Customer name (optional)', dense: true),
                    const SizedBox(height: AppTheme.s8),
                    NeuField(controller: _discount, label: 'Discount (optional)', hint: '0', keyboardType: TextInputType.number, dense: true, onChanged: (_) => _discountChanged()),
                    const SizedBox(height: AppTheme.s8),
                    if (_noPay)
                      const Text('The whole bill goes on credit — nothing to collect now.', style: TextStyle(color: AppTheme.muted))
                    else
                    for (var i = 0; i < _pay.length; i++)
                      PaymentRow(
                        key: ObjectKey(_pay[i]),
                        line: _pay[i],
                        compact: true,
                        onRemove: _pay.length > 1 ? () => setState(() => _pay.removeAt(i)) : null,
                        onChanged: () => setState(() {}),
                      ),
                    if (!_noPay && _pay.length < 5) TextButton.icon(onPressed: () => setState(() => _pay.add(PaymentDraft())), icon: const Icon(Icons.add_rounded), label: const Text('Split payment')),
                    if (diff.abs() > 0.009) Text(diff > 0 ? '${formatPrice(diff)} still to collect' : '${formatPrice(-diff)} over what is due now', style: const TextStyle(color: AppTheme.muted)),
                    CreditSection(
                      draft: _credit,
                      due: _total,
                      prefillName: _customer.text.trim().isEmpty ? widget.tab.guestName : _customer.text,
                      prefillPhone: widget.tab.guestPhone,
                      onChanged: () => setState(_syncSingleRow),
                    ),
                  ],
                ),
              ),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: AppTheme.s8), child: Text(_error!, style: const TextStyle(color: AppTheme.danger))),
              const SizedBox(height: AppTheme.s16),
              NeuButton(onPressed: bar.submitting ? null : _toRoom, expand: true, child: const Text('Add to room bill instead')),
              const SizedBox(height: AppTheme.s8),
              NeuButton(
                primary: true,
                expand: true,
                onPressed: bar.submitting ? null : _issue,
                child: Text(bar.submitting ? 'Issuing bill…' : 'Issue bill · ${formatPrice(_total)}'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
