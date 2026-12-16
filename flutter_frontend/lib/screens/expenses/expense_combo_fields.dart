import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/asset.dart' show Vendor;
import '../../domain/models/expense.dart' show expenseTitleOptions;
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/neu.dart';
import '../theme.dart';

/// A text field that suggests as you type and lets you pick or keep typing a
/// new value — mirrors CategoryField in ExpensesPanel.jsx (a styled
/// stand-in for a native `<datalist>`). A category only exists once it has
/// been typed or picked here and used to save an expense; there is no
/// separate "manage categories" screen, so this is the only place one gets
/// named.
class CategoryComboField extends StatefulWidget {
  final TextEditingController controller;
  final List<String> options;
  final String label;
  final bool required;
  final String? errorText;
  final String hint;
  final FocusNode? focusNode;
  final TextCapitalization textCapitalization;

  const CategoryComboField({
    super.key,
    required this.controller,
    required this.options,
    this.label = 'Category',
    this.required = true,
    this.errorText,
    this.hint = 'Utilities, Repairs, Salaries…',
    this.focusNode,
    this.textCapitalization = TextCapitalization.none,
  });

  @override
  State<CategoryComboField> createState() => _CategoryComboFieldState();
}

class _CategoryComboFieldState extends State<CategoryComboField> {
  // Owned here, not created inline in build() — a fresh FocusNode on every
  // rebuild (a StatelessWidget's build fires often in a form with several
  // setState calls) would break RawAutocomplete's own focus tracking mid-
  // interaction, which is what made a tapped suggestion sometimes fail to
  // actually land in the field.
  late final _focusNode = widget.focusNode ?? FocusNode();

  @override
  void dispose() {
    if (widget.focusNode == null) _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final options = widget.options;
    final label = widget.label;
    final required = widget.required;
    final errorText = widget.errorText;
    return RawAutocomplete<String>(
      textEditingController: controller,
      focusNode: _focusNode,
      optionsBuilder: (value) {
        final needle = value.text.trim().toLowerCase();
        if (needle.isEmpty) return options;
        return options.where((o) => o.toLowerCase().contains(needle));
      },
      fieldViewBuilder: (context, fieldController, focusNode, onSubmit) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (label.isNotEmpty) ...[
              _ComboLabel(label, required: required),
            ],
            _ComboWell(
              controller: fieldController,
              focusNode: focusNode,
              hint: widget.hint,
              textCapitalization: widget.textCapitalization,
              hasError: errorText != null,
            ),
            if (errorText != null) ...[
              const SizedBox(height: AppTheme.s4),
              Text(errorText, style: const TextStyle(color: AppTheme.danger, fontSize: 12)),
            ],
          ],
        );
      },
      optionsViewBuilder: (context, onSelected, values) => _OptionsCard(
        values: values.toList(),
        onSelected: onSelected,
        labelOf: (s) => s,
      ),
    );
  }
}

/// The Title box: starter suggestions plus titles already logged. It fetches
/// them itself because the list on the expenses screen may be filtered.
class ExpenseTitleField extends ConsumerStatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String? errorText;

  const ExpenseTitleField({super.key, required this.controller, required this.focusNode, this.errorText});

  @override
  ConsumerState<ExpenseTitleField> createState() => _ExpenseTitleFieldState();
}

class _ExpenseTitleFieldState extends ConsumerState<ExpenseTitleField> {
  List<String> _options = expenseTitleOptions(const []);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final expenses = await ref.read(expensesViewModelProvider.notifier).usecase.expenses();
      if (mounted) setState(() => _options = expenseTitleOptions(expenses.map((e) => e.title)));
    } catch (_) {
      // Offline or refused: the starter titles are still there.
    }
  }

  @override
  Widget build(BuildContext context) => CategoryComboField(
    controller: widget.controller,
    focusNode: widget.focusNode,
    options: _options,
    label: 'Title',
    hint: 'Pick a title or type your own',
    errorText: widget.errorText,
    textCapitalization: TextCapitalization.words,
  );
}

/// Same shape as [CategoryComboField], but matches across name/phone/email
/// and hands back the whole [Vendor] on pick — mirrors VendorField in
/// ExpensesPanel.jsx.
class VendorComboField extends StatefulWidget {
  final TextEditingController controller;
  final List<Vendor> vendors;
  final String label;
  final ValueChanged<Vendor>? onPick;

