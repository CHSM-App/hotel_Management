import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/accounts.dart';
import '../../widgets/format.dart';
import '../bar/bar_bill_screen.dart';
import '../billing/invoice_preview_screen.dart';
import '../bookings/booking_detail_screen.dart';
import '../events/event_detail_screen.dart';
import '../theme.dart';
import 'accounts_kit.dart';

/// What the ledger itself knows about a row, for the top of its pop-up.
class EntryHead {
  final String title;
  final String subtitle;
  final String amount;
  final List<(String, AccTone)> pills;
  final List<(String, String)> rows;

  const EntryHead({
    required this.title,
    required this.subtitle,
    required this.amount,
    this.pills = const [],
    this.rows = const [],
  });
}

/// The pop-up of one ledger row: a sheet on a phone, a dialog otherwise.
/// Completes with true when [action] was chosen. A full record opens on top of
/// it ([onOpened]), so Back returns here and then to the ledger as it was.
Future<bool?> showEntryDetail(
  BuildContext context, {
  required LedgerEntry entry,
  required EntryHead head,
  String? action,
  bool billRow = false,
  VoidCallback? onOpened,
}) {
  final body = _EntryDetailView(entry: entry, head: head, action: action, billRow: billRow, onOpened: onOpened);
  if (AppTheme.isPhone(context)) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.bg,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.rLarge))),
      builder: (_) => body,
    );
  }
  return showDialog<bool>(
    context: context,
    builder: (context) => Dialog(
      backgroundColor: AppTheme.bg,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(AppTheme.s24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.rLarge)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        child: body,
      ),
    ),
  );
}

class _EntryDetailView extends ConsumerStatefulWidget {
  final LedgerEntry entry;
  final EntryHead head;
  final String? action;
  final bool billRow;
  final VoidCallback? onOpened;

  const _EntryDetailView({required this.entry, required this.head, this.action, required this.billRow, this.onOpened});

  @override
  ConsumerState<_EntryDetailView> createState() => _EntryDetailViewState();
}

