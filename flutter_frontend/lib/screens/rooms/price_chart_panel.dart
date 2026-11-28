import 'package:flutter/material.dart';
import '../../widgets/compact_date_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/category.dart';
import '../../domain/models/season.dart';
import '../../domain/models/switchable_charge_listing.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';

/// The rate chart — categories, booking extras and seasons — the same three
/// sections web's PriceChartPanel.jsx shows, against the same three
/// endpoints (/categories, /switchable-charges, /seasons).
class PriceChartPanel extends ConsumerWidget {
  const PriceChartPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(roomsViewModelProvider);

    final categories = _Section(
      icon: Icons.category_rounded,
      title: 'Categories',
      hint: 'Base price is the cheapest version of that room',
      child: _CategoriesSection(categories: state.categories),
    );
    final extras = _Section(
      icon: Icons.local_offer_rounded,
      title: 'Booking extras',
      hint: 'Optional add-ons staff can check off for a guest',
      child: _ChargesSection(charges: state.switchableCharges),
    );
    final seasons = _Section(
      icon: Icons.calendar_month_rounded,
      title: 'Seasons',
      hint: 'Paint festivals and weekends onto the calendar',
      child: _SeasonsSection(seasons: state.seasons),
    );
    const gap = SizedBox(height: AppTheme.s12);

    return RefreshIndicator(
      onRefresh: () => ref.read(roomsViewModelProvider.notifier).loadAll(),
      color: AppTheme.accent,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: LayoutBuilder(
            builder: (context, c) {
              // Two columns once there is room (categories + seasons | extras);
              // a single column on phone and narrow windows.
              final wide = c.maxWidth >= 800;
              final pad = wide ? AppTheme.s16 : AppTheme.s12;
              return ListView(
                padding: EdgeInsets.fromLTRB(pad, AppTheme.s8, pad, AppTheme.s24),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: Column(children: [categories, gap, seasons])),
                        const SizedBox(width: AppTheme.s16),
                        Expanded(child: extras),
                      ],
                    )
                  else ...[categories, gap, extras, gap, seasons],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

// ── Section shell ────────────────────────────────────────────────────────────

class _Section extends StatelessWidget {
  final IconData icon;
  final String title;
  final String hint;
  final Widget child;

  const _Section({
    required this.icon,
    required this.title,
    required this.hint,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return NeuCard(
      radius: AppTheme.rLarge,
      padding: const EdgeInsets.all(AppTheme.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppTheme.accent, Color(0xFF10499A)],
                  ),
                  borderRadius: BorderRadius.circular(AppTheme.rSmall),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x2A1457AD),
                      offset: Offset(0, 2),
                      blurRadius: 5,
                    ),
                  ],
                ),
                child: Icon(icon, size: 14, color: Colors.white),
              ),
              const SizedBox(width: AppTheme.s8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: AppTheme.heading,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      hint,
                      style: const TextStyle(color: AppTheme.muted, fontSize: 11),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s8),
          child,
        ],
      ),
    );
  }
}

/// A compact, card-styled item row — an icon badge, a name (with an
/// "Inactive" pill when relevant) and an optional subtitle on the left, the
/// value on the right, and edit/delete tucked into one overflow menu instead
/// of two separate icon buttons crowding the row.
class _Row extends StatelessWidget {
  final IconData icon;
  final String name;
  final String? subtitle;
  final bool? isActive;
  final String value;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _Row({
    required this.icon,
    required this.name,
    this.subtitle,
    this.isActive,
    required this.value,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppTheme.accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppTheme.rSmall - 2),
            ),
            child: Icon(icon, size: 13, color: AppTheme.accent),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontSize: 13,
                            ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isActive == false) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppTheme.muted.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text('Inactive', style: TextStyle(color: AppTheme.muted, fontSize: 10)),
                      ),
                    ],
                  ],
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: const TextStyle(color: AppTheme.muted, fontSize: 11),
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: const TextStyle(
              color: AppTheme.heading,
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
          NeuRowMenu(onEdit: onEdit, onDelete: onDelete),
        ],
      ),
    );
  }
}

/// A compact "+ Add …" row that expands a section's add/edit form on tap —
/// keeps the form's fields off-screen until the user actually wants to add
/// something, instead of always eating vertical space at the bottom of the
/// list.
class _AddToggleRow extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _AddToggleRow({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.rSmall),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppTheme.accent.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(AppTheme.rSmall),
          border: Border.all(color: AppTheme.accent.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.add, size: 16, color: AppTheme.accent),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(color: AppTheme.accent, fontWeight: FontWeight.w600, fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

Future<void> _say(BuildContext context, String message) async {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), backgroundColor: AppTheme.heading),
  );
}

