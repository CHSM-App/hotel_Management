import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/booking.dart';
import '../../domain/models/expense.dart' show kPaymentMethods, kPaymentMethodLabel;
import '../../domain/models/ota_channel.dart';
import '../../widgets/compact_date_picker.dart';
import '../../widgets/format.dart';
import '../theme.dart';

/// Records what a platform paid: one transfer (date, method, reference) over
/// the bookings ticked. Returns true when saved.
class OtaPayoutDialog extends ConsumerStatefulWidget {
  /// Bookings paid online and not yet paid out.
  final List<Booking> pending;
  const OtaPayoutDialog({super.key, required this.pending});

  @override
  ConsumerState<OtaPayoutDialog> createState() => _OtaPayoutDialogState();
}

class _OtaPayoutDialogState extends ConsumerState<OtaPayoutDialog> {
  final _picked = <int>{};
  late final _amounts = {
    for (final b in widget.pending)
      b.id: TextEditingController(
        text: '${((b.otaPrepaidAmount ?? 0) - (b.otaCommission ?? 0)).clamp(0, double.infinity)}',
      ),
  };
  final _reference = TextEditingController();
  String _method = 'BANK_TRANSFER';
  DateTime _date = DateTime.now();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _reference.dispose();
    for (final c in _amounts.values) {
      c.dispose();
    }
    super.dispose();
  }

  num _amountOf(int id) => num.tryParse(_amounts[id]!.text.trim()) ?? 0;

  num get _total => _picked.fold<num>(0, (sum, id) => sum + _amountOf(id));

  Future<void> _save() async {
    if (_picked.isEmpty) return setState(() => _error = 'Tick the bookings this payment covers.');
    if (_picked.any((id) => _amountOf(id) <= 0)) return setState(() => _error = 'Enter an amount for each ticked booking.');
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(apiServiceProvider).recordOtaPayouts({
        'date': '${_date.year}-${'${_date.month}'.padLeft(2, '0')}-${'${_date.day}'.padLeft(2, '0')}',
        'paymentMethod': _method,
        'referenceNumber': _reference.text.trim(),
        'items': [for (final id in _picked) {'bookingId': id, 'amount': _amountOf(id)}],
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = apiErrorMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = _picked.length == widget.pending.length;
    return AlertDialog(
      title: const Text('Mark payout received'),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              value: all,
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Select all'),
              onChanged: (v) => setState(() {
                _picked.clear();
                if (v == true) _picked.addAll(widget.pending.map((b) => b.id));
              }),
            ),
            for (final b in widget.pending)
              Row(
                children: [
                  Checkbox(
                    value: _picked.contains(b.id),
                    onChanged: (v) => setState(() => v == true ? _picked.add(b.id) : _picked.remove(b.id)),
                  ),
                  Expanded(
                    child: Text(
                      '${b.guestName ?? ''}\n${channelInfo(b.channel).name} · ${b.externalBookingId ?? ''}',
                      style: const TextStyle(fontSize: 13, color: AppTheme.text),
                    ),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  SizedBox(
                    width: 100,
                    child: TextField(
                      controller: _amounts[b.id],
                      textAlign: TextAlign.right,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(isDense: true),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: AppTheme.s12),
            Text('Total received: ${formatPrice(_total)}', style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.heading)),
            const SizedBox(height: AppTheme.s8),
            OutlinedButton.icon(
              icon: const Icon(Icons.event_rounded, size: 18),
              label: Text('Received on ${formatDate(_date)}'),
              onPressed: () async {
                final picked = await showAppDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(_date.year - 2),
                  lastDate: DateTime.now(),
                );
                if (picked != null && mounted) setState(() => _date = picked);
              },
            ),
            DropdownButtonFormField<String>(
              initialValue: _method,
              decoration: const InputDecoration(labelText: 'Received by'),
              items: [for (final m in kPaymentMethods) DropdownMenuItem(value: m, child: Text(kPaymentMethodLabel[m]!))],
              onChanged: (v) => _method = v ?? _method,
            ),
            TextField(controller: _reference, decoration: const InputDecoration(labelText: 'Reference number (optional)')),
            if (_error != null) ...[
              const SizedBox(height: AppTheme.s8),
              Text(_error!, style: const TextStyle(color: AppTheme.danger)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save')),
      ],
    );
  }
}
