import 'bar_report_files.dart';
import 'bar_report_panel.dart';
import 'package:flutter/material.dart';
import '../../widgets/compact_date_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/expense.dart';
import '../../domain/models/income.dart';
import '../../domain/models/me.dart';
import '../../domain/models/report.dart';
import '../../presentation/providers/accounts_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/reports_viewmodel.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../accounts/accounts_kit.dart' show AccChip, AccDatePill;
import '../bookings/receipt_download.dart';
import '../../widgets/pill_tabs.dart';
import '../theme.dart';
import 'asset_report_excel.dart';
import 'asset_report_pdf.dart';
import 'assets_report_tab.dart';
import 'bills_report_export.dart';
import 'bills_report_panel.dart';
import 'booking_report_excel.dart';
import 'booking_report_pdf.dart';
import 'bookings_report_panel.dart';
import 'event_report_excel.dart';
import 'event_report_pdf.dart';
import 'events_report_panel.dart';
import 'expense_report_excel.dart';
import 'expense_report_pdf.dart';
import 'expenses_report_tab.dart';
import 'finance_summary_panel.dart';
import 'food_order_report_excel.dart';
import 'food_order_report_pdf.dart';
import 'food_orders_report_panel.dart';
import 'gst_report_excel.dart';
import 'gst_report_pdf.dart';
import 'gst_report_panel.dart';
import 'income_report_excel.dart';
import 'income_report_pdf.dart';
import 'income_report_tab.dart';
import 'laundry_report_excel.dart';
import 'laundry_report_panel.dart';
import 'laundry_report_pdf.dart';
import 'overview_report_panel.dart';
import 'profit_loss_export.dart';
import 'profit_loss_panel.dart';
import 'report_links.dart';
import 'services_report_excel.dart';
import 'services_report_panel.dart';
import 'services_report_pdf.dart';

enum _ReportFormat { pdf, excel }

/// One entry of the tab strip — mirrors `ALL_TABS` in
/// frontend/src/pages/lodge/ReportsPanel.jsx field for field, so the two
/// clients can't quietly drift about which tabs exist or how each is gated.
class _ReportTab {
  final String key;
  final String label;

  /// The lodge capability this tab needs, or null for the universal ones
  /// (Overview, Tax & GST).
  final String? capability;

  /// The permission this tab needs beyond the outer Reports gate
  /// (reports.view, already checked to reach this screen at all).
  final String? permission;

  /// Extra permissions ALL of which are required alongside [permission] —
  /// only Profit & Loss uses this (profitLoss.view AND expenses.manage).
  final List<String> requiresAll;

  const _ReportTab({
    required this.key,
    required this.label,
    this.capability,
    this.permission,
    this.requiresAll = const [],
  });

  bool availableTo(Me me) {
    if (capability != null && !_hasCapability(me.lodge, capability!)) return false;
    if (permission != null && !me.user.can(permission!)) return false;
    for (final p in requiresAll) {
      if (!me.user.can(p)) return false;
    }
    return true;
  }

  static bool _hasCapability(Lodge lodge, String capability) => switch (capability) {
    'hasRooms' => lodge.hasRooms,
    'servesFood' => lodge.servesFood,
    'hasEvents' => lodge.hasEvents,
    'hasAssets' => lodge.hasAssets,
    'hasExpenses' => lodge.hasExpenses,
    'hasOtherServices' => lodge.hasOtherServices,
    'hasLaundry' => lodge.hasLaundry,
    'hasBar' => lodge.hasBar,
    _ => true,
  };
}

/// The four sidebar sections under Reports & Analytics, and the tabs each
/// holds — mirrors frontend/src/lib/reportSections.js's REPORT_SECTIONS. A
/// section shows only the tabs the property and the login can use, and no
/// tab strip at all when just one is left.
const _kReportSections = <String, List<String>>{
  'overview': ['overview', 'revenue', 'payments'],
  'sales': ['bookings', 'events', 'food', 'bar', 'services', 'laundry'],
  'finance': ['financial', 'bills', 'profitLoss', 'expenses', 'income', 'gst'],
  'assets': ['assets', 'maintenance'],
  // Own sidebar pages under Accounts, one tab each.
  'gst': ['gst'],
  'profitLoss': ['profitLoss'],
};

/// Tabs with a page of their own (under Accounts), so every other Reports page leaves them out.
const _kOwnPageTabs = {'gst', 'profitLoss'};

