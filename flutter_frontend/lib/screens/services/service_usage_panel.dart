import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/lodge_service.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/lodge_services_viewmodel.dart' show LodgeServicesState;
import '../../widgets/desk_table.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/format.dart';
import '../../widgets/h_scroll_table.dart';
import '../../widgets/neu.dart';
import '../billing/billing_screen.dart' show BillingDateFilterRow;
import '../housekeeping/housekeeping_parts.dart';
import '../printing/thermal_print_action.dart';
import '../theme.dart';
import 'service_billing_actions.dart';
import 'start_usage_screen.dart';

/// Service use — mirrors the 'usage' view in ServicesPanel.jsx: start a
/// service when the guest begins, mark it completed when done, which sends
/// it ready to bill, right here in the list.
class ServiceUsagePanel extends ConsumerStatefulWidget {
  const ServiceUsagePanel({super.key});

  @override
  ConsumerState<ServiceUsagePanel> createState() => _ServiceUsagePanelState();
}

class _ServiceUsagePanelState extends ConsumerState<ServiceUsagePanel> {
  // ServicesScreen triggers the initial loadUsages/loadServices/
  // loadInHouseGuests once, and keeps lodgeServicesViewModelProvider alive
  // for as long as the screen is open — switching sub-tabs here no longer
  // needs (or should repeat) its own load.

  final _search = TextEditingController();

  // ALL | IN_USE (Active) | BILLABLE (Ready to bill) | COMPLETED (History) | CANCELLED.
  String _filter = 'ALL';

  // Started-on range, both ends included.
  // ponytail: filters the loaded list (server sends 200 at most); pass from/to
  // to /lodge-services/usages if older dates must be reachable.
  DateTime? _from;
  DateTime? _to;

  bool _inRange(ServiceUsage u) {
    if (_from == null && _to == null) return true;
    final at = DateTime.tryParse(u.startedAt)?.toLocal();
    if (at == null) return false;
    final day = DateUtils.dateOnly(at);
    return (_from == null || !day.isBefore(DateUtils.dateOnly(_from!))) &&
        (_to == null || !day.isAfter(DateUtils.dateOnly(_to!)));
  }

  Widget _dateRange() => Row(
    children: [
      Expanded(
        child: BillingDateFilterRow(
          from: _from,
          to: _to,
          onFromChanged: (v) => setState(() => _from = v),
          onToChanged: (v) => setState(() => _to = v),
        ),
      ),
      if (_from != null || _to != null)
        IconButton(
          tooltip: 'Clear dates',
          icon: const Icon(Icons.close_rounded, size: 18),
          onPressed: () => setState(() => _from = _to = null),
        ),
    ],
  );

  // The status filter's own door — a funnel icon beside the search box that
  // folds the status chips open directly underneath, same as the Guest
  // register screen (register_screen.dart)'s own _FilterButton/_StatusChips.
  Map<String, int> _counts = const {};

  Future<void> _openFilter(BuildContext button) => showNeuFilterSheet(
    button,
    (close) => _UsageFilterChips(
      selected: _filter,
      counts: _counts,
      onSelect: (v) {
        _selectFilter(v);
        close();
      },
    ),
    onReset: () => setState(() => _filter = 'ALL'),
  );

  void _selectFilter(String key) {
    setState(() => _filter = key);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    if (!mounted) return;
    ref.invalidate(streamInvoicesProvider);
    await ref.read(lodgeServicesViewModelProvider.notifier).loadUsages();
  }

  /// What can be done with [u] right now, in the order the buttons appear. The
  /// rows, the phone cards and the details dialog all offer this same set.
  List<UsageAction> _actionsFor(ServiceUsage u) {
    final notifier = ref.read(lodgeServicesViewModelProvider.notifier);
    // Both billing routes ask for billing.manage on the server.
    final canBill = ref.read(authViewModelProvider).me?.user.can('billing.manage') ?? false;
    final running = u.status == 'IN_USE';
    return [
      if (running) UsageAction('Complete', Icons.check_rounded, AppTheme.accent, () => notifier.completeUsage(u.id), primary: true),
      if (u.billable && canBill)
        UsageAction('Issue bill', Icons.receipt_long_rounded, AppTheme.accent, () async {
          await openServiceBillScreen(context, ref, [u]);
          await _reload();
        }, primary: true),
      if (u.billable && !u.onRoomBill && canBill)
        UsageAction('Add to room bill', Icons.bed_rounded, const Color(0xFF7C3AED), () async {
          await addServicesToRoomBill(context, ref, [u]);
          await _reload();
        }),
      if ((running || u.billable) && u.tokenNumber != null)
        UsageAction('Print token', Icons.print_rounded, AppTheme.edit, () => printServiceToken(context, ref, u)),
      if (running) UsageAction('Cancel', Icons.close_rounded, AppTheme.danger, () => notifier.cancelUsage(u.id)),
    ];
  }

