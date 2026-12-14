import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/accounts.dart';
import '../../domain/models/expense.dart' show kPaymentMethodLabel, kPaymentMethods;
import '../../presentation/providers/accounts_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/compact_date_picker.dart';
import '../../widgets/format.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/desk_table.dart';
import '../../widgets/page_kit.dart';
import '../../widgets/neu.dart';
import '../expenses/expense_form_screen.dart';
import '../reports/report_links.dart';
import '../theme.dart';
import 'accounts_export.dart';
import 'accounts_kit.dart';
import 'entry_detail_dialog.dart';
import 'voucher_form_screen.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _monthShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// One Accounts ledger (sales, expenses, money in and out, GST) read from the
/// server for a date range, shown day by day with filters. App-generated
/// entries are read-only; entries typed in by hand can be edited or cancelled.
/// A column of the desktop table: its title, width, how a cell reads off an
/// entry, and (for money columns) what the grand-total row shows.
class _Col {
  final String label;
  final double width;
  final String Function(LedgerEntry e) cell;
  final bool right;
  final String Function(Map<String, num> totals)? total;

  const _Col(this.label, this.width, this.cell, {this.right = false, this.total});
}

class LedgerPage extends ConsumerStatefulWidget {
  final String kind; // sales | expenses | money | gst
  final String title;
  final String hint;

  /// Inside the dashboard shell, whose top bar already shows the title.
  final bool embedded;

  const LedgerPage({super.key, required this.kind, required this.title, required this.hint, this.embedded = false});

  @override
  ConsumerState<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends ConsumerState<LedgerPage> {
  late DateTime _from;
  late DateTime _to;
  String _preset = 'This month';
  final _search = TextEditingController();
  String _q = '';
  String? _category;
  int? _categoryId;
  String? _mode;
  String? _direction;
  String? _status;
  bool _showCancelled = false;

  bool get _canAdd => widget.kind != 'gst';

  @override
  void initState() {
    super.initState();
    _apply('This month');
    // Reached from a report: start on the dates it was showing.
    final range = ref.read(reportRangeProvider);
    if (range != null) {
      _from = DateTime.parse(range.from);
      _to = DateTime.parse(range.to);
      _preset = 'Custom';
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  void _apply(String preset) {
    final (from, to) = accPresetRange(preset);
    _from = from;
    _to = to;
    _preset = preset;
  }

  Future<void> _pickCustom() async {
    final now = DateTime.now();
    final r = await showAppDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
      initialDateRange: DateTimeRange(start: _from, end: _to),
    );
    if (r == null) return;
    setState(() {
      _from = _day(r.start);
      _to = _day(r.end);
      _preset = 'Custom';
    });
  }

  LedgerQuery get _query => LedgerQuery(
    kind: widget.kind,
    from: _iso(_from),
    to: _iso(_to),
    q: _q,
    // The money ledger's chips are sources; the expense ledger's are category ids.
    category: widget.kind == 'sales' || widget.kind == 'gst' ? _category : null,
    categoryId: widget.kind == 'expenses' ? _categoryId : null,
    source: widget.kind == 'money' ? _category : null,
    mode: _mode,
    direction: _direction,
    status: _status,
    includeCancelled: _showCancelled,
  );

  void _refresh() => ref.invalidate(accountsLedgerProvider);

  Future<void> _add() async {
    bool? saved;
    switch (widget.kind) {
      case 'sales':
        saved = await _openVoucher('SALE');
      case 'money':
        final type = await showAppDialog<String>(context, builder: (_) => const _ChooseKind());
        if (type != null) saved = await _openVoucher(type);
      case 'expenses':
        await showExpenseFormSheet(context);
        // Keep the Recurring/Vendors/Categories tabs' expense list in step too.
        ref.read(expensesViewModelProvider.notifier).loadExpenses();
        saved = true;
    }
    if (saved == true && mounted) _refresh();
  }

  Future<bool?> _openVoucher(String type, {AccountVoucher? voucher}) {
    return Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => VoucherFormScreen(type: type, voucher: voucher)),
    );
  }

  // In Income & Expense an expense row's id is the payment's, not the expense's,
  // so expenses are only edited from the expense book.
  bool _canOpen(LedgerEntry e) =>
      !e.cancelled &&
      ((e.isManual && e.voucherId != null) ||
          (widget.kind == 'expenses' && e.sourceType == 'EXPENSE' && e.sourceId != null));