const _kAllReportTabs = <_ReportTab>[
  _ReportTab(key: 'overview', label: 'Summary'),
  _ReportTab(key: 'revenue', label: 'Revenue'),
  _ReportTab(key: 'payments', label: 'Payments & guests'),
  _ReportTab(key: 'bookings', label: 'Room Bookings', capability: 'hasRooms'),
  _ReportTab(key: 'events', label: 'Events & functions', capability: 'hasEvents'),
  _ReportTab(key: 'food', label: 'Restaurant', capability: 'servesFood'),
  _ReportTab(key: 'bar', label: 'Bar', capability: 'hasBar', permission: 'bar.report'),
  _ReportTab(key: 'services', label: 'Other services', capability: 'hasOtherServices'),
  _ReportTab(key: 'laundry', label: 'Laundry', capability: 'hasLaundry'),
  _ReportTab(key: 'financial', label: 'Financial report'),
  _ReportTab(key: 'bills', label: 'Bills'),
  _ReportTab(key: 'gst', label: 'Tax & GST'),
  _ReportTab(
    key: 'profitLoss',
    label: 'Profit & Loss',
    capability: 'hasExpenses',
    requiresAll: ['profitLoss.view', 'expenses.manage'],
  ),
  _ReportTab(key: 'expenses', label: 'Expenses', capability: 'hasExpenses', permission: 'expenses.manage'),
  _ReportTab(key: 'income', label: 'Other Income', capability: 'hasExpenses', permission: 'income.manage'),
  _ReportTab(key: 'assets', label: 'Value', capability: 'hasAssets', permission: 'assets.manage'),
  _ReportTab(key: 'maintenance', label: 'Maintenance', capability: 'hasAssets', permission: 'assets.manage'),
];

/// Reports: the full tab set the website's Reports/Analysis page offers,
/// gated the same way — see [_kAllReportTabs] and
/// frontend/src/pages/lodge/ReportsPanel.jsx's ALL_TABS.
class ReportsScreen extends ConsumerStatefulWidget {
  /// Set when this screen was reached from the bottom bar's "More" list —
  /// renders a back arrow merged into the same row as the title and the
  /// download buttons. Null when Reports is a primary bottom-bar tab of its
  /// own, which needs no way back to anywhere.
  final VoidCallback? onBack;

  /// Which sidebar section opened this screen — one of [_kReportSections]'
  /// keys ('overview', 'sales', 'finance', 'assets'), mirroring the web's own
  /// `only` prop on ReportsPanel. Null keeps every tab, same as before these
  /// four sidebar rows existed.
  final String? only;

  /// When set, the PDF/Excel download icons are pushed up into the shell's
  /// own top bar (next to the section title) instead of this screen opening
  /// a second header row underneath for them. Set by DashboardShell; left
  /// null for any other host, which gets the local row as before.
  final ValueNotifier<Widget?>? headerActions;

  /// Moves the shell to another section: how a figure opens the page holding
  /// its rows. Null leaves the figures unlinked.
  final void Function(String key)? onOpenSection;

  const ReportsScreen({super.key, this.onBack, this.only, this.headerActions, this.onOpenSection});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

/// Tabs with a matching PDF/Excel builder, same parity as the web's own
/// preview/export buttons for Bookings/Events/Food/GST/Expenses/Other
/// Income/Assets, plus Profit & Loss.
const _kDownloadableTabs = {'financial', 'maintenance', 'bills', 'profitLoss', 'bookings', 'events', 'food', 'bar', 'services', 'laundry', 'gst', 'expenses', 'income', 'assets'};

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  String _tab = 'overview';
  bool _scrolled = false;
  _ReportFormat? _downloading;

  List<_ReportTab> _visibleTabs(Me me) {
    final section = widget.only == null ? null : _kReportSections[widget.only];
    return _kAllReportTabs
        .where((t) => t.availableTo(me) && (section == null || section.contains(t.key)))
        // Tax & GST and Profit & Loss open only from their own sidebar pages.
        .where((t) => !_kOwnPageTabs.contains(t.key) || widget.only == t.key)
        .toList();
  }

  /// Whether a date (or timestamp) falls inside the dates chosen above.
  bool _inRange(String date) {
    if (date.length < 10) return false;
    final day = date.substring(0, 10);
    final state = ref.read(reportsViewModelProvider);
    return day.compareTo(state.fromDate) >= 0 && day.compareTo(state.toDate) <= 0;
  }