  void _openDetail(ServiceUsage u) => showUsageDetailDialog(context, u, actions: _actionsFor(u));

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(lodgeServicesViewModelProvider);

    if (state.isLoadingUsages && state.usages.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    final needle = _search.text.trim().toLowerCase();
    final dated = state.usages.where(_inRange).toList();
    final searched = needle.isEmpty
        ? dated
        : dated
            .where((u) =>
                u.serviceName.toLowerCase().contains(needle) ||
                (u.guestName ?? '').toLowerCase().contains(needle) ||
                (u.roomNumber ?? '').toLowerCase().contains(needle))
            .toList();

    _counts = {
      'ALL': searched.length,
      'IN_USE': searched.where((u) => u.status == 'IN_USE').length,
      'BILLABLE': searched.where((u) => u.billable).length,
      'COMPLETED': searched.where((u) => u.status == 'COMPLETED').length,
      'CANCELLED': searched.where((u) => u.status == 'CANCELLED').length,
    };
    final shown = _filter == 'ALL'
        ? searched
        : searched.where((u) => _filter == 'BILLABLE' ? u.billable : u.status == _filter).toList();

    if (!AppTheme.isPhone(context)) return _desktop(state, shown);

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: () => ref.read(lodgeServicesViewModelProvider.notifier).loadUsages(),
          color: AppTheme.accent,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppTheme.s16, AppTheme.s12, AppTheme.s16, AppTheme.s32 + 56),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (state.error != null) ...[
                _ErrorBanner(state.error!),
                const SizedBox(height: AppTheme.s12),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: _SearchField(
                      controller: _search,
                      hint: 'Search by service, guest or room…',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  _FilterButton(
                    on: _filter != 'ALL',
                    open: false,
                    onTap: _openFilter,
                  ),
                ],
              ),
              const SizedBox(height: AppTheme.s8),
              _dateRange(),
              const SizedBox(height: AppTheme.s12),
              if (shown.isEmpty)
                NeuNotice(
                  icon: Icons.spa_outlined,
                  message: state.usages.isEmpty ? 'Nothing yet.' : 'Nothing matches this search.',
                )
              else
                for (final u in shown)
                  _UsageCard(usage: u, onView: () => _openDetail(u), actions: _actionsFor(u)),
            ],
          ),
        ),
        Positioned(
          right: AppTheme.s16,
          bottom: AppTheme.s16,
          child: FloatingActionButton(
            backgroundColor: AppTheme.ctaBg(context),
            foregroundColor: AppTheme.ctaFg(context),
            elevation: 2,
            onPressed: () => showStartUsageScreen(context),
            child: const Icon(Icons.add_rounded),
          ),
        ),
      ],
    );
  }

  /// Desktop: a toolbar (search, filter, Start service) over a table whose
  /// rows carry View / Complete / Cancel on the right — no full-width cards
  /// and no floating button.
  Widget _desktop(LodgeServicesState state, List<ServiceUsage> shown) {
    final gutter = AppTheme.gutter(context);
    // With no buttons to show, their space goes to extra details instead.
    final hasActions = shown.any((u) => _actionsFor(u).isNotEmpty);
    return TablePageBody(
      table: shown.isNotEmpty,
      padding: EdgeInsets.fromLTRB(gutter, AppTheme.s12, gutter, AppTheme.s16),
      children: [
        if (state.error != null) ...[
          _ErrorBanner(state.error!),
          const SizedBox(height: AppTheme.s12),
        ],
        // The dates drop to their own line when the pane is too narrow.
        LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 900;
        final toolbar = Row(
          children: [
            // Search + filter take up to ~510, shrinking with a narrow pane.
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Row(
                    children: [
                      Expanded(
                        child: _SearchField(controller: _search, hint: 'Search by service, guest or room…', onChanged: (_) => setState(() {})),
                      ),
                      const SizedBox(width: AppTheme.s8),
                      _FilterButton(on: _filter != 'ALL', open: false, onTap: _openFilter),
                    ],
                  ),
                ),
              ),
            ),
            if (wide) ...[
              const SizedBox(width: AppTheme.s12),
              SizedBox(width: 340, child: _dateRange()),
            ],
            const SizedBox(width: AppTheme.s12),
            NeuButton(
              primary: true,
              onPressed: () => showStartUsageScreen(context),
              child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.add_rounded, size: 18, color: Colors.white), SizedBox(width: 6), Text('Start service')]),
            ),
          ],
        );
        if (wide) return toolbar;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            toolbar,
            const SizedBox(height: AppTheme.s8),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: _dateRange()),
          ],
        );
        }),
        const SizedBox(height: AppTheme.s12),
        if (shown.isEmpty)
          NeuNotice(icon: Icons.spa_outlined, message: state.usages.isEmpty ? 'Nothing yet.' : 'Nothing matches this search.')
        else
          DeskTable(
            columns: [
              const DeskColumn('Service', 190),
              const DeskColumn('Units', 150),
              const DeskColumn('Guest', 150),
              const DeskColumn('Room', 80),
              const DeskColumn('Status', 110),
              const DeskColumn('Billing', 110),
              if (!hasActions) ...const [
                DeskColumn('Mobile', 120, lowPriority: true),
                DeskColumn('Rate', 120, lowPriority: true),
              ],
              const DeskColumn('Amount', 100, align: TextAlign.right),
            ],
            actionsWidth: hasActions ? 180 : 0,
            minScale: 0.6,
            rows: [
              for (final u in shown)
                DeskRow(
                  onTap: () => _openDetail(u),
                  cells: [
                    DeskText(u.tokenNumber == null ? u.serviceName : '#${u.tokenNumber}  ${u.serviceName}', bold: true),
                    DeskText('${u.quantity} ${u.unitLabel}${u.headcount > 1 ? ' × ${u.headcount} people' : ''}'),
                    DeskText(u.guestName ?? ''),
                    DeskText(u.roomNumber ?? ''),
                    StatusPill(label: kServiceUsageStatusLabel[u.status] ?? u.status, color: _toneOf(u)),
                    DeskText(_billingLabel(u)),
                    if (!hasActions) ...[
                      DeskText(u.guestPhone ?? ''),
                      DeskText('${formatPrice(u.unitPrice)} / ${u.unitLabel}'),
                    ],
                    DeskText(formatPrice(u.lineTotal), bold: true),
                  ],
                  actions: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final a in _actionsFor(u))
                        IconButton(
                          tooltip: a.label,
                          visualDensity: VisualDensity.compact,
                          onPressed: a.run,
                          icon: Icon(a.icon, size: 18, color: a.color),
                        ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Color _toneOf(ServiceUsage u) => switch (u.status) {
    'IN_USE' => AppTheme.edit,
    'CANCELLED' => AppTheme.danger,
    _ => u.billed ? AppTheme.muted : AppTheme.checkedIn,
  };
}

/// One thing that can be done with a service use. The table shows only the
/// [icon], with [label] as its tooltip.
class UsageAction {
  final String label;
  final IconData icon;
  final Color color;
  final bool primary;
  final VoidCallback run;

  const UsageAction(this.label, this.icon, this.color, this.run, {this.primary = false});
}

/// Where a use stands with its bill; blank until it is completed.
String _billingLabel(ServiceUsage u) {
  if (u.billed) return 'Billed';
  if (u.status != 'COMPLETED') return '';
  return u.billable ? 'Ready to bill' : 'On room bill';
}

/// Every field the card itself has no room for — mirrors ServicesPanel.jsx's
/// own detailUsage modal: amount/units/rate/GST, then guest details, timing
/// and billing, each under its own heading.
void showUsageDetailDialog(BuildContext context, ServiceUsage usage, {List<UsageAction> actions = const []}) {
  showAppDialog<void>(context, width: 600, builder: (_) => _UsageDetail(usage: usage, actions: actions));
}

/// One service use: what it costs, who it was for, and where its bill stands.
/// A dialog on a wide screen, a bottom sheet on a phone (see [showAppDialog],
/// which also does the scrolling).
class _UsageDetail extends StatelessWidget {
  final ServiceUsage usage;
  final List<UsageAction> actions;
  const _UsageDetail({required this.usage, required this.actions});

  @override
  Widget build(BuildContext context) {
    final tone = switch (usage.status) {
      'IN_USE' => AppTheme.edit,
      'CANCELLED' => AppTheme.danger,
      _ => usage.billed ? AppTheme.muted : AppTheme.checkedIn,
    };
    // One line for the bill: "Status" and "Billed: Yes/No" said the same thing.
    final billing = _billingLabel(usage).isEmpty ? 'Not billed' : _billingLabel(usage);
    final billingTone = usage.billed || usage.billable
        ? AppTheme.checkedIn
        : (usage.status == 'COMPLETED' ? AppTheme.edit : AppTheme.muted);
    // Nothing is left to correct once billed or cancelled.
    final canEdit = usage.status != 'CANCELLED' && !usage.billed && usage.laundryOrderId == null;
    String orElse(String? value, String fallback) => (value ?? '').trim().isEmpty ? fallback : value!.trim();

    final guest = _DetailCard(
      title: 'Guest',
      icon: Icons.person_outline_rounded,
      rows: [
        _DetailRow('Entry', usage.roomNumber != null ? 'Room ${usage.roomNumber}' : 'Walk-in'),
        _DetailRow('Name', orElse(usage.guestName, 'Not given'), faint: (usage.guestName ?? '').trim().isEmpty),
        _DetailRow('Phone', orElse(usage.guestPhone, 'Not given'), faint: (usage.guestPhone ?? '').trim().isEmpty),
      ],
    );
    final timing = _DetailCard(
      title: 'Timing & billing',
      icon: Icons.schedule_rounded,
      rows: [
        _DetailRow('Started', formatDateTime(usage.startedAt)),
        _DetailRow(
          'Completed',
          usage.completedAt == null ? 'Not yet' : formatDateTime(usage.completedAt),
          faint: usage.completedAt == null,
        ),
        _DetailRow('Billing', billing, color: billingTone),
      ],
    );
    final note = (usage.note ?? '').trim();

    return Padding(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.accent.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(AppTheme.rMedium),
                ),
                child: const Icon(Icons.room_service_outlined, color: AppTheme.accent, size: 22),
              ),
              const SizedBox(width: AppTheme.s12),
              Expanded(
                child: Wrap(
                  spacing: AppTheme.s8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      usage.serviceName,
                      style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 19),
                    ),
                    StatusPill(label: kServiceUsageStatusLabel[usage.status] ?? usage.status, color: tone),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, color: AppTheme.muted),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s16),
          Container(
            padding: const EdgeInsets.all(AppTheme.s16),
            decoration: BoxDecoration(
              color: AppTheme.sidebarBrandWash,
              borderRadius: BorderRadius.circular(AppTheme.rMedium),
              border: Border.all(color: AppTheme.sidebarBrandWashEdge),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('Amount', style: TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w700)),
                    ),
                    Text(
                      formatPrice(usage.lineTotal),
                      style: const TextStyle(color: AppTheme.sidebarBrand, fontWeight: FontWeight.w800, fontSize: 26),
                    ),
                  ],
                ),
                const Divider(height: 20, color: AppTheme.sidebarBrandWashEdge),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _StatCell(
                      label: 'UNITS',
                      value: '${usage.quantity} ${usage.unitLabel}${usage.headcount > 1 ? ' × ${usage.headcount} people' : ''}',
                    ),
                    const SizedBox(width: AppTheme.s8),
                    _StatCell(label: 'RATE', value: '${formatPrice(usage.unitPrice)} / ${usage.unitLabel}'),
                    const SizedBox(width: AppTheme.s8),
                    _StatCell(label: 'GST', value: '${usage.gstRatePercent}%', end: true),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s12),
          // Side by side when the dialog has the width, stacked on a phone.
          LayoutBuilder(
            builder: (_, box) => box.maxWidth >= 480
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: guest),
                      const SizedBox(width: AppTheme.s12),
                      Expanded(child: timing),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [guest, const SizedBox(height: AppTheme.s12), timing],
                  ),
          ),
          if (note.isNotEmpty) ...[
            const SizedBox(height: AppTheme.s12),
            _DetailCard(
              title: 'Note',
              icon: Icons.sticky_note_2_outlined,
              rows: [Text(note, style: const TextStyle(color: AppTheme.text, fontSize: 13.5))],
            ),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: AppTheme.s16),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppTheme.s8,
              runSpacing: AppTheme.s8,
              children: [
                for (final a in actions)
                  CompactActionButton(
                    label: a.label,
                    color: a.color,
                    primary: a.primary,
                    onTap: () {
                      // The dialog's copy of this use is about to be stale.
                      Navigator.of(context).pop();
                      a.run();
                    },
                  ),
              ],
            ),
          ],
          if (canEdit) ...[
            const SizedBox(height: AppTheme.s12),
            LayoutBuilder(
              builder: (_, box) {
                final edit = FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.sidebarBrand,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(140, 44),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.rMedium)),
                  ),
                  onPressed: () {
                    final nav = Navigator.of(context);
                    nav.pop();
                    nav.push(MaterialPageRoute(builder: (_) => StartUsageScreen(editing: usage)));
                  },
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Edit'),
                );
                return box.maxWidth >= 480 ? Align(alignment: Alignment.centerRight, child: edit) : edit;
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  final String label;
  final String value;
  final bool end;
  const _StatCell({required this.label, required this.value, this.end = false});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: AppTheme.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.4)),
          const SizedBox(height: 3),
          Text(
            value,
            textAlign: end ? TextAlign.right : TextAlign.left,
            style: const TextStyle(color: AppTheme.heading, fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// A titled, bordered block of details.
class _DetailCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> rows;

  const _DetailCard({required this.title, required this.icon, required this.rows});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.s12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: AppTheme.accent),
              const SizedBox(width: 6),
              Text(title, style: const TextStyle(color: AppTheme.heading, fontSize: 13.5, fontWeight: FontWeight.w700)),
            ],
          ),
          const Divider(height: 18, color: AppTheme.border),
          ...rows,
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  final bool faint;
  final Color? color;

  const _DetailRow(this.label, this.value, {this.faint = false, this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
          const SizedBox(width: AppTheme.s12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: color ?? (faint ? AppTheme.muted : AppTheme.heading),
                fontSize: 13.5,
                fontWeight: faint ? FontWeight.w400 : FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UsageCard extends StatelessWidget {
  final ServiceUsage usage;
  final VoidCallback onView;
  final List<UsageAction> actions;

  const _UsageCard({required this.usage, required this.onView, required this.actions});

  @override
  Widget build(BuildContext context) {
    final tone = switch (usage.status) {
      'IN_USE' => AppTheme.edit,
      'CANCELLED' => AppTheme.danger,
      _ => usage.billed ? AppTheme.muted : AppTheme.checkedIn,
    };
    // Room / guest / billing note, without the status — the status gets its
    // own pill instead of sitting inline in the text.
    final meta = [
      if (usage.roomNumber != null) 'Room ${usage.roomNumber}',
      if (usage.guestName != null && usage.guestName!.isNotEmpty) usage.guestName!,
      if (usage.tokenNumber != null) 'Token ${usage.tokenNumber}',
      if (_billingLabel(usage).isNotEmpty) _billingLabel(usage).toLowerCase(),
    ].join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: AppTheme.s8),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
        boxShadow: AppTheme.extruded,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onView,
        child: Padding(
        padding: const EdgeInsets.all(AppTheme.s8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${usage.serviceName} × ${usage.quantity}${usage.headcount > 1 ? ' × ${usage.headcount}' : ''}', style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 13), maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      StatusPill(label: kServiceUsageStatusLabel[usage.status] ?? usage.status, color: tone),
                      if (meta.isNotEmpty) ...[
                        Expanded(child: Text(meta, style: const TextStyle(color: AppTheme.muted, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis)),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppTheme.s8),
            Text(formatPrice(usage.lineTotal), style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 14)),
          ],
        ),
            const SizedBox(height: 8),
                ..._actionRows([
                  CompactActionButton(label: 'View', color: AppTheme.edit, expand: true, onTap: onView),
                  for (final a in actions)
                    CompactActionButton(label: a.label, color: a.color, primary: a.primary, expand: true, onTap: a.run),
                ]),
          ],
        ),
      ),
      ),
    );
  }
}

