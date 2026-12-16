import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../domain/models/bar.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/compact_date_picker.dart';
import '../../widgets/desk_table.dart';
import '../../widgets/format.dart';
import '../../widgets/h_scroll_table.dart';
import '../../widgets/page_kit.dart';
import '../accounts/accounts_export.dart';
import '../accounts/accounts_kit.dart';
import '../theme.dart';
import 'report_links.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// The Bar report's full registers as a ledger-style sheet: `orders` lists
/// every bar bill day by day, `items` is item-wise sale. Starts on the dates
/// the report was showing.
class BarRegisterPage extends ConsumerStatefulWidget {
  final String kind; // orders | items

  /// Back to the report this page was opened from.
  final VoidCallback? onBack;
  const BarRegisterPage({super.key, required this.kind, this.onBack});

  @override
  ConsumerState<BarRegisterPage> createState() => _BarRegisterPageState();
}

class _BarRegisterPageState extends ConsumerState<BarRegisterPage> {
  late DateTime _from;
  late DateTime _to;
  final _search = TextEditingController();
  String _q = '';
  BarSales? _sales;
  List<BarBillRow> _bills = const [];
  String? _error;
  bool _loading = true;

  bool get _items => widget.kind == 'items';

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _from = DateTime(today.year, today.month, 1);
    _to = DateTime(today.year, today.month, today.day);
    final range = ref.read(reportRangeProvider);
    if (range != null) {
      _from = DateTime.parse(range.from);
      _to = DateTime.parse(range.to);
    }
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final from = _iso(_from), to = _iso(_to);
    try {
      final uc = ref.read(barUsecaseProvider);
      final sales = _items ? await uc.salesReport(from, to) : null;
      final bills = _items ? const <BarBillRow>[] : await uc.bills(from, to);
      if (!mounted || from != _iso(_from) || to != _iso(_to)) return;
      setState(() {
        _sales = sales;
        _bills = bills;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = apiErrorMessage(e);
        _loading = false;
      });
    }
  }

  void _pickPreset(String preset) {
    if (preset == 'Custom') {
      _pickRange();
      return;
    }
    final (from, to) = accPresetRange(preset);
    _from = from;
    _to = to;
    _load();
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final r = await showAppDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year, now.month + 1, 0),
      initialDateRange: DateTimeRange(start: _from, end: _to),
    );
    if (r == null) return;
    _from = DateTime(r.start.year, r.start.month, r.start.day);
    _to = DateTime(r.end.year, r.end.month, r.end.day);
    _load();
  }

  String get _rangeText => _from == _to ? formatDate(_from) : '${formatDate(_from)} – ${formatDate(_to)}';

  /// The same item can arrive from counter and room bills: add them together.
  List<BarSalesItem> _merged(BarSales s) {
    final by = <String, BarSalesItem>{};
    for (final i in s.byItem) {
      final k = '${i.kind}|${i.name}|${i.size}';
      final h = by[k];
      by[k] = h == null
          ? i
          : BarSalesItem(
              name: i.name,
              size: i.size,
              category: h.category.isEmpty ? i.category : h.category,
              orders: h.orders + i.orders,
              quantity: h.quantity + i.quantity,
              ml: h.ml + i.ml,
              amount: h.amount + i.amount,
              kind: i.kind,
            );
    }
    return by.values.toList()..sort((a, b) => b.amount.compareTo(a.amount));
  }

  List<BarSalesItem> _itemRows() => [
    for (final i in _merged(_sales!))
      if (_q.isEmpty || '${i.name} ${i.size} ${i.category}'.toLowerCase().contains(_q)) i,
  ];

  List<BarBillRow> _billRows() => [
    for (final b in _bills)
      if (_q.isEmpty || '${b.billNumber} ${b.customerName ?? ''}'.toLowerCase().contains(_q)) b,
  ];

  static String _name(BarSalesItem i) => i.size.isEmpty ? i.name : '${i.name} (${i.size})';
  static String _day(BarBillRow b) => (b.billDate ?? '').length >= 10 ? b.billDate!.substring(0, 10) : '';

  AccExportTable _export() {
    final title = _items ? 'Bar item wise sale' : 'All bar orders';
    final period = '$_rangeText${_q.isEmpty ? '' : ' (filtered)'}';
    final fileName = '${title.replaceAll(' ', '-')}-${_iso(_from)}-to-${_iso(_to)}';
    final lodge = ref.read(authViewModelProvider).me?.lodge.name;
    if (_items) {
      final all = _merged(_sales!);
      final total = all.fold<double>(0, (t, i) => t + i.amount);
      final rows = _itemRows();
      return AccExportTable(
        title: title,
        period: period,
        fileName: fileName,
        lodgeName: lodge,
        columns: const [
          (label: 'Item', flex: 150, money: false),
          (label: 'Category', flex: 100, money: false),
          (label: 'Total orders', flex: 80, money: false),
          (label: 'Qty sold', flex: 80, money: false),
          (label: 'ml sold', flex: 80, money: false),
          (label: 'Sale amount', flex: 100, money: true),
          (label: 'Share of sales', flex: 80, money: false),
        ],
        rows: [
          for (final i in rows)
            [_name(i), i.category, '${i.orders}', '${i.quantity}', '${i.ml}', i.amount, '${total > 0 ? (i.amount / total * 100).round() : 0}%'],
        ],
        totals: ['Total', '', '', '${rows.fold<int>(0, (t, i) => t + i.quantity)}', '${rows.fold<int>(0, (t, i) => t + i.ml)}', rows.fold<double>(0, (t, i) => t + i.amount), ''],
      );
    }
    final rows = _billRows();
    num sum(num Function(BarBillRow) f) => rows.fold<num>(0, (t, b) => t + f(b));
    return AccExportTable(
      title: title,
      period: period,
      fileName: fileName,
      lodgeName: lodge,
      columns: const [
        (label: 'Date', flex: 80, money: false),
        (label: 'Bill', flex: 90, money: false),
        (label: 'Customer', flex: 130, money: false),
        (label: 'Drinks tax', flex: 90, money: true),
        (label: 'Food GST', flex: 90, money: true),
        (label: 'Discount', flex: 90, money: true),
        (label: 'On credit', flex: 90, money: true),
        (label: 'Total', flex: 100, money: true),
      ],
      rows: [
        for (final b in rows)
          [_day(b), b.billNumber, b.customerName ?? '', b.taxAmount, b.foodTaxAmount, b.discountAmount, b.creditAmount, b.total],
      ],
      totals: ['Total', '', '', sum((b) => b.taxAmount), sum((b) => b.foodTaxAmount), sum((b) => b.discountAmount), sum((b) => b.creditAmount), sum((b) => b.total)],
    );
  }

  DeskText _t(String s, {bool bold = false}) => DeskText(s, size: 13, weight: bold ? FontWeight.w700 : FontWeight.w400);

  DeskTable _itemsTable({bool shrink = false}) {
    final total = _merged(_sales!).fold<double>(0, (t, i) => t + i.amount);
    final rows = _itemRows();
    final qty = rows.fold<int>(0, (t, i) => t + i.quantity);
    final ml = rows.fold<int>(0, (t, i) => t + i.ml);
    final amt = rows.fold<double>(0, (t, i) => t + i.amount);
    const blank = SizedBox.shrink();
    return DeskTable(
      shrink: shrink,
      minScale: 0.85,
      headerStyle: accTableHeader,
      columns: const [
        DeskColumn('Item', 220),
        DeskColumn('Category', 140),
        DeskColumn('Total orders', 110, align: TextAlign.right),
        DeskColumn('Qty sold', 100, align: TextAlign.right),
        DeskColumn('ml sold', 100, align: TextAlign.right),
        DeskColumn('Sale amount', 130, align: TextAlign.right),
        DeskColumn('Share of sales', 120, align: TextAlign.right),
      ],
      rows: [
        for (final i in rows)
          DeskRow(cells: [
            _t(_name(i), bold: true),
            _t(i.category),
            accAmount('${i.orders}'),
            accAmount('${i.quantity}'),
            accAmount('${i.ml}'),
            accAmount(formatPrice(i.amount), strong: true),
            accAmount('${total > 0 ? (i.amount / total * 100).round() : 0}%'),
          ]),
      ],
      footer: DeskRow(color: AppTheme.accent.withValues(alpha: 0.10), cells: [
        _t('Total', bold: true), blank, blank,
        accAmount('$qty', strong: true), accAmount('$ml', strong: true), accAmount(formatPrice(amt), strong: true), blank,
      ]),
    );
  }

  DeskTable _billsTable({bool shrink = false}) {
    final bills = _billRows();
    final byDay = <String, List<BarBillRow>>{};
    for (final b in bills) {
      byDay.putIfAbsent(_day(b), () => []).add(b);
    }
    final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
    String money(num v) => v == 0 ? '' : formatPrice(v);
    num sum(Iterable<BarBillRow> l, num Function(BarBillRow) f) => l.fold<num>(0, (t, b) => t + f(b));
    List<Widget> moneyCells(Iterable<BarBillRow> l, {bool strong = false}) => [
      accAmount(money(sum(l, (b) => b.taxAmount)), strong: strong),
      accAmount(money(sum(l, (b) => b.foodTaxAmount)), strong: strong),
      accAmount(money(sum(l, (b) => b.discountAmount)), strong: strong),
      accAmount(money(sum(l, (b) => b.creditAmount)), strong: strong),
      accAmount(formatPrice(sum(l, (b) => b.total)), strong: true),
    ];
    final rows = <DeskRow>[];
    for (final d in days) {
      final list = byDay[d]!;
      rows.add(DeskRow(color: AppTheme.sidebarBrandWashEdge, cells: [
        _t(d.isEmpty ? '' : formatDate(DateTime.parse(d)), bold: true),
        _t('${list.length} ${list.length == 1 ? 'bill' : 'bills'}'),
        ...moneyCells(list, strong: true),
      ]));
      for (final b in list) {
        rows.add(DeskRow(cells: [_t(b.billNumber, bold: true), _t(b.customerName ?? ''), ...moneyCells([b])]));
      }
    }
    return DeskTable(
      shrink: shrink,
      minScale: 0.85,
      headerStyle: accTableHeader,
      columns: const [
        DeskColumn('Bill', 130),
        DeskColumn('Customer', 170),
        DeskColumn('Drinks tax', 110, align: TextAlign.right),
        DeskColumn('Food GST', 110, align: TextAlign.right),
        DeskColumn('Discount', 110, align: TextAlign.right),
        DeskColumn('On credit', 110, align: TextAlign.right),
        DeskColumn('Total', 130, align: TextAlign.right),
      ],
      rows: rows,
      footer: DeskRow(color: AppTheme.accent.withValues(alpha: 0.10), cells: [
        _t('Total', bold: true), const SizedBox.shrink(), ...moneyCells(bills, strong: true),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = AppTheme.isPhone(context);
    final g = AppTheme.gutter(context);
    final loaded = !_loading && _error == null && (_items ? _sales != null : true);
    final empty = !loaded || (_items ? _itemRows().isEmpty : _billRows().isEmpty);

    final toolbar = <Widget>[
      if (widget.onBack != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: widget.onBack,
            icon: const Icon(Icons.arrow_back_rounded, size: 20),
            label: const Text('Bar report'),
            style: TextButton.styleFrom(foregroundColor: AppTheme.link, minimumSize: const Size(0, 44)),
          ),
        ),
      Row(children: [
        Expanded(
          child: AccSearch(
            controller: _search,
            hint: _items ? 'Search item or category' : 'Search bill number or customer',
            hasText: _q.isNotEmpty,
            onSubmitted: (v) => setState(() => _q = v.trim().toLowerCase()),
            onClear: () {
              _search.clear();
              setState(() => _q = '');
            },
          ),
        ),
        const SizedBox(width: AppTheme.s8),
        AccDatePill(label: accPresetOf(_from, _to), dates: _rangeText, options: const [...accRangePresets, 'Custom'], onSelected: _pickPreset),
      ]),
      const SizedBox(height: AppTheme.s8),
      AccExportButtons(table: empty ? null : _export),
      const SizedBox(height: AppTheme.s16),
    ];

    Widget? message;
    if (_loading) {
      message = const Padding(padding: EdgeInsets.all(AppTheme.s32), child: Center(child: CircularProgressIndicator()));
    } else if (_error != null) {
      message = StateView(icon: Icons.cloud_off_rounded, title: 'Could not load this report', message: _error!);
    } else if (empty) {
      message = const StateView(icon: Icons.inbox_rounded, title: 'Nothing for these dates', message: 'Try another date range or clear the search.');
    }

    final table = message == null ? (_items ? _itemsTable(shrink: phone) : _billsTable(shrink: phone)) : null;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: table != null && !phone
          ? DeskTablePage(padding: EdgeInsets.fromLTRB(g, 0, g, 0), top: [const SizedBox(height: AppTheme.s16), ...toolbar], table: table)
          : ListView(
              padding: EdgeInsets.fromLTRB(g, AppTheme.s16, g, 96),
              children: [
                ...toolbar,
                if (message != null) message else HScrollTable(child: TableSheet(width: table!.widthFor(context), child: table)),
              ],
            ),
    );
  }
}