  /// Profit & Loss figures are for logins with both permissions only.
  bool get _canProfit {
    final user = ref.read(authViewModelProvider).me?.user;
    return (user?.can('profitLoss.view') ?? false) && (user?.can('expenses.manage') ?? false);
  }

  bool _canDownload(ReportsState state) => switch (_tab) {
    'events' => state.events is AsyncData,
    'food' => state.foodOrders is AsyncData,
    'bar' => true,
    'bills' => true,
    'services' => state.services is AsyncData,
    'laundry' => state.laundry is AsyncData,
    'gst' => state.gst is AsyncData,
    'profitLoss' => state.profitLoss is AsyncData,
    'financial' => _canProfit && state.profitLoss is AsyncData,
    'bookings' => state.bookings is AsyncData,
    'expenses' => state.expensesReport is AsyncData,
    'income' => state.incomeReport is AsyncData,
    'assets' || 'maintenance' => state.assetsReport is AsyncData,
    _ => false,
  };

  Future<void> _download(ReportsState state, _ReportFormat format) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _downloading = format);
    try {
      final lodge = ref.read(authViewModelProvider).me?.lodge;
      final String path;
      switch (_tab) {
        case 'events':
          final report = (state.events as AsyncData<EventsReport>).value;
          path = format == _ReportFormat.pdf
              ? await EventReportPdf.download(report)
              : await EventReportExcel.download(report);
        case 'food':
          final report = (state.foodOrders as AsyncData<FoodOrdersReport>).value;
          path = format == _ReportFormat.pdf
              ? await FoodOrderReportPdf.download(report)
              : await FoodOrderReportExcel.download(report);
        case 'bar':
          final report = await loadBarReport(ref, state.fromDate, state.toDate);
          path = format == _ReportFormat.pdf
              ? await BarReportPdf.download(report, lodgeName: lodge?.name)
              : await BarReportExcel.download(report, lodgeName: lodge?.name);
        case 'services':
          final report = (state.services as AsyncData<ServicesReport>).value;
          path = format == _ReportFormat.pdf
              ? await ServicesReportPdf.download(report, lodgeName: lodge?.name)
              : await ServicesReportExcel.download(report, lodgeName: lodge?.name);
        case 'laundry':
          final report = (state.laundry as AsyncData<LaundryReport>).value;
          final guestLaundry = lodge?.hasOtherServices ?? false;
          path = format == _ReportFormat.pdf
              ? await LaundryReportPdf.download(report, guestLaundry: guestLaundry)
              : await LaundryReportExcel.download(report, guestLaundry: guestLaundry);
        case 'gst':
          final report = (state.gst as AsyncData<GstSummaryReport>).value;
          final gstin = lodge?.isGstRegistered == true ? lodge?.gstin : null;
          path = format == _ReportFormat.pdf
              ? await GstReportPdf.download(report, lodgeName: lodge?.name, gstin: gstin)
              : await GstReportExcel.download(report, lodgeName: lodge?.name, gstin: gstin);
        case 'profitLoss' || 'financial':
          final report = (state.profitLoss as AsyncData<ProfitLossReport>).value;
          final history = state.plHistory?.valueOrNull;
          path = format == _ReportFormat.pdf
              ? await ProfitLossPdf.download(report, history: history)
              : await ProfitLossExcel.download(report, history: history);
        case 'bills':
          final data = await ref.read(billRegisterProvider((state.fromDate, state.toDate)).future);
          // A file without the bar's bills must not pass for the whole register.
          if (data.barError != null) throw StateError('Bar counter bills could not be loaded: ${data.barError}');
          final lines = billLines(data.invoices, data.barBills);
          path = format == _ReportFormat.pdf
              ? await BillsReportPdf.download(lines, state.fromDate, state.toDate, lodgeName: lodge?.name)
              : await BillsReportExcel.download(lines, state.fromDate, state.toDate);
        case 'expenses':
          // The file covers the same dates as the page it is downloaded from.
          final expenses = [
            for (final e in (state.expensesReport as AsyncData<List<Expense>>).value)
              if (_inRange(e.expenseDate)) e,
          ];
          path = format == _ReportFormat.pdf
              ? await ExpenseReportPdf.download(expenses, lodgeName: lodge?.name)
              : await ExpenseReportExcel.download(expenses, lodgeName: lodge?.name);
        case 'income':
          final income = [
            for (final e in (state.incomeReport as AsyncData<List<IncomeEntry>>).value)
              if (_inRange(e.incomeDate)) e,
          ];
          path = format == _ReportFormat.pdf
              ? await IncomeReportPdf.download(income, lodgeName: lodge?.name)
              : await IncomeReportExcel.download(income, lodgeName: lodge?.name);
        case 'assets' || 'maintenance':
          final all = (state.assetsReport as AsyncData<AssetsReportData>).value;
          // The same rule the Assets page uses: bought, or repair opened, in range.
          final data = AssetsReportData(
            assets: [for (final a in all.assets) if (_inRange(a.purchaseDate)) a],
            workOrders: [for (final w in all.workOrders) if (_inRange(w.openedAt)) w],
          );
          path = format == _ReportFormat.pdf
              ? await AssetReportPdf.download(data.assets, data.workOrders, lodgeName: lodge?.name)
              : await AssetReportExcel.download(data.assets, data.workOrders, lodgeName: lodge?.name);
        default:
          final report = (state.bookings as AsyncData<BookingsReport>).value;
          final occupancy = state.occupancy?.valueOrNull;
          path = format == _ReportFormat.pdf
              ? await BookingReportPdf.download(report, occupancy: occupancy)
              : await BookingReportExcel.download(report, occupancy: occupancy);
      }
      if (!mounted) return;
      final ext = format == _ReportFormat.pdf ? 'pdf' : 'xlsx';
      messenger.showSnackBar(
        SnackBar(
          content: Text(format == _ReportFormat.pdf ? 'PDF saved.' : 'Excel file saved.'),
          backgroundColor: AppTheme.heading,
          action: canOpenSavedFile
              ? SnackBarAction(
                  label: 'Open',
                  textColor: Colors.white,
                  onPressed: () => openSavedFile(path, 'report.$ext'),
                )
              : null,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Could not build the file: $e')),
      );
    } finally {
      if (mounted) setState(() => _downloading = null);
    }
  }

  @override
  void dispose() {
    // Scheduled for after this build, not before — if the frame never runs
    // (disposed mid-build) there's nothing to cancel, and clearing here
    // just stops a stale icon pair lingering in the shell's bar once this
    // section isn't showing anymore.
    widget.headerActions?.value = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authViewModelProvider).me;
    final state = ref.watch(reportsViewModelProvider);

    if (me == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final tabs = _visibleTabs(me);
    if (tabs.isEmpty) {
      return const NeuNotice(
        icon: Icons.lock_outline_rounded,
        message: 'This login cannot see any report yet.\nAsk the owner to grant it a role.',
      );
    }
    if (!tabs.any((t) => t.key == _tab)) {
      _tab = tabs.first.key;
    }

    final showDownload = _kDownloadableTabs.contains(_tab);
    final canDownload = _canDownload(state);

    if (widget.headerActions != null) {
      final actions = showDownload
          ? _DownloadActions(
              canDownload: canDownload,
              downloading: _downloading,
              onDownload: (format) => _download(state, format),
            )
          : null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.headerActions!.value = actions;
      });
    }

    final open = widget.onOpenSection;
    final gutter = AppTheme.gutter(context);
    return ReportLinks(
      allowed: openableSections(me),
      open: open == null
          ? null
          : (key) {
              final range = (from: state.fromDate, to: state.toDate);
              // Read first: moving away disposes this screen.
              final handoff = ref.read(reportRangeProvider.notifier);
              open(key);
              handoff.state = range;
            },
      child: Column(
        children: [
          if (widget.headerActions == null)
            _ReportsTitleBar(
              onBack: widget.onBack,
              showDownload: showDownload,
              canDownload: canDownload,
              downloading: _downloading,
              onDownload: (format) => _download(state, format),
            ),
          // The header casts a shadow once the page has scrolled under it.
          AnimatedContainer(
            duration: AppMotion.of(context),
            decoration: BoxDecoration(
              color: AppTheme.bg,
              border: Border(bottom: BorderSide(color: _scrolled ? AppTheme.border : Colors.transparent)),
              boxShadow: _scrolled ? AppTheme.subtle : const [],
            ),
            padding: const EdgeInsets.only(top: AppTheme.s8, bottom: AppTheme.s8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (tabs.length > 1) ...[
                  Padding(
                    padding: PillTabs.stripPadding(context),
                    child: PillTabs(
                      inset: gutter,
                      selected: _tab,
                      onSelect: (t) => setState(() {
                        _tab = t;
                        _scrolled = false;
                      }),
                      tabs: [for (final t in tabs) PillTab(t.key, t.label, _kTabIcons[t.key] ?? Icons.bar_chart_rounded)],
                    ),
                  ),
                  const SizedBox(height: AppTheme.s8),
                ],
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  child: _RangeBar(state: state, dropdown: _tab == 'gst'),
                ),
              ],
            ),
          ),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.metrics.axis == Axis.vertical) {
                  final scrolled = n.metrics.pixels > 4;
                  if (scrolled != _scrolled) setState(() => _scrolled = scrolled);
                }
                return false;
              },
              child: RefreshIndicator(
                onRefresh: () {
                  ref.invalidate(billRegisterProvider);
                  ref.invalidate(accountsLedgerProvider);
                  return ref.read(reportsViewModelProvider.notifier).refresh();
                },
                color: AppTheme.accent,
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context),
                  switchInCurve: AppMotion.enter,
                  switchOutCurve: AppMotion.leave,
                  child: KeyedSubtree(
                    key: ValueKey(_tab),
                    child: !state.validRange
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: const [NeuNotice(icon: Icons.date_range_rounded, message: 'Choose a valid date range.')],
                          )
                        : switch (_tab) {
                            'bookings' => const BookingsReportPanel(),
                            'events' => const EventsReportPanel(),
                            'food' => const FoodOrdersReportPanel(),
                            'bar' => BarReportPanel(fromDate: state.fromDate, toDate: state.toDate),
                            'services' => const ServicesReportPanel(),
                            'laundry' => const LaundryReportPanel(),
                            'gst' => const GstReportPanel(),
                            'profitLoss' => const ProfitLossPanel(),
                            'financial' => const FinanceSummaryPanel(),
                            'expenses' => ExpensesReportTab(fromDate: state.fromDate, toDate: state.toDate),
                            'income' => IncomeReportTab(fromDate: state.fromDate, toDate: state.toDate),
                            'assets' => AssetsReportTab(fromDate: state.fromDate, toDate: state.toDate),
                            'maintenance' => AssetsReportTab(fromDate: state.fromDate, toDate: state.toDate, maintenance: true),
                            'bills' => BillsReportPanel(fromDate: state.fromDate, toDate: state.toDate),
                            'revenue' => const OverviewReportPanel(view: OverviewView.revenue),
                            'payments' => const OverviewReportPanel(view: OverviewView.payments),
                            _ => const OverviewReportPanel(),
                          },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The title row above the date range and tab strip — merges the back