Future<bool> _confirmDeleteChoice(
  BuildContext context, {
  required String title,
  required bool isActive,
}) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppTheme.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.rLarge)),
    ),
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: AppTheme.s16),
          Text('Delete $title', style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w400, fontSize: 16)),
          const SizedBox(height: AppTheme.s16),
          ListTile(
            title: Text(isActive ? 'Deactivate' : 'Activate'),
            subtitle: Text(
              isActive
                  ? 'Hide it from new bookings/rooms, but keep its history.'
                  : 'Make it available again.',
            ),
            onTap: () => Navigator.pop(context, 'deactivate'),
          ),
          ListTile(
            title: const Text('Permanently delete', style: TextStyle(color: AppTheme.danger)),
            subtitle: const Text("Remove it completely. This can't be undone, and only works if it's unused."),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
          const SizedBox(height: AppTheme.s8),
        ],
      ),
    ),
  );
  return choice == 'delete';
}

// ── Add / edit popup ─────────────────────────────────────────────────────────

/// The frame every add/edit popup shares: title, close, inline error, the
/// fields (labelled, one per row unless the caller pairs them) and a
/// Cancel / Save footer. A dialog on tablet+, a bottom sheet on a phone
/// (see [showAppDialog]).
class _FormFrame extends ConsumerWidget {
  final String title;
  final String subtitle;
  final ValueNotifier<String?> error;
  final List<Widget> fields;
  final bool editing;
  final VoidCallback onSubmit;

