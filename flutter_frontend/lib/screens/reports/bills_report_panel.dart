import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/bar.dart';
import '../../domain/models/invoice.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'bills_report_export.dart';
import 'report_insights.dart';
import 'report_widgets.dart';

const List<(String, String, IconData)> _kBillTypeFilters = [
  ('ALL', 'All bills', Icons.apps_rounded),
  ('room', 'Room', Icons.hotel_rounded),
  ('restaurant', 'Restaurant', Icons.restaurant_rounded),
  ('event', 'Events', Icons.celebration_rounded),
  ('services', 'Services', Icons.room_service_rounded),
  ('bar', 'Bar counter', Icons.local_bar_rounded),
];

/// Every bill of the chosen days: the invoices (all of them, not only the
/// latest 200) and, for a property with a bar, the counter's own bills.
final billRegisterProvider = FutureProvider.autoDispose
    .family<({List<Invoice> invoices, List<BarBillRow> barBills, String? barError}), (String, String)>((ref, range) async {
  final invoices = await ref.watch(apiServiceProvider).invoices(from: range.$1, to: range.$2);
  var barBills = const <BarBillRow>[];
  String? barError;
  if (ref.watch(authViewModelProvider).me?.lodge.hasBar ?? false) {
    try {
      barBills = await ref.watch(barUsecaseProvider).bills(range.$1, range.$2);
    } catch (e) {
      // Said on screen: a total without them must not pass for the whole.
      barError = apiErrorMessage(e);
    }
  }
  return (invoices: invoices, barBills: barBills, barError: barError);
});

BillRegisterLine _fromInvoice(Invoice inv) => (
  number: inv.invoiceNumber ?? '—',
  sortKey: inv.createdAt ?? '',
  date: inv.createdAt == null ? '—' : formatDateTime(inv.createdAt),
  source: _kSourceLabel[_billSource(inv)] ?? '—',
  stream: _streamOf(inv),
  party: _billParty(inv),
  room: inv.kind == 'FOOD' || inv.kind == 'EVENT' ? '—' : (inv.roomNumber ?? '—'),
  document: _kDocumentLabel[inv.documentType] ?? inv.documentType ?? '—',
  isVoid: inv.status == 'VOID',
  amount: inv.totalAmount,
  credit: inv.creditAmount,
  creditParty: inv.creditPartyName ?? '',
  search: [inv.invoiceNumber, inv.guestName, inv.roomNumber, inv.tableLabel, inv.guestPhone]
      .whereType<String>()
      .join(' ')
      .toLowerCase(),
);

BillRegisterLine _fromBarBill(BarBillRow b) {
  final day = (b.billDate ?? '').split('T').first;
  return (
    number: 'BAR-${b.billNumber}',
    sortKey: day,
    date: formatIsoDate(day),
    source: 'Bar counter',
    stream: 'bar',
    party: b.customerName ?? '—',
    room: '—',
    document: _kDocumentLabel[b.documentType] ?? b.documentType ?? '—',
    isVoid: false,
    amount: b.total,
    credit: b.creditAmount,
    creditParty: '',
    search: '${b.billNumber} ${b.customerName ?? ''}'.toLowerCase(),
  );
}

/// Every issued bill in a period, as a spreadsheet — the register itself;
/// nothing here issues, voids or sends a bill. Mirrors the web's Reports >
/// Bills tab (BillsReport in Billing.jsx), filtered client-side off the same
/// `invoices()` list the Billing screen's own history reads.
class _BillRegister extends ConsumerStatefulWidget {
  final String fromDate;
  final String toDate;

  const _BillRegister({required this.fromDate, required this.toDate});

  @override
  ConsumerState<_BillRegister> createState() => _BillRegisterState();
}

class _BillRegisterState extends ConsumerState<_BillRegister> {
  String _type = 'ALL';
  String _search = '';
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openFilter() => showNeuFilterSheet(
    context,
    (close) => _BillTypeChips(
      selected: _type,
      onSelect: (v) {
        _selectType(v);
        close();
      },
    ),
    onReset: () => setState(() => _type = 'ALL'),
  );

  void _selectType(String type) {
    setState(() => _type = type);
  }

