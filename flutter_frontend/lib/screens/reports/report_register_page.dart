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
import 'booking_register_rows.dart' show paidByLabel;
import 'report_links.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

enum _K { text, num, money }

class _Col {
  final String label;
  final double width;
  final _K kind;
  final bool tax;
  const _Col(this.label, this.width, [this.kind = _K.text, this.tax = false]);
  bool get right => kind != _K.text;
}

/// One sheet: its columns, its rows (a [String] for text, a [num] for number
/// and money cells), which columns the Total line adds up, and a search text per row.
class _Sheet {
  final String title;
  final String subtitle;
  final List<_Col> cols;
  final List<List<Object>> rows;
  final Set<String> sums;
  final List<String> search;
  const _Sheet(this.title, this.subtitle, this.cols, this.rows, this.sums, this.search);
}

String _day(String? s) => (s == null || s.length < 10) ? '' : formatDate(DateTime.parse(s.substring(0, 10)));
String _stamp(String? s) => (s == null || s.isEmpty) ? '' : formatDateTime(s);
String _label(String s) => s.isEmpty ? s : s[0] + s.substring(1).toLowerCase().replaceAll('_', ' ');
String _pct(num part, num whole) => '${whole > 0 ? (part / whole * 100).round() : 0}%';

/// A Sales-report tab's full register (`orders`) or the same rows added up
/// by room / type / service / linen item (`items`), as a ledger-style sheet.
/// Starts on the dates the report was showing.
class ReportRegisterPage extends ConsumerStatefulWidget {
  final String tab; // bookings | events | services | laundry
  final String kind; // orders | items
  final VoidCallback? onBack;
  const ReportRegisterPage({super.key, required this.tab, required this.kind, this.onBack});

  @override
  ConsumerState<ReportRegisterPage> createState() => _ReportRegisterPageState();
}

class _ReportRegisterPageState extends ConsumerState<ReportRegisterPage> {
  late DateTime _from;
  late DateTime _to;
  final _search = TextEditingController();
  String _q = '';
  bool _showTax = true;
  Object? _report;
  String? _error;
  bool _loading = true;

  static const _backLabel = {
    'bookings': 'Room Bookings report',
    'events': 'Events & Functions report',
    'services': 'Other services report',
    'laundry': 'Laundry report',
  };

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
      final uc = ref.read(reportsUsecaseProvider);
      final Object r = switch (widget.tab) {
        'bookings' => await uc.bookingsReport(fromDate: from, toDate: to),
        'events' => await uc.eventsReport(fromDate: from, toDate: to),
        'services' => await uc.servicesReport(fromDate: from, toDate: to),
        _ => await uc.laundryReport(fromDate: from, toDate: to),
      };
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
  bool get _items => widget.kind == 'items';

  // ── The eight sheets ──────────────────────────────────────────────────────

