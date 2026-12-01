import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/bar.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../../widgets/pill_tabs.dart';
import '../theme.dart';
import '../food/tables_panel.dart';
import 'bar_common.dart';

/// "Bar menu & Stock": Stock / Menu / Settings (mirrors BarSetup.jsx).
class BarSetupScreen extends ConsumerStatefulWidget {
  const BarSetupScreen({super.key});

  @override
  ConsumerState<BarSetupScreen> createState() => _BarSetupScreenState();
}

class _BarSetupScreenState extends ConsumerState<BarSetupScreen> {
  String _tab = 'stock';

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(barSetupViewModelProvider.notifier).load());
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(barSetupViewModelProvider);
    return Column(
      children: [
        Padding(
          padding: PillTabs.stripPadding(context, top: AppTheme.s8, bottom: 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: double.infinity),
              child: PillTabs(
                inset: AppTheme.gutter(context),
                selected: _tab,
                onSelect: (k) => setState(() => _tab = k),
                tabs: [
                  PillTab('stock', 'Stock', Icons.inventory_2_rounded, count: s.lowCount == 0 ? null : s.lowCount, countColor: AppTheme.danger),
                  const PillTab('menu', 'Menu', Icons.menu_book_rounded),
                  const PillTab('tables', 'Tables', Icons.table_bar_rounded),
                  const PillTab('settings', 'Settings', Icons.tune_rounded),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => ref.read(barSetupViewModelProvider.notifier).load(),
            child: s.isLoading && s.menu.products.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : switch (_tab) {
                    'menu' => _MenuTab(menu: s.menu),
                    'tables' => const TablesPanel(area: 'BAR'),
                    'settings' => _SettingsTab(settings: s.menu.settings),
                    _ => _StockTab(menu: s.menu),
                  },
          ),
        ),
      ],
    );
  }
}

// ───────────────────────────── stock ─────────────────────────────

class _StockTab extends ConsumerStatefulWidget {
  final BarMenu menu;

  const _StockTab({required this.menu});

  @override
  ConsumerState<_StockTab> createState() => _StockTabState();
}

class _StockTabState extends ConsumerState<_StockTab> {
  String _q = '';
  bool _lowOnly = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.menu.products.where((p) => p.isActive).toList();
    final lowCount = active.where((p) => p.isLow).length;
    final products = active
        .where((p) => (!_lowOnly || p.isLow) && (_q.isEmpty || p.name.toLowerCase().contains(_q) || (p.brand ?? '').toLowerCase().contains(_q)))
        .toList();
    OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppTheme.rMedium),
      borderSide: BorderSide(color: color, width: width),
    );
    return ListView(
      padding: EdgeInsets.all(AppTheme.gutter(context)),
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                style: const TextStyle(fontSize: 14, color: AppTheme.heading),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded, size: 20, color: AppTheme.muted),
                  hintText: 'Search stock',
                  hintStyle: const TextStyle(color: AppTheme.muted),
                  filled: true,
                  fillColor: AppTheme.card,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 13),
                  border: border(AppTheme.border),
                  enabledBorder: border(AppTheme.border),
                  focusedBorder: border(AppTheme.accent, 1.4),
                ),
                onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
              ),
            ),
            const SizedBox(width: AppTheme.s8),
            _LowOnlyPill(selected: _lowOnly, onTap: () => setState(() => _lowOnly = !_lowOnly)),
          ],
        ),
        const SizedBox(height: AppTheme.s12),
        Row(
          children: [
            Text('${active.length} products', style: const TextStyle(color: AppTheme.muted, fontSize: 12.5)),
            if (lowCount > 0) ...[
              const SizedBox(width: 8),
              BarChip('$lowCount low', color: AppTheme.danger),
            ],
          ],
        ),
        const SizedBox(height: AppTheme.s12),
        if (products.isEmpty) const NeuNotice(icon: Icons.inventory_2_rounded, message: 'No products to show.'),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = AppTheme.s12;
            final columns = constraints.maxWidth.isFinite ? ((constraints.maxWidth + gap) / (380 + gap)).floor().clamp(1, 3) : 1;
            return Column(
              children: [
                for (var i = 0; i < products.length; i += columns)
                  Padding(
                    padding: EdgeInsets.only(bottom: i + columns < products.length ? gap : 0),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var j = 0; j < columns; j++) ...[
                            if (j > 0) const SizedBox(width: gap),
                            Expanded(
                              child: i + j < products.length
                                  ? _StockCard(product: products[i + j], onTap: () => _stockSheet(context, products[i + j]))
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  void _stockSheet(BuildContext context, BarProduct p) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: _StockSheet(product: p),
      ),
    );
  }
}