/// arrow (when reached from "More") and the PDF/Excel buttons into one row
/// instead of two, so a downloadable tab doesn't print "Reports" twice: once
/// from the shell's own back row and again from a header owned by this
/// screen. Pinned above the (horizontally scrolling, nine-wide) tab strip so
/// the buttons stay in the same place no matter which tab is active or how
/// far the strip has scrolled.
class _ReportsTitleBar extends StatelessWidget {
  final VoidCallback? onBack;
  final bool showDownload;
  final bool canDownload;
  final _ReportFormat? downloading;
  final ValueChanged<_ReportFormat> onDownload;

  const _ReportsTitleBar({
    required this.onBack,
    required this.showDownload,
    required this.canDownload,
    required this.downloading,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.bg,
      child: InkWell(
        onTap: onBack,
        child: Container(
          padding: const EdgeInsets.fromLTRB(AppTheme.s8, AppTheme.s8, AppTheme.s16, AppTheme.s8),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              if (onBack != null) ...[
                const Icon(Icons.arrow_back_rounded, color: AppTheme.heading),
                const SizedBox(width: AppTheme.s8),
              ],
              Expanded(
                child: Text(
                  'Reports',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (showDownload)
                _DownloadActions(
                  canDownload: canDownload,
                  downloading: downloading,
                  onDownload: onDownload,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The PDF/Excel icon pair — shared between [_ReportsTitleBar]'s own row
/// (used when nothing lifts it elsewhere) and the shell top bar, which
/// [_ReportsScreenState] feeds this same widget through `headerActions`.
class _DownloadActions extends StatelessWidget {
  final bool canDownload;
  final _ReportFormat? downloading;
  final ValueChanged<_ReportFormat> onDownload;

  const _DownloadActions({
    required this.canDownload,
    required this.downloading,
    required this.onDownload,
  });

  static const _size = 36.0;
  static const _iconSize = 19.0;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Download PDF',
          onPressed: !canDownload || downloading != null
              ? null
              : () => onDownload(_ReportFormat.pdf),
          icon: downloading == _ReportFormat.pdf
              ? const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.picture_as_pdf_rounded),
          iconSize: _iconSize,
          color: Colors.white,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: _size, minHeight: _size),
          visualDensity: VisualDensity.compact,
          style: IconButton.styleFrom(backgroundColor: AppTheme.accent),
        ),
        const SizedBox(width: AppTheme.s4),
        IconButton(
          tooltip: 'Download Excel',
          onPressed: !canDownload || downloading != null
              ? null
              : () => onDownload(_ReportFormat.excel),
          icon: downloading == _ReportFormat.excel
              ? const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.table_chart_rounded),
          iconSize: _iconSize,
          color: Colors.white,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: _size, minHeight: _size),
          visualDensity: VisualDensity.compact,
          style: IconButton.styleFrom(backgroundColor: AppTheme.edit),
        ),
      ],
    );
  }
}