  _Sheet _build() {
    final r = _report!;
    switch (widget.tab) {
      case 'bookings':
        final bookings = (r as BookingsReport).bookings;
        if (!_items) {
          return _Sheet(
            'All bookings',
            'Every stay in the period, one row each',
            const [
              _Col('Bill no.', 90), _Col('Guest', 150), _Col('Phone', 100), _Col('Room', 60), _Col('Category', 100),
              _Col('Check-in', 100), _Col('Check-out', 100), _Col('Nights', 60, _K.num), _Col('Status', 100),
              _Col('Advance', 90, _K.money),
              _Col('Discount', 90, _K.money, true), _Col('Taxable value', 100, _K.money, true), _Col('CGST', 80, _K.money, true),
              _Col('SGST', 80, _K.money, true), _Col('Round off', 80, _K.money, true),
              _Col('Room billed', 100, _K.money), _Col('Balance', 100, _K.money), _Col('Paid by', 130),
            ],
            [
              for (final b in bookings)
                [
                  b.invoiceNumber ?? '', b.guestName ?? '', b.guestPhone ?? '', b.roomNumber ?? '', b.categoryName ?? '',
                  _day(b.checkInDate), _day(b.checkOutDate), b.nights, _label(b.status), b.advanceAmount,
                  b.discountAmount ?? 0, b.taxableValue ?? 0, b.cgstAmount ?? 0, b.sgstAmount ?? 0, b.roundOff ?? 0,
                  b.billedAmount ?? 0, b.balanceCollected ?? 0, paidByLabel(b),
                ],
            ],
            {'Nights', 'Advance', 'Discount', 'Taxable value', 'CGST', 'SGST', 'Round off', 'Room billed', 'Balance'},
            [for (final b in bookings) '${b.guestName} ${b.roomNumber} ${b.invoiceNumber ?? ''}'],
          );
        }
        final by = <String, ({String cat, int stays, int nights, num billed})>{};
        for (final b in bookings.where((b) => b.status != 'CANCELLED')) {
          final k = b.roomNumber ?? '—';
          final h = by[k];
          by[k] = (cat: b.categoryName ?? '', stays: (h?.stays ?? 0) + 1, nights: (h?.nights ?? 0) + b.nights, billed: (h?.billed ?? 0) + (b.billedAmount ?? 0));
        }
        final rooms = by.entries.toList()..sort((a, b) => b.value.billed.compareTo(a.value.billed));
        final total = rooms.fold<num>(0, (t, e) => t + e.value.billed);
        return _Sheet(
          'Room wise sale',
          'What each room earned in the period',
          const [_Col('Room', 100), _Col('Category', 140), _Col('Stays', 80, _K.num), _Col('Nights', 80, _K.num), _Col('Room billed', 120, _K.money), _Col('Share of sales', 110, _K.num)],
          [for (final e in rooms) [e.key, e.value.cat, e.value.stays, e.value.nights, e.value.billed, _pct(e.value.billed, total)]],
          {'Stays', 'Nights', 'Room billed'},
          [for (final e in rooms) '${e.key} ${e.value.cat}'],
        );
      case 'events':
        final events = (r as EventsReport).events;
        if (!_items) {
          return _Sheet(
            'All events',
            'Every function in the period, one row each',
            const [
              _Col('Bill no.', 90), _Col('Function', 160), _Col('Type', 100), _Col('Organiser', 140), _Col('Phone', 100), _Col('Venue', 120),
              _Col('Date', 130), _Col('Pax', 60, _K.num), _Col('Status', 100), _Col('Advance', 90, _K.money),
              _Col('Total', 100, _K.money), _Col('On credit', 100, _K.money), _Col('Credit party', 130), _Col('Balance due', 100, _K.money),
            ],
            [
              for (final e in events)
                [
                  e.invoiceNumber ?? '', e.title, _label(e.eventType), e.organiserName ?? '', e.organiserPhone ?? '', e.venueName ?? '', _stamp(e.startAt),
                  e.finalPax ?? (e.guaranteedPax > 0 ? e.guaranteedPax : e.expectedPax), _label(e.status), e.advanceAmount, e.totalAmount, e.creditAmount, e.creditAmount > 0 ? (e.creditParty ?? '') : '', e.balanceDue,
                ],
            ],
            {'Pax', 'Advance', 'Total', 'On credit', 'Balance due'},
            [for (final e in events) '${e.title} ${e.organiserName ?? ''} ${e.invoiceNumber ?? ''} ${e.venueName ?? ''}'],
          );
        }
        final by = <String, ({int events, int pax, num total})>{};
        for (final e in events.where((e) => e.status != 'CANCELLED')) {
          final h = by[e.eventType];
          by[e.eventType] = (events: (h?.events ?? 0) + 1, pax: (h?.pax ?? 0) + (e.finalPax ?? (e.guaranteedPax > 0 ? e.guaranteedPax : e.expectedPax)), total: (h?.total ?? 0) + e.totalAmount);
        }
        final types = by.entries.toList()..sort((a, b) => b.value.total.compareTo(a.value.total));
        final total = types.fold<num>(0, (t, e) => t + e.value.total);
        return _Sheet(
          'Event type wise sale',
          'Functions added up by type',
          const [_Col('Event type', 160), _Col('Events', 80, _K.num), _Col('Pax', 80, _K.num), _Col('Total', 120, _K.money), _Col('Share of sales', 110, _K.num)],
          [for (final e in types) [_label(e.key), e.value.events, e.value.pax, e.value.total, _pct(e.value.total, total)]],
          {'Events', 'Pax', 'Total'},
          [for (final e in types) e.key],
        );
      case 'services':
        final s = r as ServicesReport;
        if (!_items) {
          return _Sheet(
            'All service uses',
            'Every use of a service in the period',
            const [_Col('Started', 140), _Col('Service', 160), _Col('Qty', 60, _K.num), _Col('Guest', 140), _Col('Room', 70), _Col('Status', 100), _Col('Bill no.', 100), _Col('Amount', 100, _K.money)],
            [
              for (final u in s.usages)
                [_stamp(u.startedAt), u.serviceName, u.quantity, u.guestName ?? '', u.roomNumber ?? '', u.voided ? 'Voided' : _label(u.status), u.invoiceNumber ?? '', u.lineTotal],
            ],
            {'Amount'},
            [for (final u in s.usages) '${u.serviceName} ${u.guestName ?? ''} ${u.invoiceNumber ?? ''} ${u.roomNumber ?? ''}'],
          );
        }
        final list = [...s.byService]..sort((a, b) => b.value.compareTo(a.value));
        final total = list.fold<num>(0, (t, e) => t + e.value);
        return _Sheet(
          'Service wise sale',
          'What each service earned in the period',
          const [_Col('Service', 200), _Col('Uses', 80, _K.num), _Col('Quantity', 90, _K.num), _Col('Value', 120, _K.money), _Col('Share of sales', 110, _K.num)],
          [for (final e in list) [e.serviceName, e.uses, e.quantity, e.value, _pct(e.value, total)]],
          {'Uses', 'Quantity', 'Value'},
          [for (final e in list) e.serviceName],
        );
      default:
        final l = r as LaundryReport;
        if (!_items) {
          return _Sheet(
            'All laundry orders',
            'Every guest laundry order taken in the period',
            const [_Col('Tag', 80), _Col('Guest', 150), _Col('Room', 80), _Col('Pieces', 70, _K.num), _Col('Status', 100), _Col('Taken in', 140), _Col('Handed over', 140), _Col('Amount', 100, _K.money), _Col('Profit', 100, _K.money)],
            [
              for (final o in l.guest.orders)
                [o.tagNumber, o.guestName ?? '', o.roomNumber ?? 'Walk-in', o.pieces, _label(o.status), _stamp(o.receivedAt), _stamp(o.deliveredAt), o.total, o.profit ?? 0],
            ],
            {'Pieces', 'Amount', 'Profit'},
            [for (final o in l.guest.orders) '${o.tagNumber} ${o.guestName ?? ''} ${o.roomNumber ?? ''}'],
          );
        }
        return _Sheet(
          'Linen item wise report',
          'Each linen item through the wash',
          const [_Col('Item', 180), _Col('Changed in rooms', 130, _K.num), _Col('Sent', 80, _K.num), _Col('Received', 90, _K.num), _Col('Lost', 70, _K.num), _Col('Damaged', 90, _K.num), _Col('Owned now', 100, _K.num), _Col('In wash now', 100, _K.num)],
          [for (final i in l.linen.byItem) [i.name, i.changed, i.sent, i.received, i.lost, i.damaged, i.owned, i.inWashNow]],
          {'Changed in rooms', 'Sent', 'Received', 'Lost', 'Damaged'},
          [for (final i in l.linen.byItem) i.name],
        );
    }
  }