/// 6870 -> "6,870 ml".
String _mlText(int ml) => '${ml.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')} ml';

/// The "Low only" filter: a pill that fills when it is on.
class _LowOnlyPill extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;
  const _LowOnlyPill({required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppTheme.danger : AppTheme.muted;
    return Material(
      color: selected ? AppTheme.danger.withValues(alpha: 0.1) : AppTheme.card,
      shape: StadiumBorder(side: BorderSide(color: selected ? AppTheme.danger.withValues(alpha: 0.4) : AppTheme.border)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(selected ? Icons.check_circle_rounded : Icons.warning_amber_rounded, size: 16, color: color),
              const SizedBox(width: 6),
              Text('Low only', style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }
}

/// One bottle product with every number labelled: stock in bottles, the total
/// in ml, the bottle size and the level that raises the Low alert.
class _StockCard extends StatelessWidget {
  final BarProduct product;
  final VoidCallback onTap;
  const _StockCard({required this.product, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = product;
    final negative = p.stockMl < 0;
    final flagged = p.isLow || negative;
    final alert = p.effectiveLowStockMl;
    Widget stat(String label, String value, {Color? color}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: AppTheme.muted, fontSize: 10.5, fontWeight: FontWeight.w600, letterSpacing: 0.6)),
        const SizedBox(height: 3),
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color ?? AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 13.5)),
      ],
    );
    final alertColor = flagged ? AppTheme.danger : null;
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: flagged ? AppTheme.danger.withValues(alpha: 0.35) : AppTheme.border),
        boxShadow: [BoxShadow(color: const Color(0xFF16212E).withValues(alpha: 0.05), blurRadius: 14, offset: const Offset(0, 4))],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: AppTheme.sidebarBrandWash.withValues(alpha: 0.45),
          child: Padding(
            padding: const EdgeInsets.all(AppTheme.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w600, fontSize: 14.5, height: 1.25)),
                          if ((p.brand ?? '').isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(p.brand!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.muted, fontSize: 12.5)),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    if (negative)
                      const BarChip('Below zero', color: AppTheme.danger)
                    else if (p.isLow)
                      const BarChip('Low', color: AppTheme.danger)
                    else
                      const BarChip('OK', color: AppTheme.vacant),
                  ],
                ),
                const SizedBox(height: AppTheme.s12),
                const Divider(height: 1, color: AppTheme.border),
                const SizedBox(height: AppTheme.s12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: stat('IN STOCK', p.stockText, color: alertColor)),
                    Expanded(flex: 4, child: stat('TOTAL', _mlText(p.stockMl), color: alertColor)),
                    Expanded(flex: 3, child: stat('BOTTLE', _mlText(p.bottleMl))),
                  ],
                ),
                const SizedBox(height: AppTheme.s12),
                Row(
                  children: [
                    Icon(Icons.notifications_none_rounded, size: 14, color: alert == null ? AppTheme.muted : AppTheme.text),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        alert == null ? 'No low-stock alert set' : 'Alerts below ${_mlText(alert)}',
                        style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                      ),
                    ),
                    const Text('Update stock', style: TextStyle(color: AppTheme.accent, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    const Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.accent),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StockSheet extends ConsumerStatefulWidget {
  final BarProduct product;

  const _StockSheet({required this.product});

  @override
  ConsumerState<_StockSheet> createState() => _StockSheetState();
}

class _StockSheetState extends ConsumerState<_StockSheet> {
  String _reason = 'PURCHASE';
  String _direction = 'ADD';
  final _bottles = TextEditingController();
  final _ml = TextEditingController();
  final _note = TextEditingController();
  late final _limit = TextEditingController(text: widget.product.lowStockMl == null ? '' : '${widget.product.lowStockMl}');
  String? _error;
  List<BarMovement>? _moves;

  @override
  void dispose() {
    _bottles.dispose();
    _ml.dispose();
    _note.dispose();
    _limit.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final b = int.tryParse(_bottles.text.trim()) ?? 0;
    final m = int.tryParse(_ml.text.trim()) ?? 0;
    if (b <= 0 && m <= 0) return setState(() => _error = 'Enter bottles or ml.');
    final vm = ref.read(barSetupViewModelProvider.notifier);
    final ok = await vm.adjustStock(widget.product.id, {
      'reason': _reason,
      if (_reason == 'ADJUSTMENT') 'direction': _direction,
      'bottles': b,
      'ml': m,
      if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
    });
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      final message = ref.read(barSetupViewModelProvider).error;
      setState(() => _error = message);
      if (isStockShortage(message)) await showStockShortDialog(context, message!);
    }
  }

  Future<void> _saveLimit() async {
    final v = int.tryParse(_limit.text.trim());
    final ok = await ref.read(barSetupViewModelProvider.notifier).updateProduct(widget.product.id, {
      'name': widget.product.name,
      'bottleMl': widget.product.bottleMl,
      'lowStockMl': v,
    });
    if (!mounted) return;
    barSnack(context, ok ? 'Alert limit saved.' : 'Could not save the limit.');
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
            Text('In stock: ${p.stockText} (${p.stockMl} ml) · bottle ${p.bottleMl} ml', style: const TextStyle(color: AppTheme.muted)),
            const SizedBox(height: AppTheme.s12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'PURCHASE', label: Text('Receive')),
                ButtonSegment(value: 'WASTAGE', label: Text('Wastage')),
                ButtonSegment(value: 'ADJUSTMENT', label: Text('Adjust')),
              ],
              selected: {_reason},
              onSelectionChanged: (s) => setState(() => _reason = s.first),
            ),
            if (_reason == 'ADJUSTMENT')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<String>(
                  segments: const [ButtonSegment(value: 'ADD', label: Text('Add')), ButtonSegment(value: 'REMOVE', label: Text('Remove'))],
                  selected: {_direction},
                  onSelectionChanged: (s) => setState(() => _direction = s.first),
                ),
              ),
            const SizedBox(height: AppTheme.s8),
            Row(
              children: [
                Expanded(child: NeuField(controller: _bottles, label: 'Bottles', keyboardType: TextInputType.number, dense: true)),
                const SizedBox(width: 8),
                Expanded(child: NeuField(controller: _ml, label: 'ml', keyboardType: TextInputType.number, dense: true)),
              ],
            ),
            const SizedBox(height: 8),
            NeuField(controller: _note, label: 'Note (optional)', dense: true),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_error!, style: const TextStyle(color: AppTheme.danger))),
            const SizedBox(height: AppTheme.s8),
            NeuButton(primary: true, expand: true, onPressed: _save, child: const Text('Save stock')),
            const Divider(height: 28),
            Row(
              children: [
                Expanded(child: NeuField(controller: _limit, label: 'Low-stock alert (ml)', keyboardType: TextInputType.number, dense: true)),
                const SizedBox(width: 8),
                NeuButton(onPressed: _saveLimit, child: const Text('Save limit')),
              ],
            ),
            TextButton(
              onPressed: () async {
                final m = await ref.read(barSetupViewModelProvider.notifier).movements(p.id);
                if (mounted) setState(() => _moves = m);
              },
              child: const Text('Show stock history'),
            ),
            if (_moves != null)
              for (final m in _moves!.take(30))
                Text('${m.reason} · ${m.changeMl > 0 ? '+' : ''}${m.changeMl} ml → ${m.balanceAfter} ml${(m.note ?? '').isEmpty ? '' : ' · ${m.note}'}', style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── menu ─────────────────────────────

class _MenuTab extends ConsumerWidget {
  final BarMenu menu;

  const _MenuTab({required this.menu});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(barSetupViewModelProvider.notifier);
    String catName(int? id) => menu.categories.where((c) => c.id == id).map((c) => c.name).firstOrNull ?? 'No category';

    Future<void> nameDialog({BarCategory? cat}) async {
      final c = TextEditingController(text: cat?.name ?? '');
      final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(cat == null ? 'New category' : 'Rename category'),
          content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(labelText: 'Name')),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save'))],
        ),
      );
      if (name == null || name.isEmpty) return;
      final ok = await vm.saveCategory(name, id: cat?.id, isActive: cat?.isActive);
      if (context.mounted && !ok) barSnack(context, ref.read(barSetupViewModelProvider).error ?? 'Could not save.');
    }

    Future<void> priceDialog(BarProduct p, BarSize s) async {
      final c = TextEditingController(text: s.price.toStringAsFixed(0));
      final v = await showDialog<double>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${p.name} · ${s.label} price'),
          content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Price')),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(ctx, double.tryParse(c.text.trim())), child: const Text('Save'))],
        ),
      );
      if (v != null) await vm.updateSize(s.id, {'price': v});
    }

    // One product: name, its category and edit up top, then one tidy line per
    // size (label, volume, price, today's switch, change price).
    Widget productCard(BarProduct p) => NeuCard(
      padding: const EdgeInsets.fromLTRB(AppTheme.s12, AppTheme.s8, AppTheme.s8, AppTheme.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.isActive ? AppTheme.heading : AppTheme.muted),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: AppTheme.accent.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(999)),
                child: Text(catName(p.categoryId), style: const TextStyle(color: AppTheme.accent, fontSize: 11.5, fontWeight: FontWeight.w600)),
              ),
              IconButton(
                tooltip: 'Edit product',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.edit_rounded, size: 17),
                onPressed: () => _productDialog(context, ref, menu, product: p),
              ),
            ],
          ),
          const Divider(height: 1, color: AppTheme.border),
          for (final s in p.sizes)
            SizedBox(
              height: 38,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s.isActive ? s.label : '${s.label} · removed',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: s.isActive ? AppTheme.heading : AppTheme.muted),
                    ),
                  ),
                  SizedBox(
                    width: 58,
                    child: Text('${s.ml} ml', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12.5, color: AppTheme.muted)),
                  ),
                  SizedBox(
                    width: 66,
                    child: Text(
                      formatPrice(s.price),
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: s.isActive ? AppTheme.heading : AppTheme.muted),
                    ),
                  ),
                  Tooltip(
                    message: s.isAvailable ? 'Available today (tap to mark out)' : 'Out today',
                    child: Transform.scale(
                      scale: 0.72,
                      child: Switch(
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        value: s.isAvailable,
                        onChanged: s.isActive ? (v) => vm.updateSize(s.id, {'isAvailable': v}) : null,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Change price',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.payments_outlined, size: 18),
                    onPressed: () => priceDialog(p, s),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, box) {
        final gutter = AppTheme.gutter(context);
        // By the pane's own width: a phone is one column, a tablet two, a wide window three.
        final cols = box.maxWidth >= 1180 ? 3 : (box.maxWidth >= 720 ? 2 : 1);
        const gap = AppTheme.s8;
        final cardWidth = (box.maxWidth - gutter * 2 - gap * (cols - 1)) / cols;
        return ListView(
          padding: EdgeInsets.all(gutter),
          children: [
            // Categories and the add button share a line (wrapping on a phone).
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final c in menu.categories)
                  InputChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(c.name),
                    onPressed: () => nameDialog(cat: c),
                    onDeleted: () async {
                      if (await barConfirm(context, title: 'Delete ${c.name}?', message: 'Its products move to “No category”.', confirmLabel: 'Delete')) {
                        await vm.deleteCategory(c.id);
                      }
                    },
                  ),
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Category'),
                  onPressed: () => nameDialog(),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.sidebarBrand,
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => _productDialog(context, ref, menu),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add product', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s12),
            Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [for (final p in menu.products) SizedBox(width: cardWidth, child: productCard(p))],
            ),
          ],
        );
      },
    );
  }
}

