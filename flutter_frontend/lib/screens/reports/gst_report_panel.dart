import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/report.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'report_widgets.dart';
import 'sales_by_section.dart';

/// The GST filing summary — mirrors the web's Reports > GST summary tab: the
/// footed totals, the split by document type, and every issued bill.
class GstReportPanel extends ConsumerWidget {
  const GstReportPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).gst;

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppTheme.s16, AppTheme.s4, AppTheme.s16, AppTheme.s32),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        switch (async) {
          null || AsyncLoading() => const ReportLoading(),
          AsyncError(:final error) => ReportError(message: error.toString()),
          AsyncData(:final value) => _Loaded(report: value),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }
}

class _Loaded extends StatelessWidget {
  final GstSummaryReport report;
  const _Loaded({required this.report});

  @override
  Widget build(BuildContext context) {
    final totals = report.totals;
    final byDoc = report.byDocumentType.entries.toList();
    final streamRows = [
      for (final entry in report.byRevenueStream.entries)
        if (entry.value.totalTax > 0) (kRevenueStreamLabel[entry.key] ?? entry.key, entry.value.totalTax),
    ]..sort((a, b) => b.$2.compareTo(a.$2));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StatGrid(
          items: [
            StatItem(label: 'Bills issued', value: '${totals.count}'),
            StatItem(label: 'Taxable value', value: formatPrice(totals.taxableValue)),
            StatItem(label: 'CGST', value: formatPrice(totals.cgstAmount)),
            StatItem(label: 'SGST', value: formatPrice(totals.sgstAmount)),
            StatItem(label: 'Liquor / drinks (non-GST)', value: formatPrice(totals.nonGstValue)),
            StatItem(label: 'Total billed', value: formatPrice(totals.totalAmount), accent: true),
            if (totals.nonGstBillValue > 0)
              StatItem(label: 'In taxable value: non-GST bills', value: formatPrice(totals.nonGstBillValue)),
          ],
        ),
        if (report.manualSalesCount > 0) ...[
          const SizedBox(height: AppTheme.s12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
            decoration: BoxDecoration(
              color: AppTheme.focusWash,
              border: Border.all(color: AppTheme.focusWashEdge),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded, size: 18, color: AppTheme.link),
                const SizedBox(width: AppTheme.s8),
                Expanded(
                  child: Text(
                    'Needs attention: ${report.manualSalesCount} sale voucher(s) typed in Accounts '
                    '(${formatPrice(report.manualSalesAmount)}, tax ${formatPrice(report.manualSalesTax)}) '
                    'are not in this return. Check with your accountant before filing.',
                    style: const TextStyle(color: AppTheme.text, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppTheme.s16),
        SalesBySection(sales: report.byStream, bills: report.invoices),
        if (streamRows.isNotEmpty) ...[
          const SizedBox(height: AppTheme.s16),
          ReportBarList(
            title: 'Tax collected by revenue stream',
            rows: streamRows,
            formatValue: (v) => '${formatPrice(v)} tax',
          ),
        ],
        if (byDoc.isNotEmpty) ...[
          const SizedBox(height: AppTheme.s16),
          Text('By document type', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: AppTheme.s8),
          ReportDataTable(
            columns: const [
              ReportTableColumn('Document', width: 130),
              ReportTableColumn('Bills', width: 60, align: TextAlign.right),
              ReportTableColumn('Taxable value', width: 100, align: TextAlign.right),
              ReportTableColumn('Non-GST', width: 90, align: TextAlign.right),
              ReportTableColumn('GST', width: 90, align: TextAlign.right),
              ReportTableColumn('Round off', width: 80, align: TextAlign.right),
              ReportTableColumn('Total', width: 100, align: TextAlign.right),
            ],
            rows: [
              for (final entry in byDoc)
                [
                  kDocumentTypeLabel[entry.key] ?? entry.key,
                  '${entry.value.count}',
                  formatPrice(entry.value.taxableValue),
                  formatPrice(entry.value.nonGstValue),
                  formatPrice(entry.value.cgstAmount + entry.value.sgstAmount),
                  formatPrice(entry.value.roundOff),
                  formatPrice(entry.value.totalAmount),
                ],
            ],
            totals: [
              'Total',
              '${totals.count}',
              formatPrice(totals.taxableValue),
              formatPrice(totals.nonGstValue),
              formatPrice(totals.cgstAmount + totals.sgstAmount),
              formatPrice(totals.roundOff),
              formatPrice(totals.totalAmount),
            ],
          ),
        ],
        const SizedBox(height: AppTheme.s16),
        ReportDetails(
          title: 'GST register',
          child: report.invoices.isEmpty
              ? const NeuNotice(
                  icon: Icons.receipt_rounded,
                  message: 'No bills issued in this date range.',
                )
              : ReportDataTable(
                  columns: const [
                    ReportTableColumn('Bill no.', width: 90),
                    ReportTableColumn('Document', width: 90),
                    ReportTableColumn('Guest', width: 130),
                    ReportTableColumn('Date', width: 90),
                    ReportTableColumn('Section', width: 130),
                    ReportTableColumn('Taxable value', width: 100, align: TextAlign.right),
                    ReportTableColumn('Non-GST', width: 80, align: TextAlign.right),
                    ReportTableColumn('GST', width: 90, align: TextAlign.right),
                    ReportTableColumn('Round off', width: 80, align: TextAlign.right),
                    ReportTableColumn('Total', width: 90, align: TextAlign.right),
                  ],
                  rows: [
                    for (final inv in report.invoices)
                      [
                        inv.invoiceNumber ?? '—',
                        kDocumentTypeLabel[inv.documentType] ?? inv.documentType ?? '—',
                        inv.guestName ?? '—',
                        formatIsoDate(inv.createdAt),
                        inv.sections.join(', '),
                        formatPrice(inv.taxableValue),
                        formatPrice(inv.nonGstValue),
                        formatPrice(inv.cgstAmount + inv.sgstAmount),
                        formatPrice(inv.roundOff),
                        formatPrice(inv.totalAmount),
                      ],
                  ],
                  totals: [
                    'Total', '', '', '', '',
                    formatPrice(totals.taxableValue),
                    formatPrice(totals.nonGstValue),
                    formatPrice(totals.cgstAmount + totals.sgstAmount),
                    formatPrice(totals.roundOff),
                    formatPrice(totals.totalAmount),
                  ],
                ),
        ),
      ],
    );
  }
}
