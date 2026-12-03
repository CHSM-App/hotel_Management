import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/asset.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/reports_viewmodel.dart';
import '../../widgets/format.dart';
import '../theme.dart';
import 'report_kit.dart';
import 'report_widgets.dart';

/// Reports > Assets — mirrors AssetsReportPanel.jsx's read-only view over the
/// asset register and its work orders, filtered to [fromDate]/[toDate] —
/// held by [ReportsScreen] and shown in the same header spot as the
/// server-ranged tabs' picker, just filtering the already-loaded lists
/// instead of triggering a refetch.
///
/// The app already has a full Asset inventory feature elsewhere
/// (screens/assets/) with its own detail screens; this tab is the
/// report-shaped summary the web's Reports page adds on top. PDF/Excel
/// export is AssetReportPdf/AssetReportExcel (asset_report_pdf.dart/
/// asset_report_excel.dart), wired up in reports_screen.dart.
class AssetsReportTab extends ConsumerWidget {
  final String fromDate;
  final String toDate;

  /// The Maintenance tab: repairs rather than the value on the register.
  final bool maintenance;

  const AssetsReportTab({super.key, required this.fromDate, required this.toDate, this.maintenance = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportsViewModelProvider).assetsReport;

    return InsightPage(
      children: [
        switch (async) {
          null || AsyncLoading() => const ReportLoading(),
          AsyncError(:final error) => ReportError(message: error.toString()),
          AsyncData(:final value) => _Loaded(
            maintenance: maintenance,
            data: AssetsReportData(
              assets: [
                for (final a in value.assets)
                  if (_inRange(a.purchaseDate)) a,
              ],
              workOrders: [
                for (final wo in value.workOrders)
                  if (_inRange(wo.openedAt.length >= 10 ? wo.openedAt.substring(0, 10) : wo.openedAt)) wo,
              ],
            ),
          ),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }

  bool _inRange(String date) {
    if (date.isEmpty) return false;
    return date.compareTo(fromDate) >= 0 && date.compareTo(toDate) <= 0;
  }
}

num _repairCost(WorkOrder wo) => (wo.partsCost ?? 0) + (wo.laborCost ?? 0);

bool _expiringSoon(String? dateStr) {
  if (dateStr == null || dateStr.isEmpty) return false;
  final d = DateTime.tryParse(dateStr);
  if (d == null) return false;
  final days = d.difference(DateTime.now()).inDays;
  return days >= 0 && days <= 30;
}

class _Loaded extends StatelessWidget {
  final AssetsReportData data;

  final bool maintenance;

  const _Loaded({required this.data, required this.maintenance});

  @override
  Widget build(BuildContext context) {
    final purchaseValue = data.assets.fold<num>(0, (sum, a) => sum + (a.purchaseCost ?? 0));
    final repairSpend = data.workOrders.fold<num>(0, (sum, wo) => sum + _repairCost(wo));
    final openWorkOrders = data.workOrders.where((wo) => wo.status != 'CLOSED').length;
    final expiringSoon = data.assets
        .where((a) => _expiringSoon(a.warrantyExpiry) || _expiringSoon(a.amcExpiry))
        .length;

    final byStatus = <String, int>{'IN_USE': 0, 'UNDER_REPAIR': 0, 'RETIRED': 0};
    for (final a in data.assets) {
      byStatus[a.status] = (byStatus[a.status] ?? 0) + 1;
    }
    final statusRows = [
      for (final entry in byStatus.entries) (kAssetStatusLabel[entry.key] ?? entry.key, entry.value),
    ];

    final byCategory = <String, num>{};
    for (final a in data.assets) {
      byCategory[a.categoryName] = (byCategory[a.categoryName] ?? 0) + (a.purchaseCost ?? 0);
    }
    final categoryEntries = byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    final byVendor = <String, (num amount, int count)>{};
    for (final a in data.assets) {
      final vendor = a.vendorName;
      if (vendor == null || (a.purchaseCost ?? 0) == 0) continue;
      final entry = byVendor[vendor] ?? (0, 0);
      byVendor[vendor] = (entry.$1 + (a.purchaseCost ?? 0), entry.$2 + 1);
    }
    for (final wo in data.workOrders) {
      final vendor = wo.vendorName;
      final cost = _repairCost(wo);
      if (vendor == null || cost == 0) continue;
      final entry = byVendor[vendor] ?? (0, 0);
      byVendor[vendor] = (entry.$1 + cost, entry.$2 + 1);
    }
    final vendorEntries = byVendor.entries.toList()..sort((a, b) => b.value.$1.compareTo(a.value.$1));

    Map<String, num> count<T>(Iterable<T> items, String Function(T) name) {
      final map = <String, num>{};
      for (final i in items) {
        map[name(i)] = (map[name(i)] ?? 0) + 1;
      }
      return map;
    }

    String units(num v, String word) => '${v.round()} $word${v.round() == 1 ? '' : 's'}';

    if (maintenance) {
      final byIssue = count<WorkOrder>(data.workOrders, (w) => kIssueTypeLabel[w.issueType] ?? w.issueType);
      final byState = count<WorkOrder>(data.workOrders, (w) => kWorkOrderStatusLabel[w.status] ?? w.status);
      final costByAsset = <String, num>{};
      for (final w in data.workOrders) {
        costByAsset[w.assetName] = (costByAsset[w.assetName] ?? 0) + _repairCost(w);
      }
      final costly = costByAsset.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MetricGrid([
            Metric(label: 'Repair spend', value: formatPrice(repairSpend), icon: Icons.build_rounded, hero: true, link: 'assets'),
            Metric(label: 'Work orders', value: '${data.workOrders.length}', icon: Icons.assignment_rounded, link: 'assets'),
            Metric(label: 'Still open', value: '$openWorkOrders', icon: Icons.pending_actions_rounded, color: AppTheme.checkout, link: 'assets'),
            Metric(label: 'Warranty/AMC ending', value: '$expiringSoon', icon: Icons.verified_user_rounded, color: AppTheme.reserved, note: 'Within 30 days', link: 'assets'),
          ]),
          const SizedBox(height: AppTheme.s16),
          ChartGrid([
            PieCard(title: 'Work orders by status', format: (v) => units(v, 'order'), entries: [for (final e in byState.entries) (e.key, e.value)]),
            PieCard(title: 'Work orders by issue', format: (v) => units(v, 'order'), entries: [for (final e in byIssue.entries) (e.key, e.value)]),
            BarsCard(title: 'Costliest to repair', rows: [for (final e in costly.take(8)) (e.key, e.value)], color: AppTheme.checkout),
          ]),
          ReportFindings([
            if (openWorkOrders > 0)
              ReportInsight(tone: 'info', title: '$openWorkOrders repairs still open', body: 'Check their progress under Assets.'),
          ]),
          const RegisterLinks(['assets']),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MetricGrid([
          Metric(label: 'Purchase value', value: formatPrice(purchaseValue), icon: Icons.inventory_2_rounded, hero: true, link: 'assets'),
          Metric(label: 'Assets bought', value: '${data.assets.length}', icon: Icons.add_box_rounded, link: 'assets'),
          Metric(label: 'Under repair', value: '${byStatus['UNDER_REPAIR']}', icon: Icons.build_rounded, color: AppTheme.checkout, link: 'assets'),
          Metric(label: 'Warranty/AMC ending', value: '$expiringSoon', icon: Icons.verified_user_rounded, color: AppTheme.reserved, note: 'Within 30 days', link: 'assets'),
        ]),
        const SizedBox(height: AppTheme.s16),
        ChartGrid([
          PieCard(title: 'Purchase value by category', link: 'assets', entries: [for (final c in categoryEntries) (c.key, c.value)]),
          if (data.assets.isNotEmpty) PieCard(title: 'Assets by status', format: (v) => units(v, 'asset'), entries: statusRows),
          if (vendorEntries.isNotEmpty)
            ReportRankList(
              title: 'Top vendors (purchases + repairs)',
              rows: [for (final v in vendorEntries.take(8)) (v.key, '${v.value.$2} entr${v.value.$2 == 1 ? 'y' : 'ies'}', formatPrice(v.value.$1))],
            ),
        ]),
        ReportFindings([
          if (expiringSoon > 0)
            ReportInsight(
              tone: 'warn',
              title: '$expiringSoon warranty or AMC ending within 30 days',
              body: data.assets
                  .where((a) => _expiringSoon(a.warrantyExpiry) || _expiringSoon(a.amcExpiry))
                  .take(5)
                  .map((a) => a.name)
                  .join(', '),
            ),
        ]),
        const RegisterLinks(['assets']),
      ],
    );
  }
}
