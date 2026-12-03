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
import 'report_kit.dart';
import 'report_widgets.dart';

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

/// Every bill of a period as register lines.
List<BillRegisterLine> billLines(List<Invoice> invoices, List<BarBillRow> barBills) =>
    [...invoices.map(_fromInvoice), ...barBills.map(_fromBarBill)];

/// Reports > Bills: how much was billed, on what and how much is on credit.
class BillsReportPanel extends ConsumerWidget {
  final String fromDate;
  final String toDate;

  const BillsReportPanel({super.key, required this.fromDate, required this.toDate});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return InsightPage(
      children: [
        ref.watch(billRegisterProvider((fromDate, toDate))).when(
          loading: () => const ReportLoading(),
          error: (e, _) => ReportError(message: apiErrorMessage(e)),
          data: (data) {
            final stats = billStats(billLines(data.invoices, data.barBills));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (data.barError != null) ...[
                  NeuNotice(icon: Icons.error_outline_rounded, message: 'Bar counter bills are missing: ${data.barError}'),
                  const SizedBox(height: AppTheme.s8),
                ],
                MetricGrid([
                  Metric(label: 'Total billed', value: formatPrice(stats.total), icon: Icons.receipt_long_rounded, hero: true, link: 'acc-sales'),
                  Metric(label: 'Bills', value: '${stats.count}', icon: Icons.description_rounded, link: 'billing'),
                  Metric(label: 'Average bill', value: formatPrice(stats.count == 0 ? 0 : (stats.total / stats.count).round()), icon: Icons.calculate_rounded),
                  Metric(label: 'On credit', value: formatPrice(stats.credit), icon: Icons.groups_rounded, color: AppTheme.checkout, link: 'credit'),
                ]),
                const SizedBox(height: AppTheme.s16),
                ChartGrid([
                  PieCard(title: 'Billed by type', link: 'billing', entries: [for (final e in stats.bySource) (e.key, e.value)]),
                  PieCard(title: 'Paid and on credit', link: 'credit', entries: [('Not on credit', stats.total - stats.credit), ('On credit', stats.credit)]),
                ]),
                ReportFindings([
                  if (stats.credit > 0)
                    ReportInsight(
                      tone: 'warn',
                      title: '${formatPrice(stats.credit)} billed on credit',
                      body: '${percentOf(stats.credit, stats.total)}% of what was billed in these dates.',
                    ),
                  if (stats.voided > 0)
                    ReportInsight(tone: 'info', title: '${stats.voided} bills were voided', body: 'Check why in the downloaded file.'),
                ]),
                const RegisterLinks(['billing', 'acc-sales', 'credit']),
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
