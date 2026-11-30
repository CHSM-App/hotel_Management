import '../../widgets/adaptive_grid.dart';
import 'package:flutter/material.dart';
import '../../widgets/compact_date_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/invoice.dart';
import '../../domain/models/lodge_service.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/billing_viewmodel.dart';
import '../../widgets/h_scroll_table.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../housekeeping/housekeeping_parts.dart';
import '../../widgets/pill_tabs.dart';
import '../theme.dart';
import '../bookings/booking_detail_screen.dart';
import 'advance_receipt_screen.dart';
import 'invoice_preview_screen.dart';
import 'issue_bill_screen.dart';
import 'issue_food_bill_screen.dart';
import 'issue_service_bill_screen.dart';

enum _BillingTab { toBill, food, services, issued }

/// Billing: what still has to be billed, and what already has been.
///
/// Two lists rather than the web's single screen with a modal over it. A phone
/// has no room to lay a bill over a queue, so the bill is a page of its own —
/// but the flow is the same one: pick a stay, check what it says, record what
/// the guest handed over, issue.
class BillingScreen extends ConsumerStatefulWidget {
  /// True for the "Restaurant billing" entry under the Restaurant group —
  /// mirrors the web's `<Billing stream="restaurant" />` (OwnerDashboard.jsx):
  /// only table/takeaway tabs and their own bills, the room queue left out
  /// entirely rather than shown and empty.
  final bool restaurantOnly;

  /// Show only the issued Bills list (no inner tab strip) — used when the
  /// Restaurant screen's own strip already carries a "Bills" tab.
  final bool issuedOnly;

  const BillingScreen({
    super.key,
    this.restaurantOnly = false,
    this.issuedOnly = false,
  });

