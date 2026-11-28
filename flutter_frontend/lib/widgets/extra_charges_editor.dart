import 'package:flutter/material.dart';

import '../screens/theme.dart';
import 'format.dart';
import 'neu.dart';

/// Free-text extra charges on a bill ("Extra 1 hour", ₹500): the added charges,
/// each removable, and an inline Name · Price · Add row behind "Add charge".
/// Stateless about the list itself — [charges] ({label, amount}) is owned by the
/// caller and replaced through [onChanged].
class ExtraChargesEditor extends StatefulWidget {
  final List<Map<String, dynamic>> charges;
  final ValueChanged<List<Map<String, dynamic>>> onChanged;
  final bool busy;

  /// Previously billed extras to offer as one-tap chips; failures are ignored,
  /// suggestions are a nicety and never block billing.
  final Future<List<Map<String, dynamic>>> Function()? loadSuggestions;

  const ExtraChargesEditor({
    super.key,
    required this.charges,
    required this.onChanged,
    this.busy = false,
    this.loadSuggestions,
  });

  @override
  State<ExtraChargesEditor> createState() => _ExtraChargesEditorState();
}

class _ExtraChargesEditorState extends State<ExtraChargesEditor> {
  final _label = TextEditingController();
  final _amount = TextEditingController();
  bool _adding = false;
  List<Map<String, dynamic>> _suggestions = const [];

  @override
  void initState() {
    super.initState();
    widget.loadSuggestions?.call().then((s) {
      if (mounted) setState(() => _suggestions = s);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _label.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _commit() {
    final name = _label.text.trim();
    final price = double.tryParse(_amount.text.trim()) ?? 0;
    if (name.isEmpty || price <= 0) return;
    _label.clear();
    _amount.clear();
    setState(() => _adding = false);
    widget.onChanged([
      ...widget.charges,
      {'label': name, 'amount': price},
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final charges = widget.charges;
    final busy = widget.busy;
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppTheme.heading);
    final used = {for (final c in charges) '${c['label']}'.trim().toLowerCase()};
    final offered = [
      for (final s in _suggestions)
        if (!used.contains('${s['label']}'.trim().toLowerCase())) s,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (offered.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Wrap(
              spacing: 6,
              runSpacing: 0,
              children: [
                for (final s in offered)
                  ActionChip(
                    label: Text('${s['label']} · ${formatPrice(s['amount'] as num)}'),
                    visualDensity: VisualDensity.compact,
                    onPressed: busy
                        ? null
                        : () => widget.onChanged([
                            ...charges,
                            {'label': s['label'], 'amount': s['amount']},
                          ]),
                  ),
              ],
            ),
          ),
        for (var i = 0; i < charges.length; i++)
          Row(
            children: [
              Expanded(child: Text('${charges[i]['label']}')),
              Text(formatPrice(charges[i]['amount'] as num), style: const TextStyle(fontWeight: FontWeight.w700)),
              IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: busy
                    ? null
                    : () => widget.onChanged([
                        for (var j = 0; j < charges.length; j++)
                          if (j != i) charges[j],
                      ]),
              ),
            ],
          ),
        if (_adding)
          // One row at every width: name takes the slack, price and Add are compact.
          Row(
            children: [
              Expanded(
                flex: 5,
                child: NeuPressed(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
                  child: TextField(
                    controller: _label,
                    autofocus: true,
                    maxLength: 100,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.next,
                    style: style,
                    decoration: const InputDecoration(
                      hintText: 'Name (e.g. Extra 1 hour)',
                      counterText: '',
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              Expanded(
                flex: 3,
                child: NeuPressed(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
                  child: TextField(
                    controller: _amount,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textAlign: TextAlign.right,
                    onSubmitted: (_) => _commit(),
                    style: style,
                    decoration: const InputDecoration(
                      prefixText: '₹ ',
                      hintText: 'Price',
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              FilledButton(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: const Size(0, 44),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: busy ? null : _commit,
                child: const Text('Add'),
              ),
              IconButton(
                tooltip: 'Cancel',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => setState(() => _adding = false),
              ),
            ],
          )
        else
          TextButton.icon(
            onPressed: busy ? null : () => setState(() => _adding = true),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add charge'),
          ),
      ],
    );
  }
}