/// Same pill-shaped search field other list screens use (expenses_list_
/// panel.dart, orders_screen.dart) — a circular accent-tinted icon badge, a
/// borderless field, and a clear (×) button once there is something typed.
class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  const _SearchField({required this.controller, required this.hint, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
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
            decoration: BoxDecoration(color: AppTheme.accent.withValues(alpha: 0.10), shape: BoxShape.circle),
            child: const Icon(Icons.search_rounded, size: 15, color: AppTheme.accent),
          ),
          const SizedBox(width: AppTheme.s8),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              style: const TextStyle(color: AppTheme.heading, fontSize: 14),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: const TextStyle(color: AppTheme.muted, fontSize: 14),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          if (controller.text.isNotEmpty)
            GestureDetector(
              onTap: () {
                controller.clear();
                onChanged('');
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
    );
  }
}

/// The status filter's own circular funnel button — same look as the Guest
/// register screen's own _FilterButton: plain card when off, an accent
/// gradient once a non-"All" status is picked (or the chip list is open).
class _FilterButton extends StatelessWidget {
  final bool on;
  final bool open;
  final ValueChanged<BuildContext> onTap;

  const _FilterButton({required this.on, required this.open, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final active = on || open;
    return GestureDetector(
      onTap: () => onTap(context),
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: active ? const LinearGradient(colors: [AppTheme.accent, AppTheme.sidebarBrand]) : null,
          color: active ? null : AppTheme.card,
          shape: BoxShape.circle,
          border: active ? null : Border.all(color: AppTheme.shadowDark, width: 1.3),
          boxShadow: active
              ? [BoxShadow(color: AppTheme.accent.withValues(alpha: 0.3), blurRadius: 8, offset: const Offset(0, 2))]
              : AppTheme.subtle,
        ),
        child: Icon(Icons.filter_alt_rounded, size: 17, color: active ? Colors.white : AppTheme.accent),
      ),
    );
  }
}