  // ── Rendering ─────────────────────────────────────────────────────────────

  String _cell(_Col c, Object v) => switch (c.kind) {
    _K.money => (v is num && v != 0) ? formatPrice(v) : '',
    _K.num => v is num ? (v == v.roundToDouble() ? '${v.round()}' : '$v') : '$v',
    _K.text => '$v',
  };

  num _sum(_Sheet s, List<_Col> cols, List<List<Object>> rows, int i) {
    final label = cols[i].label;
    // The rows keep every column; find this column's place in the full list.
    final at = s.cols.indexWhere((c) => c.label == label);
    return rows.fold<num>(0, (t, r) => t + (r[at] is num ? r[at] as num : 0));
  }

  AccExportTable _export(_Sheet s, List<_Col> cols, List<List<Object>> rows) {
    final idx = [for (final c in cols) s.cols.indexWhere((x) => x.label == c.label)];
    return AccExportTable(
      title: s.title,
      period: '$_rangeText${_q.isEmpty ? '' : ' (filtered)'}',
      fileName: '${s.title.replaceAll(' ', '-')}-${_iso(_from)}-to-${_iso(_to)}',
      lodgeName: ref.read(authViewModelProvider).me?.lodge.name,
      columns: [for (final c in cols) (label: c.label, flex: c.width, money: c.kind == _K.money)],
      rows: [
        for (final r in rows) [for (var i = 0; i < cols.length; i++) cols[i].kind == _K.money ? (r[idx[i]] as num) : _cell(cols[i], r[idx[i]])],
      ],
      totals: [
        for (var i = 0; i < cols.length; i++)
          i == 0 ? 'Total' : (s.sums.contains(cols[i].label) ? _sum(s, cols, rows, i) : ''),
      ],
    );
  }

