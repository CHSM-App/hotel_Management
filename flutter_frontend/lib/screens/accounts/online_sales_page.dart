import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/booking.dart';
import '../../domain/models/invoice.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/compact_date_picker.dart';
import '../../widgets/desk_table.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../../widgets/ota_widgets.dart';
import '../../widgets/page_kit.dart';
import '../bookings/booking_detail_screen.dart';
import '../bookings/take_booking_screen.dart';
import '../reports/report_links.dart';
import '../theme.dart';
import 'accounts_export.dart';
import 'accounts_kit.dart';
import 'ota_payout_dialog.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// One online booking and the bills raised against it.
class OnlineSale {
  final Booking booking;
  final List<Invoice> bills;
  const OnlineSale(this.booking, this.bills);

  bool get cancelled => booking.status == 'CANCELLED';
  bool get billed => bills.isNotEmpty;

  /// Everything billed on this stay.
  num get sales => bills.fold<num>(0, (sum, i) => sum + i.totalAmount);

  /// What the booking is worth: its bills once raised, its price until then.
  num get value => billed ? sales : (booking.totalPrice ?? 0);

  String get billNumbers => bills.map((i) => i.invoiceNumber).whereType<String>().join(', ');

  /// Paid online by the guest and not yet paid on to the property.
  bool get payoutPending => !cancelled && (booking.otaPrepaidAmount ?? 0) > 0 && booking.otaPayoutDate == null;

  /// What the platform is expected to send: what the guest paid, less its cut.
  num get payoutDue => (booking.otaPrepaidAmount ?? 0) - (booking.otaCommission ?? 0);
}

/// The online bookings that check in between [from] and [to], newest stay
/// first, each with its issued bills. The booking list also returns stays that
/// only overlap the range, which are dropped so no stay counts in two months.
/// With [byBillDate], [invoices] are the bills dated in the range instead, and
/// every online booking one of them belongs to is listed.
List<OnlineSale> onlineSales(List<Booking> bookings, List<Invoice> invoices, String from, String to, {bool byBillDate = false}) {
  final bills = <int, List<Invoice>>{};
  for (final i in invoices) {
    if (i.status == 'ISSUED' && i.bookingId != null) (bills[i.bookingId!] ??= []).add(i);
  }
  final rows = [
    for (final b in bookings)
      if (b.source == 'OTA' &&
          (byBillDate
              ? bills.containsKey(b.id)
              : (b.checkInDate ?? '').compareTo(from) >= 0 && (b.checkInDate ?? '').compareTo(to) <= 0))
        OnlineSale(b, bills[b.id] ?? const []),
  ];
  return rows..sort((a, b) => (b.booking.checkInDate ?? '').compareTo(a.booking.checkInDate ?? ''));
}

final _onlineSalesProvider = FutureProvider.autoDispose.family<List<OnlineSale>, (String, String, bool)>((ref, range) async {
  final api = ref.watch(apiServiceProvider);
  final (from, to, byBillDate) = range;
  if (byBillDate) {
    // ponytail: a bill dated over a year away from its stay would be missed.
    String shift(String iso, int days) => _iso(DateTime.parse(iso).add(Duration(days: days)));
    final results = await Future.wait([
      api.bookings(fromDate: shift(from, -365), toDate: shift(to, 365)),
      api.invoices(from: from, to: to),
    ]);
    return onlineSales(results[0] as List<Booking>, results[1] as List<Invoice>, from, to, byBillDate: true);
  }
  final today = _iso(DateTime.now());
  // A stay's bill is dated on or after its check-in, often after the range ends.
  final billsTo = to.compareTo(today) > 0 ? to : today;
  final results = await Future.wait([
    api.bookings(fromDate: from, toDate: to),
    api.invoices(from: from, to: billsTo),
  ]);
  return onlineSales(results[0] as List<Booking>, results[1] as List<Invoice>, from, to);
});

// The ledgers' ranges, plus next month for arrivals still to come.
const _presets = [...accRangePresets, 'Next month', 'Custom'];