  /// Manual rows open the voucher form; expense rows open the Expenses tab's
  /// own form, so an expense is only ever edited in one place.
  Future<void> _editManual(LedgerEntry e) async {
    if (!_canOpen(e)) return;
    if (!e.isManual) {
      try {
        final x = await ref.read(apiServiceProvider).expense(e.sourceId!);
        if (!mounted) return;
        await showExpenseFormSheet(context, expense: x);
        if (mounted) _refresh();
      } catch (err) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorMessage(err))));
      }
      return;
    }
    try {
      final v = await ref.read(apiServiceProvider).accountVoucher(e.voucherId!);
      if (!mounted) return;
      final saved = await _openVoucher(v.type, voucher: v);
      if (saved == true && mounted) _refresh();
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorMessage(err))));
    }
  }

  /// The row's pop-up: what the ledger knows, what is behind it, and the way on
  /// to the full record or the voucher / expense form.
  Future<void> _showDetail(LedgerEntry e) async {
    final billRow = (e.sourceType == 'INVOICE' || e.sourceType == 'BAR_BILL') && e.sourceId != null;
    String rupees(num? v) => v == null || v == 0 ? '' : formatPrice(v);
    final date = DateTime.tryParse(e.date);
    final paidBy = _paidBy(e);
    final rows = <(String, String)>[
      ('Details', e.description ?? ''),
      ('Paid by', paidBy.isNotEmpty ? paidBy : (e.mode == null ? '' : kPaymentMethodLabel[e.mode] ?? e.mode!)),
      ('Reference', e.reference ?? ''),
      ('Taxable value', rupees(e.taxable)),
      ('CGST', rupees(e.cgst)),
      ('SGST', rupees(e.sgst)),
      // A manual sale carries its GST as one figure.
      ('GST', e.cgst == 0 && e.sgst == 0 ? rupees(e.tax) : ''),
      ('Non-GST', rupees(e.nonGst)),
      ('Round off', rupees(e.roundOff)),
      ('Paid', rupees(e.paid)),
      ('Due', widget.kind == 'expenses' ? rupees(e.amount - (e.paid ?? 0)) : ''),
    ];
    final isIn = e.direction == 'IN', isOut = e.direction == 'OUT';
    final head = EntryHead(
      title: (e.party != null && e.party!.isNotEmpty) ? e.party! : (e.description ?? _chipLabel(e.category)),
      subtitle: [
        if ((e.docNo ?? '').isNotEmpty) e.docNo!,
        date == null ? e.date : '${_weekdays[date.weekday - 1]}, ${formatDate(date)}',
      ].join(' · '),
      amount: '${isIn ? '+ ' : (isOut ? '- ' : '')}${formatPrice(e.amount)}',
      pills: [
        if (e.category.isNotEmpty) (_chipLabel(e.category), AccTone.info),
        if (isIn) ('Money in', AccTone.good),
        if (isOut) ('Money out', AccTone.bad),
        if (_statusLabel(e.paymentStatus).isNotEmpty) (_statusLabel(e.paymentStatus), _statusTone(e.paymentStatus)),
        (_origin(e), e.cancelled ? AccTone.bad : AccTone.neutral),
      ],
      rows: [for (final r in rows) if (r.$2.isNotEmpty) r],
    );

    var opened = false;
    final go = await showEntryDetail(
      context,
      entry: e,
      head: head,
      action: !_canOpen(e) ? null : (e.isManual ? 'Edit voucher' : 'Edit expense'),
      billRow: billRow,
      onOpened: () => opened = true,
    );
    if (!mounted) return;
    if (opened) _refresh();
    if (go == true) await _editManual(e);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(accountsLedgerProvider(_query));
    final phone = AppTheme.isPhone(context);
    final g = AppTheme.gutter(context);
    final data = async.valueOrNull;
    // Desktop table: the whole screen is the table. The toolbar scrolls away with
    // the rows, the column titles then stick to the top and the total line stays at
    // the bottom.
    final tableMode = !phone && data != null && data.days.isNotEmpty;

    final search = AccSearch(
      controller: _search,
      hint: 'Search name, bill number or note',
      hasText: _q.isNotEmpty,
      onSubmitted: (v) => setState(() => _q = v.trim()),
      onClear: () {
        _search.clear();
        setState(() => _q = '');
      },
    );
    final filters = _filterButton();
    // Desktop: search, dates and filters on one line. Phone: search and filters
    // on the first line, the date control full width under it.
    final toolbar = <Widget>[
      if (phone) ...[
        Row(children: [Expanded(child: search), if (filters != null) ...[const SizedBox(width: AppTheme.s8), filters]]),
        const SizedBox(height: AppTheme.s8),
        SizedBox(width: double.infinity, child: _datePill()),
      ] else
        Row(
          children: [
            Expanded(child: search),
            const SizedBox(width: AppTheme.s8),
            _datePill(),
            if (filters != null) ...[const SizedBox(width: AppTheme.s8), filters],
          ],
        ),
      const SizedBox(height: AppTheme.s8),
      AccExportButtons(table: data == null || data.days.isEmpty ? null : () => _exportTable(data)),
      if (data != null) ...[..._categoryChips(data), const SizedBox(height: AppTheme.s16), _summary(data)],
      const SizedBox(height: AppTheme.s16),
    ];

    final Widget? body = async.when(
      loading: () => const Padding(padding: EdgeInsets.all(AppTheme.s32), child: Center(child: CircularProgressIndicator())),
      error: (e, _) => StateView(
        icon: Icons.cloud_off_rounded,
        title: 'Could not load this ledger',
        message: apiErrorMessage(e),
        action: NeuButton(primary: true, onPressed: _refresh, child: const Text('Try again')),
      ),
      data: (r) {
        if (r.days.isEmpty) {
          return const StateView(
            icon: Icons.inbox_rounded,
            title: 'Nothing for these dates',
            message: 'Try another date range or clear the filters.',
          );
        }
        if (!phone) return _table(r);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final d in r.days) ...[_dayHeader(d), ...d.entries.map(_entryCard), const SizedBox(height: AppTheme.s8)],
            if ((r.manualTotals['count'] ?? 0) > 0)
              const Text('Includes entries typed in by hand (marked Manual).', style: TextStyle(color: accMuted, fontSize: 12)),
          ],
        );
      },
    );

    return Scaffold(
      // Embedded in the Accounts tab the shell paints behind it; opened from an
      // overview card it is its own route, and a transparent one shows black.
      backgroundColor: widget.embedded ? Colors.transparent : AppTheme.bg,
      appBar: widget.embedded ? null : AppBar(title: Text(widget.title)),
      // The same round "+" the Expenses list has, on every ledger.
      floatingActionButton: !_canAdd
          ? null
          // On the desktop table the button sits above the pinned total line.
          : Padding(
              padding: EdgeInsets.only(bottom: tableMode ? 52 : 0),
              child: FloatingActionButton(
                backgroundColor: AppTheme.ctaBg(context),
                foregroundColor: AppTheme.ctaFg(context),
                elevation: 2,
                tooltip: widget.kind == 'expenses' ? 'Add expense' : 'Add voucher',
                onPressed: _add,
                child: const Icon(Icons.add_rounded),
              ),
            ),
      // One page that scrolls top to bottom: the filters, the totals, then every row.
      body: RefreshIndicator(
        onRefresh: () async => _refresh(),
        color: AppTheme.accent,
        child: tableMode
            // Flush with the top bar and the bottom of the screen: the column titles sit
            // right under the navbar and the total line on the bottom edge.
            ? DeskTablePage(
                padding: EdgeInsets.fromLTRB(g, 0, g, 0),
                top: [const SizedBox(height: AppTheme.s16), ...toolbar],
                table: _table(data),
              )
            : Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: phone ? 900 : double.infinity),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(g, AppTheme.s16, g, 96),
                    children: [...toolbar, body!],
                  ),
                ),
              ),
      ),
    );
  }

  /// The download holds exactly what is on screen: same dates, filters and columns.
  AccExportTable _exportTable(LedgerResponse r) {
    final cols = _columns;
    // A money cell back to a number, so Excel can add the column up.
    Object value(_Col c, String shown) =>
        c.right ? (num.tryParse(shown.replaceAll(RegExp('[₹,]'), '')) ?? shown) : shown;
    final filtered = _q.isNotEmpty || _category != null || _categoryId != null || _activeFilters > 0;
    return AccExportTable(
      title: widget.title,
      // A filtered file must not pass for the whole book.
      period: '$_rangeText${filtered ? ' (filtered)' : ''}',
      fileName: '${widget.title.replaceAll('&', 'and').replaceAll(' ', '-')}-${_iso(_from)}-to-${_iso(_to)}',
      lodgeName: ref.read(authViewModelProvider).me?.lodge.name,
      columns: [
        (label: 'Date', flex: 80, money: false),
        for (final c in cols) (label: c.label, flex: c.width, money: c.right),
      ],
      rows: [
        for (final d in r.days)
          for (final e in d.entries)
            [d.date, for (final c in cols) value(c, c.label == 'Status' ? _statusLabel(c.cell(e)) : c.cell(e))],
      ],
      totals: ['Total', for (final c in cols) value(c, c.total?.call(r.totals) ?? '')],
    );
  }

  String get _rangeText => _from == _to
      ? formatDate(_from)
      : '${_from.day} ${_monthShort[_from.month - 1]}${_from.year == _to.year ? '' : ' ${_from.year}'} – ${formatDate(_to)}';

  Widget _datePill() => AccDatePill(
    label: _preset,
    dates: _rangeText,
    options: const [...accRangePresets, 'Custom'],
    onSelected: (choice) async {
      if (choice == 'Custom') {
        await _pickCustom();
      } else {
        setState(() => _apply(choice));
      }
    },
  );

  int get _activeFilters => (_direction != null ? 1 : 0) + (_mode != null ? 1 : 0) + (_status != null ? 1 : 0) + (_showCancelled ? 1 : 0);

  /// The app's own filter button, with the same panel the Expenses list opens.
  Widget? _filterButton() {
    if (widget.kind == 'gst') return null;
    return NeuFilterButton(
      multi: true,
      active: _activeFilters > 0,
      onReset: () => setState(() {
        _direction = null;
        _mode = null;
        _status = null;
        _showCancelled = false;
      }),
      builder: (close) => StatefulBuilder(
        builder: (context, setSheet) {
          void pick(VoidCallback change) {
            setState(change);
            setSheet(() {});
          }

          Widget group<T>(String title, String allLabel, T? current, Iterable<(T, String)> options, ValueChanged<T?> onPick) => NeuFilterPanel(
            title: title,
            children: [
              NeuFilterRow(label: allLabel, on: current == null, icon: Icons.apps_rounded, onTap: () => pick(() => onPick(null))),
              for (final (v, label) in options)
                NeuFilterRow(label: label, on: current == v, icon: Icons.label_rounded, onTap: () => pick(() => onPick(v))),
            ],
          );

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.kind == 'money') ...[
                group<String>('MONEY', 'In and out', _direction, const [('IN', 'Money in'), ('OUT', 'Money out')], (v) => _direction = v),
                const SizedBox(height: AppTheme.s16),
                group<String>(
                  'PAID BY',
                  'Any mode',
                  _mode,
                  [for (final m in kPaymentMethods) (m, kPaymentMethodLabel[m] ?? m)],
                  (v) => _mode = v,
                ),
              ],
              if (widget.kind == 'expenses')
                group<String>('PAYMENT STATUS', 'Any status', _status, const [('PAID', 'Paid'), ('PARTIAL', 'Partly paid'), ('PENDING', 'Pending')], (v) => _status = v),
              if (widget.kind == 'sales' || widget.kind == 'money') ...[
                if (widget.kind == 'money') const SizedBox(height: AppTheme.s16),
                group<bool>('CANCELLED VOUCHERS', 'Hide them', _showCancelled ? true : null, const [(true, 'Show them')], (v) => _showCancelled = v == true),
              ],
            ],
          );
        },
      ),
    );
  }

  List<Widget> _categoryChips(LedgerResponse r) {
    if (r.categories.isEmpty) return const [];
    final isMoney = widget.kind == 'money';
    return [
      const SizedBox(height: AppTheme.s12),
      AccChipScroller([
        AccChip(
          label: isMoney ? 'All kinds' : 'All',
          selected: _category == null && _categoryId == null,
          onTap: () => setState(() {
            _category = null;
            _categoryId = null;
          }),
        ),
        for (final c in r.categories)
          AccChip(
            label: _chipLabel(c.key),
            count: c.count,
            selected: widget.kind == 'expenses' ? _categoryId == c.id : _category == c.key,
            onTap: () => setState(() {
              if (widget.kind == 'expenses') {
                _categoryId = c.id;
              } else {
                _category = c.key;
              }
            }),
          ),
      ]),
    ];
  }

  String _chipLabel(String key) => switch (key) {
    'ROOM' => 'Room',
    'EVENT' => 'Event',
    'RESTAURANT' => 'Restaurant',
    'BAR' => 'Bar',
    // The sales and GST books use OTHER for the other-services section.
    'OTHER' => 'Other services',
    'OTHER_INCOME' => 'Other income',
    'CREDIT' => 'Credit recovery',
    'EXPENSE' => 'Expenses',
    'REFUND' => 'Refunds',
    'MANUAL' => 'Manual',
    _ => key,
  };

  Widget _summary(LedgerResponse r) {
    final t = r.totals;
    num v(String k) => t[k] ?? 0;
    final stats = switch (widget.kind) {
      'sales' => [
        AccStat(label: 'Sales', value: formatPrice(v('amount')), icon: Icons.sell_rounded),
        AccStat(label: 'GST in sales', value: formatPrice(v('tax')), icon: Icons.receipt_rounded, color: AppTheme.edit),
        if (v('nonGst') != 0)
          AccStat(label: 'Liquor / drinks (non-GST)', value: formatPrice(v('nonGst')), icon: Icons.local_bar_rounded),
      ],
      'money' => [
        AccStat(label: 'Money in', value: formatPrice(v('in')), icon: Icons.south_west_rounded, color: accIn),
        AccStat(label: 'Money out', value: formatPrice(v('out')), icon: Icons.north_east_rounded, color: accOut),
        AccStat(label: 'Net', value: formatPrice(v('net')), icon: Icons.swap_vert_rounded),
      ],
      'expenses' => [
        AccStat(label: 'Spent', value: formatPrice(v('amount')), icon: Icons.receipt_long_rounded),
        AccStat(label: 'Paid', value: formatPrice(v('paid')), icon: Icons.check_circle_outline_rounded, color: accIn),
        AccStat(label: 'Still to pay', value: formatPrice(v('due')), icon: Icons.hourglass_bottom_rounded, color: accWait),
      ],
      _ => [
        AccStat(label: 'Taxable value', value: formatPrice(v('taxable')), icon: Icons.request_quote_rounded),
        AccStat(label: 'CGST', value: formatPrice(v('cgst')), icon: Icons.receipt_rounded, color: AppTheme.edit),
        AccStat(label: 'SGST', value: formatPrice(v('sgst')), icon: Icons.receipt_rounded, color: AppTheme.edit),
        if (v('nonGst') != 0)
          AccStat(label: 'Liquor / drinks (non-GST)', value: formatPrice(v('nonGst')), icon: Icons.local_bar_rounded),
        if (v('nonGstBillValue') != 0)
          AccStat(
            label: 'In taxable value: non-GST bills',
            value: formatPrice(v('nonGstBillValue')),
            icon: Icons.info_outline_rounded,
            color: accWait,
          ),
      ],
    };
    final count = v('count').toInt();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AccGrid(maxCols: 4, children: stats),
        const SizedBox(height: AppTheme.s8),
        Text(
          '$count ${count == 1 ? 'entry' : 'entries'}',
          style: const TextStyle(color: accMuted, fontSize: 13),
        ),
      ],
    );
  }

  String _dayLabel(LedgerDay d) {
    final dt = DateTime.tryParse(d.date);
    return dt == null ? d.date : '${_weekdays[dt.weekday - 1]}, ${formatDate(dt)}';
  }

  String _daySub(LedgerDay d) {
    final t = d.totals;
    return switch (widget.kind) {
      'money' => 'In ${formatPrice(t['in'] ?? 0)} · Out ${formatPrice(t['out'] ?? 0)}',
      'expenses' => 'Spent ${formatPrice(t['amount'] ?? 0)}',
      'gst' => 'GST ${formatPrice(t['tax'] ?? 0)}',
      _ => formatPrice(t['amount'] ?? 0),
    };
  }

  // ── Desktop: the app's standard table ─────────────────────────────────────

  String _money(num v) => v == 0 ? '' : formatPrice(v);

  // Where an entry came from: made by the app, or typed in by hand.
  String _origin(LedgerEntry e) => e.cancelled ? 'Cancelled' : (e.isManual ? 'Manual' : 'App');

  // How a sale was paid: every method used, plus "Credit" for an unpaid part.
  String _paidBy(LedgerEntry e) {
    final parts = [for (final m in e.modes) kPaymentMethodLabel[m] ?? m, if (e.onCredit) 'Credit'];
    return parts.join(', ');
  }

  // Widths are tuned so every ledger fits a laptop-sized window (about 1200
  // logical px of table) without sideways scrolling; wider windows stretch them.
  List<_Col> get _columns {
    String mode(LedgerEntry e) => e.mode == null ? '' : (kPaymentMethodLabel[e.mode] ?? e.mode!);
    switch (widget.kind) {
      case 'money':
        return [
          _Col('Document', 140, (e) => e.docNo ?? ''),
          _Col('Party', 150, (e) => e.party ?? ''),
          _Col('Kind', 90, (e) => _chipLabel(e.category)),
          _Col('Details', 160, (e) => e.description ?? ''),
          _Col('Mode', 80, mode),
          _Col('Reference', 110, (e) => e.reference ?? ''),
          _Col('Money in', 110, (e) => e.direction == 'IN' ? _money(e.amount) : '',
              right: true, total: (t) => _money(t['in'] ?? 0)),
          _Col('Money out', 110, (e) => e.direction == 'OUT' ? _money(e.amount) : '',
              right: true, total: (t) => _money(t['out'] ?? 0)),
          _Col('Origin', 90, _origin),
        ];
      case 'expenses':
        return [
          _Col('Voucher', 140, (e) => e.docNo ?? ''),
          _Col('Vendor', 140, (e) => e.party ?? ''),
          _Col('Category', 115, (e) => _chipLabel(e.category)),
          _Col('Details', 160, (e) => e.description ?? ''),
          _Col('Mode', 75, mode),
          _Col('Status', 90, (e) => e.paymentStatus ?? ''),
          _Col('Amount', 105, (e) => _money(e.amount), right: true, total: (t) => _money(t['amount'] ?? 0)),
          _Col('Paid', 105, (e) => _money(e.paid ?? 0), right: true, total: (t) => _money(t['paid'] ?? 0)),
          _Col('Due', 105, (e) => _money(e.amount - (e.paid ?? 0)), right: true, total: (t) => _money(t['due'] ?? 0)),
        ];
      case 'gst':
        return [
          _Col('Bill no.', 140, (e) => e.docNo ?? ''),
          _Col('Customer', 160, (e) => e.party ?? ''),
          _Col('Category', 100, (e) => _chipLabel(e.category)),
          _Col('Taxable value', 120, (e) => _money(e.taxable), right: true, total: (t) => _money(t['taxable'] ?? 0)),
          _Col('CGST', 100, (e) => _money(e.cgst), right: true, total: (t) => _money(t['cgst'] ?? 0)),
          _Col('SGST', 100, (e) => _money(e.sgst), right: true, total: (t) => _money(t['sgst'] ?? 0)),
          _Col('Total GST', 110, (e) => _money(e.tax), right: true, total: (t) => _money(t['tax'] ?? 0)),
          _Col('Non-GST', 100, (e) => _money(e.nonGst), right: true, total: (t) => _money(t['nonGst'] ?? 0)),
          _Col('Round off', 90, (e) => _money(e.roundOff), right: true, total: (t) => _money(t['roundOff'] ?? 0)),
          _Col('Bill amount', 120, (e) => _money(e.amount), right: true, total: (t) => _money(t['amount'] ?? 0)),
        ];
      default:
        return [
          _Col('Bill no.', 150, (e) => e.docNo ?? ''),
          _Col('Customer', 140, (e) => e.party ?? ''),
          _Col('Category', 100, (e) => _chipLabel(e.category)),
          _Col('Details', 130, (e) => e.description ?? ''),
          _Col('Taxable value', 115, (e) => _money(e.taxable), right: true, total: (t) => _money(t['taxable'] ?? 0)),
          _Col('GST', 90, (e) => _money(e.tax), right: true, total: (t) => _money(t['tax'] ?? 0)),
          _Col('Non-GST', 100, (e) => _money(e.nonGst), right: true, total: (t) => _money(t['nonGst'] ?? 0)),
          _Col('Round off', 90, (e) => _money(e.roundOff), right: true, total: (t) => _money(t['roundOff'] ?? 0)),
          _Col('Amount', 110, (e) => _money(e.amount), right: true, total: (t) => _money(t['amount'] ?? 0)),
          _Col('Paid by', 130, _paidBy),
          _Col('Origin', 90, _origin),
        ];
    }
  }

  AccTone _statusTone(String? s) => switch (s) {
    'PAID' => AccTone.good,
    'PARTIAL' => AccTone.warn,
    'PENDING' => AccTone.bad,
    _ => AccTone.neutral,
  };

  String _statusLabel(String? s) => s == null || s.isEmpty ? '' : s[0] + s.substring(1).toLowerCase();

  // Names and document numbers are what you scan for; everything else is quieter.
  static const _primaryCols = {'Bill no.', 'Customer', 'Party', 'Vendor', 'Document', 'Voucher'};

  Widget _cell(_Col c, LedgerEntry e) {
    final value = c.cell(e);
    final dim = e.cancelled ? AppTheme.muted : null;
    switch (c.label) {
      case 'Origin':
        return AccPill(
          value,
          tone: value == 'Cancelled' ? AccTone.bad : (value == 'Manual' ? AccTone.info : AccTone.neutral),
        );
      case 'Status':
        return value.isEmpty ? const DeskText('') : AccPill(_statusLabel(value), tone: _statusTone(value));
      case 'Money in':
        return accAmount(value.isEmpty ? '' : '+ $value', color: dim ?? accIn);
      case 'Money out':
        return accAmount(value.isEmpty ? '' : '- $value', color: dim ?? accOut);
    }
    if (c.right) return accAmount(value, color: dim);
    if (_primaryCols.contains(c.label)) return accPrimary(value, color: dim);
    return e.cancelled ? DeskText(value, size: 13, weight: FontWeight.w400, color: AppTheme.muted, wrap: true) : accSecondary(value);
  }

  DeskTable _table(LedgerResponse r) {
    final cols = _columns;
    Widget total(_Col c, int i, Map<String, num> t, String first, {Widget? second, double size = 13}) {
      if (i == 0) return DeskText(first, size: size, weight: FontWeight.w700, wrap: true);
      if (i == 1 && second != null) return second;
      final s = c.total?.call(t);
      return s == null ? const SizedBox.shrink() : accAmount(s, strong: true, size: size);
    }

    final rows = <DeskRow>[];
    for (final d in r.days) {
      final n = d.entries.length;
      rows.add(
        DeskRow(
          // Darker than the header and the stripes, so each day's block stands apart.
          color: AppTheme.sidebarBrandWashEdge,
          cells: [
            for (var i = 0; i < cols.length; i++)
              total(
                cols[i],
                i,
                d.totals,
                _dayLabel(d),
                second: DeskText('$n ${n == 1 ? 'entry' : 'entries'}', size: 12.5, weight: FontWeight.w400, color: AppTheme.text),
              ),
          ],
        ),
      );
      for (final e in d.entries) {
        rows.add(
          DeskRow(
            onTap: () => _showDetail(e),
            cells: [for (final c in cols) _cell(c, e)],
          ),
        );
      }
    }
    return DeskTable(
      minScale: 0.85,
      columns: [for (final c in cols) DeskColumn(c.label, c.width, align: c.right ? TextAlign.right : TextAlign.left)],
      rows: rows,
      headerStyle: accTableHeader,
      // The grand total, pinned under the rows like the bottom line of a spreadsheet.
      footer: DeskRow(
        color: AppTheme.accent.withValues(alpha: 0.10),
        cells: [for (var i = 0; i < cols.length; i++) total(cols[i], i, r.totals, 'Total', size: 13.5)],
      ),
    );
  }

  // ── Phone: day headers and entry cards ────────────────────────────────────

  Widget _dayHeader(LedgerDay d) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, AppTheme.s8, 2, AppTheme.s8),
      child: Row(
        children: [
          Expanded(
            child: Text(_dayLabel(d), style: const TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w700)),
          ),
          Text(_daySub(d), style: const TextStyle(color: AppTheme.text, fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  (IconData, Color) _entryIcon(LedgerEntry e) {
    if (widget.kind == 'money') {
      return e.direction == 'IN' ? (Icons.south_west_rounded, accIn) : (Icons.north_east_rounded, accOut);
    }
    if (widget.kind == 'expenses') return (Icons.receipt_long_rounded, AppTheme.accent);
    if (widget.kind == 'gst') return (Icons.receipt_rounded, AppTheme.edit);
    return switch (e.category) {
      'ROOM' => (Icons.bed_rounded, AppTheme.accent),
      'EVENT' => (Icons.celebration_rounded, AppTheme.accent),
      'RESTAURANT' => (Icons.restaurant_rounded, AppTheme.accent),
      'BAR' => (Icons.local_bar_rounded, AppTheme.accent),
      _ => (Icons.sell_rounded, AppTheme.accent),
    };
  }

  Widget _entryCard(LedgerEntry e) {
    final isIn = e.direction == 'IN';
    final isOut = e.direction == 'OUT';
    final amountColor = e.cancelled ? AppTheme.muted : (isIn ? accIn : (isOut ? accOut : AppTheme.heading));
    final amountText = '${isIn ? '+ ' : isOut ? '- ' : ''}${formatPrice(widget.kind == 'gst' ? e.tax : e.amount)}';
    final title = (e.party != null && e.party!.isNotEmpty) ? e.party! : (e.description ?? e.category);
    final bits = <String>[
      if (e.docNo != null) e.docNo!,
      if (e.description != null && e.description != title) e.description!,
      if (e.mode != null) kPaymentMethodLabel[e.mode] ?? e.mode!,
      if (e.reference != null) 'Ref ${e.reference}',
    ];
    final extra = switch (widget.kind) {
      'gst' => [
        'Taxable ${formatPrice(e.taxable)} · CGST ${formatPrice(e.cgst)} · SGST ${formatPrice(e.sgst)}',
        if (e.nonGst != 0) 'Non-GST ${formatPrice(e.nonGst)}',
        if (e.roundOff != 0) 'Round off ${formatPrice(e.roundOff)}',
      ].join(' · '),
      'expenses' => 'Paid ${formatPrice(e.paid ?? 0)} of ${formatPrice(e.amount)}',
      'sales' => [
        if (e.tax > 0) 'incl. GST ${formatPrice(e.tax)}',
        if (e.nonGst != 0) 'Non-GST ${formatPrice(e.nonGst)}',
        if (e.roundOff != 0) 'Round off ${formatPrice(e.roundOff)}',
        if (_paidBy(e).isNotEmpty) 'Paid by ${_paidBy(e)}',
      ].join(' · '),
      _ => null,
    };
    final (icon, color) = _entryIcon(e);
    const sub = TextStyle(color: AppTheme.text, fontSize: 13, height: 1.3);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.s8),
      child: NeuCard(
        radius: AppTheme.rMedium,
        shadow: AppTheme.subtle,
        padding: const EdgeInsets.all(AppTheme.s12),
        onTap: () => _showDetail(e),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AccIconTile(icon, color: e.cancelled ? AppTheme.muted : color),
            const SizedBox(width: AppTheme.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: e.cancelled ? AppTheme.muted : AppTheme.heading,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      decoration: e.cancelled ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  if (bits.isNotEmpty) Text(bits.join(' · '), style: sub),
                  if (extra != null && extra.isNotEmpty) Text(extra, style: sub),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      AccPill(_chipLabel(widget.kind == 'money' ? (e.category.isEmpty ? 'Payment' : e.category) : e.category), tone: AccTone.info),
                      if (widget.kind == 'expenses' && e.paymentStatus != null)
                        AccPill(_statusLabel(e.paymentStatus), tone: _statusTone(e.paymentStatus)),
                      if (e.isManual) const AccPill('Manual'),
                      if (e.cancelled) const AccPill('Cancelled', tone: AccTone.bad),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppTheme.s8),
            Text(amountText, style: accAmountStyle.copyWith(color: amountColor, fontSize: 15)),
          ],
        ),
      ),
    );
  }
}

/// "What kind of voucher?" for Income & Expense: money received or money paid.
class _ChooseKind extends StatelessWidget {
  const _ChooseKind();

  @override
  Widget build(BuildContext context) {
    Widget option(String type, IconData icon, Color color, String title, String sub) => Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.s8),
      child: NeuCard(
        radius: AppTheme.rMedium,
        shadow: AppTheme.subtle,
        onTap: () => Navigator.pop(context, type),
        child: Row(
          children: [
            AccIconTile(icon, color: color),
            const SizedBox(width: AppTheme.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w600)),
                  Text(sub, style: const TextStyle(color: AppTheme.text, fontSize: 13)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Add a voucher', style: TextStyle(color: AppTheme.heading, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: AppTheme.s12),
          option('RECEIPT', Icons.south_west_rounded, accIn, 'Money received', 'Cash or a payment not on a bill'),
          option('PAYMENT', Icons.north_east_rounded, accOut, 'Money paid', 'Cash or a payment you made'),
        ],
      ),
    );
  }
}