  @override
  Widget build(BuildContext context) {
    final range = (widget.fromDate, widget.toDate);
    final async = ref.watch(billRegisterProvider(range));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppTheme.s16, 0, AppTheme.s16, AppTheme.s8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s4),
                  decoration: BoxDecoration(
                    color: AppTheme.card,
                    borderRadius: AppTheme.searchRadius(context),
                    border: AppTheme.searchBorder(context),
                    boxShadow: AppTheme.subtle,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppTheme.accent.withValues(alpha: 0.10),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.search_rounded, size: 15, color: AppTheme.accent),
                      ),
                      const SizedBox(width: AppTheme.s8),
                      Expanded(
                        child: TextField(
                          controller: _searchController,
                          style: const TextStyle(color: AppTheme.heading, fontSize: 14),
                          decoration: const InputDecoration(
                            hintText: 'Bill number, guest, room or table',
                            hintStyle: TextStyle(color: AppTheme.muted, fontSize: 14),
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(vertical: 10),
                          ),
                          onChanged: (v) => setState(() => _search = v),
                        ),
                      ),
                      if (_search.isNotEmpty)
                        GestureDetector(
                          onTap: () {
                            _searchController.clear();
                            setState(() => _search = '');
                          },
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                            width: 26,
                            height: 26,
                            margin: const EdgeInsets.only(right: 2),
                            alignment: Alignment.center,
                            decoration: const BoxDecoration(color: AppTheme.bg, shape: BoxShape.circle),
                            child: const Icon(Icons.close_rounded, size: 15, color: AppTheme.muted),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              _BillTypeFilterButton(
                selected: _type,
                open: false,
                onTap: _openFilter,
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppTheme.s16, 0, AppTheme.s16, AppTheme.s32),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              async.when(
                loading: () => const ReportLoading(),
                error: (e, _) => ReportError(message: apiErrorMessage(e)),
                data: (data) => _Loaded(
                  lines: billLines(data.invoices, data.barBills),
                  barError: data.barError,
                  type: _type,
                  search: _search,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Every bill of a period as register lines.
List<BillRegisterLine> billLines(List<Invoice> invoices, List<BarBillRow> barBills) =>
    [...invoices.map(_fromInvoice), ...barBills.map(_fromBarBill)];

/// Reports > Bills: how much was billed, for what, and how much is on credit.
/// The bills themselves open on request and are in the PDF and Excel files.
class BillsReportPanel extends ConsumerWidget {
  final String fromDate;
  final String toDate;

  const BillsReportPanel({super.key, required this.fromDate, required this.toDate});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(AppTheme.s16, 0, AppTheme.s16, AppTheme.s32),
      children: [
        ref.watch(billRegisterProvider((fromDate, toDate))).when(
          loading: () => const ReportLoading(),
          error: (e, _) => ReportError(message: apiErrorMessage(e)),
          data: (data) {
            final stats = billStats(billLines(data.invoices, data.barBills));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (data.barError != null) ...[
                  NeuNotice(icon: Icons.error_outline_rounded, message: 'Bar counter bills are missing: ${data.barError}'),
                  const SizedBox(height: AppTheme.s8),
                ],
                StatGrid(
                  items: [
                    StatItem(label: 'Bills', value: '${stats.count}'),
                    StatItem(label: 'Total billed', value: formatPrice(stats.total), accent: true),
                    StatItem(label: 'Average bill', value: formatPrice(stats.count == 0 ? 0 : (stats.total / stats.count).round())),
                    StatItem(label: 'On credit', value: formatPrice(stats.credit)),
                  ],
                ),
                const SizedBox(height: AppTheme.s16),
                ReportFindings([
                  if (stats.credit > 0)
                    ReportInsight(
                      tone: 'warn',
                      title: '${formatPrice(stats.credit)} billed on credit',
                      body: '${percentOf(stats.credit, stats.total)}% of what was billed in these dates.',
                    ),
                  if (stats.voided > 0)
                    ReportInsight(tone: 'info', title: '${stats.voided} bills were voided', body: 'Check why in the details.'),
                ]),
                if (stats.bySource.isNotEmpty) ...[
                  const SizedBox(height: AppTheme.s16),
                  ReportBarList(
                    title: 'Billed by type',
                    rows: [for (final e in stats.bySource) (e.key, e.value)],
                    formatValue: formatPrice,
                  ),
                ],
                const SizedBox(height: AppTheme.s8),
                TextButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        backgroundColor: AppTheme.bg,
                        appBar: AppBar(title: const Text('All bills')),
                        body: _BillRegister(fromDate: fromDate, toDate: toDate),
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.table_rows_rounded, size: 18),
                  label: const Text('View details: all bills'),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// 'ROOM', 'ROOM_FOOD', 'TABLE', 'EVENT', 'ADVANCE' or 'SERVICE' — what a bill
/// was for, same split the web's billSource() makes.
String _billSource(Invoice inv) {
  if (inv.kind == 'EVENT') return 'EVENT';
  if (inv.kind == 'SERVICE') return 'SERVICE';
  if (inv.kind == 'FOOD') {
    return (inv.tableLabel ?? '').startsWith('Room') ? 'ROOM' : 'TABLE';
  }
  return 'ROOM';
}

const Map<String, String> _kSourceLabel = {
  'ROOM': 'Room',
  'TABLE': 'Table',
  'EVENT': 'Function',
  'ADVANCE': 'Advance',
  'SERVICE': 'Services',
};

/// Which filter chip an invoice falls under.
String _streamOf(Invoice inv) {
  if (inv.kind == 'FOOD') return 'restaurant';
  if (inv.kind == 'EVENT') return 'event';
  if (inv.kind == 'SERVICE') return 'services';
  return 'room';
}

String _billParty(Invoice inv) {
  if (inv.kind == 'FOOD') return inv.tableLabel ?? 'Counter';
  if (inv.kind == 'EVENT') return '${inv.guestName} · ${inv.venueName ?? 'Function'}';
  return inv.guestName ?? '—';
}

const Map<String, String> _kDocumentLabel = {
  'TAX_INVOICE': 'Tax invoice',
  'BILL_OF_SUPPLY': 'Bill of supply',
  'CASH_RECEIPT': 'Cash receipt',
  'RECEIPT_VOUCHER': 'Receipt voucher',
  'ADVANCE_RECEIPT': 'Advance receipt',
};

class _Loaded extends StatelessWidget {
  final List<BillRegisterLine> lines;
  final String? barError;
  final String type;
  final String search;

  const _Loaded({required this.lines, required this.barError, required this.type, required this.search});

  @override
  Widget build(BuildContext context) {
    final needle = search.trim().toLowerCase();
    final rows = lines
        .where((l) => (type == 'ALL' || l.stream == type) && (needle.isEmpty || l.search.contains(needle)))
        .toList()
      ..sort((a, b) => b.sortKey.compareTo(a.sortKey));

    final live = rows.where((l) => !l.isVoid).toList();
    final total = live.fold<num>(0, (sum, l) => sum + l.amount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (barError != null) ...[
          NeuNotice(icon: Icons.error_outline_rounded, message: 'Bar counter bills are missing from this list: $barError'),
          const SizedBox(height: AppTheme.s8),
        ],
        if (rows.isEmpty)
          const NeuNotice(icon: Icons.receipt_long_outlined, message: 'No bills match.')
        else
          ReportDataTable(
            columns: const [
              ReportTableColumn('Bill no.', width: 80),
              ReportTableColumn('Date', width: 80),
              ReportTableColumn('Billed for', width: 90),
              ReportTableColumn('Guest / Table', width: 120),
              ReportTableColumn('Room', width: 60),
              ReportTableColumn('Document', width: 100),
              ReportTableColumn('Status', width: 70),
              ReportTableColumn('Amount', width: 84, align: TextAlign.right),
              // What was left to collect later. The amount is what was billed.
              ReportTableColumn('On credit', width: 96, align: TextAlign.right),
            ],
            rows: [
              for (final l in rows)
                [
                  l.number,
                  l.date,
                  l.source,
                  l.party,
                  l.room,
                  l.document,
                  l.isVoid ? 'Void' : 'Issued',
                  formatPrice(l.amount),
                  l.credit > 0 ? '${formatPrice(l.credit)}${l.creditParty.isEmpty ? '' : ' · ${l.creditParty}'}' : '—',
                ],
            ],
            totals: [
              '${live.length} bill${live.length == 1 ? '' : 's'}',
              'void not counted', '', '', '', '', '',
              formatPrice(total),
              formatPrice(live.fold<num>(0, (sum, l) => sum + l.credit)),
            ],
          ),
      ],
    );
  }
}

/// The search bar's side filter — same round, badge-carrying button the
/// events list's own filter icon is drawn as, opening [_BillTypeChips]
/// folded underneath it rather than a menu.
class _BillTypeFilterButton extends StatelessWidget {
  final String selected;
  final bool open;
  final VoidCallback onTap;

  const _BillTypeFilterButton({required this.selected, required this.open, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final on = selected != 'ALL' || open;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: on
              ? const LinearGradient(colors: [AppTheme.accent, AppTheme.sidebarBrand])
              : null,
          color: on ? null : AppTheme.card,
          shape: BoxShape.circle,
          border: on ? null : Border.all(color: AppTheme.shadowDark, width: 1.3),
          boxShadow: on
              ? [BoxShadow(color: AppTheme.accent.withValues(alpha: 0.3), blurRadius: 8, offset: const Offset(0, 2))]
              : AppTheme.subtle,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Icon(Icons.filter_alt_rounded, size: 17, color: on ? Colors.white : AppTheme.accent),
            if (selected != 'ALL')
              Positioned(
                top: -4,
                right: -6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppTheme.accent, width: 1.2),
                  ),
                  constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                  child: const Text(
                    '1',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.accent, fontSize: 9, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The folded-open bill-type panel — All bills, Room, Restaurant and Events
/// as one pick, mirroring [_EventStatusChips]'s left-rule chip list.
class _BillTypeChips extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onSelect;

  const _BillTypeChips({required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return NeuFilterPanel(
      title: 'FILTER BY BILL TYPE',
      children: [
        for (final (key, label, icon) in _kBillTypeFilters)
          NeuFilterRow(
            label: label,
            icon: icon,
            on: selected == key,
            onTap: () => onSelect(key),
          ),
      ],
    );
  }
}
