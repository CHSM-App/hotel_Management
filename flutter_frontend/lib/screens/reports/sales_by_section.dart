import 'package:flutter/material.dart';

import '../../domain/models/sales_by_stream.dart';
import '../../widgets/format.dart';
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

  const SalesBySection({super.key, required this.sales, this.title = 'Sales by section'});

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