  const _FormFrame({
    required this.title,
    required this.subtitle,
    required this.error,
    required this.fields,
    required this.editing,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final submitting = ref.watch(roomsViewModelProvider.select((s) => s.submitting));
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTheme.s16, AppTheme.s16, AppTheme.s16, AppTheme.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 17),
                    ),
                    const SizedBox(height: 2),
                    Text(subtitle, style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Close',
                onPressed: submitting ? null : () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, color: AppTheme.muted, size: 20),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s12),
          ValueListenableBuilder<String?>(
            valueListenable: error,
            builder: (context, msg, _) => msg == null
                ? const SizedBox.shrink()
                : Container(
                    margin: const EdgeInsets.only(bottom: AppTheme.s12),
                    padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
                    decoration: BoxDecoration(
                      color: AppTheme.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(AppTheme.rSmall),
                      border: Border.all(color: AppTheme.danger.withValues(alpha: 0.3)),
                    ),
                    child: Text(msg, style: const TextStyle(color: AppTheme.danger, fontSize: 13)),
                  ),
          ),
          for (var i = 0; i < fields.length; i++) ...[
            if (i > 0) const SizedBox(height: AppTheme.s12),
            fields[i],
          ],
          const SizedBox(height: AppTheme.s16),
          Row(
            children: [
              Expanded(
                child: NeuButton(
                  onPressed: submitting ? null : () => Navigator.of(context).pop(),
                  padding: const EdgeInsets.symmetric(vertical: AppTheme.s12),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              Expanded(
                flex: 2,
                child: NeuButton(
                  primary: true,
                  onPressed: submitting ? null : onSubmit,
                  padding: const EdgeInsets.symmetric(vertical: AppTheme.s12),
                  child: Text(editing ? 'Save changes' : 'Add'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Two fields side by side on a wide popup, stacked on a narrow phone.
class _Pair extends StatelessWidget {
  final Widget a;
  final Widget b;
  const _Pair(this.a, this.b);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) {
          if (c.maxWidth < 340) {
            return Column(children: [a, const SizedBox(height: AppTheme.s12), b]);
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: AppTheme.s12),
              Expanded(child: b),
            ],
          );
        },
      );
}

// ── Categories ───────────────────────────────────────────────────────────────

class _CategoriesSection extends ConsumerStatefulWidget {
  final List<RoomCategory> categories;
  const _CategoriesSection({required this.categories});

  @override
  ConsumerState<_CategoriesSection> createState() => _CategoriesSectionState();
}

class _CategoriesSectionState extends ConsumerState<_CategoriesSection> {
  final _name = TextEditingController();
  final _price = TextEditingController();
  final _tapeOrder = TextEditingController();
  final _error = ValueNotifier<String?>(null);
  int? _editingId;

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _tapeOrder.dispose();
    _error.dispose();
    super.dispose();
  }

  /// Opens the popup, blank for a new category or filled from [c] to edit.
  Future<void> _open([RoomCategory? c]) async {
    _editingId = c?.id;
    _name.text = c?.name ?? '';
    _price.text = c != null ? '${c.basePrice}' : '';
    _tapeOrder.text = c?.tapeOrder != null ? '${c!.tapeOrder}' : '';
    _error.value = null;
    await showAppDialog<void>(context, builder: _form);
    _editingId = null;
  }

  Future<void> _submit(BuildContext dialogContext) async {
    if (_name.text.trim().isEmpty) {
      _error.value = 'Enter a category name.';
      return;
    }
    final price = num.tryParse(_price.text.trim());
    if (price == null || price <= 0) {
      _error.value = 'Enter a base price greater than 0.';
      return;
    }
    final tapeOrderText = _tapeOrder.text.trim();
    final tapeOrder = tapeOrderText.isEmpty ? null : int.tryParse(tapeOrderText);
    if (tapeOrderText.isNotEmpty && (tapeOrder == null || tapeOrder < 1)) {
      _error.value = 'Tape chart order must be a whole number of 1 or more.';
      return;
    }
    final vm = ref.read(roomsViewModelProvider.notifier);
    final ok = await vm.saveCategory(
      id: _editingId,
      name: _name.text.trim(),
      basePrice: price,
      tapeOrder: tapeOrder,
    );
    if (ok) {
      if (dialogContext.mounted) Navigator.of(dialogContext).pop();
    } else {
      _error.value = ref.read(roomsViewModelProvider).error ?? 'Could not save the category.';
    }
  }

  Future<void> _delete(RoomCategory c) async {
    final permanent = await _confirmDeleteChoice(context, title: c.name, isActive: c.isActive);
    final vm = ref.read(roomsViewModelProvider.notifier);
    final ok = permanent ? await vm.deleteCategory(c.id) : await vm.setCategoryActive(c.id, !c.isActive);
    if (!mounted) return;
    if (!ok) _say(context, ref.read(roomsViewModelProvider).error ?? 'Could not update this category.');
  }

  Widget _form(BuildContext ctx) => _FormFrame(
        title: _editingId != null ? 'Edit category' : 'Add category',
        subtitle: 'Base price is the cheapest version of that room.',
        error: _error,
        editing: _editingId != null,
        onSubmit: () => _submit(ctx),
        fields: [
          NeuField(
            controller: _name,
            label: 'Category name',
            hint: 'e.g. Deluxe',
            required: true,
            forceCapitalizeWords: true,
          ),
          _Pair(
            NeuField(
              controller: _price,
              label: 'Base price (₹)',
              hint: '1500',
              required: true,
              keyboardType: TextInputType.number,
            ),
            NeuField(
              controller: _tapeOrder,
              label: 'Tape chart order',
              hint: 'Optional',
              keyboardType: TextInputType.number,
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final c in widget.categories)
          _Row(
            icon: Icons.category_outlined,
            name: c.name,
            isActive: c.isActive,
            value: formatPrice(c.basePrice),
            onEdit: () => _open(c),
            onDelete: () => _delete(c),
          ),
        const SizedBox(height: AppTheme.s8),
        _AddToggleRow(label: 'Add category', onTap: _open),
      ],
    );
  }
}

// ── Booking extras ───────────────────────────────────────────────────────────

class _ChargesSection extends ConsumerStatefulWidget {
  final List<SwitchableChargeListing> charges;
  const _ChargesSection({required this.charges});

  @override
  ConsumerState<_ChargesSection> createState() => _ChargesSectionState();
}

class _ChargesSectionState extends ConsumerState<_ChargesSection> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  final _error = ValueNotifier<String?>(null);
  int? _editingId;
  int? _hiddenWhenChargeId;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _error.dispose();
    super.dispose();
  }

  Future<void> _open([SwitchableChargeListing? c]) async {
    _editingId = c?.id;
    _name.text = c?.name ?? '';
    _amount.text = c != null ? '${c.chargePerNight}' : '';
    _hiddenWhenChargeId = c?.hiddenWhenChargeId;
    _error.value = null;
    await showAppDialog<void>(context, builder: _form);
    _editingId = null;
    _hiddenWhenChargeId = null;
  }

  Future<void> _submit(BuildContext dialogContext) async {
    if (_name.text.trim().isEmpty) {
      _error.value = 'Enter a charge name.';
      return;
    }
    final amount = num.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      _error.value = 'Enter an amount greater than 0.';
      return;
    }
    final vm = ref.read(roomsViewModelProvider.notifier);
    final ok = await vm.saveSwitchableCharge(
      id: _editingId,
      name: _name.text.trim(),
      chargePerNight: amount,
      hiddenWhenChargeId: _hiddenWhenChargeId,
    );
    if (ok) {
      if (dialogContext.mounted) Navigator.of(dialogContext).pop();
    } else {
      _error.value = ref.read(roomsViewModelProvider).error ?? 'Could not save the extra.';
    }
  }

  Future<void> _delete(SwitchableChargeListing c) async {
    final permanent = await _confirmDeleteChoice(context, title: c.name, isActive: c.isActive);
    final vm = ref.read(roomsViewModelProvider.notifier);
    final ok = permanent ? await vm.deleteSwitchableCharge(c.id) : await vm.setSwitchableChargeActive(c.id, !c.isActive);
    if (!mounted) return;
    if (!ok) _say(context, ref.read(roomsViewModelProvider).error ?? 'Could not update this extra.');
  }

  /// " · hidden when AC is ticked" — the one-way rule, named on the row.
  String _hiddenNote(SwitchableChargeListing c) {
    if (c.hiddenWhenChargeId == null) return '';
    String? other;
    for (final o in widget.charges) {
      if (o.id == c.hiddenWhenChargeId) other = o.name;
    }
    return ' · hidden when ${other ?? 'another extra'} is ticked';
  }

  Widget _form(BuildContext ctx) {
    final hideChoices = widget.charges.where((c) => c.isActive && c.id != _editingId).toList();
    return _FormFrame(
      title: _editingId != null ? 'Edit extra' : 'Add extra',
      subtitle: 'An optional add-on staff can check off for a guest.',
      error: _error,
      editing: _editingId != null,
      onSubmit: () => _submit(ctx),
      fields: [
        _Pair(
          NeuField(
            controller: _name,
            label: 'Extra name',
            hint: 'e.g. AC',
            required: true,
            forceCapitalizeWords: true,
          ),
          NeuField(
            controller: _amount,
            label: 'Charge (₹ per night)',
            hint: '200',
            required: true,
            keyboardType: TextInputType.number,
          ),
        ),
        if (hideChoices.isNotEmpty)
          StatefulBuilder(
            builder: (context, setD) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Hide this extra when…',
                  style: TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppTheme.s4),
                NeuPressed(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 3),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int?>(
                      value: hideChoices.any((c) => c.id == _hiddenWhenChargeId) ? _hiddenWhenChargeId : null,
                      isExpanded: true,
                      dropdownColor: AppTheme.card,
                      borderRadius: BorderRadius.circular(AppTheme.rMedium),
                      icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppTheme.muted),
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('Never hide', style: TextStyle(fontSize: 14)),
                        ),
                        for (final c in hideChoices)
                          DropdownMenuItem<int?>(
                            value: c.id,
                            child: Text('${c.name} is ticked', style: const TextStyle(fontSize: 14)),
                          ),
                      ],
                      onChanged: (id) => setD(() => _hiddenWhenChargeId = id),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final c in widget.charges)
          _Row(
            icon: Icons.local_offer_outlined,
            name: c.name,
            isActive: c.isActive,
            value: '${formatPrice(c.chargePerNight)}/night${_hiddenNote(c)}',
            onEdit: () => _open(c),
            onDelete: () => _delete(c),
          ),
        const SizedBox(height: AppTheme.s8),
        _AddToggleRow(label: 'Add extra', onTap: _open),
      ],
    );
  }
}

