import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/credit.dart';
import '../presentation/providers/view_model_provider.dart';
import '../screens/theme.dart';
import 'format.dart';
import 'neu.dart';

/// "Put on credit": the part of a bill the customer will pay later. Sits under
/// the payment rows on every billing screen and mirrors the web's
/// CreditSection.jsx. Off by default; when on, the desk says how much and to
/// whom — an existing customer found by name or phone, or a new one typed in
/// on the spot (a name and a phone).
///
/// [draft] is edited in place; [onChanged] tells the parent to rebuild so it
/// can re-derive what the payment rows must add up to ([CreditDraft.amountOf]).
class CreditSection extends ConsumerStatefulWidget {
  final CreditDraft draft;

  /// The whole amount the bill still asks for.
  final num due;
  final VoidCallback onChanged;

  /// The bill's own guest/customer, offered when the desk chooses "+ New
  /// customer" so the name and phone are not typed again (same as the booking form).
  final String? prefillName;
  final String? prefillPhone;

  /// A hairline above the toggle, for when it sits under other fields; off when it has a card to itself.
  final bool showDivider;

  const CreditSection({
    super.key,
    required this.draft,
    required this.due,
    required this.onChanged,
    this.prefillName,
    this.prefillPhone,
    this.showDivider = true,
  });

  @override
  ConsumerState<CreditSection> createState() => _CreditSectionState();
}

class _CreditSectionState extends ConsumerState<CreditSection> {
  final _amount = TextEditingController();
  final _search = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _days = TextEditingController();
  Timer? _debounce;
  List<CreditParty> _results = const [];
  bool _searching = false;

  /// A credit customer already on the number typed (exact match), to warn about and offer.
  CreditParty? _exact;
  String _checked = '';

  CreditDraft get d => widget.draft;