/// New product (with sizes and opening stock) or edit one's details.
Future<void> _productDialog(BuildContext context, WidgetRef ref, BarMenu menu, {BarProduct? product}) async {
  final name = TextEditingController(text: product?.name ?? '');
  final brand = TextEditingController(text: product?.brand ?? '');
  final bottle = TextEditingController(text: '${product?.bottleMl ?? 750}');
  final opening = TextEditingController();
  final low = TextEditingController(text: product?.lowStockMl == null ? '' : '${product!.lowStockMl}');
  int? cat = product?.categoryId;
  bool active = product?.isActive ?? true;
  // Quick-add sizes for a new product: ml -> price text.
  final sizes = <int, TextEditingController>{};
  String? error;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text(product == null ? 'Add product' : 'Edit product'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
                TextField(controller: brand, decoration: const InputDecoration(labelText: 'Brand (optional)')),
                DropdownButtonFormField<int?>(
                  initialValue: cat,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [const DropdownMenuItem(value: null, child: Text('No category')), for (final c in menu.categories) DropdownMenuItem(value: c.id, child: Text(c.name))],
                  onChanged: (v) => setS(() => cat = v),
                ),
                TextField(controller: bottle, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Bottle size (ml)')),
                TextField(controller: low, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Low-stock alert (ml, optional)')),
                if (product == null) ...[
                  TextField(controller: opening, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Opening bottles')),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final ml in const [30, 60, 90, 180])
                        FilterChip(
                          label: Text('$ml ml'),
                          selected: sizes.containsKey(ml),
                          onSelected: (v) => setS(() => v ? sizes[ml] = TextEditingController() : sizes.remove(ml)),
                        ),
                    ],
                  ),
                  for (final e in sizes.entries)
                    TextField(controller: e.value, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Price for ${e.key} ml')),
                ] else
                  SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Active'), value: active, onChanged: (v) => setS(() => active = v)),
                if (error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(error!, style: const TextStyle(color: AppTheme.danger))),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () async {
              final b = int.tryParse(bottle.text.trim());
              if (name.text.trim().isEmpty || b == null || b <= 0) return setS(() => error = 'Name and bottle size are required.');
              final body = <String, dynamic>{
                'name': name.text.trim(),
                'brand': brand.text.trim().isEmpty ? null : brand.text.trim(),
                'categoryId': cat,
                'bottleMl': b,
                'lowStockMl': int.tryParse(low.text.trim()),
                if (product != null) 'isActive': active,
                if (product == null) ...{
                  'openingBottles': int.tryParse(opening.text.trim()) ?? 0,
                  'sizes': [
                    for (final e in sizes.entries)
                      if (double.tryParse(e.value.text.trim()) != null) {'label': '${e.key} ml', 'ml': e.key, 'price': double.parse(e.value.text.trim())},
                  ],
                },
              };
              final vm = ref.read(barSetupViewModelProvider.notifier);
              final ok = product == null ? await vm.createProduct(body) : await vm.updateProduct(product.id, body);
              if (!ctx.mounted) return;
              if (ok) {
                Navigator.pop(ctx);
              } else {
                setS(() => error = ref.read(barSetupViewModelProvider).error);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}

// ───────────────────────────── settings ─────────────────────────────

class _SettingsTab extends ConsumerStatefulWidget {
  final BarSettings settings;

  const _SettingsTab({required this.settings});

  @override
  ConsumerState<_SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends ConsumerState<_SettingsTab> {
  late final _tax = TextEditingController(text: widget.settings.taxPercent.toString());
  late final _low = TextEditingController(text: widget.settings.defaultLowStockMl?.toString() ?? '');

  @override
  void dispose() {
    _tax.dispose();
    _low.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final tax = double.tryParse(_tax.text.trim());
    if (tax == null || tax < 0 || tax > 100) return barSnack(context, 'Tax must be between 0 and 100.');
    final ok = await ref.read(barSetupViewModelProvider.notifier).saveSettings(taxPercent: tax, defaultLowStockMl: int.tryParse(_low.text.trim()));
    if (!mounted) return;
    barSnack(context, ok ? 'Settings saved.' : (ref.read(barSetupViewModelProvider).error ?? 'Could not save.'));
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: EdgeInsets.all(AppTheme.gutter(context)),
    children: [
      BarSection(
        title: 'Bar settings',
        child: Column(
          children: [
            NeuField(controller: _tax, label: 'Bar tax % (included in drink prices)', keyboardType: const TextInputType.numberWithOptions(decimal: true), dense: true),
            const SizedBox(height: 8),
            NeuField(controller: _low, label: 'Default low-stock alert (ml)', keyboardType: TextInputType.number, dense: true),
            const SizedBox(height: AppTheme.s12),
            NeuButton(primary: true, expand: true, onPressed: _save, child: const Text('Save settings')),
          ],
        ),
      ),
    ],
  );
}
