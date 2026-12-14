import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../core/network/dio_provider.dart';
import '../../domain/models/report.dart';
import '../../widgets/format.dart';
import '../bar/bar_bill_screen.dart';
import '../billing/invoice_preview_screen.dart';
import '../theme.dart';
import 'report_widgets.dart';

/// Column titles of the section table, shared with the GST and P&L exports.
const kSectionHeadings = ['Section', 'Bills', 'Taxable value', 'GST', 'Non-GST', 'Total billed', 'Earned (no tax)'];

List<String> sectionCells(SalesSectionRow r, String label, String Function(num) money) =>
    [label, '${r.bills}', money(r.taxable), money(r.gst), money(r.nonGst), money(r.billed), money(r.netRevenue)];

/// The section rows, then round off and the total of the bills themselves.
List<List<String>> sectionRows(SalesByStream sales, String Function(num) money) => [
  for (final r in sales.active) sectionCells(r, r.label, money),
  sectionCells(sales.totals, 'All sections', money),
  if (sales.roundOff != 0) ['Round off on bills', '', '', '', '', money(sales.roundOff), ''],
];

List<String> sectionTotalRow(SalesByStream sales, String Function(num) money) =>
    ['Total of all bills', '', '', '', '', money(sales.totalBilled), ''];

/// "Where did the money come from": Room, Restaurant, Bar, Events and Other
/// services side by side. Same server figures as the website.
class SalesBySection extends StatelessWidget {
  final SalesByStream sales;
  final String title;

  /// When given, tapping a section lists its bills.
  final List<GstInvoiceRow>? bills;

  const SalesBySection({super.key, required this.sales, this.title = 'Sales by section', this.bills});

  // Rows are the active sections, then "All sections", then round off.
  void _showBills(BuildContext context, int i) {
    final active = sales.active;
    if (i > active.length) return;
    final label = i < active.length ? active[i].label : null;
    showDialog<void>(
      context: context,
      builder: (_) => _SectionBills(
        title: label ?? 'All sections',
        bills: [for (final b in bills!) if (label == null || b.sections.contains(label)) b],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    String money(num v) => formatPrice(v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppTheme.s8),
        if (sales.active.isEmpty)
          const Text('No bills issued in this period.')
        else
          ReportDataTable(
            columns: [
              for (var i = 0; i < kSectionHeadings.length; i++)
                ReportTableColumn(
                  kSectionHeadings[i],
                  width: i == 0 ? 150 : (i == 1 ? 55 : 105),
                  align: i == 0 ? TextAlign.left : TextAlign.right,
                ),
            ],
            rows: sectionRows(sales, money),
            totals: sectionTotalRow(sales, money),
            onRowTap: bills == null ? null : (i) => _showBills(context, i),
          ),
        const SizedBox(height: AppTheme.s4),
        Text(
          'By bill date. Taxable value + GST + non-GST = total billed. "Earned" takes GST and bar tax out.',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ],
    );
  }
}

class _SectionBills extends ConsumerStatefulWidget {
  final String title;
  final List<GstInvoiceRow> bills;
  const _SectionBills({required this.title, required this.bills});

  @override
  ConsumerState<_SectionBills> createState() => _SectionBillsState();
}

class _SectionBillsState extends ConsumerState<_SectionBills> {
  int? _opening;
  String? _error;
  final _sideways = ScrollController();

  @override
  void dispose() {
    _sideways.dispose();
    super.dispose();
  }

  // Guest takes the spare width; the rest stay fixed.
  static const _widths = <int, TableColumnWidth>{
    0: FixedColumnWidth(70),
    1: FlexColumnWidth(),
    2: FixedColumnWidth(105),
    3: FixedColumnWidth(95),
    4: FixedColumnWidth(100),
  };
  static const _minWidth = 500.0;

  /// What this list counts of a bill: the section's share, or all of it under
  /// "All sections".
  num _amount(GstInvoiceRow b) => b.sectionAmounts[widget.title] ?? b.totalAmount;

  Widget _cell(Widget child, {bool right = false}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: 8),
    child: Align(alignment: right ? Alignment.centerRight : Alignment.centerLeft, child: child),
  );

