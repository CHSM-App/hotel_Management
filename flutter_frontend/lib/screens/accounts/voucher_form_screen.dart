import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/accounts.dart';
import '../../domain/models/expense.dart' show kPaymentMethods, kPaymentMethodLabel;
import '../../widgets/compact_date_picker.dart';
import '../../widgets/form_grid.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../rooms/room_form_pieces.dart' show OptionDropdown, RequiredLabel, SectionLabel;
import '../theme.dart';
import 'accounts_kit.dart';

const _saleCategories = {
  'ROOM': 'Room',
  'EVENT': 'Event',
  'RESTAURANT': 'Restaurant',
  'BAR': 'Bar',
  'OTHER': 'Other',
};
const _receiptCategories = ['Customer payment', 'Owner deposit', 'Other'];
const _paymentCategories = ['Supplier payment', 'Owner withdrawal', 'Other'];

/// A sale left unpaid has no payment method; the dropdown needs a key for it.
const _onCredit = 'CREDIT';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Add, edit or cancel a manual voucher: a sale, money received or money paid
/// that the app never saw. [voucher] set means edit (type cannot change).
class VoucherFormScreen extends ConsumerStatefulWidget {
  final String type; // SALE | RECEIPT | PAYMENT
  final AccountVoucher? voucher;

  const VoucherFormScreen({super.key, required this.type, this.voucher});

  @override
  ConsumerState<VoucherFormScreen> createState() => _VoucherFormScreenState();
}

class _VoucherFormScreenState extends ConsumerState<VoucherFormScreen> {
  final _party = TextEditingController();
  final _description = TextEditingController();
  final _amount = TextEditingController();
  final _tax = TextEditingController();
  final _reference = TextEditingController();
  final _dateText = TextEditingController();
  late DateTime _date;
  late String _category;
  String _method = 'CASH'; // _onCredit = a sale left unpaid
  bool _saving = false;
  String? _error;

  bool get _isSale => widget.type == 'SALE';
  bool get _editing => widget.voucher != null;

  List<String> get _categoryKeys => _isSale
      ? _saleCategories.keys.toList()
      : widget.type == 'RECEIPT'
          ? _receiptCategories
          : _paymentCategories;

  Map<String, String> get _categoryLabels => {for (final k in _categoryKeys) k: _saleCategories[k] ?? k};

  String get _title {
    final verb = _editing ? 'Edit' : 'Add';
    return switch (widget.type) {
      'SALE' => '$verb sale',
      'RECEIPT' => '$verb money received',
      _ => '$verb money paid',
    };
  }

  IconData get _titleIcon => switch (widget.type) {
    'SALE' => Icons.sell_rounded,
    'RECEIPT' => Icons.south_west_rounded,
    _ => Icons.north_east_rounded,
  };

  @override
  void initState() {
    super.initState();
    final v = widget.voucher;
    _date = v != null ? (DateTime.tryParse(v.date) ?? DateTime.now()) : DateTime.now();
    _category = v?.category ?? _categoryKeys.first;
    if (!_categoryKeys.contains(_category)) _category = _categoryKeys.first;
    _method = v != null ? (v.paymentMethod ?? _onCredit) : (_isSale ? _onCredit : 'CASH');
    if (v != null) {
      _party.text = v.partyName;
      _description.text = v.description;
      _amount.text = v.amount.toString();
      _tax.text = v.taxAmount?.toString() ?? '';
      _reference.text = v.referenceNumber;
    }
    _dateText.text = formatDate(_date);
  }

