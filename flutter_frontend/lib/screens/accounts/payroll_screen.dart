import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/expense.dart' show kPaymentMethods, kPaymentMethodLabel;
import '../../domain/models/payroll.dart';
import '../../presentation/providers/payroll_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/compact_date_picker.dart';
import '../../widgets/desk_table.dart';
import '../../widgets/form_grid.dart';
import '../../widgets/page_kit.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../../widgets/pill_tabs.dart';
import '../expenses/expense_form_screen.dart';
import '../rooms/room_form_pieces.dart' show OptionDropdown, RequiredLabel;
import '../theme.dart';
import 'accounts_export.dart';
import 'accounts_kit.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _monthKey(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

const _monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

String _monthTitle(String key) {
  final p = key.split('-');
  return '${_monthNames[int.parse(p[1]) - 1]} ${p[0]}';
}

num? _num(String s) => num.tryParse(s.trim());

/// Staff salaries: who is on payroll, each month's salary sheet and advances.
/// Every payment is booked as a normal expense under "Staff Salaries", so it
/// also shows in Expenses, Income & Expense and Profit & Loss.
class PayrollScreen extends ConsumerStatefulWidget {
  const PayrollScreen({super.key});

  @override
  ConsumerState<PayrollScreen> createState() => _PayrollScreenState();
}