  @override
  void initState() {
    super.initState();
    _amount.text = d.amount;
    _name.text = d.name;
    _phone.text = d.phone;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final c in [_amount, _search, _name, _phone, _days]) {
      c.dispose();
    }
    super.dispose();
  }

  void _changed() {
    setState(() {});
    widget.onChanged();
  }

  /// 4100, not 4100.0 — whole rupees print whole.
  String _money(num v) {
    final x = v < 0 ? 0 : v;
    return x == x.roundToDouble() ? x.toStringAsFixed(0) : x.toStringAsFixed(2);
  }

  /// Fills name and phone from the bill's guest, only into fields still empty.
  void _prefill() {
    if (d.name.trim().isEmpty && (widget.prefillName ?? '').trim().isNotEmpty) {
      d.name = widget.prefillName!.trim();
      _name.text = d.name;
    }
    if (d.phone.trim().isEmpty && (widget.prefillPhone ?? '').trim().isNotEmpty) {
      final digits = widget.prefillPhone!.replaceAll(RegExp(r'\D'), '');
      d.phone = digits.length > 10 ? digits.substring(digits.length - 10) : digits;
      _phone.text = d.phone;
    }
    _checkExact();
  }

  String _last10(String s) {
    final digits = s.replaceAll(RegExp(r'\D'), '');
    return digits.length > 10 ? digits.substring(digits.length - 10) : digits;
  }

  /// Once ten digits are in, is there already a credit customer on that exact number? If so the desk is told.
  Future<void> _checkExact() async {
    final phone = _last10(d.phone);
    if (phone.length != 10) {
      _checked = '';
      if (_exact != null && mounted) setState(() => _exact = null);
      return;
    }
    if (phone == _checked) return;
    _checked = phone;
    final found = await ref.read(creditViewModelProvider.notifier).search(phone);
    if (!mounted || _checked != phone) return;
    CreditParty? hit;
    for (final r in found) {
      if (_last10(r.phone ?? '') == phone) {
        hit = r;
        break;
      }
    }
    setState(() => _exact = hit);
  }

  void _toggle(bool on) {
    d.on = on;
    d.amount = on ? _money(widget.due) : '';
    _amount.text = d.amount;
    if (on) _runSearch('');
    _changed();
  }

  void _runSearch(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      if (!mounted) return;
      setState(() => _searching = true);
      final found = await ref.read(creditViewModelProvider.notifier).search(q);
      if (!mounted) return;
      setState(() {
        _results = found;
        _searching = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final credit = d.amountOf(widget.due);
    final due = widget.due < 0 ? 0 : widget.due;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showDivider) const Divider(height: AppTheme.s16, color: AppTheme.border),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: d.on,
          onChanged: _toggle,
          activeTrackColor: AppTheme.accent,
          activeThumbColor: Colors.white,
          inactiveTrackColor: AppTheme.border2,
          inactiveThumbColor: Colors.white,
          trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
          title: const Text('Put on credit', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Customer pays later'),
        ),
        if (d.on) ...[
          NeuField(
            controller: _amount,
            label: 'Credit amount',
            keyboardType: TextInputType.number,
            dense: true,
            onChanged: (v) {
              d.amount = v;
              _changed();
            },
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () {
                d.amount = _money(due);
                _amount.text = d.amount;
                _changed();
              },
              child: Text('Full ${formatPrice(due)}'),
            ),
          ),
          Text(
            credit >= due && due > 0
                ? 'The whole bill goes on credit — nothing to collect now.'
                : 'Collect ${formatPrice((due - credit).clamp(0, double.infinity))} now, ${formatPrice(credit)} later.',
            style: const TextStyle(color: AppTheme.muted, fontSize: 13),
          ),
          const SizedBox(height: AppTheme.s8),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Existing customer')),
              ButtonSegment(value: false, label: Text('+ New customer')),
            ],
            selected: {d.pick},
            showSelectedIcon: false,
            onSelectionChanged: (s) {
              d.pick = s.first;
              if (!d.pick) {
                d.party = null;
                _prefill();
              }
              _changed();
            },
          ),
          const SizedBox(height: AppTheme.s8),
          if (d.pick) _picker() else _newParty(),
        ],
      ],
    );
  }

  Widget _picker() {
    final party = d.party;
    if (party != null) {
      return Container(
        padding: const EdgeInsets.all(AppTheme.s12),
        decoration: BoxDecoration(border: Border.all(color: AppTheme.border2), borderRadius: BorderRadius.circular(10)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(party.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    '${party.phone ?? ''}${party.outstanding > 0 ? '${party.phone == null ? '' : ' · '}owes ${formatPrice(party.outstanding)}' : ''}',
                    style: const TextStyle(color: AppTheme.muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () {
                d.party = null;
                _changed();
              },
              child: const Text('Change'),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NeuField(controller: _search, label: 'Search by name or phone', dense: true, onChanged: _runSearch),
        const SizedBox(height: AppTheme.s4),
        if (_searching) const LinearProgressIndicator(minHeight: 2),
        for (final r in _results.take(6))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${r.phone ?? ''}${r.outstanding > 0 ? '${r.phone == null ? '' : ' · '}owes ${formatPrice(r.outstanding)}' : ''}'),
            onTap: () {
              d.party = r;
              _changed();
            },
          ),
        if (!_searching && _results.isEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () {
                d.pick = false;
                _prefill();
                _changed();
              },
              child: const Text('No match — add as new customer'),
            ),
          ),
      ],
    );
  }

  Widget _newParty() {
    Widget f(TextEditingController c, String label, void Function(String) set, {TextInputType? type, int? max}) => Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.s8),
      child: NeuField(
        controller: c,
        label: label,
        keyboardType: type,
        maxLength: max,
        dense: true,
        onChanged: (v) {
          set(v);
          widget.onChanged();
        },
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        f(_name, 'Customer name', (v) => d.name = v, max: 150),
        f(_phone, 'Phone (10 digits)', (v) {
          d.phone = v;
          _checkExact();
        }, type: TextInputType.phone, max: 14),
        if (_exact != null)
          Container(
            margin: const EdgeInsets.only(bottom: AppTheme.s8),
            padding: const EdgeInsets.all(AppTheme.s12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E6),
              border: Border.all(color: const Color(0xFFF0D28A)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${_exact!.name} is already a credit customer with this number${_exact!.outstanding > 0 ? ' and owes ${formatPrice(_exact!.outstanding)}' : ''}.',
                    style: const TextStyle(color: Color(0xFF6B4E08), fontSize: 13),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    d.party = _exact;
                    d.pick = true;
                    _changed();
                  },
                  child: const Text('Use this customer'),
                ),
              ],
            ),
          ),
        f(_days, 'Credit days (e.g. 30)', (v) => d.creditDays = v, type: TextInputType.number, max: 3),
      ],
    );
  }
}
