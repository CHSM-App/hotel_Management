import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/expense.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/desk_table.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'expense_form_screen.dart';
import 'expenses_panel_top.dart';
import 'recurring_template_form_screen.dart';
import 'recurring_template_history_screen.dart';

/// Expenses > Recurring — mirrors the Recurring tab in ExpensesPanel.jsx: a
/// repeat schedule only, no amount or vendor on the template itself. Those
/// are entered each cycle via "Log this month", which is also the only way
/// an occurrence gets created — there is no background job that generates
/// due expenses on its own.
class ExpensesRecurringPanel extends ConsumerWidget {
  const ExpensesRecurringPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(expensesViewModelProvider);
    final sorted = [...state.templates]..sort((a, b) => a.nextDueDate.compareTo(b.nextDueDate));

    final phone = AppTheme.isPhone(context);
    final g = AppTheme.gutter(context);
    final head = ExpensesPanelTop(
      hint: 'Bills that repeat on a schedule. "Log this month" records each one with its own amount and vendor.',
      addLabel: 'Add recurring expense',
      onAdd: () => showRecurringTemplateFormScreen(context),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        RefreshIndicator(
          onRefresh: () => ref.read(expensesViewModelProvider.notifier).loadCatalogue(),
          color: AppTheme.accent,
          child: !phone && sorted.isNotEmpty
              ? DeskTablePage(
                  padding: EdgeInsets.symmetric(horizontal: g),
                  top: [head],
                  table: _table(context, ref, sorted),
                )
              : ListView(
                  padding: phone
                      ? const EdgeInsets.fromLTRB(AppTheme.s12, AppTheme.s4, AppTheme.s12, 88)
                      : EdgeInsets.fromLTRB(g, 0, g, AppTheme.s32),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (!phone) head,
                    if (state.catalogueLoading && state.templates.isEmpty)
                      const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
                    else if (sorted.isEmpty)
                      const NeuNotice(
                        icon: Icons.event_repeat_rounded,
                        message: 'No recurring expenses set up. Add rent, electricity or any other bill that repeats on a '
                            'schedule — "Log this month" records each occurrence by hand, with its own amount and vendor, '
                            'once it\'s actually due.',
                      )
                    else
                      for (final t in sorted)
                        Padding(
                          padding: const EdgeInsets.only(bottom: AppTheme.s8),
                          child: _TemplateCard(template: t),
                        ),
                  ],
                ),
        ),
        if (phone)
          Positioned(
            right: AppTheme.s16,
            bottom: AppTheme.s16,
            child: FloatingActionButton(
              backgroundColor: AppTheme.ctaBg(context),
              foregroundColor: AppTheme.ctaFg(context),
              onPressed: () => showRecurringTemplateFormScreen(context),
              child: const Icon(Icons.add_rounded),
            ),
          ),
      ],
    );
  }

  DeskTable _table(BuildContext context, WidgetRef ref, List<RecurringTemplate> templates) => DeskTable(
    minScale: 0.85,
    actionsWidth: 250,
    columns: const [
      DeskColumn('Title', 180),
      DeskColumn('Category', 150),
      DeskColumn('Repeats', 90, lowPriority: true),
      DeskColumn('Next due', 160),
      DeskColumn('Status', 80),
    ],
    rows: [
      for (final t in templates)
        DeskRow(
          onTap: () => showRecurringTemplateHistoryScreen(context, template: t),
          cells: [
            DeskText(t.title, bold: true),
            DeskText(t.categoryName),
            DeskText(kFrequencyLabel[t.frequency] ?? t.frequency),
            DeskText(_due(t).$1, color: _due(t).$2, weight: FontWeight.w600),
            DeskText(t.isActive ? 'Active' : 'Paused', color: t.isActive ? null : AppTheme.muted),
          ],
          actions: Wrap(
            alignment: WrapAlignment.end,
            children: [
              if (t.isActive)
                TextButton(onPressed: () => showLogOccurrenceFormSheet(context, template: t), child: const Text('Log this month')),
              TextButton(onPressed: () => showRecurringTemplateFormScreen(context, template: t), child: const Text('Edit')),
              TextButton(
                onPressed: () => ref.read(expensesViewModelProvider.notifier).toggleTemplate(t),
                child: Text(t.isActive ? 'Pause' : 'Resume'),
              ),
            ],
          ),
        ),
    ],
  );
}

/// How soon a template falls due, and the colour that urgency gets.
(String, Color) _due(RecurringTemplate template) {
  final date = DateTime.tryParse(template.nextDueDate);
  final days = date?.difference(DateTime.now()).inDays;
  if (days == null) return (formatIsoDate(template.nextDueDate), AppTheme.muted);
  if (days < 0) return ('Overdue since ${formatIsoDate(template.nextDueDate)}', AppTheme.danger);
  if (days == 0) return ('Due today', AppTheme.danger);
  return ('Due in $days day${days == 1 ? '' : 's'}', days <= 7 ? const Color(0xFFB7791F) : AppTheme.checkout);
}

class _TemplateCard extends ConsumerWidget {
  final RecurringTemplate template;
  const _TemplateCard({required this.template});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (dueLabel, dueColor) = _due(template);

    return NeuCard(
      padding: const EdgeInsets.all(AppTheme.s12),
      onTap: () => showRecurringTemplateHistoryScreen(context, template: template),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            template.title,
                            style: Theme.of(context).textTheme.titleSmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!template.isActive) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(color: AppTheme.bg, borderRadius: BorderRadius.circular(6)),
                            child: const Text('Paused', style: TextStyle(color: AppTheme.muted, fontSize: 10)),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${template.categoryName} · ${kFrequencyLabel[template.frequency] ?? template.frequency}',
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: dueColor.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(999)),
                child: Text(dueLabel, style: TextStyle(color: dueColor, fontSize: 11, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s8),
          Row(
            children: [
              if (template.isActive) ...[
                Expanded(
                  child: NeuButton(
                    primary: true,
                    expand: true,
                    padding: const EdgeInsets.symmetric(horizontal: AppTheme.s4, vertical: AppTheme.s8),
                    onPressed: () => showLogOccurrenceFormSheet(context, template: template),
                    child: const Text('Log this month'),
                  ),
                ),
                const SizedBox(width: AppTheme.s8),
              ],
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: AppTheme.s8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => showRecurringTemplateFormScreen(context, template: template),
                child: const Text('Edit'),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: AppTheme.s8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => ref.read(expensesViewModelProvider.notifier).toggleTemplate(template),
                child: Text(template.isActive ? 'Pause' : 'Resume'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
