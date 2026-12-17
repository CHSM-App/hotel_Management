import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/expense.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/expenses_viewmodel.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';

/// Expenses > Categories — pick a category, pick what it is (Interest / loan
/// EMI or Income Tax) and Save, to pull it into the Profit & Loss report's own
/// rows instead of counting it as an ordinary operating expense. Categories
/// already tagged are listed below with a Remove. There is no add/edit/delete
/// of categories here — a category only exists once an expense or template has
/// used it.
class ExpensesCategoriesPanel extends ConsumerStatefulWidget {
  const ExpensesCategoriesPanel({super.key});

  @override
  ConsumerState<ExpensesCategoriesPanel> createState() => _ExpensesCategoriesPanelState();
}

class _ExpensesCategoriesPanelState extends ConsumerState<ExpensesCategoriesPanel> {
  int? _categoryId;
  String _field = 'isInterest';
  bool _saving = false;

  static const _hint =
      "Tag a category as Interest or Income Tax to pull it into the Profit & Loss report's own rows "
      'for those, instead of counting it as an ordinary operating expense. Use a dedicated category '
      'for each — tagging a category shared with other expenses reclassifies all of them too.';

  bool _isOn(ExpenseCategory c) => _field == 'isInterest' ? c.isInterest : c.isTax;