class _EntryDetailViewState extends ConsumerState<_EntryDetailView> {
  Future<EntryDetail>? _detail;
  String? _openError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final e = widget.entry;
    _detail = e.sourceType == null || e.sourceId == null
        ? null
        : ref.read(apiServiceProvider).accountEntry(e.sourceType!, e.sourceId!);
  }

  Future<void> _open(String type, int id) async {
    setState(() => _openError = null);
    try {
      final api = ref.read(apiServiceProvider);
      final Widget screen = switch (type) {
        'BOOKING' => BookingDetailScreen(bookingId: id),
        'EVENT' => EventDetailScreen(eventId: id),
        'BAR_BILL' => BarBillScreen(bill: await api.barBill(id)),
        _ => InvoicePreviewScreen(invoice: await api.invoice(id)),
      };
      if (!mounted) return;
      widget.onOpened?.call();
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
      if (mounted) setState(_load);
    } catch (err) {
      if (mounted) setState(() => _openError = apiErrorMessage(err));
    }
  }

  @override
  Widget build(BuildContext context) {
    final head = widget.head;
    return FutureBuilder<EntryDetail>(
      future: _detail,
      builder: (context, snap) {
        final loading = _detail != null && snap.connectionState != ConnectionState.done;
        final detail = snap.hasError ? null : snap.data;
        // A bill can be opened from the row itself, so the link survives a failed load.
        final links = detail?.links ??
            [
              if (snap.hasError && widget.billRow) (type: widget.entry.sourceType!, id: widget.entry.sourceId!, label: 'View bill'),
            ];
        final sections = detail?.sections ?? const <EntrySection>[];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(head),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppTheme.s16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (head.rows.isNotEmpty)
                      _card('Payment', [_grid([for (final (label, value) in head.rows) (label: label, value: value, format: 'text')])]),
                    for (final s in sections) _card(s.title, _sectionBody(s)),
                    if (loading)
                      const Padding(padding: EdgeInsets.all(AppTheme.s16), child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
                    if (snap.hasError && !loading)
                      Row(
                        children: [
                          const Icon(Icons.cloud_off_rounded, size: 18, color: AppTheme.muted),
                          const SizedBox(width: AppTheme.s8),
                          Expanded(child: Text(apiErrorMessage(snap.error!), style: const TextStyle(color: AppTheme.text, fontSize: 13))),
                          TextButton(onPressed: () => setState(_load), child: const Text('Try again')),
                        ],
                      ),
                    if (_openError != null) Text(_openError!, style: const TextStyle(color: AppTheme.danger, fontSize: 13)),
                  ],
                ),
              ),
            ),
            if (links.isNotEmpty || widget.action != null) _footer(links),
          ],
        );
      },
    );
  }

  /// The navy band: who, when and how much, readable at a glance.
  Widget _header(EntryHead head) {
    final soft = Colors.white.withValues(alpha: 0.74);
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppTheme.navbar, AppTheme.brandLift]),
        border: Border(bottom: BorderSide(color: AppTheme.gold, width: 3)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 8, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(AppTheme.rMedium)),
                child: Text(_initials(head.title), style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: AppTheme.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      head.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(head.subtitle, style: TextStyle(color: soft, fontSize: 13)),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.pop(context),
                icon: Icon(Icons.close_rounded, color: soft),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s16),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppTheme.s12,
                runSpacing: AppTheme.s8,
                children: [
                  Text(
                    head.amount,
                    style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                  Wrap(spacing: 6, runSpacing: 6, children: [for (final (label, tone) in head.pills) AccPill(label, tone: tone)]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The ways on: full records, then the row's own edit action.
  Widget _footer(List<({String type, int id, String label})> links) {
    const size = Size(0, 46);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
    final bold = Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 14, fontWeight: FontWeight.w700);
    final buttons = <Widget>[
      for (var i = 0; i < links.length; i++)
        FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: size,
            shape: shape,
            textStyle: bold,
            // The most specific record (last) is the solid one.
            backgroundColor: i == links.length - 1 ? AppTheme.navbar : AppTheme.sidebarBrandWash,
            foregroundColor: i == links.length - 1 ? Colors.white : AppTheme.navbar,
          ),
          onPressed: () => _open(links[i].type, links[i].id),
          icon: Icon(_iconFor(links[i].type), size: 18),
          label: Text(links[i].label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      if (widget.action != null)
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: size, shape: shape, textStyle: bold, backgroundColor: AppTheme.cta, foregroundColor: AppTheme.ctaInk),
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.edit_rounded, size: 18),
          label: Text(widget.action!),
        ),
    ];
    return Container(
      decoration: const BoxDecoration(color: AppTheme.card, border: Border(top: BorderSide(color: AppTheme.border))),
      padding: const EdgeInsets.all(AppTheme.s12),
      child: LayoutBuilder(
        builder: (context, box) {
          // Side by side while each still has room for its words, else stacked.
          final across = box.maxWidth / buttons.length >= 170;
          return Flex(
            direction: across ? Axis.horizontal : Axis.vertical,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: across ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < buttons.length; i++) ...[
                if (i > 0) const SizedBox(width: AppTheme.s8, height: AppTheme.s8),
                across ? Expanded(child: buttons[i]) : buttons[i],
              ],
            ],
          );
        },
      ),
    );
  }

  String _initials(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    return (words.first.characters.first + (words.length > 1 ? words.last.characters.first : '')).toUpperCase();
  }

  IconData _iconFor(String title) {
    final t = title.toLowerCase();
    if (t.contains('cancel')) return Icons.event_busy_rounded;
    if (t.contains('booking')) return Icons.hotel_rounded;
    if (t.contains('event')) return Icons.celebration_rounded;
    if (t.contains('restaurant') || t == 'food') return Icons.restaurant_rounded;
    if (t.contains('bar') || t == 'drinks') return Icons.local_bar_rounded;
    if (t.contains('bill') || t.contains('invoice') || t.contains('receipt') || t.contains('voucher')) return Icons.receipt_long_rounded;
    if (t.contains('expense')) return Icons.shopping_bag_rounded;
    if (t.contains('service')) return Icons.room_service_rounded;
    return Icons.account_balance_wallet_rounded;
  }

  List<Widget> _sectionBody(EntrySection s) {
    String? find(String label) => s.fields.where((f) => f.label == label).firstOrNull?.value;
    // A stay or a function reads best as from -> to.
    final (fromLabel, toLabel) = find('Check-in') != null ? ('Check-in', 'Check-out') : ('From', 'To');
    final from = find(fromLabel), to = find(toLabel), nights = find('Nights');
    final span = from != null && to != null;
    final used = {if (span) ...[fromLabel, toLabel, 'Nights']};
    return [
      if (span) _span(fromLabel, _shown(from, 'date'), toLabel, _shown(to, 'date'), nights),
      _grid([for (final f in s.fields) if (!used.contains(f.label)) f]),
      for (var i = 0; i < s.items.length; i++) _item(s.items[i].name, s.items[i].qty, s.items[i].amount, first: i == 0),
      if (s.items.length > 1) _total(s.items.fold<num>(0, (sum, i) => sum + i.amount)),
    ];
  }

  Widget _span(String fromLabel, String from, String toLabel, String to, String? nights) {
    Widget end(String label, String value, CrossAxisAlignment align) => Expanded(
      child: Column(crossAxisAlignment: align, children: [_label(label), const SizedBox(height: 2), _value(value)]),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: AppTheme.s12),
      padding: const EdgeInsets.all(AppTheme.s12),
      decoration: BoxDecoration(color: AppTheme.sidebarBrandWash, borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          end(fromLabel, from, CrossAxisAlignment.start),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8),
            child: Column(
              children: [
                const Icon(Icons.arrow_forward_rounded, size: 18, color: AppTheme.accent),
                if (nights != null)
                  Text(
                    '$nights ${nights == '1' ? 'night' : 'nights'}',
                    style: const TextStyle(color: AppTheme.accent, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
              ],
            ),
          ),
          end(toLabel, to, CrossAxisAlignment.end),
        ],
      ),
    );
  }

  /// Label over value, two across when there is room.
  Widget _grid(List<({String label, String value, String format})> fields) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth < 280 ? box.maxWidth : (box.maxWidth - AppTheme.s12) / 2;
      return Wrap(
        spacing: AppTheme.s12,
        children: [
          for (final f in fields)
            SizedBox(
              width: width,
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppTheme.s12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [_label(f.label), const SizedBox(height: 2), _value(_shown(f.value, f.format))],
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _label(String text) => Text(text, style: const TextStyle(color: AppTheme.muted, fontSize: 12));

  Widget _value(String text) => Text(text, style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w600));

  String _shown(String value, String format) {
    if (format == 'money') return formatPrice(num.tryParse(value) ?? 0);
    final date = format == 'date' ? DateTime.tryParse(value) : null;
    return date == null ? value : formatDate(date);
  }

  Widget _card(String title, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: AppTheme.s12),
    padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
    decoration: BoxDecoration(
      color: AppTheme.card,
      borderRadius: BorderRadius.circular(AppTheme.rMedium),
      border: Border.all(color: AppTheme.border),
      boxShadow: AppTheme.subtle,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: AppTheme.sidebarBrandWash, borderRadius: BorderRadius.circular(8)),
              child: Icon(_iconFor(title), size: 18, color: AppTheme.accent),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w700))),
          ],
        ),
        const SizedBox(height: AppTheme.s12),
        ...children,
      ],
    ),
  );

  Widget _item(String name, num? qty, num amount, {bool first = false}) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: first ? null : const BoxDecoration(border: Border(top: BorderSide(color: AppTheme.border))),
    child: Row(
      children: [
        if (qty != null) ...[
          Container(
            constraints: const BoxConstraints(minWidth: 30),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: AppTheme.paper, borderRadius: BorderRadius.circular(6)),
            child: Text('$qty×', style: const TextStyle(color: AppTheme.text, fontSize: 12, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(child: Text(name, style: const TextStyle(color: AppTheme.heading, fontSize: 14))),
        const SizedBox(width: AppTheme.s12),
        Text(formatPrice(amount), style: const TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w600)),
      ],
    ),
  );

  Widget _total(num amount) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppTheme.border2, width: 1.5))),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Text('Total', style: TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w700)),
        Text(formatPrice(amount), style: const TextStyle(color: AppTheme.accent, fontSize: 15, fontWeight: FontWeight.w800)),
      ],
    ),
  );
}