class _PayrollScreenState extends ConsumerState<PayrollScreen> {
  String _tab = 'sheet';

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: PillTabs.stripPadding(context, top: AppTheme.s8, bottom: AppTheme.s8),
          child: PillTabs(
          inset: AppTheme.gutter(context),
            selected: _tab,
            onSelect: (t) => setState(() => _tab = t),
            tabs: const [
              PillTab('sheet', 'Salary sheet', Icons.table_chart_rounded),
              PillTab('employees', 'Employees', Icons.badge_rounded),
              PillTab('advances', 'Advances', Icons.account_balance_wallet_rounded),
            ],
          ),
        ),
        Expanded(
          child: switch (_tab) {
            'employees' => const _EmployeesTab(),
            'advances' => const _AdvancesTab(),
            _ => const _SheetTab(),
          },
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Salary sheet
// ---------------------------------------------------------------------------

class _SheetTab extends ConsumerStatefulWidget {
  const _SheetTab();

  @override
  ConsumerState<_SheetTab> createState() => _SheetTabState();
}

class _SheetTabState extends ConsumerState<_SheetTab> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  String get _key => _monthKey(_month);
  bool get _isCurrent => _key == _monthKey(DateTime.now());

  void _step(int by) => setState(() => _month = DateTime(_month.year, _month.month + by));

  void _refresh() {
    ref.invalidate(payrollSheetProvider);
    ref.invalidate(payrollAdvancesProvider);
  }

  void _snack(Object e) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorMessage(e))));

  Future<void> _edit(SalaryRow r) async {
    final saved = await showAppDialog<Object?>(context, builder: (_) => _EntryDialog(month: _key, row: r));
    if (saved != null && saved != false) _refresh();
  }

  Future<void> _pay(SalaryRow r) async {
    try {
      // A saved salary that doesn't cut the advance this employee still owes:
      // say so before paying it in full, rather than letting it slip through.
      if (r.entryId != null && r.advanceOutstanding > 0 && r.advanceRecovered == 0) {
        final choice = await showDialog<String>(
          context: context,
          builder: (_) => AlertDialog(
            backgroundColor: AppTheme.bg,
            title: Text('${r.name} has an advance', style: const TextStyle(color: AppTheme.heading)),
            content: Text(
              '${formatPrice(r.advanceOutstanding)} advance is still owed, and this salary does not cut it. '
              'Cut it from this salary, or pay the full ${formatPrice(r.remaining)} anyway?',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, 'cancel'), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.pop(context, 'pay'), child: const Text('Pay in full')),
              TextButton(onPressed: () => Navigator.pop(context, 'cut'), child: const Text('Cut advance')),
            ],
          ),
        );
        if (!mounted || choice == null || choice == 'cancel') return;
        if (choice == 'cut') {
          await _edit(r);
          return;
        }
      }
      var entryId = r.entryId;
      num remaining = r.remaining;
      // Saved only to be able to pay it; dropped again if Pay is cancelled.
      var savedForPay = false;
      if (entryId == null) {
        // Nothing saved for this month yet. If an advance is owed, ask whether to cut it first;
        // otherwise save the defaults and go straight to paying.
        if (r.advanceOutstanding > 0) {
          final saved = await showAppDialog<Object?>(context, builder: (_) => _EntryDialog(month: _key, row: r));
          if (saved is! ({int entryId, num net})) {
            _refresh();
            return;
          }
          entryId = saved.entryId;
          remaining = saved.net;
        } else {
          savedForPay = true;
          entryId = await ref.read(apiServiceProvider).savePayrollEntry(r.employeeId, _key, {
            'bonus': 0,
            'deductions': 0,
            'advanceRecovered': 0,
          });
          remaining = r.net;
        }
      }
      if (!mounted) return;
      final paid = await showAppDialog<bool>(
        context,
        builder: (_) => _PayDialog(entryId: entryId!, name: r.name, remaining: remaining),
      );
      if (paid != true && savedForPay) {
        await ref.read(apiServiceProvider).discardPayrollEntry(entryId);
      }
      _refresh();
      if (paid == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Paid ${r.name}.')));
      }
    } catch (e) {
      if (mounted) _snack(e);
    }
  }

  Future<void> _openExpense(SalaryRow r) async {
    try {
      final x = await ref.read(apiServiceProvider).expense(r.expenseId!);
      if (!mounted) return;
      await showExpenseFormSheet(context, expense: x, viewMode: true);
      if (mounted) _refresh();
    } catch (e) {
      if (mounted) _snack(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(payrollSheetProvider(_key));
    final g = AppTheme.gutter(context);
    final data = async.valueOrNull;
    final tableMode = !AppTheme.isPhone(context) && data != null && data.rows.isNotEmpty;

    final top = <Widget>[
      Center(child: _monthStepper()),
      const SizedBox(height: AppTheme.s12),
      AccExportButtons(table: data == null || data.rows.isEmpty ? null : () => _exportTable(data)),
      const SizedBox(height: AppTheme.s16),
    ];
    final Widget body = async.when(
      loading: () => const Padding(padding: EdgeInsets.all(AppTheme.s32), child: Center(child: CircularProgressIndicator())),
      error: (e, _) => StateView(
        icon: Icons.cloud_off_rounded,
        title: 'Could not load the salary sheet',
        message: apiErrorMessage(e),
        action: NeuButton(primary: true, onPressed: _refresh, child: const Text('Try again')),
      ),
      data: _content,
    );
    if (data != null && data.rows.isNotEmpty) top.addAll([_tiles(data), const SizedBox(height: AppTheme.s16)]);

    if (tableMode) {
      return DeskTablePage(
        padding: EdgeInsets.fromLTRB(g, 0, g, 0),
        top: [const SizedBox(height: AppTheme.s8), ...top],
        table: _table(data),
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: AppTheme.isPhone(context) ? 900 : double.infinity),
        child: ListView(padding: EdgeInsets.fromLTRB(g, AppTheme.s8, g, AppTheme.s32), children: [...top, body]),
      ),
    );
  }

  AccExportTable _exportTable(SalarySheet s) => AccExportTable(
    title: 'Salary sheet',
    period: _monthTitle(_key),
    fileName: 'Salary-sheet-$_key',
    lodgeName: ref.read(authViewModelProvider).me?.lodge.name,
    columns: const [
      (label: 'Employee', flex: 2, money: false),
      (label: 'Designation', flex: 1.4, money: false),
      (label: 'Base', flex: 1, money: true),
      (label: 'Bonus', flex: 1, money: true),
      (label: 'Deductions', flex: 1, money: true),
      (label: 'Advance cut', flex: 1, money: true),
      (label: 'Net', flex: 1, money: true),
      (label: 'Paid', flex: 1, money: true),
      (label: 'Remaining', flex: 1, money: true),
      (label: 'Status', flex: 0.9, money: false),
    ],
    rows: [
      for (final r in s.rows)
        [
          r.name, r.designation, r.baseSalary, r.bonus, r.deductions,
          r.advanceRecovered, r.net, r.paid, r.remaining, _statusLabel(r),
        ],
    ],
    totals: ['Total', '', '', '', '', '', s.payable, s.paid, s.pending, ''],
  );

  Widget _monthStepper() {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppTheme.border2),
        boxShadow: AppTheme.subtle,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(tooltip: 'Previous month', onPressed: () => _step(-1), icon: const Icon(Icons.chevron_left_rounded)),
          SizedBox(
            width: 170,
            child: Text(
              _monthTitle(_key),
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: 'Next month',
            onPressed: _isCurrent ? null : () => _step(1),
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ],
      ),
    );
  }

  Widget _tiles(SalarySheet s) => AccGrid(
    maxCols: 3,
    children: [
      AccStat(label: 'To pay', value: formatPrice(s.payable), icon: Icons.badge_rounded),
      AccStat(label: 'Paid', value: formatPrice(s.paid), icon: Icons.check_circle_outline_rounded, color: accIn),
      AccStat(label: 'Still to pay', value: formatPrice(s.pending), icon: Icons.hourglass_bottom_rounded, color: accWait),
    ],
  );

  Widget _content(SalarySheet s) {
    if (s.rows.isEmpty) {
      return const StateView(
        icon: Icons.badge_rounded,
        title: 'No employees on payroll yet',
        message: 'Add them in the Employees tab.',
      );
    }
    if (!AppTheme.isPhone(context)) return _table(s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final r in s.rows) _card(r),
        const SizedBox(height: AppTheme.s4),
        const Text(
          'Net = base + bonus − deductions − advance recovered. Paying books it as an expense under Staff Salaries.',
          style: TextStyle(color: accMuted, fontSize: 12),
        ),
      ],
    );
  }

  DeskTable _table(SalarySheet s) {
    Widget money(num v, {bool bold = false}) => accAmount(v == 0 ? '' : formatPrice(v), strong: bold);
    return DeskTable(
      actionsWidth: 220,
      headerStyle: accTableHeader,
      columns: const [
        DeskColumn('Employee', 220),
        DeskColumn('Base', 110, align: TextAlign.right),
        DeskColumn('Bonus', 100, align: TextAlign.right),
        DeskColumn('Deductions', 110, align: TextAlign.right),
        DeskColumn('Advance cut', 110, align: TextAlign.right),
        DeskColumn('Net', 120, align: TextAlign.right),
        DeskColumn('Status', 110),
      ],
      rows: [
        for (final r in s.rows)
          DeskRow(
            cells: [
              Row(
                children: [
                  AccAvatar(r.name, size: 30),
                  const SizedBox(width: AppTheme.s8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        accPrimary(r.name),
                        if (_advanceDue(r))
                          Text(
                            'Advance ${formatPrice(r.advanceOutstanding)} owed',
                            style: const TextStyle(color: accWait, fontSize: 11, fontWeight: FontWeight.w600),
                          )
                        else if (r.proratedDays != null)
                          Text(
                            'Part month: ${r.proratedDays} of ${r.daysInMonth} days',
                            style: const TextStyle(color: accWait, fontSize: 11, fontWeight: FontWeight.w600),
                          )
                        else if (r.designation.isNotEmpty)
                          Text(r.designation, style: const TextStyle(color: AppTheme.text, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              money(r.baseSalary),
              money(r.bonus),
              money(r.deductions),
              money(r.advanceRecovered),
              money(r.net, bold: true),
              AccPill(_statusLabel(r), tone: _statusTone(r)),
            ],
            actions: Row(mainAxisAlignment: MainAxisAlignment.end, children: _actions(r)),
          ),
      ],
      // The total line stays pinned under the rows.
      footer: DeskRow(
        color: AppTheme.accent.withValues(alpha: 0.10),
        cells: [
          const DeskText('Total', size: 13.5, weight: FontWeight.w700),
          const SizedBox.shrink(),
          const SizedBox.shrink(),
          const SizedBox.shrink(),
          const SizedBox.shrink(),
          accAmount(formatPrice(s.payable), strong: true, size: 13.5),
          const SizedBox.shrink(),
        ],
      ),
    );
  }

  /// An advance is waiting and this month's salary has not been settled yet.
  bool _advanceDue(SalaryRow r) => r.advanceOutstanding > 0 && !r.locked;

  String _statusLabel(SalaryRow r) => switch (r.status) {
    'PAID' => 'Paid',
    'PART_PAID' => 'Part paid',
    'UNPAID' => 'Unpaid',
    _ => 'Not set',
  };

  AccTone _statusTone(SalaryRow r) => switch (r.status) {
    'PAID' => AccTone.good,
    'PART_PAID' => AccTone.warn,
    'UNPAID' => AccTone.bad,
    _ => AccTone.neutral,
  };

  List<Widget> _actions(SalaryRow r) => [
    if (!r.locked) TextButton(onPressed: () => _edit(r), child: const Text('Edit')),
    if (r.status != 'PAID' && (r.net > 0 || r.status == 'NOT_SET'))
      Padding(
        padding: const EdgeInsets.only(left: AppTheme.s4),
        child: NeuButton(
          primary: true,
          minHeight: 36,
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s8),
          onPressed: () => _pay(r),
          child: Text(r.status == 'PART_PAID' ? 'Pay rest' : 'Pay'),
        ),
      ),
    if (r.locked) TextButton(onPressed: () => _openExpense(r), child: const Text('Open expense')),
  ];

  Widget _card(SalaryRow r) {
    const sub = TextStyle(color: AppTheme.text, fontSize: 13, height: 1.35);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.s8),
      child: NeuCard(
        radius: AppTheme.rMedium,
        shadow: AppTheme.subtle,
        padding: const EdgeInsets.all(AppTheme.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AccAvatar(r.name),
                const SizedBox(width: AppTheme.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.name, style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w600)),
                      if (r.designation.isNotEmpty) Text(r.designation, style: sub),
                      if (r.proratedDays != null) Text('Part month: ${r.proratedDays} of ${r.daysInMonth} days', style: sub),
                    ],
                  ),
                ),
                AccPill(_statusLabel(r), tone: _statusTone(r)),
              ],
            ),
            const SizedBox(height: AppTheme.s8),
            Text(
              'Base ${formatPrice(r.baseSalary)} · Bonus ${formatPrice(r.bonus)} · '
              'Deductions ${formatPrice(r.deductions)} · Advance cut ${formatPrice(r.advanceRecovered)}',
              style: sub,
            ),
            if (_advanceDue(r))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Advance ${formatPrice(r.advanceOutstanding)} owed. You can cut it from this salary.',
                  style: const TextStyle(color: accWait, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            const SizedBox(height: AppTheme.s8),
            Row(
              children: [
                Expanded(child: Text('To pay', style: sub)),
                Text(formatPrice(r.net), style: accAmountStyle),
              ],
            ),
            if (r.paid > 0)
              Row(
                children: [
                  Expanded(child: Text('Paid so far', style: sub)),
                  Text(formatPrice(r.paid), style: accAmountStyle.copyWith(color: accIn)),
                ],
              ),
            if (_cardActions(r).isNotEmpty) ...[
              const SizedBox(height: AppTheme.s12),
              Row(
                children: [
                  for (final (i, w) in _cardActions(r).indexed) ...[if (i > 0) const SizedBox(width: AppTheme.s8), Expanded(child: w)],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Phone buttons: full width, side by side.
  List<Widget> _cardActions(SalaryRow r) => [
    if (!r.locked)
      NeuButton(
        minHeight: 40,
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
        onPressed: () => _edit(r),
        child: const Text('Edit'),
      ),
    if (r.status != 'PAID' && (r.net > 0 || r.status == 'NOT_SET'))
      NeuButton(
        primary: true,
        minHeight: 40,
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
        onPressed: () => _pay(r),
        child: Text(r.status == 'PART_PAID' ? 'Pay rest' : 'Pay'),
      ),
    if (r.locked)
      NeuButton(
        soft: true,
        minHeight: 40,
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
        onPressed: () => _openExpense(r),
        child: const Text('Open expense'),
      ),
  ];
}

// ---------------------------------------------------------------------------
// Dialogs
// ---------------------------------------------------------------------------

/// Busy flag and inline error shared by the forms below.
mixin _Submitting<T extends StatefulWidget> on State<T> {
  bool busy = false;
  String? error;

  Future<void> run(Future<Object?> Function() job) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await job();
      if (mounted) Navigator.of(context).pop(result ?? true);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = apiErrorMessage(e);
        });
      }
    }
  }
}