  const VendorComboField({
    super.key,
    required this.controller,
    required this.vendors,
    this.label = 'Vendor',
    this.onPick,
  });

  @override
  State<VendorComboField> createState() => _VendorComboFieldState();
}

class _VendorComboFieldState extends State<VendorComboField> {
  // Same reasoning as _CategoryComboFieldState's own node: owned for the
  // widget's lifetime, not recreated every build.
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final vendors = widget.vendors;
    final label = widget.label;
    return RawAutocomplete<Vendor>(
      textEditingController: controller,
      focusNode: _focusNode,
      displayStringForOption: (v) => v.name,
      onSelected: widget.onPick,
      optionsBuilder: (value) {
        final needle = value.text.trim().toLowerCase();
        if (needle.isEmpty) return vendors;
        return vendors.where((v) =>
            v.name.toLowerCase().contains(needle) ||
            v.phone.toLowerCase().contains(needle) ||
            v.altPhone.contains(needle) ||
            v.email.toLowerCase().contains(needle));
      },
      fieldViewBuilder: (context, fieldController, focusNode, onSubmit) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ComboLabel(label),
            _ComboWell(controller: fieldController, focusNode: focusNode, hint: 'Vendor name or phone…'),
          ],
        );
      },
      optionsViewBuilder: (context, onSelected, values) => _OptionsCard(
        values: values.toList(),
        onSelected: onSelected,
        labelOf: (v) => v.name,
        metaOf: (v) => [v.phone, v.specialty].where((s) => s.isNotEmpty).join(' · '),
      ),
    );
  }
}

class _ComboWell extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final bool hasError;
  final TextCapitalization textCapitalization;

  const _ComboWell({
    required this.controller,
    required this.focusNode,
    required this.hint,
    this.hasError = false,
    this.textCapitalization = TextCapitalization.none,
  });

  // The same well, sizes and padding as NeuField, so the two sit level in a row.
  @override
  Widget build(BuildContext context) {
    final roomy = RoomyForm.on(context);
    return AnimatedBuilder(
      animation: focusNode,
      builder: (context, _) => NeuPressed(
        focused: focusNode.hasFocus,
        hasError: hasError,
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          textCapitalization: textCapitalization,
          style: TextStyle(color: AppTheme.heading, fontSize: roomy ? 15.5 : 14),
          cursorColor: AppTheme.accent,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: AppTheme.muted, fontSize: roomy ? 15 : 13),
            border: InputBorder.none,
            isDense: true,
            contentPadding: EdgeInsets.symmetric(vertical: roomy ? 8 : 6),
          ),
        ),
      ),
    );
  }
}

class _ComboLabel extends StatelessWidget {
  final String label;
  final bool required;
  const _ComboLabel(this.label, {this.required = false});

  @override
  Widget build(BuildContext context) {
    final roomy = RoomyForm.on(context);
    return Padding(
      padding: EdgeInsets.only(bottom: roomy ? 6 : AppTheme.s4),
      child: Text.rich(
        TextSpan(
          text: label,
          style: AppTheme.fieldLabel(context)?.copyWith(fontSize: roomy ? 13.5 : null),
          children: required
              ? const [TextSpan(text: ' *', style: TextStyle(color: AppTheme.danger, fontWeight: FontWeight.w700))]
              : null,
        ),
      ),
    );
  }
}

class _OptionsCard<T extends Object> extends StatelessWidget {
  final List<T> values;
  final AutocompleteOnSelected<T> onSelected;
  final String Function(T) labelOf;
  final String Function(T)? metaOf;

  const _OptionsCard({required this.values, required this.onSelected, required this.labelOf, this.metaOf});

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.topLeft,
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
        color: AppTheme.card,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220, minWidth: 260),
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 4),
            shrinkWrap: true,
            itemCount: values.length,
            itemBuilder: (context, i) {
              final v = values[i];
              final meta = metaOf?.call(v) ?? '';
              return InkWell(
                onTap: () => onSelected(v),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          labelOf(v),
                          style: const TextStyle(color: AppTheme.heading, fontSize: 14),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          softWrap: false,
                        ),
                      ),
                      if (meta.isNotEmpty) ...[
                        const SizedBox(width: AppTheme.s8),
                        Flexible(
                          child: Text(
                            meta,
                            style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            softWrap: false,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
