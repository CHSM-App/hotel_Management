import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../domain/models/report.dart';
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

/// The Restaurant report's full registers as a ledger-style sheet:
/// `orders` lists every food order day by day, `items` is item-wise sale.
/// Starts on the dates the report was showing.
class FoodRegisterPage extends ConsumerStatefulWidget {
  final String kind; // orders | items

  /// Back to the report this page was opened from.
  final VoidCallback? onBack;
  const FoodRegisterPage({super.key, required this.kind, this.onBack});

  @override
  ConsumerState<FoodRegisterPage> createState() => _FoodRegisterPageState();
}

class _FoodRegisterPageState extends ConsumerState<FoodRegisterPage> {
  late DateTime _from;
  late DateTime _to;
  final _search = TextEditingController();
  String _q = '';
  FoodOrdersReport? _report;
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
      final r = await ref.read(reportsUsecaseProvider).foodOrdersReport(fromDate: from, toDate: to);
      if (!mounted || from != _iso(_from) || to != _iso(_to)) return;
      setState(() {
        _report = r;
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

  static String _place(ReportFoodOrderRow o) => o.roomNumber ?? o.tableLabel ?? '';
  static const _sourceLabel = {'ROOM': 'Room', 'TABLE': 'Table', 'COUNTER': 'Counter'};
  static bool _counted(ReportFoodOrderRow o) => o.status != 'CANCELLED';

  List<ReportFoodOrderRow> _orders(FoodOrdersReport r) => [
    for (final o in r.orders)
      if (_q.isEmpty || '#${o.orderNumber} ${o.guestName ?? ''} ${_place(o)} ${o.invoiceNumber ?? ''}'.toLowerCase().contains(_q))
        o,
  ];

  List<FoodItemSale> _itemRows(FoodOrdersReport r) => [
    for (final i in r.byItem)
      if (_q.isEmpty || '${i.name} ${i.portion}'.toLowerCase().contains(_q)) i,
  ];

  AccExportTable _export(FoodOrdersReport r) {
    final title = _items ? 'Item wise sale' : 'All food orders';
    final base = (
      title: title,
      period: '$_rangeText${_q.isEmpty ? '' : ' (filtered)'}',
      fileName: '${title.replaceAll(' ', '-')}-${_iso(_from)}-to-${_iso(_to)}',
      lodge: ref.read(authViewModelProvider).me?.lodge.name,
    );
    if (_items) {
      final rows = _itemRows(r);
      final total = r.byItem.fold<double>(0, (t, i) => t + i.amount);
      return AccExportTable(
        title: base.title,
        period: base.period,
        fileName: base.fileName,
        lodgeName: base.lodge,
        columns: const [
          (label: 'Item', flex: 150, money: false),
          (label: 'Category', flex: 100, money: false),
          (label: 'Total orders', flex: 80, money: false),
          (label: 'Qty sold', flex: 80, money: false),
          (label: 'Sale amount', flex: 100, money: true),
          (label: 'Share of sales', flex: 80, money: false),
        ],
        rows: [
          for (final i in rows)
            [i.name, i.category, '${i.orders}', '${i.quantity}', i.amount, '${total > 0 ? (i.amount / total * 100).round() : 0}%'],
        ],
        totals: ['Total', '', '', '${rows.fold<int>(0, (t, i) => t + i.quantity)}', rows.fold<double>(0, (t, i) => t + i.amount), ''],
      );
    }
    final rows = _orders(r);
    return AccExportTable(
      title: base.title,
      period: base.period,
      fileName: base.fileName,
      lodgeName: base.lodge,
      columns: const [
        (label: 'Date', flex: 80, money: false),
        (label: 'Order', flex: 60, money: false),
        (label: 'Source', flex: 70, money: false),
        (label: 'Room / Table', flex: 80, money: false),
        (label: 'Guest', flex: 120, money: false),
        (label: 'Items', flex: 50, money: false),
        (label: 'Status', flex: 80, money: false),
        (label: 'Bill no.', flex: 80, money: false),
        (label: 'Amount', flex: 90, money: true),
      ],
      rows: [
        for (final o in rows)
          [o.orderDate, '#${o.orderNumber}', _sourceLabel[o.source] ?? o.source, _place(o), o.guestName ?? '', '${o.itemCount}', o.status, o.invoiceNumber ?? '', _counted(o) ? o.subtotal : ''],
      ],
      totals: ['Total', '', '', '', '', '', '', '', rows.where(_counted).fold<num>(0, (t, o) => t + o.subtotal)],
    );
  }

  DeskText _t(String s, {bool bold = false}) => DeskText(s, size: 13, weight: bold ? FontWeight.w700 : FontWeight.w400);

  DeskTable _itemsTable(FoodOrdersReport r, {bool shrink = false}) {
    final rows = _itemRows(r);
    final total = r.byItem.fold<double>(0, (t, i) => t + i.amount);
    final qty = rows.fold<int>(0, (t, i) => t + i.quantity);
    final amt = rows.fold<double>(0, (t, i) => t + i.amount);
    return DeskTable(
      shrink: shrink,
      minScale: 0.85,
      headerStyle: accTableHeader,
      columns: const [
        DeskColumn('Item', 220),
        DeskColumn('Category', 140),
        DeskColumn('Total orders', 110, align: TextAlign.right),
        DeskColumn('Qty sold', 100, align: TextAlign.right),
        DeskColumn('Sale amount', 130, align: TextAlign.right),
        DeskColumn('Share of sales', 120, align: TextAlign.right),
      ],
      rows: [
        for (final i in rows)
          DeskRow(cells: [
            _t(i.name, bold: true),
            _t(i.category),
            accAmount('${i.orders}'),
            accAmount('${i.quantity}'),
            accAmount(formatPrice(i.amount), strong: true),
            accAmount('${total > 0 ? (i.amount / total * 100).round() : 0}%'),
          ]),
      ],
      footer: DeskRow(color: AppTheme.accent.withValues(alpha: 0.10), cells: [
        _t('Total', bold: true), const SizedBox.shrink(), const SizedBox.shrink(),
        accAmount('$qty', strong: true), accAmount(formatPrice(amt), strong: true), const SizedBox.shrink(),
      ]),
    );
  }

  DeskTable _ordersTable(FoodOrdersReport r, {bool shrink = false}) {
    final orders = _orders(r);
    final byDay = <String, List<ReportFoodOrderRow>>{};
    for (final o in orders) {
      byDay.putIfAbsent(o.orderDate, () => []).add(o);
    }
    final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
    num sum(Iterable<ReportFoodOrderRow> l) => l.where(_counted).fold<num>(0, (t, o) => t + o.subtotal);
    const blank = SizedBox.shrink();
    final rows = <DeskRow>[];
    for (final d in days) {
      final list = byDay[d]!;
      rows.add(DeskRow(color: AppTheme.sidebarBrandWashEdge, cells: [
        _t(formatDate(DateTime.parse(d)), bold: true),
        _t('${list.length} ${list.length == 1 ? 'order' : 'orders'}'),
        blank, blank, blank, blank, blank, blank,
        accAmount(formatPrice(sum(list)), strong: true),
      ]));
      for (final o in list) {
        rows.add(DeskRow(cells: [
          _t('#${o.orderNumber}', bold: true),
          _t(o.placedAt.length >= 16 ? formatDateTime(o.placedAt).split(' ').last : ''),
          _t(_sourceLabel[o.source] ?? o.source),
          _t(_place(o)),
          _t(o.guestName ?? ''),
          accAmount('${o.itemCount}'),
          AccPill(o.status[0] + o.status.substring(1).toLowerCase(), tone: o.status == 'CANCELLED' ? AccTone.bad : AccTone.neutral),
          _t(o.invoiceNumber ?? ''),
          accAmount(_counted(o) ? formatPrice(o.subtotal) : '—', strong: true),
        ]));
      }
    }
    return DeskTable(
      shrink: shrink,
      minScale: 0.85,
      headerStyle: accTableHeader,
      columns: const [
        DeskColumn('Order', 100),
        DeskColumn('Placed', 80),
        DeskColumn('Source', 90),
        DeskColumn('Room / Table', 110),
        DeskColumn('Guest', 160),
        DeskColumn('Items', 70, align: TextAlign.right),
        DeskColumn('Status', 110),
        DeskColumn('Bill no.', 110),
        DeskColumn('Amount', 120, align: TextAlign.right),
      ],
      rows: rows,
      footer: DeskRow(color: AppTheme.accent.withValues(alpha: 0.10), cells: [
        _t('Total', bold: true), blank, blank, blank, blank, blank, blank, blank,
        accAmount(formatPrice(sum(orders)), strong: true),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    final phone = AppTheme.isPhone(context);
    final g = AppTheme.gutter(context);
    final empty = r == null || (_items ? _itemRows(r).isEmpty : _orders(r).isEmpty);

    final toolbar = <Widget>[
      if (widget.onBack != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: widget.onBack,
            icon: const Icon(Icons.arrow_back_rounded, size: 20),
            label: const Text('Restaurant report'),
            style: TextButton.styleFrom(foregroundColor: AppTheme.link, minimumSize: const Size(0, 44)),
          ),
        ),
      Row(children: [
        Expanded(
          child: AccSearch(
            controller: _search,
            hint: _items ? 'Search item' : 'Search order, guest, table or bill number',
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
      AccExportButtons(table: r == null || empty ? null : () => _export(r)),
      const SizedBox(height: AppTheme.s16),
    ];

    Widget? message;
    if (_loading && r == null) {
      message = const Padding(padding: EdgeInsets.all(AppTheme.s32), child: Center(child: CircularProgressIndicator()));
    } else if (_error != null && r == null) {
      message = StateView(icon: Icons.cloud_off_rounded, title: 'Could not load this report', message: _error!);
    } else if (empty) {
      message = const StateView(icon: Icons.inbox_rounded, title: 'Nothing for these dates', message: 'Try another date range or clear the search.');
    }

    final table = message == null ? (_items ? _itemsTable(r!, shrink: phone) : _ordersTable(r!, shrink: phone)) : null;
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