  @override
  ConsumerState<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends ConsumerState<BillingScreen> {
  late _BillingTab _tab = widget.issuedOnly
      ? _BillingTab.issued
      : widget.restaurantOnly
      ? _BillingTab.food
      : _BillingTab.toBill;

  final _search = TextEditingController();

  // 'table' is the landing view — mirrors the web's own `useState('sheet')`:
  // lists open as a spreadsheet, the cards one toggle away. 'cards' is the
  // easier read for one stay/table/bill at a time on a phone.
  String _view = 'table';

  // Ready to bill filter: 'all', or 'food' for stays with food on them.
  String _stayFilter = 'all';

  // Bills filter: 'all', 'advance' (receipts) or 'final' (everything else).
  String _billFilter = 'all';

  // Services to bill filter: 'all', 'room' (a staying guest) or 'walkin'.
  String _serviceFilter = 'all';

  // The Bills tab's own date range — mirrors BILL_DATE_PRESETS in
  // Billing.jsx. 'all' means no filter; 'custom' reads [_customFrom]/
  // [_customTo].
  String _dateFilterKey = 'all';
  DateTime? _customFrom;
  DateTime? _customTo;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() => ref.read(billingViewModelProvider.notifier).load();

  void _applyDatePreset(String key) {
    final range = billingDatePresetRange(key);
    setState(() {
      _dateFilterKey = key;
      _customFrom = range.$1;
      _customTo = range.$2;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(billingViewModelProvider);
    // Other services is a per-property add-on, shown alongside room billing
    // only — same gate Billing.jsx puts on its own "Services to bill" tab
    // (`billsStays && lodge?.hasOtherServices`).
    final showServices =
        !widget.restaurantOnly &&
        (ref.watch(authViewModelProvider).me?.lodge.hasOtherServices ?? false);
    // "Food to bill" now lives only on Restaurant billing — the same split
    // the web makes between its plain Billing (stream="room", no tables tab
    // at all) and its stream="restaurant" page, which is the only one that
    // ever renders one.
    // Check-out and payment happen together now, so "Ready to bill" only ever
    // holds voided stays waiting to be reissued — hide it while it is empty.
    // (Still shown while loading or if the queue failed to load.)
    final showRoom =
        !widget.restaurantOnly && (state.queue.valueOrNull?.isNotEmpty ?? true);
    final roomFallback = showServices
        ? _BillingTab.services
        : _BillingTab.issued;
    var tab = widget.restaurantOnly
        ? (_tab == _BillingTab.issued ? _BillingTab.issued : _BillingTab.food)
        : (_tab == _BillingTab.food
              ? _BillingTab.toBill
              : (_tab == _BillingTab.services && !showServices
                    ? _BillingTab.toBill
                    : _tab));
    if (!showRoom && tab == _BillingTab.toBill && !widget.restaurantOnly) {
      tab = roomFallback;
    }

    final toggle = _Toggle(
      tab: tab,
      showRoom: showRoom,
      showFood: widget.restaurantOnly,
      showServices: showServices,
      toBillCount: state.queue.valueOrNull?.length,
      foodCount: state.foodQueue.valueOrNull?.length,
      serviceCount: state.serviceQueue.valueOrNull?.length,
      onChanged: (v) => setState(() => _tab = v),
    );

    // Selected on the Services tab right now, if that's the tab open — used
    final tools = <Widget>[
      BillingSearchAndViewToggle(
        controller: _search,
        view: _view,
        onViewChanged: (v) => setState(() => _view = v),
        onSearchChanged: () => setState(() {}),
        filterMulti: tab == _BillingTab.issued,
        onFilterReset: () {
          setState(() {
            _stayFilter = 'all';
            _billFilter = 'all';
            _serviceFilter = 'all';
          });
          _applyDatePreset('all');
        },
        filterActive: switch (tab) {
          _BillingTab.services => _serviceFilter != 'all',
          _BillingTab.issued => _billFilter != 'all' || _dateFilterKey != 'all',
          _ => _stayFilter != 'all',
        },
        filterPanelBuilder: switch (tab) {
          _BillingTab.issued => (close) => _BillFilterPanel(
            kind: _billFilter,
            dateKey: _dateFilterKey,
            docs:
                _billDocuments(state, widget.restaurantOnly) ??
                const <BillDocument>[],
            from: _customFrom,
            to: _customTo,
            onKind: (v) {
              setState(() => _billFilter = v);
              close();
            },
            onDate: (v) {
              _applyDatePreset(v);
              close();
            },
          ),
          _BillingTab.toBill => (close) => _StayFilterPanel(
            value: _stayFilter,
            stays: state.queue.valueOrNull ?? const [],
            onChanged: (v) {
              setState(() => _stayFilter = v);
              close();
            },
          ),
          _BillingTab.services => (close) => _ServiceFilterPanel(
            value: _serviceFilter,
            groups: _groupServiceUsages(
              state.serviceQueue.valueOrNull ?? const [],
            ),
            onChanged: (v) {
              setState(() => _serviceFilter = v);
              close();
            },
          ),
          _ => null,
        },
        dates: tab != _BillingTab.issued
            ? null
            : BillingDateFilterRow(
                from: _customFrom,
                to: _customTo,
                onFromChanged: (v) => setState(() {
                  _customFrom = v;
                  _dateFilterKey = 'custom';
                }),
                onToChanged: (v) => setState(() {
                  _customTo = v;
                  _dateFilterKey = 'custom';
                }),
              ),
      ),
      const SizedBox(height: AppTheme.s12),
    ];
    final content = switch (tab) {
      _BillingTab.food => _food(state),
      _BillingTab.services => _services(state),
      _BillingTab.issued => _issued(
        state,
        restaurantOnly: widget.restaurantOnly,
      ),
      _ => _queue(state),
    };

    // The tab strip stays put above the list rather than scrolling away with
    // it — same fixed Column/Expanded split FoodBillingScreen uses for its
    // own Kitchen queue/History strip, so switching tabs never requires
    // scrolling back up to find them first.
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.s12,
            AppTheme.s8,
            AppTheme.s12,
            0,
          ),
          child: widget.issuedOnly ? const SizedBox.shrink() : toggle,
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            color: AppTheme.accent,
            // In the sheet view the vertical scroll belongs to the table's
            // own rows, a level below its horizontal scroller.
            notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
            child: _view == 'table'
                ? _tableLayout(tools, content)
                : ListView(
                    padding: _pagePadding,
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [...tools, ...content],
                  ),
          ),
        ),
      ],
    );
  }

  static const _pagePadding = EdgeInsets.fromLTRB(
    AppTheme.s12,
    AppTheme.s12,
    AppTheme.s12,
    AppTheme.s24,
  );

  /// The sheet view: search and filters stay put and the table takes the
  /// rest of the screen, so only its rows scroll — under a column header
  /// that never leaves view — instead of the page scrolling the header away
  /// and the rows then scrolling again inside it.
  Widget _tableLayout(List<Widget> tools, List<Widget> content) {
    return Padding(
      padding: _pagePadding.copyWith(bottom: AppTheme.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...tools,
          // A lone table fills what's left and shrinks to its rows when
          // there are few; loading and empty states keep their usual,
          // scrollable spacing.
          if (content.length == 1)
            Flexible(child: content.single)
          else
            Expanded(
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: content,
              ),
            ),
        ],
      ),
    );
  }

  // ── Food to bill ─────────────────────────────────────────────────────────

  List<Widget> _food(BillingState state) => state.foodQueue.when(
    loading: () => const [
      SizedBox(height: 120),
      Center(child: CircularProgressIndicator()),
    ],
    error: (e, _) => [
      NeuNotice(
        icon: Icons.cloud_off_rounded,
        message: 'Could not load open tables.',
        action: NeuButton(onPressed: _load, child: const Text('Try again')),
      ),
    ],
    data: (allRows) {
      final needle = _search.text.trim().toLowerCase();
      final rows = needle.isEmpty
          ? allRows
          : allRows
                .where(
                  (tab) =>
                      (tab.tableLabel ?? '').toLowerCase().contains(needle) ||
                      (tab.guestName ?? '').toLowerCase().contains(needle) ||
                      (tab.customerPhone ?? '').toLowerCase().contains(needle),
                )
                .toList();
      if (rows.isEmpty) {
        return const [
          SizedBox(height: 80),
          NeuNotice(
            icon: Icons.task_alt_rounded,
            message: 'Nothing waiting — everything served has been billed.',
          ),
        ];
      }
      final queueRows = [
        for (final tab in rows)
          BillingQueueRow(
            onTap: () async {
              await ref.read(billingViewModelProvider.notifier).openFood(tab);
              if (!mounted) return;
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const IssueFoodBillScreen()),
              );
              if (!mounted) return;
              await _load();
            },
            icon: tab.isTakeaway
                ? Icons.shopping_bag_outlined
                : Icons.restaurant_rounded,
            title: tab.guestName != null
                ? '${tab.tableLabel} · ${tab.guestName}'
                : tab.tableLabel ?? 'Counter',
            subtitle: (tab.isTakeaway
                ? [
                    if (tab.customerPhone != null) tab.customerPhone!,
                    'Placed ${formatTimeOfDay(tab.openedAt)}',
                  ].join(' · ')
                : '${tab.orderCount} order${tab.orderCount == 1 ? '' : 's'} '
                      '· since ${formatTimeOfDay(tab.openedAt)}'),
            amount: tab.subtotal,
          ),
      ];
      if (_view == 'table') return [BillingQueueTable(rows: queueRows)];
      return [
        for (final row in queueRows)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s4 + 2),
            child: BillingRowCard(
              onBill: row.onTap,
              icon: row.icon,
              title: row.title,
              subtitle: row.subtitle,
              amount: row.amount,
            ),
          ),
      ];
    },
  );

  // ── Services to bill ────────────────────────────────────────────────────────

  List<Widget> _services(BillingState state) => state.serviceQueue.when(
    loading: () => const [
      SizedBox(height: 120),
      Center(child: CircularProgressIndicator()),
    ],
    error: (e, _) => [
      NeuNotice(
        icon: Icons.cloud_off_rounded,
        message: 'Could not load services to bill.',
        action: NeuButton(onPressed: _load, child: const Text('Try again')),
      ),
    ],
    data: (usages) {
      if (usages.isEmpty) {
        return const [
          SizedBox(height: 80),
          NeuNotice(
            icon: Icons.task_alt_rounded,
            message:
                'Nothing waiting — every completed service has been billed.',
          ),
        ];
      }

      final groups = _groupServiceUsages(
        usages,
      ).where((g) => _serviceFilters[_serviceFilter]!.matches(g)).toList();
      if (groups.isEmpty) {
        return const [
          SizedBox(height: 80),
          NeuNotice(
            icon: Icons.filter_alt_off_rounded,
            message: 'No services match this filter.',
          ),
        ];
      }

      if (_view == 'table') {
        return [
          _ServiceQueueTable(
            groups: groups,
            onAddToRoom: (g) => _addServicesToRoom(g.members),
            onBill: (g) => _billSelectedServices(g.members),
          ),
        ];
      }
      return _cardList(context, [
        for (final g in groups)
          _ServiceUsageRow(
            usage: g.display,
            itemCount: g.display.laundryOrderId != null
                ? g.members.length
                : null,
            onAddToRoom: () => _addServicesToRoom(g.members),
            onBill: () => _billSelectedServices(g.members),
          ),
      ]);
    },
  );

  /// A laundry order makes one row per garment (each can have its own
  /// price), but it's one order the guest handed over and should be one
  /// bill — so rows sharing a laundryOrderId are collapsed into a single
  /// group. Mirrors groupedServiceUsages in Billing.jsx.
  List<_ServiceUsageGroup> _groupServiceUsages(List<ServiceUsage> usages) {
    final groups = <_ServiceUsageGroup>[];
    final indexByOrder = <int, int>{};
    for (final u in usages) {
      final orderId = u.laundryOrderId;
      if (orderId == null) {
        groups.add(_ServiceUsageGroup(u, [u]));
        continue;
      }
      final idx = indexByOrder[orderId];
      if (idx == null) {
        indexByOrder[orderId] = groups.length;
        groups.add(_ServiceUsageGroup(u.asLaundryHead(), [u]));
      } else {
        final existing = groups[idx];
        groups[idx] = _ServiceUsageGroup(existing.display.mergedWith(u), [
          ...existing.members,
          u,
        ]);
      }
    }
    return groups;
  }

  /// "Add to room bill": a use already tied to a stay goes straight on it;
  /// otherwise the desk picks one of the guests staying in-house — mirrors
  /// `openServicePick`/`addServicesToRoom` in Billing.jsx.
  Future<void> _addServicesToRoom(List<ServiceUsage> usages) async {
    final usageIds = usages.map((u) => u.id).toList();
    final bookingIds = usages.map((u) => u.bookingId).whereType<int>().toSet();
    if (bookingIds.length == 1 &&
        usages.every((u) => u.bookingId == bookingIds.first)) {
      await ref
          .read(billingViewModelProvider.notifier)
          .addServicesToRoom(usageIds, bookingIds.first);
      return;
    }
    await showDialog<bool>(
      context: context,
      builder: (_) => _AddServicesToRoomDialog(usageIds: usageIds),
    );
  }

  Future<void> _billSelectedServices(List<ServiceUsage> usages) async {
    await ref.read(billingViewModelProvider.notifier).openServiceBill(usages);
    if (!mounted) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const IssueServiceBillScreen()));
    if (!mounted) return;
    await _load();
  }

  // ── To bill ───────────────────────────────────────────────────────────────

  List<Widget> _queue(BillingState state) => state.queue.when(
    loading: () => const [
      SizedBox(height: 120),
      Center(child: CircularProgressIndicator()),
    ],
    error: (e, _) => [
      NeuNotice(
        icon: Icons.cloud_off_rounded,
        message: 'Could not load the billing queue.',
        action: NeuButton(onPressed: _load, child: const Text('Try again')),
      ),
    ],
    data: (allRows) {
      final needle = _search.text.trim().toLowerCase();
      final rows = allRows
          .where((stay) => _stayFilters[_stayFilter]!.matches(stay))
          .where(
            (stay) =>
                needle.isEmpty ||
                (stay.roomNumber ?? '').toLowerCase().contains(needle) ||
                (stay.bookingNumber ?? '').toLowerCase().contains(needle) ||
                (stay.guestName ?? '').toLowerCase().contains(needle) ||
                (stay.categoryName ?? '').toLowerCase().contains(needle),
          )
          .toList();
      if (rows.isEmpty) {
        return const [
          SizedBox(height: 80),
          NeuNotice(
            icon: Icons.task_alt_rounded,
            message: 'Nothing waiting to be billed.',
          ),
        ];
      }
      // The State's own mounted, not the closure's context — this widget is
      // rebuilt by the list around it, and checking the wrong one is
      // checking whether a context that has already been replaced is still
      // good.
      Future<void> openStay(BillableStay stay) async {
        await ref.read(billingViewModelProvider.notifier).open(stay);
        if (!mounted) return;
        await Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const IssueBillScreen()));
        if (!mounted) return;
        await _load();
      }

      // The read-only stay record — the same answer to "what is this stay"
      // without having to start writing a bill to look.
      void viewStay(BillableStay stay) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (routeContext) => BookingDetailScreen(
              bookingId: stay.id,
              readOnly: true,
              // "Issue bill" closes the record and carries on to the bill.
              onIssueBill: () {
                Navigator.of(routeContext).pop();
                openStay(stay);
              },
            ),
          ),
        );
      }

      if (_view == 'table') {
        return [
          ReadyToBillTable(stays: rows, onBill: openStay, onView: viewStay),
        ];
      }

      if (AppTheme.isDesktop(context)) {
        return [
          AdaptiveGrid(
            minTileWidth: 380,
            children: [
              for (final stay in rows)
                _StayCard(
                  stay: stay,
                  onBill: () => openStay(stay),
                  onView: () => viewStay(stay),
                ),
            ],
          ),
        ];
      }

      final queueRows = [
        for (final stay in rows)
          BillingQueueRow(
            onTap: () => openStay(stay),
            onView: () => viewStay(stay),
            roomLabel: stay.roomNumber,
            title: stay.guestName ?? 'Guest',
            subtitle: [
              '${formatIsoDate(stay.checkInDate)} → ${formatCheckOut(stay.checkOutDate)} (${nightsLabel(stay.nights)})',
              if (stay.bookingNumber != null) stay.bookingNumber!,
              if (stay.categoryName != null) stay.categoryName!,
              'Stay ${formatPrice(stay.totalPrice)}',
              if ((stay.foodTotal ?? 0) > 0)
                'Food ${formatPrice(stay.foodTotal)}',
              if ((stay.advanceAmount ?? 0) > 0)
                'Adv ${formatPrice(stay.advanceAmount)}',
            ].join(' · '),
            amount: stay.balanceDue,
            amountLabel: 'To collect',
          ),
      ];
      return [
        for (final row in queueRows)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s4 + 2),
            child: BillingRowCard(
              onBill: row.onTap,
              roomLabel: row.roomLabel,
              title: row.title,
              subtitle: row.subtitle,
              amount: row.amount,
              amountLabel: row.amountLabel,
              onView: row.onView,
            ),
          ),
      ];
    },
  );

  // ── Issued ────────────────────────────────────────────────────────────────

  /// Every issued document this stream shows, narrowed by search and the date
  /// range but not yet by bill kind — the filter panel counts its kinds off
  /// this. Null when neither list loaded.
  List<BillDocument>? _billDocuments(BillingState state, bool restaurantOnly) {
    final invoices = state.invoices.valueOrNull;
    final receipts = state.advanceReceipts.valueOrNull;
    if (invoices == null && receipts == null) return null;
    final allRows = [
      for (final inv in invoices ?? const <Invoice>[])
        BillDocument.ofInvoice(inv),
      // Advance receipts are left out: the Bills tab lists final bills only,
      // so an advance isn't counted again on top of the bill that adjusts it.
    ];
    // Same split as the web's own streamOf(): a FOOD-kind bill is a
    // restaurant document and an event bill (or a receipt taken against one)
    // its own "event" stream — EventBillingScreen's issued list, not this
    // one — so both are kept out of room billing entirely rather than
    // shown and looking out of place among room/stay bills.
    final streamRows = restaurantOnly
        ? allRows.where((d) => d.kind == 'FOOD').toList()
        : allRows
              .where(
                (d) =>
                    d.kind != 'FOOD' && !d.isEventBill && !d.isLaundryInvoice,
              )
              .toList();
    final needle = _search.text.trim().toLowerCase();
    final searched = needle.isEmpty
        ? streamRows
        : streamRows
              .where(
                (d) =>
                    (d.invoiceNumber ?? '').toLowerCase().contains(needle) ||
                    (d.bookingNumber ?? '').toLowerCase().contains(needle) ||
                    (d.guestName ?? '').toLowerCase().contains(needle) ||
                    (d.roomNumber ?? '').toLowerCase().contains(needle) ||
                    (d.venueName ?? '').toLowerCase().contains(needle) ||
                    (d.tableLabel ?? '').toLowerCase().contains(needle),
              )
              .toList();
    return searched
        .where(
          (d) => matchesBillingDateRange(d.createdAt, _customFrom, _customTo),
        )
        .toList();
  }

  List<Widget> _issued(BillingState state, {required bool restaurantOnly}) {
    if (state.invoices.isLoading || state.advanceReceipts.isLoading) {
      return const [
        SizedBox(height: 120),
        Center(child: CircularProgressIndicator()),
      ];
    }
    // The list renders what it has, same as the web's own `invoices ||
    // receipts` — a receipts fetch that failed doesn't hide the invoices
    // that loaded fine, and the reverse.
    final invoices = state.invoices.valueOrNull;
    final receipts = state.advanceReceipts.valueOrNull;
    if (invoices == null && receipts == null) {
      return [
        NeuNotice(
          icon: Icons.cloud_off_rounded,
          message: 'Could not load the bills.',
          action: NeuButton(onPressed: _load, child: const Text('Try again')),
        ),
      ];
    }
    final rows = _billDocuments(
      state,
      restaurantOnly,
    )!.where((d) => _billKinds[_billFilter]!.matches(d)).toList();
    if (rows.isEmpty) {
      return const [
        SizedBox(height: 80),
        NeuNotice(
          icon: Icons.receipt_long_rounded,
          message: 'No bills issued yet.',
        ),
      ];
    }
    if (_view == 'table') return [BillingInvoiceTable(documents: rows)];
    return _cardList(context, [
      for (final doc in rows) BillingInvoiceCard(document: doc),
    ]);
  }
}