/// Indirect sales: every booking that came through an online platform, what was
/// sold on it and whether the platform has paid.
class OnlineSalesPage extends ConsumerStatefulWidget {
  const OnlineSalesPage({super.key});

  @override
  ConsumerState<OnlineSalesPage> createState() => _OnlineSalesPageState();
}

class _OnlineSalesPageState extends ConsumerState<OnlineSalesPage> {
  late DateTime _from;
  late DateTime _to;
  String _preset = 'This month';
  final _search = TextEditingController();
  String _q = '';
  String? _platform;
  bool _byBillDate = false;
  bool _pendingOnly = false;

  @override
  void initState() {
    super.initState();
    _apply('This month');
    // Reached from a report, which counts sales by bill date.
    final range = ref.read(reportRangeProvider);
    if (range != null) {
      _from = DateTime.parse(range.from);
      _to = DateTime.parse(range.to);
      _preset = 'Custom';
      _byBillDate = true;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  // Whole months: online bookings are mostly for stays still to come.
  void _apply(String preset) {
    final now = DateTime.now();
    final shift = switch (preset) { 'This month' => 0, 'Last month' => -1, 'Next month' => 1, _ => null };
    final (from, to) = shift == null
        ? accPresetRange(preset)
        : (DateTime(now.year, now.month + shift, 1), DateTime(now.year, now.month + shift + 1, 0));
    _from = from;
    _to = to;
    _preset = preset;
  }

  (String, String, bool) get _range => (_iso(_from), _iso(_to), _byBillDate);

  String get _rangeText => _from == _to ? formatDate(_from) : '${formatDate(_from)} – ${formatDate(_to)}';

  void _refresh() => ref.invalidate(_onlineSalesProvider);

  Future<void> _pick(String choice) async {
    if (choice != 'Custom') {
      setState(() => _apply(choice));
      return;
    }
    final now = DateTime.now();
    final r = await showAppDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 2),
      initialDateRange: DateTimeRange(start: _from, end: _to),
    );
    if (r == null || !mounted) return;
    setState(() {
      _from = r.start;
      _to = r.end;
      _preset = 'Custom';
    });
  }

  bool _matches(OnlineSale s) {
    if (_q.isEmpty) return true;
    final b = s.booking;
    return [b.guestName, b.guestPhone, b.bookingNumber, b.externalBookingId, s.billNumbers]
        .whereType<String>()
        .any((v) => v.toLowerCase().contains(_q.toLowerCase()));
  }