  DeskTable _table(_Sheet s, List<_Col> cols, List<List<Object>> rows, {bool shrink = false}) {
    final idx = [for (final c in cols) s.cols.indexWhere((x) => x.label == c.label)];
    Widget cellW(_Col c, String t, {bool bold = false}) =>
        c.right ? accAmount(t, strong: bold) : DeskText(t, size: 13, weight: bold ? FontWeight.w700 : FontWeight.w400);
    return DeskTable(
      shrink: shrink,
      minScale: 0.85,
      headerStyle: accTableHeader,
      columns: [for (final c in cols) DeskColumn(c.label, c.width, align: c.right ? TextAlign.right : TextAlign.left)],
      rows: [
        for (final r in rows)
          DeskRow(cells: [for (var i = 0; i < cols.length; i++) cellW(cols[i], _cell(cols[i], r[idx[i]]), bold: i == 0 || cols[i].kind == _K.money)]),
      ],
      footer: DeskRow(color: AppTheme.accent.withValues(alpha: 0.10), cells: [
        for (var i = 0; i < cols.length; i++)
          i == 0
              ? cellW(cols[i], 'Total', bold: true)
              : s.sums.contains(cols[i].label)
              ? cellW(cols[i], _cell(cols[i], _sum(s, cols, rows, i)), bold: true)
              : const SizedBox.shrink(),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = AppTheme.isPhone(context);
    final g = AppTheme.gutter(context);
    _Sheet? sheet;
    var cols = <_Col>[];
    var rows = <List<Object>>[];
    if (!_loading && _error == null && _report != null) {
      sheet = _build();
      cols = [for (final c in sheet.cols) if (_showTax || !c.tax) c];
      rows = [
        for (var i = 0; i < sheet.rows.length; i++)
          if (_q.isEmpty || sheet.search[i].toLowerCase().contains(_q)) sheet.rows[i],
      ];
    }
    final empty = sheet == null || rows.isEmpty;
    final hasTax = sheet != null && sheet.cols.any((c) => c.tax);

    final toolbar = <Widget>[
      if (widget.onBack != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: widget.onBack,
            icon: const Icon(Icons.arrow_back_rounded, size: 20),
            label: Text(_backLabel[widget.tab] ?? 'Report'),
            style: TextButton.styleFrom(foregroundColor: AppTheme.link, minimumSize: const Size(0, 44)),
          ),
        ),
      Row(children: [
        Expanded(
          child: AccSearch(
            controller: _search,
            hint: 'Search',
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
      Row(children: [
        Expanded(child: AccExportButtons(table: empty ? null : () => _export(sheet!, cols, rows))),
        if (hasTax)
          FilterChip(label: const Text('Tax columns'), selected: _showTax, onSelected: (v) => setState(() => _showTax = v)),
      ]),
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

    final table = message == null ? _table(sheet!, cols, rows, shrink: phone) : null;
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