// ── Seasons ──────────────────────────────────────────────────────────────────

class _SeasonsSection extends ConsumerStatefulWidget {
  final List<Season> seasons;
  const _SeasonsSection({required this.seasons});

  @override
  ConsumerState<_SeasonsSection> createState() => _SeasonsSectionState();
}

class _SeasonsSectionState extends ConsumerState<_SeasonsSection> {
  final _name = TextEditingController();
  final _adjustment = TextEditingController();
  final _startText = TextEditingController();
  final _endText = TextEditingController();
  final _error = ValueNotifier<String?>(null);
  DateTime _startDate = DateTime.now();
  DateTime _endDate = DateTime.now();
  int? _editingId;

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  void dispose() {
    _name.dispose();
    _adjustment.dispose();
    _startText.dispose();
    _endText.dispose();
    _error.dispose();
    super.dispose();
  }

  void _syncDates() {
    _startText.text = _iso(_startDate);
    _endText.text = _iso(_endDate);
  }

  Future<void> _open([Season? s]) async {
    _editingId = s?.id;
    _name.text = s?.name ?? '';
    _adjustment.text = s != null ? '${s.adjustmentPercent}' : '';
    _startDate = (s != null ? DateTime.tryParse(s.startDate) : null) ?? DateTime.now();
    _endDate = (s != null ? DateTime.tryParse(s.endDate) : null) ?? DateTime.now();
    _syncDates();
    _error.value = null;
    await showAppDialog<void>(context, builder: _form);
    _editingId = null;
  }