class _FormShell extends StatelessWidget {
  final String title;
  final String action;
  final bool busy;
  final String? error;
  final VoidCallback onSubmit;
  final List<Widget> children;

  const _FormShell({
    required this.title,
    required this.action,
    required this.busy,
    required this.error,
    required this.onSubmit,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: const TextStyle(color: AppTheme.heading, fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: busy ? null : () => Navigator.pop(context, false),
                icon: const Icon(Icons.close_rounded, color: AppTheme.muted),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s8),
          FormGrid(maxColumns: 1, runSpacing: AppTheme.s12, children: children),
          if (error != null) ...[const SizedBox(height: AppTheme.s12), AccBanner(error!)],
          const SizedBox(height: AppTheme.s16),
          FormActions(
            saveChild: Text(busy ? 'Saving…' : action),
            onSave: busy ? null : onSubmit,
            onCancel: busy ? null : () => Navigator.pop(context, false),
          ),
        ],
      ),
    );
  }
}

/// A read-only field that opens the app's date picker, like the expense form's date.
class _DateField extends StatefulWidget {
  final String label;
  final DateTime? value;
  final ValueChanged<DateTime> onPick;
  final DateTime first;
  final DateTime last;

  const _DateField({required this.label, required this.value, required this.onPick, required this.first, required this.last});