/// The status chip list that folds open under the filter button — same
/// floating card the Guest register screen's own _StatusChips renders.
class _UsageFilterChips extends StatelessWidget {
  final String selected;
  final Map<String, int> counts;
  final ValueChanged<String> onSelect;

  const _UsageFilterChips({required this.selected, required this.counts, required this.onSelect});

  static const _order = ['ALL', 'IN_USE', 'BILLABLE', 'COMPLETED', 'CANCELLED'];
  static const _labels = {
    'ALL': 'All',
    'IN_USE': 'Active',
    'BILLABLE': 'Ready to bill',
    'COMPLETED': 'History',
    'CANCELLED': 'Cancelled',
  };
  static const _icons = {
    'ALL': Icons.apps_rounded,
    'IN_USE': Icons.play_circle_outline_rounded,
    'BILLABLE': Icons.receipt_long_rounded,
    'COMPLETED': Icons.history_rounded,
    'CANCELLED': Icons.cancel_outlined,
  };

  @override
  Widget build(BuildContext context) {
    return NeuFilterPanel(
      children: [
        for (final key in _order)
          NeuFilterRow(
            label: _labels[key]!,
            count: counts[key] ?? 0,
            on: selected == key,
            color: key == 'IN_USE' ? AppTheme.edit : (key == 'CANCELLED' ? AppTheme.danger : (key == 'COMPLETED' ? AppTheme.checkedIn : AppTheme.accent)),
            icon: _icons[key]!,
            onTap: () => onSelect(key),
          ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;
  const _ErrorBanner(this.message);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.s12),
      decoration: BoxDecoration(color: AppTheme.danger.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(AppTheme.rSmall)),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: AppTheme.danger, size: 18),
          const SizedBox(width: AppTheme.s8),
          Expanded(child: Text(message, style: const TextStyle(color: AppTheme.danger, fontSize: 13))),
        ],
      ),
    );
  }
}

/// Up to three buttons share one row; four split two and two, so a card
/// never overflows and no row is left with a lone full-width button.
List<Widget> _actionRows(List<Widget> buttons) {
  final perRow = buttons.length >= 4 ? 2 : 3;
  final rows = <Widget>[];
  for (var i = 0; i < buttons.length; i += perRow) {
    final chunk = buttons.sublist(i, i + perRow > buttons.length ? buttons.length : i + perRow);
    if (rows.isNotEmpty) rows.add(const SizedBox(height: 6));
    rows.add(Row(
      children: [
        for (var j = 0; j < chunk.length; j++) ...[
          if (j > 0) const SizedBox(width: 6),
          Expanded(child: chunk[j]),
        ],
      ],
    ));
  }
  return rows;
}
