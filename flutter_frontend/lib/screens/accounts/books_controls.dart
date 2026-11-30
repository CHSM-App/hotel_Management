import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/accounts.dart';
import '../../domain/models/expense.dart' show kPaymentMethods, kPaymentMethodLabel;
import '../../widgets/compact_date_picker.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../rooms/room_form_pieces.dart' show OptionDropdown, RequiredLabel;
import '../theme.dart';
import 'accounts_kit.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// The day the books are closed up to (null: nothing closed).
final booksLockProvider = FutureProvider.autoDispose<String?>((ref) => ref.watch(apiServiceProvider).booksLock());

/// "Books closed up to …" with the buttons to close a month or reopen it.
class BooksLockBar extends ConsumerWidget {
  const BooksLockBar({super.key});

  Future<void> _set(BuildContext context, WidgetRef ref, String? until) async {
    try {
      await ref.read(apiServiceProvider).setBooksLock(until);
      ref.invalidate(booksLockProvider);
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorMessage(e))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lock = ref.watch(booksLockProvider);
    if (!lock.hasValue) return const SizedBox.shrink();
    final until = lock.value;
    return Wrap(
      spacing: AppTheme.s8,
      runSpacing: AppTheme.s8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(until == null ? Icons.lock_open_rounded : Icons.lock_rounded, size: 18, color: AppTheme.muted),
        Text(
          until == null ? 'No month is closed.' : 'Books closed up to ${formatDate(DateTime.tryParse(until))}.',
          style: const TextStyle(color: AppTheme.text, fontSize: 13),
        ),
        TextButton(
          onPressed: () async {
            final now = DateTime.now();
            final picked = await showAppDatePicker(
              context: context,
              // The end of last month is what is normally closed.
              initialDate: DateTime(now.year, now.month, 0),
              firstDate: DateTime(now.year - 5),
              lastDate: now,
            );
            if (picked != null && context.mounted) await _set(context, ref, _iso(picked));
          },
          child: const Text('Close up to a date'),
        ),
        if (until != null)
          TextButton(
            onPressed: () async {
              final yes = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Reopen all closed months?'),
                  content: const Text('Entries in months already reported could then be changed.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep closed')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reopen')),
                  ],
                ),
              );
              if (yes == true && context.mounted) await _set(context, ref, null);
            },
            child: const Text('Reopen'),
          ),
      ],
    );
  }
}

/// Bills where money still has to move after billing; tap one to record it.
class BillMoneyList extends StatelessWidget {
  final String title;
  final List<DueItem> items;
  final bool refund; // true: pay back to the guest; false: collect from them

  const BillMoneyList({super.key, required this.title, required this.items, required this.refund});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(AppTheme.s16),
        children: [
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s8),
              child: NeuCard(
                radius: AppTheme.rMedium,
                shadow: AppTheme.subtle,
                onTap: () async {
                  final saved = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(builder: (_) => _BillPaymentScreen(item: item, refund: refund)),
                  );
                  // The list is a snapshot, so leave it once one is recorded.
                  if (saved == true && context.mounted) Navigator.of(context).pop(true);
                },
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        [item.description, item.party, formatDate(DateTime.tryParse(item.date))]
                            .whereType<String>()
                            .where((s) => s.isNotEmpty)
                            .join(' · '),
                      ),
                    ),
                    Text(formatPrice(item.due), style: accAmountStyle),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BillPaymentScreen extends ConsumerStatefulWidget {
  final DueItem item;
  final bool refund;

  const _BillPaymentScreen({required this.item, required this.refund});

  @override
  ConsumerState<_BillPaymentScreen> createState() => _BillPaymentScreenState();
}

class _BillPaymentScreenState extends ConsumerState<_BillPaymentScreen> {
  late final _amount = TextEditingController(text: '${widget.item.due}');
  final _reference = TextEditingController();
  final _dateText = TextEditingController(text: formatDate(DateTime.now()));
  DateTime _date = DateTime.now();
  String _method = 'CASH';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_amount, _reference, _dateText]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final amount = num.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter an amount above zero.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(apiServiceProvider).recordGuestPayment({
        'kind': widget.item.kind,
        'billId': widget.item.id,
        'amount': amount,
        'paymentMethod': _method,
        'referenceNumber': _reference.text.trim(),
        'date': _iso(_date),
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = apiErrorMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final verb = widget.refund ? 'Refund paid' : 'Money collected';
    return Scaffold(
      appBar: AppBar(title: Text('$verb · ${widget.item.description}')),
      body: ListView(
        padding: const EdgeInsets.all(AppTheme.s16),
        children: [
          if (_error != null) ...[AccBanner(_error!), const SizedBox(height: AppTheme.s12)],
          NeuField(
            dense: true,
            controller: _amount,
            label: 'Amount',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
          const SizedBox(height: AppTheme.s12),
          NeuField(
            dense: true,
            controller: _dateText,
            label: 'Date the money moved',
            readOnly: true,
            onTap: () async {
              final picked = await showAppDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime.tryParse(widget.item.date) ?? DateTime(_date.year - 5),
                lastDate: DateTime.now(),
              );
              if (picked != null) {
                setState(() {
                  _date = picked;
                  _dateText.text = formatDate(picked);
                });
              }
            },
          ),
          const SizedBox(height: AppTheme.s12),
          const RequiredLabel('Paid by'),
          const SizedBox(height: AppTheme.s8),
          OptionDropdown(
            values: kPaymentMethods,
            labels: kPaymentMethodLabel,
            selected: _method,
            onSelect: (v) => setState(() => _method = v),
          ),
          const SizedBox(height: AppTheme.s12),
          NeuField(dense: true, controller: _reference, label: 'Reference number (optional)'),
          const SizedBox(height: AppTheme.s16),
          NeuButton(primary: true, onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Record')),
        ],
      ),
    );
  }
}