  @override
  State<_DateField> createState() => _DateFieldState();
}

class _DateFieldState extends State<_DateField> {
  late final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _c.text = widget.value == null ? '' : formatDate(widget.value);
    return NeuField(
      dense: true,
      controller: _c,
      label: widget.label,
      hint: 'Choose a date',
      readOnly: true,
      suffix: const Icon(Icons.calendar_today_rounded, size: 16, color: AppTheme.muted),
      onTap: () async {
        final picked = await showAppDatePicker(
          context: context,
          initialDate: widget.value ?? widget.last,
          firstDate: widget.first,
          lastDate: widget.last,
        );
        if (picked != null) widget.onPick(picked);
      },
    );
  }
}

class _MoneyField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final ValueChanged<String>? onChanged;

  const _MoneyField(this.controller, this.label, {this.onChanged});

  @override
  Widget build(BuildContext context) => NeuField(
    dense: true,
    controller: controller,
    label: label,
    hint: '0',
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    onChanged: onChanged,
  );
}

class _ModeField extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;

  const _ModeField({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const RequiredLabel('Paid by'),
      const SizedBox(height: AppTheme.s8),
      OptionDropdown(values: kPaymentMethods, labels: kPaymentMethodLabel, selected: value, onSelect: onChanged),
    ],
  );
}

/// One month's figures for one employee.
class _EntryDialog extends ConsumerStatefulWidget {
  final String month;
  final SalaryRow row;

  const _EntryDialog({required this.month, required this.row});

