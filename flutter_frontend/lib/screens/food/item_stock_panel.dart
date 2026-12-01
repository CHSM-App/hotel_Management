import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/menu.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/adaptive_grid.dart';
import '../../widgets/neu.dart';
import '../theme.dart';

const _kReasons = {
  'SALE': 'Sold',
  'CANCEL': 'Cancelled',
  'RETURN': 'Returned',
  'PURCHASE': 'Stock added',
  'ADJUSTMENT': 'Count corrected',
};

/// One counted item, or one size of it.
class _StockRow {
  final MenuItem item;
  final MenuPortion? portion;
  final String section;

  const _StockRow(this.item, this.portion, this.section);

  String get name => portion == null ? item.name : '${item.name} (${portion!.label})';
  int get qty => (portion == null ? item.stockQty : portion!.stockQty) ?? 0;
  int get lowQty => (portion == null ? item.lowStockQty : portion!.lowStockQty) ?? 0;
  bool get isLow => lowQty > 0 && qty <= lowQty;

  /// Sold out first, then low: the reason anyone opens this list.
  int get rank => qty == 0 ? 0 : (isLow ? 1 : 2);
}

/// Inventory > Menu items — mirrors ItemStockPanel.jsx: piece counts for the
/// dishes that have "Track stock" on.
class ItemStockPanel extends ConsumerStatefulWidget {
  const ItemStockPanel({super.key});

  @override
  ConsumerState<ItemStockPanel> createState() => _ItemStockPanelState();
}

class _ItemStockPanelState extends ConsumerState<ItemStockPanel> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(menuViewModelProvider.notifier).load());
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(menuViewModelProvider);
    final rows = [
      for (final section in state.sections)
        for (final item in section.items.where((i) => i.trackStock))
          for (final portion in (item.hasPortions ? item.portions : <MenuPortion?>[null]))
            _StockRow(item, portion, section.name),
    ]..sort((a, b) => a.rank != b.rank ? a.rank - b.rank : a.name.compareTo(b.name));

    return RefreshIndicator(
      onRefresh: () => ref.read(menuViewModelProvider.notifier).load(),
      color: AppTheme.accent,
      child: ListView(
        padding: const EdgeInsets.all(AppTheme.s16),
        children: [
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s12),
              child: Text(state.error!, style: const TextStyle(color: AppTheme.danger)),
            ),
          if (rows.isEmpty && state.isLoading)
            const Center(child: CircularProgressIndicator())
          else if (rows.isEmpty)
            const Text(
              'No menu item is being counted yet. On the Menu tab, edit an item such as a cold drink '
              'or an ice cream, turn on Track stock, then add its stock here.',
              style: TextStyle(color: AppTheme.muted),
            )
          else
            AdaptiveGrid(minTileWidth: 320, spacing: AppTheme.s8, children: [for (final r in rows) _card(r)]),
        ],
      ),
    );
  }

  Widget _card(_StockRow row) {
    final color = row.qty == 0 ? AppTheme.danger : (row.isLow ? AppTheme.accent : AppTheme.heading);
    final status = row.qty == 0 ? 'Sold out' : (row.isLow ? 'Low' : null);
    return NeuCard(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.name, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700)),
                Text(
                  [
                    row.section,
                    if (row.lowQty > 0) 'Warn at ${row.lowQty}',
                    ?status,
                  ].join(' · '),
                  style: TextStyle(color: status == null ? AppTheme.muted : color, fontSize: 12),
                ),
              ],
            ),
          ),
          Text('${row.qty}', style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 18)),
          IconButton(
            tooltip: 'Add or correct stock',
            icon: const Icon(Icons.add_box_outlined, color: AppTheme.accent),
            onPressed: () => showDialog(context: context, builder: (_) => _AdjustDialog(row)),
          ),
          IconButton(
            tooltip: 'History',
            icon: const Icon(Icons.history_rounded, color: AppTheme.muted),
            onPressed: () => showDialog(context: context, builder: (_) => _HistoryDialog(row.item, portionLabel: row.portion?.label ?? '')),
          ),
        ],
      ),
    );
  }
}

class _AdjustDialog extends ConsumerStatefulWidget {
  final _StockRow row;
  const _AdjustDialog(this.row);

  @override
  ConsumerState<_AdjustDialog> createState() => _AdjustDialogState();
}