/// Queue cards: stacked on a phone, a multi-column grid on a wide window.
List<Widget> _cardList(BuildContext context, List<Widget> cards) {
  if (AppTheme.isDesktop(context)) {
    return [AdaptiveGrid(minTileWidth: 420, children: cards)];
  }
  return [
    for (final c in cards)
      Padding(
        padding: const EdgeInsets.only(bottom: AppTheme.s4 + 2),
        child: c,
      ),
  ];
}

// ── A queue row ──────────────────────────────────────────────────────────────

/// The shared shape behind every "to bill" row — room, food, and (from
/// event_billing_screen.dart) function: a colour spine across the top (the
/// same device the orders page's ticket cards use to make status legible
/// before the eye lands on any text), a compact title block, and the amount
/// due beside a dedicated "Bill" button. The card itself does nothing on
/// tap — only the button opens billing — so a cashier scanning a long queue
/// can't walk into a bill screen by brushing the wrong row.
class BillingRowCard extends StatelessWidget {
  final IconData? icon;
  final String? roomLabel;
  final String title;
  final String subtitle;
  final num? amount;
  final String? amountLabel;
  final VoidCallback onBill;

  /// A read-only look at the stay behind the row — offered on the room queue.
  final VoidCallback? onView;

  const BillingRowCard({
    super.key,
    this.icon,
    this.roomLabel,
    required this.title,
    required this.subtitle,
    required this.amount,
    this.amountLabel,
    required this.onBill,
    this.onView,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
        boxShadow: AppTheme.extruded,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s12,
              AppTheme.s8 + 2,
              AppTheme.s12,
              AppTheme.s8,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          AppTheme.accent.withValues(alpha: 0.85),
                          AppTheme.sidebarBrand.withValues(alpha: 0.85),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(icon, color: Colors.white, size: 15),
                  ),
                  const SizedBox(width: AppTheme.s8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              style: Theme.of(context).textTheme.titleSmall,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (roomLabel != null) ...[
                            const SizedBox(width: AppTheme.s8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.sidebarBrandWash,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Room $roomLabel',
                                style: const TextStyle(
                                  color: AppTheme.sidebarBrandInk,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Container(height: 1, color: AppTheme.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s12,
              AppTheme.s8,
              AppTheme.s8,
              AppTheme.s8,
            ),
            child: Row(
              children: [
                // Shrinks to fit rather than overflowing on a narrow phone —
                // the two pills on the right keep their size.
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (amountLabel != null) ...[
                          Text(
                            amountLabel!,
                            style: const TextStyle(
                              color: AppTheme.muted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: AppTheme.s4),
                        ],
                        Text(
                          formatPrice(amount),
                          style: const TextStyle(
                            color: AppTheme.heading,
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: AppTheme.s8),
                if (onView != null) ...[
                  _ViewPillButton(onPressed: onView!),
                  const SizedBox(width: AppTheme.s8),
                ],
                _BillPillButton(onPressed: onBill),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Which list ──────────────────────────────────────────────────────────────

class _Toggle extends StatelessWidget {
  final _BillingTab tab;

  /// False on "Restaurant billing" — the room queue never shows there, the
  /// same way the web's own stream="restaurant" page never renders it.
  final bool showRoom;
  final bool showFood;

  /// Other services is a per-property add-on, shown with room billing only
  /// — mirrors `billsServices` in Billing.jsx.
  final bool showServices;

  final int? toBillCount;
  final int? foodCount;
  final int? serviceCount;
  final ValueChanged<_BillingTab> onChanged;

  const _Toggle({
    required this.tab,
    this.showRoom = true,
    required this.showFood,
    this.showServices = false,
    required this.toBillCount,
    required this.foodCount,
    this.serviceCount,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return PillTabs(
      selected: tab.name,
      onSelect: (k) => onChanged(_BillingTab.values.byName(k)),
      tabs: [
        if (showRoom)
          PillTab(
            'toBill',
            'Ready to bill',
            Icons.king_bed_rounded,
            count: toBillCount,
          ),
        if (showServices)
          PillTab(
            'services',
            'Services to bill',
            Icons.room_service_rounded,
            count: serviceCount,
          ),
        if (showFood)
          PillTab(
            'food',
            'Food to bill',
            Icons.restaurant_rounded,
            count: foodCount,
          ),
        const PillTab('issued', 'Bills', Icons.receipt_long_rounded),
      ],
    );
  }
}

/// One row of the Services-to-bill queue after laundry garments have been
/// folded together — [display] is what's shown, [members] is every real
/// [ServiceUsage] it stands for, used when billing or adding to a room bill.
class _ServiceUsageGroup {
  final ServiceUsage display;
  final List<ServiceUsage> members;

  const _ServiceUsageGroup(this.display, this.members);
}

// ── A service waiting to be billed ─────────────────────────────────────────

/// One completed, unbilled service — laundry, pool, gaming ... — with a
/// checkbox rather than a "Bill" button: several of these are ticked
/// together before either action below fires. Mirrors the `<label>` row in
/// Billing.jsx's own Services to bill tab.
class _ServiceUsageRow extends StatelessWidget {
  final ServiceUsage usage;
  // Set, with the garment count, when [usage] is a laundry group head —
  // a per-garment "qty × price" doesn't mean anything once garments with
  // different prices are folded into one row, so an item count stands in.
  final int? itemCount;
  final VoidCallback onAddToRoom;
  final VoidCallback onBill;

  const _ServiceUsageRow({
    required this.usage,
    this.itemCount,
    required this.onAddToRoom,
    required this.onBill,
  });

  @override
  Widget build(BuildContext context) {
    final detail = [
      itemCount != null
          ? '$itemCount item${itemCount == 1 ? '' : 's'}'
          : '${usage.quantity}${usage.headcount > 1 ? ' × ${usage.headcount}' : ''} × ${formatPrice(usage.unitPrice)}',
      if (usage.roomNumber != null) 'Room ${usage.roomNumber}',
      if (usage.guestName != null && usage.guestName!.isNotEmpty)
        usage.guestName!,
      if (usage.onRoomBill) 'its stay bill was already issued',
    ].join(' · ');

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
        boxShadow: AppTheme.extruded,
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.s12,
          vertical: AppTheme.s8,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    usage.serviceName,
                    style: Theme.of(context).textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    style: Theme.of(context).textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    formatPrice(usage.lineTotal),
                    style: const TextStyle(
                      color: AppTheme.heading,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppTheme.s8),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                CompactActionButton(
                  label: 'Add to room bill',
                  color: const Color(0xFF7C3AED),
                  fillColor: const Color(0xFFF4EEFF),
                  onTap: onAddToRoom,
                ),
                const SizedBox(height: 6),
                CompactActionButton(
                  label: 'Bill',
                  color: AppTheme.accent,
                  primary: true,
                  onTap: onBill,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The sheet-style view of the Services queue — mirrors [BillingQueueTable],
/// with an actions column holding "Add to room bill" and "Bill", one row at
/// a time, same as the per-row buttons on Billing.jsx's own table.
class _ServiceQueueTable extends StatelessWidget {
  final List<_ServiceUsageGroup> groups;
  final ValueChanged<_ServiceUsageGroup> onAddToRoom;
  final ValueChanged<_ServiceUsageGroup> onBill;

  const _ServiceQueueTable({
    required this.groups,
    required this.onAddToRoom,
    required this.onBill,
  });

  static const _actionsWidth = 190.0;
  static const _columns = [
    _QueueTableColumn('service', 'Service', width: 160),
    _QueueTableColumn('detail', 'Detail', width: 220),
    _QueueTableColumn('amount', 'Amount', width: 100),
  ];

  @override
  Widget build(BuildContext context) {
    final width =
        _actionsWidth + _columns.fold<double>(0, (sum, c) => sum + c.width);

    return NeuCard(
      padding: EdgeInsets.zero,
      radius: AppTheme.rMedium,
      shadow: AppTheme.subtle,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        child: HScrollTable(
          rowsScrollbar: true,
          child: TableSheet(
            width: width,
            child: StickyHeaderTable(
              header: Container(
                decoration: const BoxDecoration(
                  color: AppTheme.sidebarBrandWash,
                  border: Border(
                    bottom: BorderSide(
                      color: AppTheme.sidebarBrandWashEdge,
                      width: 0.8,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    for (final c in _columns)
                      TableCol(
                        width: c.width,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppTheme.s8,
                            vertical: 10,
                          ),
                          child: Text(
                            c.label.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(width: _actionsWidth),
                  ],
                ),
              ),
              rows: [
                for (var i = 0; i < groups.length; i++)
                  _ServiceTableRow(
                    usage: groups[i].display,
                    itemCount: groups[i].display.laundryOrderId != null
                        ? groups[i].members.length
                        : null,
                    shaded: i.isOdd,
                    onAddToRoom: () => onAddToRoom(groups[i]),
                    onBill: () => onBill(groups[i]),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ServiceTableRow extends StatelessWidget {
  final ServiceUsage usage;
  final int? itemCount;
  final bool shaded;
  final VoidCallback onAddToRoom;
  final VoidCallback onBill;

  const _ServiceTableRow({
    required this.usage,
    this.itemCount,
    required this.shaded,
    required this.onAddToRoom,
    required this.onBill,
  });

  @override
  Widget build(BuildContext context) {
    final detail = [
      itemCount != null
          ? '$itemCount item${itemCount == 1 ? '' : 's'}'
          : '${usage.quantity}${usage.headcount > 1 ? ' × ${usage.headcount}' : ''} × ${formatPrice(usage.unitPrice)}',
      if (usage.roomNumber != null) 'Room ${usage.roomNumber}',
      if (usage.guestName != null && usage.guestName!.isNotEmpty)
        usage.guestName!,
      if (usage.onRoomBill) 'stay bill already issued',
    ].join(' · ');

    return Container(
      color: shaded ? AppTheme.bg : Colors.transparent,
      child: Row(
        children: [
          TableCol(
            width: _ServiceQueueTable._columns[0].width,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 10,
              ),
              child: Text(
                usage.serviceName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.heading,
                ),
              ),
            ),
          ),
          TableCol(
            width: _ServiceQueueTable._columns[1].width,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 10,
              ),
              child: Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppTheme.muted),
              ),
            ),
          ),
          TableCol(
            width: _ServiceQueueTable._columns[2].width,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 10,
              ),
              child: Text(
                formatPrice(usage.lineTotal),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.heading,
                ),
              ),
            ),
          ),
          SizedBox(
            width: _ServiceQueueTable._actionsWidth,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 6,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CompactActionButton(
                    label: 'Add to room',
                    color: const Color(0xFF7C3AED),
                    fillColor: const Color(0xFFF4EEFF),
                    onTap: onAddToRoom,
                  ),
                  const SizedBox(width: 6),
                  CompactActionButton(
                    label: 'Bill',
                    color: AppTheme.accent,
                    primary: true,
                    onTap: onBill,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The destination guest when the selected services don't already share one
/// stay — mirrors `servicePick` in Billing.jsx and [_AddToRoomDialog] in
/// orders_screen.dart.
class _AddServicesToRoomDialog extends ConsumerStatefulWidget {
  final List<int> usageIds;

  const _AddServicesToRoomDialog({required this.usageIds});

  @override
  ConsumerState<_AddServicesToRoomDialog> createState() =>
      _AddServicesToRoomDialogState();
}

class _AddServicesToRoomDialogState
    extends ConsumerState<_AddServicesToRoomDialog> {
  List<InHouseGuest>? _guests;
  int? _bookingId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    ref
        .read(billingUsecaseProvider)
        .inHouseGuests()
        .then((guests) {
          if (!mounted) return;
          setState(() => _guests = guests);
        })
        .catchError((_) {
          if (!mounted) return;
          setState(() {
            _guests = const [];
            _error = 'Could not load guests.';
          });
        });
  }

  Future<void> _confirm() async {
    if (_bookingId == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await ref
        .read(billingViewModelProvider.notifier)
        .addServicesToRoom(widget.usageIds, _bookingId!);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error =
            ref.read(billingViewModelProvider).error ??
            'Could not add to the room bill.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.bg,
      title: const Text(
        'Add the selected services to a guest\'s room bill',
        style: TextStyle(color: AppTheme.heading),
      ),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_error != null) ...[
              Text(_error!, style: const TextStyle(color: AppTheme.danger)),
              const SizedBox(height: AppTheme.s8),
            ],
            if (_guests == null)
              const Text(
                'Loading guests…',
                style: TextStyle(color: AppTheme.muted),
              )
            else if (_guests!.isEmpty)
              const Text(
                'Nobody is checked in right now.',
                style: TextStyle(color: AppTheme.muted),
              )
            else
              DropdownButtonFormField<int>(
                value: _bookingId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Guest'),
                items: [
                  for (final g in _guests!)
                    DropdownMenuItem(
                      value: g.bookingId,
                      child: Text(
                        'Room ${g.roomNumber ?? ''} · ${g.guestName ?? ''}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _busy ? null : (v) => setState(() => _bookingId = v),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy || _bookingId == null ? null : _confirm,
          child: Text(_busy ? 'Adding…' : 'Add to room bill'),
        ),
      ],
    );
  }
}

// ── An issued bill ──────────────────────────────────────────────────────────

class BillingInvoiceCard extends ConsumerWidget {
  final BillDocument document;

  const BillingInvoiceCard({super.key, required this.document});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (document.isReceipt) {
      return _AdvanceReceiptCard(receipt: document.receipt!);
    }
    final invoice = document.invoice!;

    return _InvoiceTile(invoice: invoice);
  }
}

// ── An issued bill, redesigned ──────────────────────────────────────────────
//
// Layout (one card, any width):
//   ┌─┬──────────────────────────────────────────────┐
//   │▌│ [Room tile]  Tax invoice 22          20 Nov  │  ← identity
//   │▌│              HRP2611031 · Aniket Mestry      │
//   │▌├──────────────────────────────────────────────┤
//   │▌│ TOTAL      ADVANCE      COLLECTED   [UPI ✓]  │  ← money strip
//   └─┴──────────────────────────────────────────────┘
// The left spine says status at a glance (green settled, amber balance taken,
// red void). Below 340px the money strip wraps to a 2-up grid so nothing
// truncates on a small phone.

class _InvoiceTile extends StatelessWidget {
  final Invoice invoice;

  const _InvoiceTile({required this.invoice});

  @override
  Widget build(BuildContext context) {
    final inv = invoice;
    final place = inv.isEventBill
        ? (inv.venueName ?? 'Function')
        : inv.roomNumber != null
        ? inv.roomNumber!
        : inv.tableLabel;
    final placeIsRoom = !inv.isEventBill && inv.roomNumber != null;
    final title =
        '${kDocumentLabels[inv.documentType] ?? 'Bill'} ${inv.invoiceNumber ?? ''}'
            .trim();
    final meta = [
      if (inv.bookingNumber != null) inv.bookingNumber!,
      if (inv.guestName != null) inv.guestName!,
    ].join(' · ');
    final method = inv.balancePaymentMethod;

    final figures = <Widget>[
      _TileFigure(label: 'Total', value: inv.totalAmount),
      if (inv.advancePaid > 0)
        _TileFigure(label: 'Advance', value: inv.advancePaid),
      _TileFigure(
        label: 'Collected',
        value: inv.balanceCollected,
        strong: true,
        color: inv.isVoid ? AppTheme.muted : AppTheme.accent,
        strike: inv.isVoid,
      ),
    ];

    return Semantics(
      button: true,
      label:
          '$title, ${inv.guestName ?? ''}, total ${formatPrice(inv.totalAmount)}',
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(AppTheme.rMedium),
          border: Border.all(color: AppTheme.border),
          boxShadow: AppTheme.extruded,
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            highlightColor: AppTheme.accent.withValues(alpha: 0.04),
            splashColor: AppTheme.accent.withValues(alpha: 0.08),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => InvoicePreviewScreen(invoice: inv),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, c) {
                final narrow = c.maxWidth < 340;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(AppTheme.s12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (place != null) ...[
                            _PlaceTile(
                              label: place,
                              isRoom: placeIsRoom,
                              dorm: inv.isDormitory,
                            ),
                            const SizedBox(width: AppTheme.s12),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppTheme.heading,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.1,
                                  ),
                                ),
                                if (meta.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    meta,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppTheme.text,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: AppTheme.s8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                formatIsoDate(inv.createdAt),
                                style: const TextStyle(
                                  color: AppTheme.muted,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (inv.isVoid) ...[
                                const SizedBox(height: 4),
                                const _TilePill('VOID', AppTheme.danger),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    Container(
                      color: AppTheme.sidebarBrandWash.withValues(alpha: 0.55),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTheme.s12,
                        vertical: AppTheme.s8 + 2,
                      ),
                      child: narrow
                          ? Wrap(
                              spacing: AppTheme.s16,
                              runSpacing: AppTheme.s8,
                              children: figures,
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                for (final f in figures.take(
                                  figures.length - 1,
                                )) ...[f, const SizedBox(width: 20)],
                                const Spacer(),
                                if (method != null &&
                                    !inv.isVoid &&
                                    inv.tenders.length < 2) ...[
                                  _TilePill(method, AppTheme.muted),
                                  const SizedBox(width: AppTheme.s8),
                                ],
                                figures.last,
                              ],
                            ),
                    ),
                    // A split tender lists every method; a void states why.
                    if (inv.tenders.length > 1 ||
                        (inv.isVoid && inv.voidReason != null))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppTheme.s12,
                          AppTheme.s8,
                          AppTheme.s12,
                          AppTheme.s8,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (inv.tenders.length > 1)
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final t in inv.tenders)
                                    _TilePill(
                                      '${t.method} ${formatPrice(t.amount)}'
                                      '${t.reference != null ? ' · ${t.reference}' : ''}',
                                      AppTheme.muted,
                                    ),
                                ],
                              ),
                            if (inv.isVoid && inv.voidReason != null)
                              Text(
                                'Voided: ${inv.voidReason}',
                                style: const TextStyle(
                                  color: AppTheme.danger,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The square "Room 101" badge — the thing a cashier scans for first.
class _PlaceTile extends StatelessWidget {
  final String label;
  final bool isRoom;
  final bool dorm;

  const _PlaceTile({
    required this.label,
    required this.isRoom,
    required this.dorm,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 52, maxWidth: 84),
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: AppTheme.sidebarBrandWash,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.sidebarBrandWashEdge),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            isRoom ? (dorm ? 'DORM' : 'ROOM') : 'FOR',
            style: const TextStyle(
              color: AppTheme.accent,
              fontSize: 8.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppTheme.sidebarBrandInk,
              fontSize: 16,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _TilePill extends StatelessWidget {
  final String text;
  final Color color;

  const _TilePill(this.text, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _TileFigure extends StatelessWidget {
  final String label;
  final num? value;
  final bool strong;
  final bool strike;
  final Color? color;

  const _TileFigure({
    required this.label,
    required this.value,
    this.strong = false,
    this.strike = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label.toUpperCase(),
          style: const TextStyle(
            color: AppTheme.muted,
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          formatPrice(value),
          style: TextStyle(
            color: color ?? AppTheme.heading,
            fontSize: strong ? 17 : 14,
            fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
            letterSpacing: -0.2,
            decoration: strike ? TextDecoration.lineThrough : null,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// The same card shape as [BillingInvoiceCard], read off an [AdvanceReceipt]
/// instead of an [Invoice] — a receipt states what it took and what the stay
/// or function still owes, not a tax breakdown of its own.
class _AdvanceReceiptCard extends StatelessWidget {
  final AdvanceReceipt receipt;

  const _AdvanceReceiptCard({required this.receipt});

  @override
  Widget build(BuildContext context) {
    final tint = receipt.isVoid ? AppTheme.danger : AppTheme.vacant;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
        boxShadow: AppTheme.extruded,
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          highlightColor: AppTheme.accent.withValues(alpha: 0.04),
          splashColor: AppTheme.accent.withValues(alpha: 0.08),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => AdvanceReceiptScreen(receipt: receipt),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(height: 3, color: tint),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.s12,
                  AppTheme.s8 + 2,
                  AppTheme.s12,
                  AppTheme.s8,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${kDocumentLabels[receipt.documentType] ?? 'Receipt'} '
                            '${receipt.receiptNumber ?? ''}',
                            style: Theme.of(context).textTheme.titleSmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              if (receipt.guestName != null) ...[
                                Flexible(
                                  child: Text(
                                    receipt.guestName!,
                                    style: const TextStyle(
                                      color: AppTheme.text,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              if (receipt.isEventReceipt ||
                                  receipt.roomNumber != null) ...[
                                Flexible(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.sidebarBrandWash,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      receipt.isEventReceipt
                                          ? (receipt.venueName ??
                                                receipt.eventTitle ??
                                                'Function')
                                          : 'Room ${receipt.roomNumber}'
                                                '${receipt.isDormitory ? ' · Dorm' : ''}',
                                      style: const TextStyle(
                                        color: AppTheme.sidebarBrandInk,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Text(
                                formatIsoDate(receipt.createdAt),
                                style: const TextStyle(
                                  color: AppTheme.muted,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (receipt.isVoid)
                      Container(
                        margin: const EdgeInsets.only(left: AppTheme.s8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.danger.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Void',
                          style: TextStyle(
                            color: AppTheme.danger,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Container(height: 1, color: AppTheme.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.s12,
                  AppTheme.s8,
                  AppTheme.s12,
                  AppTheme.s8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Flexible(
                          child: _Figure(
                            label: 'Received',
                            value: receipt.amountReceived,
                          ),
                        ),
                        const Spacer(),
                        if (!receipt.isVoid && receipt.balanceDue > 0)
                          _Figure(
                            label: 'Still due',
                            value: receipt.balanceDue,
                            strong: true,
                            color: AppTheme.checkout,
                          )
                        else if (!receipt.isVoid)
                          const Text(
                            'Covers it in full',
                            style: TextStyle(
                              color: AppTheme.vacant,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                      ],
                    ),
                    if (receipt.isVoid && receipt.voidReason != null) ...[
                      const SizedBox(height: AppTheme.s4),
                      Text(
                        'Voided: ${receipt.voidReason}',
                        style: const TextStyle(
                          color: AppTheme.danger,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── A labelled figure ───────────────────────────────────────────────────────

class _Figure extends StatelessWidget {
  final String label;
  final num? value;
  final bool strong;
  final Color? color;

  const _Figure({
    required this.label,
    required this.value,
    this.strong = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppTheme.muted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 1),
        Text(
          formatPrice(value),
          style: strong
              ? TextStyle(
                  color: color ?? AppTheme.heading,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                  letterSpacing: -0.2,
                )
              : const TextStyle(
                  color: AppTheme.text,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

// ── Search + card/spreadsheet toggle ───────────────────────────────────────

/// The search box and cards/table toggle shared by every billing queue —
/// mirrors the same row in AssetsListPanel, reused here (and by
/// EventBillingScreen) so room, food and event billing all search and
/// switch views the same way.
class BillingSearchAndViewToggle extends StatefulWidget {
  final TextEditingController controller;
  final String view;
  final ValueChanged<String> onViewChanged;
  final VoidCallback onSearchChanged;
  final String hint;

  /// Optional filter icon beside the view toggle; null hides it. Tapping it
  /// folds [filterPanelBuilder]'s panel open under the icon (the builder is
  /// handed a callback that closes it again); [filterActive] lights the icon
  /// while a filter is narrowing the list.
  final bool filterActive;
  final Widget Function(VoidCallback close)? filterPanelBuilder;

  /// Clears every filter on the list; shows Reset in the filter sheet.
  final VoidCallback? onFilterReset;

  /// The filter panel has more than one group (see [showNeuFilterSheet]).
  final bool filterMulti;

  /// The From/To pair, for a list that has one: in the search row on a wide
  /// window, on its own row under it on a phone.
  final Widget? dates;

  const BillingSearchAndViewToggle({
    super.key,
    required this.controller,
    required this.view,
    required this.onViewChanged,
    required this.onSearchChanged,
    this.hint = 'Search guest, room, bill no.',
    this.filterActive = false,
    this.filterPanelBuilder,
    this.onFilterReset,
    this.filterMulti = false,
    this.dates,
  });

  @override
  State<BillingSearchAndViewToggle> createState() =>
      _BillingSearchAndViewToggleState();
}

class _BillingSearchAndViewToggleState
    extends State<BillingSearchAndViewToggle> {
  final _focus = FocusNode();

  Future<void> _openFilter() async {
    await showNeuFilterSheet(
      context,
      widget.filterPanelBuilder!,
      onReset: widget.onFilterReset,
      multi: widget.filterMulti,
    );
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _clearSearch() {
    widget.controller.clear();
    setState(() {});
    widget.onSearchChanged();
  }

  Widget _iconButton(IconData icon, {bool active = false}) => Container(
    width: 38,
    height: 38,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: active ? AppTheme.accent : AppTheme.card,
      shape: BoxShape.circle,
      border: Border.all(
        color: active ? AppTheme.accent : AppTheme.shadowDark,
        width: 1.3,
      ),
      boxShadow: AppTheme.subtle,
    ),
    child: Icon(icon, size: 17, color: active ? Colors.white : AppTheme.accent),
  );

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final field = Container(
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
            child: const Icon(
              Icons.search_rounded,
              size: 17,
              color: AppTheme.accent,
            ),
          ),
          const SizedBox(width: AppTheme.s8),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: _focus,
              onChanged: (_) {
                setState(() {});
                widget.onSearchChanged();
              },
              style: const TextStyle(color: AppTheme.heading, fontSize: 14),
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle: const TextStyle(color: AppTheme.muted, fontSize: 14),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          if (controller.text.isNotEmpty)
            GestureDetector(
              onTap: _clearSearch,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 26,
                height: 26,
                margin: const EdgeInsets.only(right: 2),
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: AppTheme.bg,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: AppTheme.muted,
                ),
              ),
            ),
        ],
      ),
    );

    final dates = widget.dates;
    return LayoutBuilder(
      builder: (context, box) {
        final inline = dates != null && box.maxWidth >= 700;
        final row = Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: field),
            const SizedBox(width: AppTheme.s8),
            if (inline) ...[
              SizedBox(width: 320, child: dates),
              const SizedBox(width: AppTheme.s8),
            ],
            if (widget.filterPanelBuilder != null) ...[
              GestureDetector(
                onTap: _openFilter,
                behavior: HitTestBehavior.opaque,
                child: _iconButton(
                  Icons.filter_alt_rounded,
                  active: widget.filterActive,
                ),
              ),
              const SizedBox(width: AppTheme.s8),
            ],
            _BillingViewToggleButton(
              view: widget.view,
              onSelect: widget.onViewChanged,
            ),
          ],
        );
        if (dates == null || inline) return row;
        return Column(
          children: [row, const SizedBox(height: AppTheme.s8), dates],
        );
      },
    );
  }
}

/// The range a Bills tab filter key stands for, as of right now — 'all'
/// means no bounds, everything else mirrors BILL_DATE_PRESETS in
/// Billing.jsx. Shared so the screen can compute it once and hand the same
/// pair to both the filter row's checkmarks and the list's own filtering.
(DateTime?, DateTime?) billingDatePresetRange(String key) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  return switch (key) {
    'today' => (today, today),
    'last7' => (today.subtract(const Duration(days: 6)), today),
    'month' => (DateTime(now.year, now.month, 1), today),
    'lastMonth' => (
      DateTime(now.year, now.month - 1, 1),
      DateTime(now.year, now.month, 0),
    ),
    'year' => (DateTime(now.year, 1, 1), today),
    _ => (null, null),
  };
}

/// Whether a document's own date falls inside [from, to] — both ends
/// inclusive, and no filter at all when both are null (the "All time" case,
/// and the starting state before anything is picked).
bool matchesBillingDateRange(String? createdAt, DateTime? from, DateTime? to) {
  if (from == null && to == null) return true;
  final created = DateTime.tryParse(createdAt ?? '');
  if (created == null) return false;
  final day = DateTime(created.year, created.month, created.day);
  if (from != null && day.isBefore(from)) return false;
  if (to != null && day.isAfter(to)) return false;
  return true;
}

/// The common date shortcuts (BILL_DATE_PRESETS in Billing.jsx) — offered in
/// the Bills filter panel instead of hunting for two dates by hand.
const kBillDatePresets = [
  ('all', 'All time'),
  ('today', 'Today'),
  ('last7', 'Last 7 days'),
  ('month', 'This month'),
  ('lastMonth', 'Last month'),
  ('year', 'This year'),
];

const kBillDatePresetIcons = {
  'all': Icons.all_inclusive_rounded,
  'today': Icons.today_rounded,
  'last7': Icons.date_range_rounded,
  'month': Icons.calendar_view_month_rounded,
  'lastMonth': Icons.calendar_month_rounded,
  'year': Icons.event_rounded,
};

/// The Bills tab's own date range — a From/To pair always visible, same as
/// the web's own always-on date inputs. The shortcuts live in the filter
/// panel beside the search bar, so there is only the one filter icon.
class BillingDateFilterRow extends StatelessWidget {
  final DateTime? from;
  final DateTime? to;
  final ValueChanged<DateTime?> onFromChanged;
  final ValueChanged<DateTime?> onToChanged;

  const BillingDateFilterRow({
    super.key,
    required this.from,
    required this.to,
    required this.onFromChanged,
    required this.onToChanged,
  });

  Future<void> _pick(
    BuildContext context,
    DateTime? initial,
    ValueChanged<DateTime?> onChanged,
  ) async {
    final now = DateTime.now();
    final picked = await showAppDatePicker(
      context: context,
      initialDate: initial ?? now,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: _DateField(
            label: 'From',
            value: from,
            onTap: () => _pick(context, from, onFromChanged),
          ),
        ),
        const SizedBox(width: AppTheme.s8),
        Expanded(
          child: _DateField(
            label: 'To',
            value: to,
            onTap: () => _pick(context, to, onToChanged),
          ),
        ),
      ],
    );
  }
}

class _DateField extends StatelessWidget {
  final String label;
  final DateTime? value;
  final VoidCallback onTap;

  const _DateField({
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final v = value;
    final filled = v != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppTheme.searchRadius(context),
        highlightColor: AppTheme.accent.withValues(alpha: 0.05),
        splashColor: AppTheme.accent.withValues(alpha: 0.08),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s4),
          decoration: BoxDecoration(
            color: AppTheme.card,
            borderRadius: AppTheme.searchRadius(context),
            border: Border.all(
              color: filled
                  ? AppTheme.accent.withValues(alpha: 0.4)
                  : AppTheme.shadowDark,
              width: 1.3,
            ),
            boxShadow: AppTheme.subtle,
          ),
          child: Row(
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppTheme.accent.withValues(
                    alpha: filled ? 0.14 : 0.08,
                  ),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.calendar_today_rounded,
                  size: 13,
                  color: AppTheme.accent,
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              Expanded(
                child: Text(
                  v != null ? formatIsoDate(v.toIso8601String()) : label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: filled ? AppTheme.heading : AppTheme.muted,
                    fontSize: 12,
                    fontWeight: filled ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: AppTheme.s4),
            ],
          ),
        ),
      ),
    );
  }
}

/// One Ready-to-bill filter chip: its label and which stays it keeps.
class _StayFilter {
  final String label;
  final bool Function(BillableStay) matches;
  const _StayFilter(this.label, this.matches);
}

final _stayFilters = <String, _StayFilter>{
  'all': _StayFilter('All', (_) => true),
  'food': _StayFilter('Has food', (s) => (s.foodTotal ?? 0) > 0),
  'advance': _StayFilter('Advance paid', (s) => (s.advanceAmount ?? 0) > 0),
  'late': _StayFilter('Late checkout', (s) => (s.lateCheckoutCharge ?? 0) > 0),
};

const _stayFilterIcons = <String, IconData>{
  'all': Icons.apps_rounded,
  'food': Icons.restaurant_rounded,
  'advance': Icons.payments_rounded,
  'late': Icons.schedule_rounded,
};

/// One Bills filter: its label and which documents it keeps — the web's
/// BILL_FILTERS (Billing.jsx): an advance receipt, versus everything else.
class _BillKind {
  final String label;
  final IconData icon;
  final bool Function(BillDocument) matches;
  const _BillKind(this.label, this.icon, this.matches);
}

final _billKinds = <String, _BillKind>{
  'all': _BillKind('All', Icons.apps_rounded, (_) => true),
  'advance': _BillKind(
    'Advance receipts',
    Icons.payments_rounded,
    (d) => d.kind == 'ADVANCE',
  ),
  'final': _BillKind(
    'Final bills',
    Icons.receipt_long_rounded,
    (d) => d.kind != 'ADVANCE',
  ),
};

/// The Bills filter: what kind of document, and the date shortcuts, in the
/// one panel behind the one filter icon.
class _BillFilterPanel extends StatelessWidget {
  final String kind;
  final String dateKey;
  final List<BillDocument> docs;
  final DateTime? from;
  final DateTime? to;
  final ValueChanged<String> onKind;
  final ValueChanged<String> onDate;

  const _BillFilterPanel({
    required this.kind,
    required this.dateKey,
    required this.docs,
    required this.from,
    required this.to,
    required this.onKind,
    required this.onDate,
  });

  @override
  Widget build(BuildContext context) {
    return NeuFilterPanel(
      title: 'FILTER BY TYPE',
      children: [
        for (final e in _billKinds.entries)
          NeuFilterRow(
            label: e.value.label,
            count: docs.where(e.value.matches).length,
            on: e.key == kind,
            icon: e.value.icon,
            onTap: () => onKind(e.key),
          ),
        const NeuFilterSection('DATE'),
        for (final (key, label) in kBillDatePresets)
          NeuFilterRow(
            label: label,
            // A hand-picked From/To range matches no preset, so none is lit.
            on: dateKey == key,
            icon: kBillDatePresetIcons[key]!,
            onTap: () => onDate(key),
          ),
      ],
    );
  }
}

/// One Services-to-bill filter: its label and which groups it keeps. A use
/// with a room number belongs to a staying guest, anything else is a walk-in
/// (same rule as the "Entry" line in the service usage panel).
class _ServiceFilter {
  final String label;
  final IconData icon;
  final bool Function(_ServiceUsageGroup) matches;
  const _ServiceFilter(this.label, this.icon, this.matches);
}

final _serviceFilters = <String, _ServiceFilter>{
  'all': _ServiceFilter('All', Icons.apps_rounded, (_) => true),
  'room': _ServiceFilter(
    'Room guests',
    Icons.king_bed_rounded,
    (g) => g.display.roomNumber != null,
  ),
  'walkin': _ServiceFilter(
    'Walk-in',
    Icons.directions_walk_rounded,
    (g) => g.display.roomNumber == null,
  ),
};

class _ServiceFilterPanel extends StatelessWidget {
  final String value;
  final List<_ServiceUsageGroup> groups;
  final ValueChanged<String> onChanged;

  const _ServiceFilterPanel({
    required this.value,
    required this.groups,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return NeuFilterPanel(
      title: 'FILTER BY ENTRY',
      children: [
        for (final e in _serviceFilters.entries)
          NeuFilterRow(
            label: e.value.label,
            count: groups.where(e.value.matches).length,
            on: e.key == value,
            icon: e.value.icon,
            onTap: () => onChanged(e.key),
          ),
      ],
    );
  }
}

/// The Ready-to-bill filter, in the app's shared filter-panel look: one row
/// per cut with the number of stays it would show.
class _StayFilterPanel extends StatelessWidget {
  final String value;
  final List<BillableStay> stays;
  final ValueChanged<String> onChanged;

  const _StayFilterPanel({
    required this.value,
    required this.stays,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return NeuFilterPanel(
      title: 'FILTER BY STAY',
      children: [
        for (final e in _stayFilters.entries)
          NeuFilterRow(
            label: e.value.label,
            count: stays.where(e.value.matches).length,
            on: e.key == value,
            icon: _stayFilterIcons[e.key]!,
            onTap: () => onChanged(e.key),
          ),
      ],
    );
  }
}

class _BillingViewToggleButton extends StatelessWidget {
  final String view;
  final ValueChanged<String> onSelect;

  const _BillingViewToggleButton({required this.view, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    Widget seg(String v, IconData icon) {
      final isSelected = v == view;
      return GestureDetector(
        onTap: () => onSelect(v),
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? AppTheme.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTheme.rSmall - 2),
          ),
          child: Icon(
            icon,
            size: 17,
            color: isSelected ? Colors.white : AppTheme.muted,
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg('cards', Icons.view_agenda_rounded),
          seg('table', Icons.table_rows_rounded),
        ],
      ),
    );
  }
}

// ── Queue, as a spreadsheet ─────────────────────────────────────────────────

/// The same shape [BillingRowCard] takes, pulled out so a queue — room,
/// food, or (from EventBillingScreen) function — can be filtered once and
/// then rendered as either cards or a table from the one list.
class BillingQueueRow {
  final IconData? icon;
  final String? roomLabel;
  final String title;
  final String subtitle;
  final num? amount;
  final String? amountLabel;
  final VoidCallback onTap;
  final VoidCallback? onView;

  const BillingQueueRow({
    this.icon,
    this.roomLabel,
    required this.title,
    required this.subtitle,
    required this.amount,
    this.amountLabel,
    required this.onTap,
    this.onView,
  });
}

class _QueueTableColumn {
  final String key;
  final String label;
  final double width;
  final bool lowPriority;

  const _QueueTableColumn(
    this.key,
    this.label, {
    this.width = 120,
    this.lowPriority = false,
  });
}

const _kQueueTableColumns = [
  _QueueTableColumn('label', 'Room / Item', width: 100),
  _QueueTableColumn('title', 'Guest / Details', width: 170),
  _QueueTableColumn('subtitle', 'Info', width: 200, lowPriority: true),
  _QueueTableColumn('amount', 'Amount', width: 110),
];

/// Columns this window has room for; header, rows and the totals row share the
/// list so they stay aligned.
List<_QueueTableColumn> _visibleQueueCols(BuildContext context) {
  final all = AppTheme.showLowPriorityColumns(context);
  return [
    for (final c in _kQueueTableColumns)
      if (all || !c.lowPriority) c,
  ];
}

/// The sheet-style view of a billing queue — mirrors [_AssetTable] in
/// AssetsListPanel: a scrollable grid instead of one card per row, handy for
/// scanning every room/table due for a bill at once.
class BillingQueueTable extends StatelessWidget {
  final List<BillingQueueRow> rows;

  const BillingQueueTable({super.key, required this.rows});

  @override
  Widget build(BuildContext context) {
    final width = _visibleQueueCols(
      context,
    ).fold<double>(0, (sum, c) => sum + c.width);

    return NeuCard(
      padding: EdgeInsets.zero,
      radius: AppTheme.rMedium,
      shadow: AppTheme.subtle,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        child: HScrollTable(
          rowsScrollbar: true,
          child: TableSheet(
            width: width,
            child: StickyHeaderTable(
              header: Container(
                decoration: const BoxDecoration(
                  color: AppTheme.sidebarBrandWash,
                  border: Border(
                    bottom: BorderSide(
                      color: AppTheme.sidebarBrandWashEdge,
                      width: 0.8,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    for (final c in _visibleQueueCols(context))
                      TableCol(
                        width: c.width,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppTheme.s8,
                            vertical: 10,
                          ),
                          child: Text(
                            c.label.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              rows: [
                for (var i = 0; i < rows.length; i++)
                  _QueueTableRow(row: rows[i], shaded: i.isOdd),
                _QueueTableFooter(rows: rows),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "N waiting", and what they add up to — same closing summary
/// [_InvoiceTableFooter] gives the Bills table, so the queue reads as a
/// total due rather than a list to be added up by eye.
class _QueueTableFooter extends StatelessWidget {
  final List<BillingQueueRow> rows;

  const _QueueTableFooter({required this.rows});

  @override
  Widget build(BuildContext context) {
    final total = rows.fold<num>(0, (sum, r) => sum + (r.amount ?? 0));
    final labelWidth = _visibleQueueCols(context)
        .where((c) => c.key != 'amount')
        .fold<double>(0, (sum, c) => sum + c.width);
    final amountWidth = _visibleQueueCols(
      context,
    ).firstWhere((c) => c.key == 'amount').width;

    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(top: BorderSide(color: AppTheme.border, width: 0.8)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: labelWidth,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 10,
              ),
              child: Text(
                '${rows.length} waiting',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppTheme.muted, fontSize: 12),
              ),
            ),
          ),
          SizedBox(
            width: amountWidth,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 10,
              ),
              child: Text(
                formatPrice(total),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: AppTheme.heading,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QueueTableRow extends StatelessWidget {
  final BillingQueueRow row;
  final bool shaded;

  const _QueueTableRow({required this.row, required this.shaded});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: row.onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        decoration: BoxDecoration(
          color: shaded
              ? AppTheme.border.withValues(alpha: 0.25)
              : AppTheme.card,
          border: const Border(
            bottom: BorderSide(color: AppTheme.border, width: 0.8),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            for (final c in _visibleQueueCols(context))
              TableCol(
                width: c.width,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.s8,
                    vertical: 10,
                  ),
                  child: switch (c.key) {
                    'label' =>
                      row.roomLabel != null
                          ? Text(
                              'Room ${row.roomLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.accent,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (row.icon != null)
                                  Icon(
                                    row.icon,
                                    size: 15,
                                    color: AppTheme.accent,
                                  ),
                              ],
                            ),
                    'title' => Text(
                      row.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.heading,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    'subtitle' => Text(
                      row.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.text,
                        fontSize: 12,
                      ),
                    ),
                    'amount' => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (row.amountLabel != null)
                          Text(
                            row.amountLabel!,
                            style: const TextStyle(
                              color: AppTheme.muted,
                              fontSize: 10,
                            ),
                          ),
                        Text(
                          formatPrice(row.amount),
                          style: const TextStyle(
                            color: AppTheme.heading,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    _ => const SizedBox.shrink(),
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ── Ready to bill, as a spreadsheet ─────────────────────────────────────────

/// A stay's own columns — mirrors the web's `billing-sheet__ready` table in
/// Billing.jsx: Guest / Room / Stay / Room charge / Food / Subtotal /
/// Advance paid / To collect, with a tinted header and a totals footer — not
/// the generic four-column [BillingQueueTable] the Food-to-bill queue uses,
/// which has nothing like a stay's own dates or its separate food total.
class ReadyToBillTable extends StatelessWidget {
  final List<BillableStay> stays;
  final ValueChanged<BillableStay> onBill;
  final ValueChanged<BillableStay>? onView;

  const ReadyToBillTable({
    super.key,
    required this.stays,
    required this.onBill,
    this.onView,
  });

  static const List<(String label, double width, bool numeric)> _columns = [
    ('Guest', 190, false),
    ('Room', 110, false),
    ('Stay', 230, false),
    ('Room charge', 100, true),
    ('Food', 90, true),
    ('Subtotal', 100, true),
    ('Advance paid', 110, true),
    ('To collect', 110, true),
  ];

  static const double _actionWidth = 192;

  @override
  Widget build(BuildContext context) {
    final width =
        _columns.fold<double>(0, (sum, c) => sum + c.$2) + _actionWidth;

    return NeuCard(
      padding: EdgeInsets.zero,
      radius: AppTheme.rMedium,
      shadow: AppTheme.subtle,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        child: HScrollTable(
          rowsScrollbar: true,
          child: TableSheet(
            width: width,
            child: StickyHeaderTable(
              header: Container(
                decoration: const BoxDecoration(
                  color: AppTheme.sidebarBrandWash,
                  border: Border(
                    bottom: BorderSide(
                      color: AppTheme.sidebarBrandWashEdge,
                      width: 0.8,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    for (final c in _columns)
                      TableCol(
                        width: c.$2,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppTheme.s8,
                            vertical: 10,
                          ),
                          child: Text(
                            c.$1.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: c.$3 ? TextAlign.right : TextAlign.left,
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ),
                    TableCol(width: _actionWidth),
                  ],
                ),
              ),
              rows: [
                for (var i = 0; i < stays.length; i++)
                  _ReadyToBillRow(
                    stay: stays[i],
                    shaded: i.isOdd,
                    onBill: () => onBill(stays[i]),
                    onView: onView == null ? null : () => onView!(stays[i]),
                  ),
                _ReadyToBillFooter(stays: stays),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Desktop card for one stay ready to bill: who and where on top, the money as
/// a labelled strip, both actions on the bottom edge. Phones keep
/// [BillingRowCard].
class _StayCard extends StatelessWidget {
  final BillableStay stay;
  final VoidCallback onBill;
  final VoidCallback onView;

  const _StayCard({
    required this.stay,
    required this.onBill,
    required this.onView,
  });

  @override
  Widget build(BuildContext context) {
    Widget fig(String label, String value, {Color? color, bool bold = false}) =>
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.muted,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color ?? AppTheme.text,
                  fontSize: 13,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
        );

    final adv = (stay.advanceAmount ?? 0) > 0;
    final food = (stay.foodTotal ?? 0) > 0;
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
        boxShadow: AppTheme.subtle,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(AppTheme.s12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppTheme.sidebarBrandWash,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'ROOM',
                        style: TextStyle(
                          color: AppTheme.sidebarBrandInk,
                          fontSize: 8,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        stay.roomNumber ?? '—',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.sidebarBrandInk,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppTheme.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        stay.guestName ?? 'Guest',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if ((stay.bookingNumber ?? '').isNotEmpty)
                            stay.bookingNumber!,
                          if ((stay.categoryName ?? '').isNotEmpty)
                            stay.categoryName!,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(
                            Icons.event_outlined,
                            size: 13,
                            color: AppTheme.muted,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '${formatIsoDate(stay.checkInDate)} → ${formatCheckOut(stay.checkOutDate)} · ${nightsLabel(stay.nights)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.text,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Container(
            color: AppTheme.bg,
            padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.s12,
              vertical: AppTheme.s8 + 2,
            ),
            child: Row(
              children: [
                fig('Room', formatPrice(stay.totalPrice)),
                fig('Food', food ? formatPrice(stay.foodTotal) : '—'),
                fig(
                  'Advance',
                  adv ? '− ${formatPrice(stay.advanceAmount)}' : '—',
                ),
                fig(
                  'To collect',
                  formatPrice(stay.balanceDue),
                  color: const Color(0xFFB8741A),
                  bold: true,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppTheme.s8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _ViewPillButton(onPressed: onView),
                const SizedBox(width: AppTheme.s8),
                _BillPillButton(onPressed: onBill),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReadyToBillRow extends StatelessWidget {
  final BillableStay stay;
  final bool shaded;
  final VoidCallback onBill;
  final VoidCallback? onView;

  const _ReadyToBillRow({
    required this.stay,
    required this.shaded,
    required this.onBill,
    this.onView,
  });

  @override
  Widget build(BuildContext context) {
    final nights = stay.nights;
    return Container(
      decoration: BoxDecoration(
        color: shaded ? AppTheme.border.withValues(alpha: 0.25) : AppTheme.card,
        border: const Border(
          bottom: BorderSide(color: AppTheme.border, width: 0.8),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          TableCol(
            width: 190,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 10,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    stay.guestName ?? 'Guest',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.heading,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if ((stay.bookingNumber ?? '').isNotEmpty)
                    Text(
                      stay.bookingNumber!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                ],
              ),
            ),
          ),
          TableCol(
            width: 110,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 8,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.sidebarBrandWash,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      stay.roomNumber ?? '—',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.sidebarBrandInk,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if ((stay.categoryName ?? '').isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      stay.categoryName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.muted,
                        fontSize: 10,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          TableCol(
            width: 230,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 10,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${formatIsoDate(stay.checkInDate)} → ${formatCheckOut(stay.checkOutDate)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.text,
                      fontSize: 12,
                    ),
                  ),
                  Text(
                    nightsLabel(nights),
                    style: const TextStyle(color: AppTheme.muted, fontSize: 10),
                  ),
                ],
              ),
            ),
          ),
          _numCell(100, formatPrice(stay.totalPrice)),
          _numCell(
            90,
            (stay.foodTotal ?? 0) > 0 ? formatPrice(stay.foodTotal) : '—',
          ),
          _numCell(
            100,
            formatPrice(stay.subtotal),
            bold: true,
            color: AppTheme.heading,
          ),
          _numCell(
            110,
            (stay.advanceAmount ?? 0) > 0
                ? '− ${formatPrice(stay.advanceAmount)}'
                : '—',
            color: AppTheme.muted,
          ),
          _numCell(
            110,
            formatPrice(stay.balanceDue),
            bold: true,
            color: const Color(0xFFB8741A),
            fontSize: 14,
          ),
          TableCol(
            width: ReadyToBillTable._actionWidth,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onView != null) ...[
                    _ViewPillButton(onPressed: onView!),
                    const SizedBox(width: AppTheme.s4),
                  ],
                  _BillPillButton(onPressed: onBill),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _numCell(
    double width,
    String text, {
    bool bold = false,
    Color color = AppTheme.text,
    double fontSize = 12.5,
  }) {
    return TableCol(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.s8,
          vertical: 10,
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.right,
          style: TextStyle(
            color: color,
            fontSize: fontSize,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// The small solid-gradient "Bill" pill each row ends on — same accent
/// gradient the tab strips above now use, so the one actionable thing in
/// this sheet reads as unmistakably a button rather than another data cell.
/// The quiet counterpart of [_BillPillButton] — an outlined "View" that opens
/// the stay record without starting a bill.
class _ViewPillButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _ViewPillButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFFF4EEFF),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: const Color(0xFFA78BFA)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.visibility_outlined,
                size: 13,
                color: const Color(0xFF7C3AED),
              ),
              const TableCol(width: 4),
              const Text(
                'View',
                style: TextStyle(
                  color: Color(0xFF7C3AED),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BillPillButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _BillPillButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppTheme.accent, AppTheme.sidebarBrand],
            ),
            borderRadius: BorderRadius.circular(999),
            boxShadow: [
              BoxShadow(
                color: AppTheme.accent.withValues(alpha: 0.3),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: const Text(
            'Bill',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

/// "N stays to bill", and the same four sums as the web's own `<tfoot>` —
/// room charge, food, subtotal, advance and the final total due.
class _ReadyToBillFooter extends StatelessWidget {
  final List<BillableStay> stays;

  const _ReadyToBillFooter({required this.stays});

  @override
  Widget build(BuildContext context) {
    num sumOf(num Function(BillableStay) f) =>
        stays.fold<num>(0, (sum, s) => sum + f(s));
    final advanceTotal = sumOf((s) => s.advanceAmount ?? 0);

    Widget cell(
      double width,
      String text, {
      bool strong = false,
      Color color = AppTheme.heading,
    }) => TableCol(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.s8,
          vertical: 10,
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.right,
          style: TextStyle(
            color: color,
            fontSize: strong ? 13 : 12,
            fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
      ),
    );

    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(top: BorderSide(color: AppTheme.border, width: 0.8)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            // Guest + Room + Stay, read from the table so they can't drift.
            width: ReadyToBillTable._columns
                .take(3)
                .fold<double>(0, (sum, c) => sum + c.$2),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 10,
              ),
              child: Text(
                '${stays.length} stay${stays.length == 1 ? '' : 's'} to bill',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.heading,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          cell(100, formatPrice(sumOf((s) => s.totalPrice ?? 0))),
          cell(90, formatPrice(sumOf((s) => s.foodTotal ?? 0))),
          cell(100, formatPrice(sumOf((s) => s.subtotal)), strong: true),
          cell(110, advanceTotal > 0 ? '− ${formatPrice(advanceTotal)}' : '—'),
          cell(
            110,
            formatPrice(sumOf((s) => s.balanceDue)),
            strong: true,
            color: const Color(0xFFB8741A),
          ),
          TableCol(width: ReadyToBillTable._actionWidth),
        ],
      ),
    );
  }
}

// ── Bills, as a spreadsheet ──────────────────────────────────────────────────

class _InvoiceTableColumn {
  final String key;
  final String label;
  final double width;
  final bool lowPriority;

  const _InvoiceTableColumn(
    this.key,
    this.label, {
    this.width = 110,
    this.lowPriority = false,
  });
}

// Same eight columns, same order, as the web's own history-table in
// Billing.jsx — "Bill no. / Date / Billed for / Guest · Table / Room /
// Document / Status / Amount" — so the sheet view reads as one screen
// whether it's opened on the desk's laptop or a phone.
const _kInvoiceTableColumns = [
  _InvoiceTableColumn('no', 'Bill no.', width: 90),
  _InvoiceTableColumn('date', 'Date', width: 96),
  _InvoiceTableColumn('billedFor', 'Billed for', width: 150),
  _InvoiceTableColumn('guest', 'Guest / Table', width: 140),
  _InvoiceTableColumn('room', 'Room', width: 70, lowPriority: true),
  _InvoiceTableColumn('document', 'Document', width: 130, lowPriority: true),
  _InvoiceTableColumn('status', 'Status', width: 90),
  _InvoiceTableColumn('amount', 'Amount', width: 100),
];

/// Columns this window has room for; header, rows and the totals row share the
/// list so they stay aligned.
List<_InvoiceTableColumn> _visibleInvoiceCols(BuildContext context) {
  final all = AppTheme.showLowPriorityColumns(context);
  return [
    for (final c in _kInvoiceTableColumns)
      if (all || !c.lowPriority) c,
  ];
}

// What was sold — mirrors billSource()/SOURCE_LABEL in Billing.jsx: a room
// stay, a room that also carries food, a dining table, a function, or an
// advance taken against one of those.
String _billSource(BillDocument doc) {
  if (doc.kind == 'ADVANCE') return 'ADVANCE';
  if (doc.kind == 'EVENT') return 'EVENT';
  if (doc.kind == 'FOOD') {
    return (doc.tableLabel ?? '').startsWith('Room') ? 'ROOM' : 'TABLE';
  }
  return doc.foodSubtotal > 0 ? 'ROOM_FOOD' : 'ROOM';
}

const _kBillSourceLabel = {
  'ROOM': 'Room',
  'ROOM_FOOD': 'Room + food',
  'TABLE': 'Table',
  'EVENT': 'Function',
  'ADVANCE': 'Advance',
};

String _billSourceLabel(BillDocument doc) {
  final base = _kBillSourceLabel[_billSource(doc)] ?? '';
  return doc.isDormitory ? '$base · Dormitory' : base;
}

Color _billSourceColor(String source) => switch (source) {
  'ADVANCE' => AppTheme.vacant,
  'EVENT' => AppTheme.sidebarBrand,
  'TABLE' => AppTheme.checkout,
  _ => AppTheme.accent,
};

Color _documentTagColor(String? documentType) => switch (documentType) {
  'TAX_INVOICE' => AppTheme.vacant,
  'BILL_OF_SUPPLY' => AppTheme.heading,
  'CASH_RECEIPT' => AppTheme.checkedIn,
  'RECEIPT_VOUCHER' || 'ADVANCE_RECEIPT' => AppTheme.edit,
  _ => AppTheme.heading,
};

/// The sheet-style view of the issued bills — same grid shape as
/// [BillingQueueTable], one row per invoice or advance receipt.
class BillingInvoiceTable extends StatelessWidget {
  final List<BillDocument> documents;

  const BillingInvoiceTable({super.key, required this.documents});

  @override
  Widget build(BuildContext context) {
    final width = _visibleInvoiceCols(
      context,
    ).fold<double>(0, (sum, c) => sum + c.width);

    return NeuCard(
      padding: EdgeInsets.zero,
      radius: AppTheme.rMedium,
      shadow: AppTheme.subtle,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        child: HScrollTable(
          rowsScrollbar: true,
          child: TableSheet(
            width: width,
            child: StickyHeaderTable(
              header: Container(
                decoration: const BoxDecoration(
                  color: AppTheme.sidebarBrandWash,
                  border: Border(
                    bottom: BorderSide(
                      color: AppTheme.sidebarBrandWashEdge,
                      width: 0.8,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    for (final c in _visibleInvoiceCols(context))
                      TableCol(
                        width: c.width,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppTheme.s8,
                            vertical: 10,
                          ),
                          child: Text(
                            c.label.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: c.key == 'amount'
                                ? TextAlign.right
                                : TextAlign.left,
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              rows: [
                for (var i = 0; i < documents.length; i++)
                  _InvoiceTableRow(document: documents[i], shaded: i.isOdd),
                _InvoiceTableFooter(documents: documents),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "N documents (void bills not counted)", and the total they add up to —
/// mirrors the web's own `<tfoot>` row in Billing.jsx exactly, voids left out
/// of the sum the same way they're left out of the count.
class _InvoiceTableFooter extends StatelessWidget {
  final List<BillDocument> documents;

  const _InvoiceTableFooter({required this.documents});

  @override
  Widget build(BuildContext context) {
    final total = documents.fold<num>(
      0,
      (sum, d) => d.isVoid ? sum : sum + d.totalAmount,
    );
    final labelWidth = _visibleInvoiceCols(context)
        .where((c) => c.key != 'amount')
        .fold<double>(0, (sum, c) => sum + c.width);
    final amountWidth = _visibleInvoiceCols(
      context,
    ).firstWhere((c) => c.key == 'amount').width;

    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(top: BorderSide(color: AppTheme.border, width: 0.8)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: labelWidth,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 10,
              ),
              child: Text(
                '${documents.length} document${documents.length == 1 ? '' : 's'} '
                '(void bills not counted)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppTheme.muted, fontSize: 12),
              ),
            ),
          ),
          SizedBox(
            width: amountWidth,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s8,
                vertical: 10,
              ),
              child: Text(
                formatPrice(total),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: AppTheme.heading,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InvoiceTableRow extends StatelessWidget {
  final BillDocument document;
  final bool shaded;

  const _InvoiceTableRow({required this.document, required this.shaded});

  @override
  Widget build(BuildContext context) {
    final source = _billSource(document);
    // Guest / Table — a food bill names its table (or Counter), a function
    // bill its guest and venue together, everything else just the guest.
    final guestOrTable = document.kind == 'FOOD'
        ? (document.tableLabel ?? 'Counter')
        : document.kind == 'EVENT'
        ? [
            document.guestName,
            document.venueName ?? 'Function',
          ].whereType<String>().where((s) => s.isNotEmpty).join(' · ')
        : (document.guestName ?? '—');
    // Room — blank for a table or a function, same as the web's own column.
    final room = document.kind == 'FOOD' || document.kind == 'EVENT'
        ? '—'
        : (document.roomNumber ?? '—');

    Widget tag(String label, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: AppTheme.heading,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    return Material(
      color: shaded ? AppTheme.border.withValues(alpha: 0.25) : AppTheme.card,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => document.isReceipt
                ? AdvanceReceiptScreen(receipt: document.receipt!)
                : InvoicePreviewScreen(invoice: document.invoice!),
          ),
        ),
        highlightColor: AppTheme.accent.withValues(alpha: 0.05),
        splashColor: AppTheme.accent.withValues(alpha: 0.08),
        child: Container(
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: AppTheme.border, width: 0.8),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (final c in _visibleInvoiceCols(context))
                TableCol(
                  width: c.width,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.s8,
                      vertical: 10,
                    ),
                    child: switch (c.key) {
                      'no' => Text(
                        document.invoiceNumber ?? '—',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.heading,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      'date' => Text(
                        formatIsoDate(document.createdAt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.heading,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      'billedFor' => Align(
                        alignment: Alignment.centerLeft,
                        child: tag(
                          _billSourceLabel(document),
                          _billSourceColor(source),
                        ),
                      ),
                      'guest' => Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            guestOrTable,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppTheme.heading,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (document.bookingNumber != null)
                            Text(
                              document.bookingNumber!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.muted,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                      'room' => Text(
                        room,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.heading,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      'document' => Align(
                        alignment: Alignment.centerLeft,
                        child: tag(
                          kDocumentLabels[document.documentType] ?? 'Bill',
                          _documentTagColor(document.documentType),
                        ),
                      ),
                      // Only a receipt ever carries a balance still due — an
                      // issued invoice is itself the document that settles one.
                      'status' =>
                        document.isVoid
                            ? tag('Void', AppTheme.danger)
                            : document.isCancelledAdvance
                            ? Text(
                                'Cancelled — ${document.settlementLabel}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.danger,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              )
                            : (document.dueAfter > 0
                                  ? Text(
                                      '${formatPrice(document.dueAfter)} due',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: AppTheme.checkout,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    )
                                  : tag('Issued', AppTheme.vacant)),
                      'amount' => Text(
                        formatPrice(document.totalAmount),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          color: AppTheme.heading,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      _ => const SizedBox.shrink(),
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