  @override
  ConsumerState<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends ConsumerState<_EntryDialog> with _Submitting {
  late final _base = TextEditingController(text: '${widget.row.baseSalary}');
  late final _bonus = TextEditingController(text: widget.row.bonus == 0 ? '' : '${widget.row.bonus}');
  late final _deductions = TextEditingController(text: widget.row.deductions == 0 ? '' : '${widget.row.deductions}');
  late final _recovered = TextEditingController();
  late final _notes = TextEditingController(text: widget.row.notes);
  // An advance still owed is cut from the salary unless the user turns it off.
  late bool _cut = widget.row.entryId == null ? widget.row.advanceOutstanding > 0 : widget.row.advanceRecovered > 0;

  // What is still owed, counting what this month's saved entry already cuts.
  num get _outstanding => widget.row.advanceOutstanding;
  num get _gross => (_num(_base.text) ?? 0) + (_num(_bonus.text) ?? 0) - (_num(_deductions.text) ?? 0);
  num get _cutAmount => _cut ? (_num(_recovered.text) ?? 0) : 0;
  num get _net => _gross - _cutAmount;

  @override
  void initState() {
    super.initState();
    if (widget.row.entryId != null && widget.row.advanceRecovered > 0) {
      _recovered.text = '${widget.row.advanceRecovered}';
    } else if (_cut) {
      _recovered.text = '${_suggested()}';
    }
  }

  // Everything owed, but never more than the salary itself.
  num _suggested() => _outstanding < _gross ? _outstanding : (_gross > 0 ? _gross : 0);

  @override
  void dispose() {
    for (final c in [_base, _bonus, _deductions, _recovered, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    void again(String _) => setState(() {});
    return _FormShell(
      title: '${r.name} · ${_monthTitle(widget.month)}',
      action: 'Save',
      busy: busy,
      error: error,
      onSubmit: () => run(() async {
        final id = await ref.read(apiServiceProvider).savePayrollEntry(r.employeeId, widget.month, {
          'baseSalary': _num(_base.text) ?? 0,
          'bonus': _num(_bonus.text) ?? 0,
          'deductions': _num(_deductions.text) ?? 0,
          'advanceRecovered': _cutAmount,
          'notes': _notes.text.trim(),
        });
        return (entryId: id, net: _net);
      }),
      children: [
        _MoneyField(_base, 'Base salary', onChanged: again),
        _MoneyField(_bonus, 'Bonus', onChanged: again),
        _MoneyField(_deductions, 'Deductions', onChanged: again),
        if (_outstanding > 0 || r.advanceRecovered > 0) ...[
          Material(
            color: AppTheme.warningWash,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.rSmall),
              side: BorderSide(color: AppTheme.draft.withValues(alpha: 0.5)),
            ),
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
              activeThumbColor: AppTheme.accent,
              title: const Text('Cut advance from this salary', style: TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w700)),
              subtitle: Text('${formatPrice(_outstanding)} advance still owed', style: const TextStyle(color: AppTheme.warningInk, fontSize: 13)),
              value: _cut,
              onChanged: (v) => setState(() {
                _cut = v;
                if (v && (_num(_recovered.text) ?? 0) == 0) _recovered.text = '${_suggested()}';
              }),
            ),
          ),
          if (_cut) _MoneyField(_recovered, 'Amount to cut', onChanged: again),
        ],
        NeuField(dense: true, controller: _notes, label: 'Note (optional)'),
        Container(
          padding: const EdgeInsets.all(AppTheme.s12),
          decoration: BoxDecoration(color: AppTheme.sidebarBrandWash, borderRadius: BorderRadius.circular(AppTheme.rSmall)),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _cutAmount > 0 ? 'Salary ${formatPrice(_gross)} − advance ${formatPrice(_cutAmount)}' : 'Net to pay',
                  style: const TextStyle(color: AppTheme.text, fontSize: 13),
                ),
              ),
              Text(formatPrice(_net), style: accAmountStyle.copyWith(fontSize: 16, color: AppTheme.sidebarBrandInk)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Pay a salary, all of it or part of it.
class _PayDialog extends ConsumerStatefulWidget {
  final int entryId;
  final String name;
  final num remaining;

  const _PayDialog({required this.entryId, required this.name, required this.remaining});

  @override
  ConsumerState<_PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends ConsumerState<_PayDialog> with _Submitting {
  late final _amount = TextEditingController(text: '${widget.remaining}');
  final _reference = TextEditingController();
  String _method = 'CASH';
  DateTime _date = DateTime.now();

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return _FormShell(
      title: 'Pay ${widget.name}',
      action: 'Pay',
      busy: busy,
      error: error,
      onSubmit: () => run(() async {
        await ref.read(apiServiceProvider).payPayrollEntry(widget.entryId, {
          'amount': _num(_amount.text),
          'paymentMethod': _method,
          'paidDate': _iso(_date),
          'referenceNumber': _reference.text.trim(),
        });
        return null;
      }),
      children: [
        AccPill('Left to pay ${formatPrice(widget.remaining)}', tone: AccTone.warn),
        _MoneyField(_amount, 'Amount'),
        _ModeField(value: _method, onChanged: (v) => setState(() => _method = v)),
        _DateField(
          label: 'Date',
          value: _date,
          first: DateTime(now.year - 2),
          last: now,
          onPick: (d) => setState(() => _date = d),
        ),
        if (_method != 'CASH') NeuField(dense: true, controller: _reference, label: 'Reference number (optional)'),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Employees
// ---------------------------------------------------------------------------

class _EmployeesTab extends ConsumerWidget {
  const _EmployeesTab();

  Future<void> _edit(BuildContext context, WidgetRef ref, {Employee? employee, LoginSuggestion? from}) async {
    final saved = await showAppDialog<bool>(
      context,
      builder: (_) => _EmployeeDialog(employee: employee, suggestion: from),
    );
    if (saved == true) {
      ref.invalidate(payrollEmployeesProvider);
      ref.invalidate(payrollSheetProvider);
    }
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref, Employee e) async {
    final now = DateTime.now();
    // The real day matters: pay for that month is worked out from it.
    final day = await showAppDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (day == null || !context.mounted) return;
    try {
      await ref.read(apiServiceProvider).updatePayrollEmployee(e.id, {
        'isActive': !e.isActive,
        e.isActive ? 'leftDate' : 'rejoinDate': _iso(day),
      });
      ref.invalidate(payrollEmployeesProvider);
      ref.invalidate(payrollSheetProvider);
    } catch (err) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorMessage(err))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(payrollEmployeesProvider);
    final g = AppTheme.gutter(context);
    const sub = TextStyle(color: AppTheme.text, fontSize: 13, height: 1.35);
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        backgroundColor: AppTheme.ctaBg(context),
        foregroundColor: AppTheme.ctaFg(context),
        elevation: 2,
        tooltip: 'Add employee',
        onPressed: () => _edit(context, ref),
        child: const Icon(Icons.add_rounded),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: async.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => StateView(
              icon: Icons.cloud_off_rounded,
              title: 'Could not load employees',
              message: apiErrorMessage(e),
              action: NeuButton(primary: true, onPressed: () => ref.invalidate(payrollEmployeesProvider), child: const Text('Try again')),
            ),
            data: (r) => ListView(
              padding: EdgeInsets.fromLTRB(g, AppTheme.s8, g, 96),
              children: [
                if (r.employees.isEmpty)
                  const StateView(
                    icon: Icons.badge_rounded,
                    title: 'No employees yet',
                    message: 'Tap + to add the first person on your payroll.',
                  ),
                AccTwoUp([
                for (final e in r.employees)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppTheme.s8),
                    child: NeuCard(
                      radius: AppTheme.rMedium,
                      shadow: AppTheme.subtle,
                      padding: const EdgeInsets.all(AppTheme.s12),
                      onTap: () => _edit(context, ref, employee: e),
                      child: Row(
                        children: [
                          AccAvatar(e.name),
                          const SizedBox(width: AppTheme.s12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        e.name,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: e.isActive ? AppTheme.heading : AppTheme.muted,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    if (!e.isActive) ...[const SizedBox(width: 6), const AccPill('Left')],
                                    if (e.userId != null) ...[const SizedBox(width: 6), const AccPill('Login', tone: AccTone.info)],
                                  ],
                                ),
                                Text([if (e.designation.isNotEmpty) e.designation, if (e.phone.isNotEmpty) e.phone].join(' · '), style: sub),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(formatPrice(e.monthlySalary), style: accAmountStyle),
                              const Text('per month', style: sub),
                            ],
                          ),
                          IconButton(
                            tooltip: e.isActive ? 'Mark as left (pick the last day)' : 'Back on payroll (pick the first day)',
                            icon: Icon(e.isActive ? Icons.person_off_outlined : Icons.person_add_alt_1_rounded, color: AppTheme.muted),
                            onPressed: () => _toggle(context, ref, e),
                          ),
                        ],
                      ),
                    ),
                  ),
                ]),
                if (r.suggestions.isNotEmpty) ...[
                  const SizedBox(height: AppTheme.s16),
                  const Text(
                    'PEOPLE WITH A LOGIN, NOT ON PAYROLL',
                    style: TextStyle(color: accMuted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.4),
                  ),
                  const SizedBox(height: AppTheme.s8),
                  for (final s in r.suggestions)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppTheme.s8),
                      child: NeuCard(
                        radius: AppTheme.rMedium,
                        shadow: AppTheme.subtle,
                        padding: const EdgeInsets.all(AppTheme.s12),
                        child: Row(
                          children: [
                            AccAvatar(s.name),
                            const SizedBox(width: AppTheme.s12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(s.name, style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w600)),
                                  Text([s.role, s.phone].where((v) => v.isNotEmpty).join(' · '), style: sub),
                                ],
                              ),
                            ),
                            NeuButton(
                              soft: true,
                              minHeight: 36,
                              padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s8),
                              onPressed: () => _edit(context, ref, from: s),
                              child: const Text('Add to payroll'),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmployeeDialog extends ConsumerStatefulWidget {
  final Employee? employee;
  final LoginSuggestion? suggestion;

  const _EmployeeDialog({this.employee, this.suggestion});

  @override
  ConsumerState<_EmployeeDialog> createState() => _EmployeeDialogState();
}

class _EmployeeDialogState extends ConsumerState<_EmployeeDialog> with _Submitting {
  late final _name = TextEditingController(text: widget.employee?.name ?? widget.suggestion?.name ?? '');
  late final _designation = TextEditingController(text: widget.employee?.designation ?? widget.suggestion?.role ?? '');
  late final _phone = TextEditingController(text: widget.employee?.phone ?? widget.suggestion?.phone ?? '');
  late final _salary = TextEditingController(
    text: (widget.employee?.monthlySalary ?? 0) == 0 ? '' : '${widget.employee!.monthlySalary}',
  );
  late DateTime? _joined = DateTime.tryParse(widget.employee?.joiningDate ?? '');

  @override
  void dispose() {
    for (final c in [_name, _designation, _phone, _salary]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.employee != null;
    final now = DateTime.now();
    return _FormShell(
      title: editing ? 'Edit employee' : 'Add employee',
      action: 'Save',
      busy: busy,
      error: error,
      onSubmit: () => run(() async {
        final api = ref.read(apiServiceProvider);
        final body = {
          'name': _name.text.trim(),
          'designation': _designation.text.trim(),
          'phone': _phone.text.trim(),
          'monthlySalary': _num(_salary.text) ?? 0,
          if (_joined != null) 'joiningDate': _iso(_joined!),
        };
        if (editing) {
          await api.updatePayrollEmployee(widget.employee!.id, body);
        } else {
          await api.createPayrollEmployee({...body, if (widget.suggestion != null) 'userId': widget.suggestion!.userId});
        }
        return null;
      }),
      children: [
        NeuField(dense: true, controller: _name, label: 'Name', required: true, forceCapitalizeWords: true),
        NeuField(dense: true, controller: _designation, label: 'Role', hint: 'Cook, housekeeping…'),
        NeuField(dense: true, controller: _phone, label: 'Phone (optional)', keyboardType: TextInputType.phone),
        _MoneyField(_salary, 'Monthly salary'),
        _DateField(
          label: 'Joined (optional)',
          value: _joined,
          first: DateTime(now.year - 30),
          last: now,
          onPick: (d) => setState(() => _joined = d),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Advances
// ---------------------------------------------------------------------------

class _AdvancesTab extends ConsumerWidget {
  const _AdvancesTab();

  Future<void> _give(BuildContext context, WidgetRef ref) async {
    final employees = ref.read(payrollEmployeesProvider).valueOrNull?.employees.where((e) => e.isActive).toList() ??
        (await ref.read(payrollEmployeesProvider.future)).employees.where((e) => e.isActive).toList();
    if (!context.mounted) return;
    if (employees.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Add an employee first.')));
      return;
    }
    final saved = await showAppDialog<bool>(context, builder: (_) => _AdvanceDialog(employees: employees));
    if (saved == true) {
      ref.invalidate(payrollAdvancesProvider);
      ref.invalidate(payrollSheetProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(payrollAdvancesProvider);
    final g = AppTheme.gutter(context);
    const sub = TextStyle(color: AppTheme.text, fontSize: 13, height: 1.35);
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        backgroundColor: AppTheme.ctaBg(context),
        foregroundColor: AppTheme.ctaFg(context),
        elevation: 2,
        tooltip: 'Give advance',
        onPressed: () => _give(context, ref),
        child: const Icon(Icons.add_rounded),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: async.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => StateView(
              icon: Icons.cloud_off_rounded,
              title: 'Could not load advances',
              message: apiErrorMessage(e),
              action: NeuButton(primary: true, onPressed: () => ref.invalidate(payrollAdvancesProvider), child: const Text('Try again')),
            ),
            data: (r) => ListView(
              padding: EdgeInsets.fromLTRB(g, AppTheme.s8, g, 96),
              children: [
                if (r.advances.isEmpty)
                  const StateView(
                    icon: Icons.account_balance_wallet_rounded,
                    title: 'No advances given',
                    message: 'An advance is paid out now and can be cut from a later salary.',
                  ),
                if (r.summary.isNotEmpty) ...[
                  const Text(
                    'STILL OWED BY STAFF',
                    style: TextStyle(color: accMuted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.4),
                  ),
                  const SizedBox(height: AppTheme.s8),
                  AccGrid(
                    maxCols: 4,
                    children: [
                      for (final s in r.summary)
                        AccStat(label: s.employee, value: formatPrice(s.outstanding), icon: Icons.account_balance_wallet_rounded, color: accWait),
                    ],
                  ),
                  const SizedBox(height: AppTheme.s16),
                  const Text(
                    'ADVANCES GIVEN',
                    style: TextStyle(color: accMuted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.4),
                  ),
                  const SizedBox(height: AppTheme.s8),
                ],
                AccTwoUp([
                for (final a in r.advances)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppTheme.s8),
                    child: NeuCard(
                      radius: AppTheme.rMedium,
                      shadow: AppTheme.subtle,
                      padding: const EdgeInsets.all(AppTheme.s12),
                      child: Row(
                        children: [
                          AccAvatar(a.employee),
                          const SizedBox(width: AppTheme.s12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(a.employee, style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w600)),
                                Text([formatDate(DateTime.tryParse(a.date)), if (a.reason.isNotEmpty) a.reason].join(' · '), style: sub),
                              ],
                            ),
                          ),
                          Text(formatPrice(a.amount), style: accAmountStyle),
                          if (a.settledKind != null)
                            AccPill(a.settledKind == 'REPAID' ? 'Repaid' : 'Written off')
                          else if (r.summary.any((s) => s.employeeId == a.employeeId && s.outstanding > 0))
                            TextButton(
                              onPressed: () async {
                                final saved = await showAppDialog<bool>(context, builder: (_) => _SettleDialog(advance: a));
                                if (saved == true) {
                                  ref.invalidate(payrollAdvancesProvider);
                                  ref.invalidate(payrollSheetProvider);
                                }
                              },
                              child: const Text('Settle'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Closes what is left of an advance without cutting salary.
class _SettleDialog extends ConsumerStatefulWidget {
  final SalaryAdvance advance;

  const _SettleDialog({required this.advance});

  @override
  ConsumerState<_SettleDialog> createState() => _SettleDialogState();
}

class _SettleDialogState extends ConsumerState<_SettleDialog> with _Submitting {
  String _kind = 'REPAID';
  String _method = 'CASH';
  DateTime _date = DateTime.now();

  @override
  Widget build(BuildContext context) {
    return _FormShell(
      title: 'Settle advance · ${widget.advance.employee}',
      action: 'Settle',
      busy: busy,
      error: error,
      onSubmit: () => run(() async {
        await ref.read(apiServiceProvider).settlePayrollAdvance(widget.advance.id, {
          'kind': _kind,
          'date': _iso(_date),
          if (_kind == 'REPAID') 'paymentMethod': _method,
        });
        return null;
      }),
      children: [
        OptionDropdown(
          values: const ['REPAID', 'WRITE_OFF'],
          labels: const {'REPAID': 'Repaid in money', 'WRITE_OFF': 'Write off (becomes a cost)'},
          selected: _kind,
          onSelect: (v) => setState(() => _kind = v),
        ),
        if (_kind == 'REPAID') _ModeField(value: _method, onChanged: (v) => setState(() => _method = v)),
        _DateField(
          label: 'Date',
          value: _date,
          first: DateTime.tryParse(widget.advance.date) ?? DateTime(_date.year - 2),
          last: DateTime.now(),
          onPick: (d) => setState(() => _date = d),
        ),
      ],
    );
  }
}

class _AdvanceDialog extends ConsumerStatefulWidget {
  final List<Employee> employees;

  const _AdvanceDialog({required this.employees});

  @override
  ConsumerState<_AdvanceDialog> createState() => _AdvanceDialogState();
}

class _AdvanceDialogState extends ConsumerState<_AdvanceDialog> with _Submitting {
  late int _employeeId = widget.employees.first.id;
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  final _reference = TextEditingController();
  String _method = 'CASH';
  DateTime _date = DateTime.now();

  @override
  void dispose() {
    for (final c in [_amount, _reason, _reference]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return _FormShell(
      title: 'Give advance',
      action: 'Give',
      busy: busy,
      error: error,
      onSubmit: () => run(() async {
        await ref.read(apiServiceProvider).givePayrollAdvance({
          'employeeId': _employeeId,
          'amount': _num(_amount.text) ?? 0,
          'advanceDate': _iso(_date),
          'paymentMethod': _method,
          'referenceNumber': _reference.text.trim(),
          'reason': _reason.text.trim(),
        });
        return null;
      }),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const RequiredLabel('Employee'),
            const SizedBox(height: AppTheme.s8),
            OptionDropdown(
              values: [for (final e in widget.employees) '${e.id}'],
              labels: {for (final e in widget.employees) '${e.id}': e.name},
              selected: '$_employeeId',
              onSelect: (v) => setState(() => _employeeId = int.parse(v)),
            ),
          ],
        ),
        _MoneyField(_amount, 'Amount'),
        _ModeField(value: _method, onChanged: (v) => setState(() => _method = v)),
        _DateField(
          label: 'Date',
          value: _date,
          first: DateTime(now.year - 2),
          last: now,
          onPick: (d) => setState(() => _date = d),
        ),
        NeuField(dense: true, controller: _reason, label: 'Reason (optional)'),
        if (_method != 'CASH') NeuField(dense: true, controller: _reference, label: 'Reference number (optional)'),
      ],
    );
  }
}