  Future<void> _open(OnlineSale s) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BookingDetailScreen(bookingId: s.booking.id)));
    if (mounted) _refresh();
  }

  String _status(OnlineSale s) => switch (s.booking.status) {
    'CHECKED_IN' => 'Checked in',
    'CHECKED_OUT' => 'Checked out',
    'CANCELLED' => 'Cancelled',
    _ => 'Booked',
  };

  AccTone _tone(OnlineSale s) => switch (s.booking.status) {
    'CHECKED_IN' => AccTone.info,
    'CHECKED_OUT' => AccTone.good,
    'CANCELLED' => AccTone.bad,
    _ => AccTone.warn,
  };

  String _payout(OnlineSale s) {
    final b = s.booking;
    if (b.otaPayoutDate != null) return '${formatPrice(b.otaPayoutAmount)} · ${formatIsoDate(b.otaPayoutDate)}';
    return s.payoutPending ? 'Pending ${formatPrice(s.payoutDue)}' : '';
  }

  Future<void> _addBooking() async {
    await Navigator.of(context).push(FullWidthRoute(builder: (_) => const TakeBookingScreen(otaEntry: true)));
    if (mounted) _refresh();
  }

  Future<void> _markPayout(List<OnlineSale> pending) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => OtaPayoutDialog(pending: [for (final s in pending) s.booking]),
    );
    if (saved == true && mounted) _refresh();
  }

  Future<void> _undoPayout(OnlineSale s) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Undo this payout?'),
        content: Text('${_payout(s)} for ${s.booking.guestName ?? 'this booking'} will be taken back out of the money ledger.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Undo payout')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await ref.read(apiServiceProvider).undoOtaPayout(s.booking.id);
      _refresh();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorMessage(e))));
    }
  }

  Widget _payoutCell(OnlineSale s) => s.booking.otaPayoutDate == null
      ? accSecondary(_payout(s))
      : Row(
          children: [
            Expanded(child: accSecondary(_payout(s))),
            IconButton(
              tooltip: 'Undo payout',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.undo_rounded, size: 16),
              onPressed: () => _undoPayout(s),
            ),
          ],
        );

  Widget _badge(OnlineSale s) => OtaPill(isOta: true, channel: s.booking.channel);

  String _platformName(OnlineSale s) => channelInfo(s.booking.channel).name;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_onlineSalesProvider(_range));
    final phone = AppTheme.isPhone(context);
    final g = AppTheme.gutter(context);
    final all = async.valueOrNull;
    final found = (all ?? const <OnlineSale>[]).where(_matches).toList();
    final counts = <String, int>{};
    for (final s in found) {
      counts[_platformName(s)] = (counts[_platformName(s)] ?? 0) + 1;
    }
    final onPlatform = found.where((s) => _platform == null || _platformName(s) == _platform).toList();
    final pending = onPlatform.where((s) => s.payoutPending).toList();
    final rows = _pendingOnly ? pending : onPlatform;
    final due = pending.fold<num>(0, (sum, s) => sum + s.payoutDue);
    final received = rows.fold<num>(0, (sum, s) => sum + (s.booking.otaPayoutAmount ?? 0));
    final canBook = ref.watch(authViewModelProvider).me?.user.can('bookings.manage') ?? false;
    final live = rows.where((s) => !s.cancelled);
    final value = live.fold<num>(0, (sum, s) => sum + s.value);
    // A cancelled stay can still carry a bill (a cancellation charge): that is a sale.
    final billed = rows.fold<num>(0, (sum, s) => sum + s.sales);
    final unbilled = live.where((s) => !s.billed).fold<num>(0, (sum, s) => sum + s.value);

    final search = AccSearch(
      controller: _search,
      hint: 'Search guest, booking or bill number',
      hasText: _q.isNotEmpty,
      onSubmitted: (v) => setState(() => _q = v.trim()),
      onClear: () {
        _search.clear();
        setState(() => _q = '');
      },
    );
    final dates = AccDatePill(label: _preset, dates: _rangeText, options: _presets, onSelected: _pick);

    final dateBasis = AccChipScroller([
      AccChip(label: 'By check-in date', selected: !_byBillDate, onTap: () => setState(() => _byBillDate = false)),
      AccChip(label: 'By bill date', selected: _byBillDate, onTap: () => setState(() => _byBillDate = true)),
    ]);
    final exports = AccExportButtons(table: rows.isEmpty ? null : () => _exportTable(rows, value, billed));
    final actions = <Widget>[
      if (pending.isNotEmpty) NeuButton(onPressed: () => _markPayout(pending), child: const Text('Mark payout received')),
    ];

    final toolbar = <Widget>[
      if (phone) ...[
        search,
        const SizedBox(height: AppTheme.s8),
        SizedBox(width: double.infinity, child: dates),
        const SizedBox(height: AppTheme.s8),
        dateBasis,
        for (final a in actions) ...[const SizedBox(height: AppTheme.s8), a],
        const SizedBox(height: AppTheme.s8),
        exports,
      ] else ...[
        Row(children: [Expanded(child: search), const SizedBox(width: AppTheme.s8), dates]),
        const SizedBox(height: AppTheme.s8),
        // One row: the date basis on the left, everything that acts on the right.
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppTheme.s8,
            runSpacing: AppTheme.s8,
            children: [
              dateBasis,
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppTheme.s8,
                runSpacing: AppTheme.s8,
                // NeuButton and the export row otherwise stretch to the full width.
                children: [IntrinsicWidth(child: exports), for (final a in actions) IntrinsicWidth(child: a)],
              ),
            ],
          ),
        ),
      ],
      if (all != null) ...[
        if (counts.isNotEmpty) ...[
          const SizedBox(height: AppTheme.s12),
          AccChipScroller([
            AccChip(label: 'All platforms', count: found.length, selected: _platform == null, onTap: () => setState(() => _platform = null)),
            for (final c in counts.entries)
              AccChip(label: c.key, count: c.value, selected: _platform == c.key, onTap: () => setState(() => _platform = c.key)),
            AccChip(label: 'Payout pending', count: pending.length, selected: _pendingOnly, onTap: () => setState(() => _pendingOnly = !_pendingOnly)),
          ]),
        ],
        const SizedBox(height: AppTheme.s16),
        AccGrid(maxCols: 6, children: [
          AccStat(label: 'Bookings', value: '${live.length}', icon: Icons.public_rounded),
          AccStat(label: 'Booking value', value: formatPrice(value), icon: Icons.sell_rounded),
          AccStat(label: 'Billed sales', value: formatPrice(billed), icon: Icons.check_circle_outline_rounded, color: accIn),
          AccStat(label: 'Not billed yet', value: formatPrice(unbilled), icon: Icons.hourglass_bottom_rounded, color: accWait),
          AccStat(label: 'Payout pending', value: formatPrice(due), icon: Icons.schedule_rounded, color: accWait),
          AccStat(label: 'Payout received', value: formatPrice(received), icon: Icons.account_balance_rounded, color: accIn),
        ]),
      ],
      const SizedBox(height: AppTheme.s16),
    ];

    final Widget body = async.when(
      loading: () => const Padding(padding: EdgeInsets.all(AppTheme.s32), child: Center(child: CircularProgressIndicator())),
      error: (e, _) => StateView(
        icon: Icons.cloud_off_rounded,
        title: 'Could not load indirect sales',
        message: apiErrorMessage(e),
        action: NeuButton(primary: true, onPressed: _refresh, child: const Text('Try again')),
      ),
      data: (_) => rows.isEmpty
          ? const StateView(
              icon: Icons.inbox_rounded,
              title: 'No online bookings',
              message: 'Try another date range or clear the filters.',
            )
          : Column(children: [for (final s in rows) _card(s)]),
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      // The same round "+" the Sales ledger has.
      floatingActionButton: !canBook
          ? null
          : FloatingActionButton(
              backgroundColor: AppTheme.ctaBg(context),
              foregroundColor: AppTheme.ctaFg(context),
              elevation: 2,
              tooltip: 'Add OTA booking',
              onPressed: _addBooking,
              child: const Icon(Icons.add_rounded),
            ),
      body: RefreshIndicator(
        onRefresh: () async => _refresh(),
        color: AppTheme.accent,
        child: !phone && rows.isNotEmpty
            ? DeskTablePage(
                padding: EdgeInsets.fromLTRB(g, 0, g, 0),
                top: [const SizedBox(height: AppTheme.s16), ...toolbar],
                table: _table(rows, value, billed),
              )
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(g, AppTheme.s16, g, 88),
                children: [...toolbar, body],
              ),
      ),
    );
  }

  DeskTable _table(List<OnlineSale> rows, num value, num billed) {
    return DeskTable(
      minScale: 0.85,
      headerStyle: accTableHeader,
      columns: const [
        DeskColumn('Check-in', 100),
        DeskColumn('Platform', 120),
        DeskColumn('Guest', 160),
        DeskColumn('Booking no.', 130),
        DeskColumn('Platform ref.', 130),
        DeskColumn('Status', 110),
        DeskColumn('Bill no.', 140),
        DeskColumn('Booking value', 120, align: TextAlign.right),
        DeskColumn('Billed sales', 120, align: TextAlign.right),
        DeskColumn('Payout', 210),
      ],
      rows: [
        for (final s in rows)
          DeskRow(
            onTap: () => _open(s),
            cells: [
              accSecondary(formatIsoDate(s.booking.checkInDate)),
              Align(alignment: Alignment.centerLeft, child: _badge(s)),
              accPrimary(s.booking.guestName ?? ''),
              accSecondary(s.booking.bookingNumber ?? ''),
              accSecondary(s.booking.externalBookingId ?? ''),
              Align(alignment: Alignment.centerLeft, child: AccPill(_status(s), tone: _tone(s))),
              accSecondary(s.billNumbers),
              accAmount(formatPrice(s.value), color: s.cancelled ? AppTheme.muted : null),
              accAmount(s.billed ? formatPrice(s.sales) : ''),
              _payoutCell(s),
            ],
          ),
      ],
      footer: DeskRow(
        color: AppTheme.accent.withValues(alpha: 0.10),
        cells: [
          const DeskText('Total', size: 13.5, weight: FontWeight.w700),
          for (var i = 0; i < 6; i++) const SizedBox.shrink(),
          accAmount(formatPrice(value), strong: true, size: 13.5),
          accAmount(formatPrice(billed), strong: true, size: 13.5),
          const SizedBox.shrink(),
        ],
      ),
    );
  }

  Widget _card(OnlineSale s) {
    final b = s.booking;
    const sub = TextStyle(color: AppTheme.text, fontSize: 13, height: 1.3);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.s8),
      child: NeuCard(
        radius: AppTheme.rMedium,
        shadow: AppTheme.subtle,
        padding: const EdgeInsets.all(AppTheme.s12),
        onTap: () => _open(s),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(b.guestName ?? '', style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w600)),
                  Text(
                    [formatIsoDate(b.checkInDate), b.bookingNumber, b.externalBookingId].whereType<String>().join(' · '),
                    style: sub,
                  ),
                  Text(s.billed ? 'Billed ${formatPrice(s.sales)} · ${s.billNumbers}' : 'Not billed yet', style: sub),
                  if (_payout(s).isNotEmpty) Text('Payout: ${_payout(s)}', style: sub),
                  if (s.booking.otaPayoutDate != null)
                    TextButton(onPressed: () => _undoPayout(s), child: const Text('Undo payout')),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 4, children: [_badge(s), AccPill(_status(s), tone: _tone(s))]),
                ],
              ),
            ),
            const SizedBox(width: AppTheme.s8),
            Text(formatPrice(s.value), style: accAmountStyle.copyWith(color: s.cancelled ? AppTheme.muted : AppTheme.heading, fontSize: 15)),
          ],
        ),
      ),
    );
  }

  /// The download holds exactly what is on screen.
  AccExportTable _exportTable(List<OnlineSale> rows, num value, num billed) => AccExportTable(
    title: 'Indirect Sales',
    period: '$_rangeText${_q.isNotEmpty || _platform != null ? ' (filtered)' : ''}',
    fileName: 'Indirect-Sales-${_iso(_from)}-to-${_iso(_to)}',
    lodgeName: ref.read(authViewModelProvider).me?.lodge.name,
    columns: const [
      (label: 'Check-in', flex: 90, money: false),
      (label: 'Platform', flex: 100, money: false),
      (label: 'Guest', flex: 140, money: false),
      (label: 'Booking no.', flex: 110, money: false),
      (label: 'Platform ref.', flex: 110, money: false),
      (label: 'Status', flex: 90, money: false),
      (label: 'Bill no.', flex: 120, money: false),
      (label: 'Booking value', flex: 100, money: true),
      (label: 'Billed sales', flex: 100, money: true),
      (label: 'Payout', flex: 140, money: false),
    ],
    rows: [
      for (final s in rows)
        [
          s.booking.checkInDate ?? '',
          _platformName(s),
          s.booking.guestName ?? '',
          s.booking.bookingNumber ?? '',
          s.booking.externalBookingId ?? '',
          _status(s),
          s.billNumbers,
          // Cancelled stays are not in the total, so they carry no value here.
          if (s.cancelled) '' else s.value,
          if (s.billed) s.sales else '',
          _payout(s),
        ],
    ],
    totals: ['Total', '', '', '', '', '', '', value, billed, ''],
  );
}