class _AdjustDialogState extends ConsumerState<_AdjustDialog> {
  String _mode = 'ADD';
  final _quantity = TextEditingController();
  late final _low = TextEditingController(text: widget.row.lowQty > 0 ? '${widget.row.lowQty}' : '');
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _quantity.dispose();
    _low.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final typed = _quantity.text.trim();
    // Empty "add" is allowed so the low-stock level can be changed on its own.
    final quantity = typed.isEmpty && _mode == 'ADD' ? 0 : int.tryParse(typed);
    final lowQty = _low.text.trim().isEmpty ? 0 : int.tryParse(_low.text.trim());
    if (quantity == null || quantity < 0 || lowQty == null || lowQty < 0) {
      setState(() => _error = 'Enter whole numbers, 0 or more.');
      return;
    }
    final ok = await ref.read(menuViewModelProvider.notifier).adjustStock(widget.row.item.id, {
      'portionLabel': widget.row.portion?.label ?? '',
      'mode': _mode,
      'quantity': quantity,
      'lowQty': lowQty,
      'note': _note.text.trim(),
    });
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _error = ref.read(menuViewModelProvider).error ?? 'Could not record that.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final submitting = ref.watch(menuViewModelProvider).submitting;
    return AlertDialog(
      title: Text(widget.row.name),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${widget.row.qty} in stock now.', style: const TextStyle(color: AppTheme.muted)),
              const SizedBox(height: AppTheme.s12),
              if (_error != null) ...[
                Text(_error!, style: const TextStyle(color: AppTheme.danger)),
                const SizedBox(height: AppTheme.s8),
              ],
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'ADD', label: Text('Stock came in')),
                  ButtonSegment(value: 'SET', label: Text('Correct count')),
                ],
                selected: {_mode},
                onSelectionChanged: (s) => setState(() => _mode = s.first),
              ),
              const SizedBox(height: AppTheme.s12),
              NeuField(
                controller: _quantity,
                label: _mode == 'ADD' ? 'How many came in' : 'Counted on the shelf',
                hint: '0',
                keyboardType: TextInputType.number,
                required: true,
              ),
              const SizedBox(height: AppTheme.s12),
              NeuField(
                controller: _low,
                label: 'Warn me at or below (optional)',
                hint: '0',
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: AppTheme.s12),
              NeuField(controller: _note, label: 'Note (optional)', hint: 'Monday delivery'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: submitting ? null : _submit, child: const Text('Record')),
      ],
    );
  }
}

class _HistoryDialog extends ConsumerStatefulWidget {
  final MenuItem item;

  /// The size this history is for; '' is a dish with no sizes.
  final String portionLabel;
  const _HistoryDialog(this.item, {required this.portionLabel});

  @override
  ConsumerState<_HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends ConsumerState<_HistoryDialog> {
  late final Future<List<MenuStockMovement>> _movements =
      ref.read(menuViewModelProvider.notifier).stockMovements(widget.item.id, portionLabel: widget.portionLabel);

  String _when(String? iso) {
    final at = DateTime.tryParse(iso ?? '')?.toLocal();
    if (at == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(at.day)}/${two(at.month)} ${two(at.hour)}:${two(at.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.portionLabel.isEmpty ? widget.item.name : '${widget.item.name} · ${widget.portionLabel}'),
      content: SizedBox(
        width: 420,
        height: 400,
        child: FutureBuilder<List<MenuStockMovement>>(
          future: _movements,
          builder: (context, snapshot) {
            if (snapshot.hasError) return const Text('Could not load the history.');
            final list = snapshot.data;
            if (list == null) return const Center(child: CircularProgressIndicator());
            if (list.isEmpty) return const Text('Nothing has moved yet.');
            return ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, _) => const Divider(height: 1, color: AppTheme.border),
              itemBuilder: (_, i) {
                final m = list[i];
                final detail = [
                  if (m.orderNumber != null) 'Order #${m.orderNumber}' else ?m.note,
                  ?m.userName,
                  _when(m.createdAt),
                ].join(' · ');
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(_kReasons[m.reason] ?? m.reason),
                  subtitle: Text(detail),
                  trailing: Text(
                    '${m.change > 0 ? '+' : ''}${m.change}  →  ${m.balanceAfter}',
                    style: TextStyle(
                      color: m.change < 0 ? AppTheme.danger : AppTheme.vacant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}