  Future<void> _pickDate({required bool start}) async {
    final earliest = DateTime.now().subtract(const Duration(days: 365));
    final firstDate = start ? earliest : _startDate;
    var initialDate = start ? _startDate : _endDate;
    if (initialDate.isBefore(firstDate)) initialDate = firstDate;
    final picked = await showAppDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: DateTime.now().add(const Duration(days: 730)),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: AppTheme.accent,
            onPrimary: Colors.white,
            surface: AppTheme.bg,
            onSurface: AppTheme.heading,
          ),
        ),
        child: child!,
      ),
    );
    if (picked == null) return;
    if (start) {
      _startDate = picked;
      if (_endDate.isBefore(_startDate)) _endDate = _startDate;
    } else {
      _endDate = picked;
    }
    _syncDates();
  }

  Future<void> _submit(BuildContext dialogContext) async {
    if (_name.text.trim().isEmpty) {
      _error.value = 'Enter a season name.';
      return;
    }
    final adjustment = num.tryParse(_adjustment.text.trim());
    if (adjustment == null) {
      _error.value = 'Enter an adjustment percentage.';
      return;
    }
    if (_endDate.isBefore(_startDate)) {
      _error.value = 'End date must be on or after the start date.';
      return;
    }
    final vm = ref.read(roomsViewModelProvider.notifier);
    final ok = await vm.saveSeason(
      id: _editingId,
      name: _name.text.trim(),
      startDate: _iso(_startDate),
      endDate: _iso(_endDate),
      adjustmentPercent: adjustment,
    );
    if (ok) {
      if (dialogContext.mounted) Navigator.of(dialogContext).pop();
    } else {
      _error.value = ref.read(roomsViewModelProvider).error ?? 'Could not save the season.';
    }
  }

  Future<void> _delete(Season s) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.bg,
        title: Text('Delete ${s.name}?', style: const TextStyle(color: AppTheme.heading)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (sure != true) return;
    final ok = await ref.read(roomsViewModelProvider.notifier).deleteSeason(s.id);
    if (!mounted) return;
    if (!ok) _say(context, ref.read(roomsViewModelProvider).error ?? 'Could not delete this season.');
  }

  Widget _dateField(TextEditingController c, String label, bool start) => NeuField(
        controller: c,
        label: label,
        readOnly: true,
        required: true,
        onTap: () => _pickDate(start: start),
        suffix: const Icon(Icons.calendar_today_rounded, size: 16, color: AppTheme.muted),
      );

  Widget _form(BuildContext ctx) => _FormFrame(
        title: _editingId != null ? 'Edit season' : 'Add season',
        subtitle: 'Paint a festival or weekend onto the calendar.',
        error: _error,
        editing: _editingId != null,
        onSubmit: () => _submit(ctx),
        fields: [
          NeuField(
            controller: _name,
            label: 'Season name',
            hint: 'e.g. Diwali',
            required: true,
            forceCapitalizeWords: true,
          ),
          _Pair(
            _dateField(_startText, 'Start date', true),
            _dateField(_endText, 'End date', false),
          ),
          NeuField(
            controller: _adjustment,
            label: 'Price adjustment (%)',
            hint: 'e.g. 25 for +25%, -10 for a discount',
            required: true,
            keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final s in widget.seasons)
          _Row(
            icon: Icons.calendar_month_outlined,
            name: s.name,
            subtitle: '${s.startDate} → ${s.endDate}',
            value: '${s.adjustmentPercent > 0 ? '+' : ''}${s.adjustmentPercent}%',
            onEdit: () => _open(s),
            onDelete: () => _delete(s),
          ),
        const SizedBox(height: AppTheme.s8),
        _AddToggleRow(label: 'Add season', onTap: _open),
      ],
    );
  }
}