  Future<void> _save(ExpenseCategory category) async {
    setState(() => _saving = true);
    await _toggleFlag(context, ref, category, _field, true);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(expensesViewModelProvider);
    final categories = state.categories;
    final selected = categories.where((c) => c.id == _categoryId).firstOrNull;
    final tagged = categories.where((c) => c.isInterest || c.isTax).toList();

    final phone = AppTheme.isPhone(context);
    final g = AppTheme.gutter(context);

    return RefreshIndicator(
      onRefresh: () => ref.read(expensesViewModelProvider.notifier).loadCatalogue(),
      color: AppTheme.accent,
      child: ListView(
        padding: phone
            ? const EdgeInsets.fromLTRB(AppTheme.s12, AppTheme.s4, AppTheme.s12, 24)
            : EdgeInsets.fromLTRB(g, AppTheme.s8, g, AppTheme.s32),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: AppTheme.s4, vertical: AppTheme.s8),
            child: Text(_hint, style: TextStyle(color: AppTheme.muted, fontSize: 12, height: 1.4)),
          ),
          if (state.catalogueLoading && categories.isEmpty)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else if (categories.isEmpty)
            const NeuNotice(
              icon: Icons.sell_outlined,
              message: 'No categories yet. Log an expense first to create one.',
            )
          else ...[
            NeuCard(
              padding: const EdgeInsets.all(AppTheme.s12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: _categoryId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [for (final c in categories) DropdownMenuItem(value: c.id, child: Text(c.name, overflow: TextOverflow.ellipsis))],
                    onChanged: (v) => setState(() => _categoryId = v),
                  ),
                  const SizedBox(height: AppTheme.s12),
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'isInterest', label: Text('Interest (loan EMI)')),
                      ButtonSegment(value: 'isTax', label: Text('Income Tax')),
                    ],
                    selected: {_field},
                    onSelectionChanged: (v) => setState(() => _field = v.first),
                  ),
                  const SizedBox(height: AppTheme.s12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: selected == null || _isOn(selected) || _saving ? null : () => _save(selected),
                      child: Text(selected != null && _isOn(selected) ? 'Already tagged' : 'Save'),
                    ),
                  ),
                ],
              ),
            ),
            if (tagged.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(AppTheme.s4, AppTheme.s16, AppTheme.s4, AppTheme.s8),
                child: Text('Tagged categories', style: TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w600)),
              ),
              for (final cat in tagged)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.s8),
                  child: NeuCard(
                    padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
                    child: Row(
                      children: [
                        Expanded(child: Text(cat.name, style: Theme.of(context).textTheme.titleSmall, overflow: TextOverflow.ellipsis)),
                        if (cat.isInterest) const _Tag(label: 'Interest'),
                        if (cat.isTax) const _Tag(label: 'Income Tax'),
                        const SizedBox(width: AppTheme.s8),
                        TextButton(
                          onPressed: () => ref.read(expensesViewModelProvider.notifier).setCategoryFlag(cat.id, isInterest: false, isTax: false),
                          child: const Text('Remove'),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Unticking applies at once; ticking is confirmed first, with what it moves.
Future<void> _toggleFlag(BuildContext context, WidgetRef ref, ExpenseCategory category, String field, bool turningOn) async {
  final notifier = ref.read(expensesViewModelProvider.notifier);
  if (!turningOn) {
    await notifier.setCategoryFlag(
      category.id,
      isInterest: field == 'isInterest' ? false : null,
      isTax: field == 'isTax' ? false : null,
    );
    return;
  }

  final label = field == 'isInterest' ? 'Interest' : 'Income Tax';
  final impact = await showDialog<CategoryTagImpact>(
    context: context,
    builder: (_) => _CategoryTagDialog(categoryName: category.name, label: label, notifier: notifier, categoryId: category.id),
  );
  if (impact == null) return;
  await notifier.setCategoryFlag(
    category.id,
    isInterest: field == 'isInterest' ? true : null,
    isTax: field == 'isTax' ? true : null,
  );
}

class _Tag extends StatelessWidget {
  final String label;

  const _Tag({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: AppTheme.s8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppTheme.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label, style: const TextStyle(color: AppTheme.accent, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

/// Confirms tagging a category as Interest/Income Tax — shows how many
/// existing expenses would retroactively count toward that P&L row, so
/// ticking the wrong category doesn't silently misstate every past report.
/// Mirrors the pendingCategoryTag modal in ExpensesPanel.jsx. Pops with the
/// fetched [CategoryTagImpact] on confirm, or null on cancel.
class _CategoryTagDialog extends StatefulWidget {
  final String categoryName;
  final String label;
  final int categoryId;
  final ExpensesViewModel notifier;

  const _CategoryTagDialog({
    required this.categoryName,
    required this.label,
    required this.categoryId,
    required this.notifier,
  });

  @override
  State<_CategoryTagDialog> createState() => _CategoryTagDialogState();
}

class _CategoryTagDialogState extends State<_CategoryTagDialog> {
  CategoryTagImpact? _impact;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final impact = await widget.notifier.categoryTagImpact(widget.categoryId);
    if (!mounted) return;
    setState(() {
      if (impact == null) {
        _error = 'Could not check this category\'s expenses.';
      } else {
        _impact = impact;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.bg,
      title: Text('Tag "${widget.categoryName}" as ${widget.label}?', style: const TextStyle(color: AppTheme.heading)),
      content: _buildBody(),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: _impact == null ? null : () => Navigator.pop(context, _impact),
          child: const Text('Tag category'),
        ),
      ],
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return Text(_error!, style: const TextStyle(color: AppTheme.danger));
    }
    if (_impact == null) {
      return const Text('Checking…', style: TextStyle(color: AppTheme.text));
    }
    if (_impact!.count == 0) {
      return Text(
        'No expenses logged under this category yet — safe to tag. Every expense filed here from now on '
        'will count as ${widget.label} in the P&L report.',
        style: const TextStyle(color: AppTheme.text),
      );
    }
    final earliest = formatIsoDate(_impact!.earliestDate);
    final latest = formatIsoDate(_impact!.latestDate);
    final range = earliest == latest ? earliest : '$earliest – $latest';
    final countLabel = '${_impact!.count} expense${_impact!.count == 1 ? '' : 's'}';
    return Text(
      'This reclassifies $countLabel totaling ${formatPrice(_impact!.total)} ($range) as ${widget.label} in '
      'every past and future Profit & Loss report, removing them from Expenses. If this category is shared '
      'with unrelated expenses, cancel and move this one to a dedicated category instead.',
      style: const TextStyle(color: AppTheme.text),
    );
  }
}