  @override
  void dispose() {
    for (final c in [_party, _description, _amount, _tax, _reference, _dateText]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showAppDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (picked != null) {
      setState(() {
        _date = picked;
        _dateText.text = formatDate(picked);
      });
    }
  }

  Future<void> _save() async {
    final amount = num.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter an amount above zero.');
      return;
    }
    final method = _method == _onCredit ? null : _method;
    final body = {
      'type': widget.type,
      'date': _iso(_date),
      'category': _category,
      'partyName': _party.text.trim(),
      'description': _description.text.trim(),
      'amount': amount,
      if (_isSale && _tax.text.trim().isNotEmpty) 'taxAmount': num.tryParse(_tax.text.trim()) ?? 0,
      if (method != null) 'paymentMethod': method,
      'referenceNumber': _reference.text.trim(),
    };
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final api = ref.read(apiServiceProvider);
      if (_editing) {
        await api.updateAccountVoucher(widget.voucher!.id, body);
      } else {
        await api.createAccountVoucher(body);
      }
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

  Future<void> _cancelVoucher() async {
    final reason = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this voucher?'),
        content: NeuField(dense: true, controller: reason, label: 'Reason', required: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep it')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cancel voucher')),
        ],
      ),
    );
    final why = reason.text.trim();
    reason.dispose();
    if (confirmed != true) return;
    if (why.isEmpty) {
      setState(() => _error = 'Say why this voucher is cancelled.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(apiServiceProvider).cancelAccountVoucher(widget.voucher!.id, why);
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

  Widget _labelled(String label, Widget child, {bool required = true}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (required)
        RequiredLabel(label)
      else
        Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w700)),
      const SizedBox(height: AppTheme.s8),
      child,
    ],
  );

  @override
  Widget build(BuildContext context) {
    final g = AppTheme.gutter(context);
    final modeKeys = [if (_isSale) _onCredit, ...kPaymentMethods];
    final modeLabels = {_onCredit: 'On credit (not paid yet)', ...kPaymentMethodLabel};
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: AppTheme.formMaxWidth(context)),
          child: ListView(
            padding: EdgeInsets.fromLTRB(g, AppTheme.s16, g, AppTheme.s32),
            children: [
              if (_error != null) ...[AccBanner(_error!), const SizedBox(height: AppTheme.s12)],
              NeuCard(
                radius: AppTheme.rLarge,
                shadow: AppTheme.elevated,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionLabel(_editing ? widget.voucher!.voucherNo : 'Voucher details', icon: _titleIcon),
                    const SizedBox(height: AppTheme.s12),
                    FormGrid(
                      runSpacing: AppTheme.s12,
                      children: [
                        NeuField(
                          dense: true,
                          controller: _dateText,
                          label: 'Date',
                          required: true,
                          readOnly: true,
                          suffix: const Icon(Icons.calendar_today_rounded, size: 16, color: AppTheme.muted),
                          onTap: _pickDate,
                        ),
                        _labelled(
                          'Category',
                          OptionDropdown(
                            values: _categoryKeys,
                            labels: _categoryLabels,
                            selected: _category,
                            onSelect: (v) => setState(() => _category = v),
                          ),
                        ),
                        NeuField(
                          dense: true,
                          controller: _party,
                          label: widget.type == 'PAYMENT' ? 'Paid to' : (_isSale ? 'Customer' : 'Received from'),
                          forceCapitalizeWords: true,
                        ),
                        NeuField(
                          dense: true,
                          controller: _amount,
                          label: 'Amount',
                          required: true,
                          hint: '0',
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        ),
                        FormSpan.full(
                          child: NeuField(dense: true, controller: _description, label: 'What was it for (optional)'),
                        ),
                        if (_isSale)
                          NeuField(
                            dense: true,
                            controller: _tax,
                            label: 'GST inside the amount (optional)',
                            hint: '0',
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          ),
                        _labelled(
                          _isSale ? 'Paid by' : 'Mode',
                          OptionDropdown(
                            values: modeKeys,
                            labels: modeLabels,
                            selected: _method,
                            onSelect: (v) => setState(() => _method = v),
                          ),
                        ),
                        if (_method != _onCredit && _method != 'CASH')
                          NeuField(dense: true, controller: _reference, label: 'Reference number (optional)'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppTheme.s16),
              FormActions(
                saveChild: Text(_saving ? 'Saving…' : 'Save'),
                onSave: _saving ? null : _save,
                onCancel: _saving ? null : () => Navigator.of(context).pop(false),
              ),
              if (_editing) ...[
                const SizedBox(height: AppTheme.s12),
                Align(
                  alignment: Alignment.centerRight,
                  child: NeuButton(
                    outlineColor: AppTheme.danger,
                    outlineTextColor: AppTheme.danger,
                    onPressed: _saving ? null : _cancelVoucher,
                    child: const Text('Cancel this voucher'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