const _kTabIcons = <String, IconData>{
  'overview': Icons.dashboard_rounded,
  'revenue': Icons.show_chart_rounded,
  'payments': Icons.account_balance_wallet_rounded,
  'bookings': Icons.bed_rounded,
  'events': Icons.celebration_rounded,
  'food': Icons.restaurant_rounded,
  'bar': Icons.local_bar_rounded,
  'services': Icons.room_service_rounded,
  'laundry': Icons.local_laundry_service_rounded,
  'financial': Icons.query_stats_rounded,
  'bills': Icons.receipt_long_rounded,
  'expenses': Icons.payments_rounded,
  'income': Icons.savings_rounded,
  'assets': Icons.inventory_2_rounded,
  'maintenance': Icons.build_rounded,
};

String _isoDay(DateTime d) => d.toIso8601String().substring(0, 10);

/// The dates every report reads: the usual ranges one tap away, or pick two.
class _RangeBar extends ConsumerWidget {
  final ReportsState state;

  /// The GST ledger picks from the same dropdown as the other ledgers.
  final bool dropdown;

  const _RangeBar({required this.state, required this.dropdown});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(reportsViewModelProvider.notifier);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final presets = <(String, DateTime, DateTime)>[
      ('Today', today, today),
      ('This month', DateTime(now.year, now.month), today),
      ('Last month', DateTime(now.year, now.month - 1), DateTime(now.year, now.month, 0)),
      ('This year', DateTime(now.year), today),
    ];
    final on = [
      for (final p in presets)
        if (_isoDay(p.$2) == state.fromDate && _isoDay(p.$3) == state.toDate) p.$1,
    ].firstOrNull;