  Table _table(List<TableRow> rows) => Table(
    columnWidths: _widths,
    defaultVerticalAlignment: TableCellVerticalAlignment.middle,
    children: rows,
  );

  TableRow _head() {
    const style = TextStyle(color: AppTheme.muted, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.6);
    return TableRow(
      decoration: const BoxDecoration(color: AppTheme.sidebarBrandWash),
      children: [
        _cell(const Text('BILL NO.', style: style)),
        _cell(const Text('GUEST', style: style)),
        _cell(const Text('DATE', style: style)),
        _cell(const Text('AMOUNT', style: style), right: true),
        _cell(const SizedBox.shrink()),
      ],
    );
  }

  TableRow _billRow(GstInvoiceRow b, bool shaded) {
    const style = TextStyle(color: AppTheme.text, fontSize: 13);
    return TableRow(
      decoration: BoxDecoration(
        color: shaded ? AppTheme.bg : AppTheme.card,
        border: const Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      children: [
        _cell(Text(b.invoiceNumber ?? '—', style: style.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w700))),
        _cell(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(b.guestName ?? '—', style: style.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w600)),
              if (b.sections.length > 1)
                Text(
                  widget.title == 'All sections'
                      ? b.sections.join(', ')
                      : 'Bill total ${formatPrice(b.totalAmount)}, also has ${b.sections.where((x) => x != widget.title).join(', ')}',
                  style: const TextStyle(color: AppTheme.muted, fontSize: 11.5),
                ),
            ],
          ),
        ),
        _cell(Text(formatIsoDate(b.createdAt), style: style)),
        _cell(
          Text(
            formatPrice(_amount(b)),
            style: style.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          right: true,
        ),
        _cell(
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.navbar,
              side: const BorderSide(color: AppTheme.border2),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 34),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
            onPressed: _opening == null ? () => _view(b) : null,
            child: Text(_opening == b.id ? 'Opening…' : 'View bill', maxLines: 1, softWrap: false),
          ),
        ),
      ],
    );
  }

  Future<void> _view(GstInvoiceRow bill) async {
    setState(() {
      _opening = bill.id;
      _error = null;
    });
    try {
      final api = ref.read(apiServiceProvider);
      // The server sends bar bills with a negative id.
      final Widget screen = bill.id < 0
          ? BarBillScreen(bill: await api.barBill(-bill.id))
          : InvoicePreviewScreen(invoice: await api.invoice(bill.id));
      if (mounted) await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    } catch (err) {
      if (mounted) setState(() => _error = apiErrorMessage(err));
    }
    if (mounted) setState(() => _opening = null);
  }

  /// The navy band of the ledger's own pop-up: what is listed and what it adds up to.
  Widget _header(int count, num total) {
    final soft = Colors.white.withValues(alpha: 0.74);
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppTheme.navbar, AppTheme.brandLift]),
        border: Border(bottom: BorderSide(color: AppTheme.gold, width: 3)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 8, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.title, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text('$count ${count == 1 ? 'bill' : 'bills'}', style: TextStyle(color: soft, fontSize: 13)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(widget.title == 'All sections' ? 'Total of all bills' : '${widget.title} total', style: TextStyle(color: soft, fontSize: 12)),
              Text(
                formatPrice(total),
                style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ],
          ),
          const SizedBox(width: AppTheme.s8),
          IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: Icon(Icons.close_rounded, color: soft)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bills = widget.bills;
    return Dialog(
      backgroundColor: AppTheme.card,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(AppTheme.s16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.rLarge)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(bills.length, bills.fold<num>(0, (sum, b) => sum + _amount(b))),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(AppTheme.s16, AppTheme.s12, AppTheme.s16, 0),
                child: Text(_error!, style: const TextStyle(color: AppTheme.danger, fontSize: 13)),
              ),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.all(AppTheme.s16),
                child: LayoutBuilder(
                  builder: (context, box) => Scrollbar(
                    controller: _sideways,
                    child: SingleChildScrollView(
                      controller: _sideways,
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: box.maxWidth < _minWidth ? _minWidth : box.maxWidth,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _table([_head()]),
                            Flexible(
                              child: SingleChildScrollView(
                                child: _table([for (var i = 0; i < bills.length; i++) _billRow(bills[i], i.isOdd)]),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