    Future<void> custom() async {
      final r = await showAppDateRangePicker(
        context: context,
        firstDate: DateTime(now.year - 10),
        lastDate: DateTime(now.year + 1, 12, 31),
        initialDateRange: DateTimeRange(
          start: DateTime.tryParse(state.fromDate) ?? today,
          end: DateTime.tryParse(state.toDate) ?? today,
        ),
      );
      if (r != null) vm.setRange(_isoDay(r.start), _isoDay(r.end));
    }

    if (dropdown) {
      final dates = state.fromDate == state.toDate
          ? formatIsoDate(state.fromDate)
          : '${formatIsoDate(state.fromDate)} – ${formatIsoDate(state.toDate)}';
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: AccDatePill(
          label: on ?? 'Custom',
          dates: dates,
          options: [for (final p in presets) p.$1, 'Custom'],
          onSelected: (choice) {
            if (choice == 'Custom') {
              custom();
              return;
            }
            final p = presets.firstWhere((p) => p.$1 == choice);
            vm.setRange(_isoDay(p.$2), _isoDay(p.$3));
          },
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final p in presets) ...[
            AccChip(label: p.$1, selected: on == p.$1, onTap: () => vm.setRange(_isoDay(p.$2), _isoDay(p.$3))),
            const SizedBox(width: AppTheme.s8),
          ],
          AccChip(
            icon: Icons.date_range_rounded,
            label: on != null ? 'Custom' : '${formatIsoDate(state.fromDate)} – ${formatIsoDate(state.toDate)}',
            selected: on == null,
            onTap: custom,
          ),
        ],
      ),
    );
  }
}
