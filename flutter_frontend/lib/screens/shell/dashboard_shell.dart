import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constant.dart';
import '../../core/offline/offline_controllers.dart';
import '../../core/offline/outbox_status.dart';
import '../../domain/models/me.dart';
import '../../core/push/push_service.dart';
import '../../presentation/providers/network_provider.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/neu.dart';
import '../assets/assets_screen.dart';
import '../bar/bar_setup_screen.dart';
import '../billing/billing_screen.dart';
import '../billing/event_billing_screen.dart';
import '../billing/numbering_screen.dart';
import '../bookings/bookings_screen.dart';
import '../bookings/booking_detail_screen.dart';
import '../bookings/register_screen.dart';
import '../credit/credit_screen.dart';
import '../customers/customers_screen.dart';
import '../events/events_screen.dart';
import '../accounts/accounts_home.dart';
import '../accounts/ledger_page.dart';
import '../accounts/online_sales_page.dart';
import '../accounts/payroll_screen.dart';
import '../expenses/expenses_screen.dart';
import '../enquiries/enquiries_screen.dart';
import '../food/food_billing_screen.dart';
import '../food/menu_setup_screen.dart';
import '../../presentation/providers/channel_provider.dart';
import '../housekeeping/housekeeping_screen.dart';
import '../income/income_screen.dart';
import '../laundry/laundry_screen.dart';
import '../placeholder_screen.dart';
import '../profile/profile_screen.dart';
import '../profile/whatsapp_settings_screen.dart';
import '../reports/bar_register_page.dart';
import '../reports/food_register_page.dart';
import '../reports/report_links.dart';
import '../reports/report_register_page.dart';
import '../reports/reports_screen.dart';
import '../rooms/rooms_rates_screen.dart';
import '../services/services_screen.dart';
import '../staff/staff_roles_screen.dart';
import '../theme.dart';
import 'offline_scope.dart';
import 'overstay_conflicts_dialog.dart';
import 'sync_center_screen.dart';
import 'feature.dart';
import 'sidebar.dart';
import 'sign_out_dialog.dart';
import 'staff_alerts_bell.dart';

/// The signed-in app: a top bar, a section, and the sidebar that chooses it —
/// the same rail the web dashboard uses, rather than a phone bottom bar.
///
/// A permanent rail on a screen wide enough to hold one; on a phone it slides
/// in from the top bar's hamburger instead, the same way the web's own rail
/// collapses below its breakpoint.
class DashboardShell extends ConsumerStatefulWidget {
  const DashboardShell({super.key});

  @override
  ConsumerState<DashboardShell> createState() => _DashboardShellState();
}

class _DashboardShellState extends ConsumerState<DashboardShell> {
  String? _section;

  /// The one open sidebar dropdown — see [Sidebar.openGroup].
  String? _openGroup;

  /// Icon-only rail — only meaningful for the permanent rail; the phone
  /// drawer never collapses.
  /// The desk's own choice (menu button / Ctrl+B); null means "follow the tier":
  /// icons only on a tablet or laptop, the full rail from a desktop up.
  bool? _railOverride;

  bool _railCollapsed(BuildContext context) =>
      _railOverride ?? AppTheme.tier(context).index < Tier.desktop.index;

  void _toggleRail() =>
      setState(() => _railOverride = !_railCollapsed(context));

  /// "Maximize view": sidebar and top bar hidden so the section fills the whole
  /// window. Desktop only; F11 / Ctrl+Shift+F toggle it, Esc leaves it.
  bool _focus = false;

  void _toggleFocus() => setState(() => _focus = !_focus);

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  /// Set on the first "back" press while already on the home section —
  /// a second press within [_exitWindow] actually exits the app.
  DateTime? _lastBackPressedAt;
  static const _exitWindow = Duration(seconds: 2);

  /// Lets a section (currently just Reports) put its own trailing buttons —
  /// the PDF/Excel download icons — directly in the top bar next to the
  /// section title, instead of opening a second header row underneath. The
  /// active section writes into this after its own build (see
  /// ReportsScreen's headerActions) and clears it again on dispose, so
  /// switching away from Reports doesn't leave its icons stuck in the bar.
  final ValueNotifier<Widget?> _headerActions = ValueNotifier(null);

  // The sidebar's Housekeeping badge polls the open-issue count the same way
  // the web rail's useOpenIssues does (30s) — started once the signed-in
  // login actually has Housekeeping to begin with, never before.
  Timer? _issueCountTimer;
  bool _issuePollingStarted = false;

  // Online bookings that need the desk: a count on Rooms & Rates, polled every
  // minute, only for a property that has online bookings switched on.
  Timer? _onlineTimer;
  bool _onlinePollingStarted = false;

  // The staff alerts bell's own polling — started once, the same way the
  // housekeeping badge's timer above is, right after `me` first loads.
  bool _staffAlertsStarted = false;

  void _openPushed() {
    final route = PushService.opened.value;
    if (route == null) return;
    PushService.opened.value = null;
    _select(route);
  }

  @override
  void dispose() {
    PushService.opened.removeListener(_openPushed);
    _headerActions.dispose();
    _issueCountTimer?.cancel();
    _onlineTimer?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    PushService.opened.addListener(_openPushed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openPushed());
    // Never synchronously in initState — the provider is not ready to be
    // written to during the first build.
    Future.microtask(() => ref.read(authViewModelProvider.notifier).loadMe());
  }

  void _startIssuePolling() {
    ref.read(housekeepingViewModelProvider.notifier).loadIssueSummary();
    _issueCountTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => ref.read(housekeepingViewModelProvider.notifier).loadIssueSummary(),
    );
  }

  /// Gated per category on the same permissions OwnerDashboard.jsx checks
  /// (lines 426-429/417): a role sees only the alert categories it can
  /// actually act on, not every one bundled behind a single gate.
  void _startStaffAlerts(Me me) {
    final permissions = me.user;
    ref.read(staffAlertsViewModelProvider.notifier).start(
      canCheckin: permissions.can('bookings.manage'),
      canCheckout: permissions.can('bookings.manage'),
      canWorkOrders: permissions.canAny(['assets.manage', 'reports.view']),
      canCoverage: permissions.canAny(['assets.manage', 'reports.view']),
      canPendingOrders: permissions.can('orders.manage'),
      canHousekeeping: _features(me).any((f) => f.key == 'housekeeping'),
      canReports: permissions.can('reports.view'),
      canEnquiries: permissions.can('enquiries.manage'),
    );
    if (permissions.can('bookings.manage')) _showOverstayConflicts();
  }

  /// Once per login (this shell lives for one session): guests overstaying
  /// into the next guest's booking. Same list the web shows on login.
  Future<void> _showOverstayConflicts() async {
    try {
      final conflicts = await ref.read(bookingUsecaseProvider).overstayConflicts();
      if (!mounted || conflicts.isEmpty) return;
      final open = await showOverstayConflicts(context, conflicts);
      if (open == true && mounted) _select('bookings');
    } catch (_) {
      // Offline or a blip: the room chart still shows the red ring.
    }
  }

  void _toggleGroup(String group, String? activeGroup) {
    final open = (_openGroup ?? activeGroup) == group;
    setState(() => _openGroup = open ? '' : group);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(authViewModelProvider);
    final me = state.me;
    final compact = AppTheme.isPhone(context);
    final issueCount = ref.watch(
      housekeepingViewModelProvider.select((s) => s.issueSummary.count),
    );

    if (!_issuePollingStarted &&
        me != null &&
        _features(me).any((f) => f.key == 'housekeeping')) {
      _issuePollingStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _startIssuePolling());
    }

    if (!_onlinePollingStarted && me != null && me.lodge.channelManager && _features(me).any((f) => f.key == 'rooms')) {
      _onlinePollingStarted = true;
      _onlineTimer = Timer.periodic(
        const Duration(seconds: 60),
        (_) => ref.invalidate(channelAttentionCountProvider),
      );
    }

    if (!_staffAlertsStarted && me != null) {
      _staffAlertsStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _startStaffAlerts(me));
    }

    final staffAlerts = ref.watch(staffAlertsViewModelProvider.select((s) => s.alerts));
    ref.listen(staffAlertsViewModelProvider.select((s) => s.toast), (previous, toast) {
      if (toast == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(toast.message),
          backgroundColor: toast.urgent ? AppTheme.danger : AppTheme.heading,
        ),
      );
      ref.read(staffAlertsViewModelProvider.notifier).clearToast();
    });

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: AppTheme.navbar,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          _handleBack(me);
        },
        child: Scaffold(
          key: _scaffoldKey,
          drawer: (me != null && compact) ? _drawer(me, issueCount) : null,
          body: CallbackShortcuts(
           bindings: {
            const SingleActivator(LogicalKeyboardKey.f11): () {
              if (!compact) _toggleFocus();
            },
            const SingleActivator(LogicalKeyboardKey.keyF, control: true, shift: true): () {
              if (!compact) _toggleFocus();
            },
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (_focus) setState(() => _focus = false);
            },
            const SingleActivator(LogicalKeyboardKey.keyB, control: true): () {
              if (!compact && !_focus) _toggleRail();
            },
           },
           child: Focus(
            autofocus: true,
            child: Stack(
            children: [
          Column(
            children: [
              _Collapse(
                open: !_focus,
                axis: Axis.vertical,
                child: _TopBar(
                title: me == null ? null : _activeTitle(_features(me)),
                // Phone: opens the drawer. Wider: shrinks or restores the rail.
                onMenuTap: me == null
                    ? null
                    : compact
                    ? () => _scaffoldKey.currentState?.openDrawer()
                    : _toggleRail,
                onToggleFocus: compact ? null : _toggleFocus,
                lodgeName: me?.lodge.name,
                userName: me?.user.name,
                userRole: me?.user.roleName,
                onProfileTap: me == null
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const ProfileScreen()),
                      ),
                actions: _headerActions,
                bell: (me != null && _canSeeStaffAlerts(me))
                    ? StaffAlertsBell(
                        alerts: staffAlerts,
                        // A tapped card: a booking's own page, or the section
                        // that handles it (when this login can see it).
                        onAction: (a) {
                          if (a.bookingId != null) {
                            Navigator.of(context).push(
                              MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: a.bookingId!)),
                            );
                          } else if (a.section != null && _features(me).any((f) => f.key == a.section)) {
                            _select(a.section!);
                          }
                        },
                      )
                    : null,
              ),
              ),
              Expanded(
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: Stack(
                    children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (me != null && !compact)
                        _Collapse(
                          open: !_focus,
                          axis: Axis.horizontal,
                          child: _rail(me, issueCount),
                        ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _ResponsiveBody(
                              // A closed rail hands the page the whole window.
                              fill: _railCollapsed(context),
                              child: _body(state.isLoading, state.error, me),
                            ),
                            // The web rail's edge: no line, a soft shadow
                            // cast onto the page. Drawn here because the page
                            // background would paint over the rail's own.
                            if (me != null && !compact && !_focus)
                              const Positioned(
                                left: 0,
                                top: 0,
                                bottom: 0,
                                width: 12,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [Color(0x1F16212E), Color(0x0816212E), Color(0x0016212E)],
                                        stops: [0, 0.45, 1],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                    ],
                  ),
                ),
              ),
              const ConnectionStrip(),
            ],
          ),
          if (_focus)
            Positioned(
              top: 8,
              right: 8,
              child: Tooltip(
                message: 'Exit maximize view (Esc)',
                child: Material(
                  color: AppTheme.navbar.withValues(alpha: 0.85),
                  shape: const CircleBorder(),
                  child: IconButton(
                    icon: const Icon(Icons.fullscreen_exit_rounded, color: Colors.white),
                    onPressed: _toggleFocus,
                  ),
                ),
              ),
            ),
            ],
          ),
          ),
          ),
        ),
      ),
    );
  }

  /// Back always lands on the home section first instead of exiting
  /// straight from whatever section the desk happened to be on — same
  /// pattern as WhatsApp/Instagram's bottom-tab back behavior. Only a
  /// second back press within [_exitWindow], while already on the home
  /// section, actually exits the app.
  void _handleBack(Me? me) {
    if (me != null) {
      final features = _features(me);
      if (features.isNotEmpty) {
        final homeKey = features.first.key;
        if (_activeKey(features) != homeKey) {
          _select(homeKey);
          return;
        }
      }
    }

    final now = DateTime.now();
    if (_lastBackPressedAt != null &&
        now.difference(_lastBackPressedAt!) < _exitWindow) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPressedAt = now;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Press back again to exit'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  List<Feature> _features(Me me) =>
      kFeatures.where((f) => f.availableTo(me)).toList();

  /// Mirrors canSeeStaffAlerts in OwnerDashboard.jsx:454-455 — the bell shows
  /// if any one of the categories it feeds would have something to say.
  bool _canSeeStaffAlerts(Me me) {
    final p = me.user;
    return p.can('bookings.manage') ||
        p.canAny(['assets.manage', 'reports.view']) ||
        p.can('orders.manage') ||
        p.can('enquiries.manage') ||
        p.can('reports.view') ||
        _features(me).any((f) => f.key == 'housekeeping');
  }

  /// `_section` stays null until the desk actually taps something — it is
  /// never written on load, only read. Everywhere that needs "the section
  /// actually showing" (the sidebar's own highlight, which group starts
  /// open, the body) has to fall back to the same first feature the body
  /// lands on, or the sidebar and the body would agree on different
  /// sections whenever nothing has been tapped yet.
  String _activeKey(List<Feature> features) {
    final section = _section;
    if (section != null && features.any((f) => f.key == section)) {
      return section;
    }
    return features.first.key;
  }

  /// The active section's title — what the top bar shows now that the
  /// lodge/role identity it used to carry lives in the sidebar instead.
  String _activeTitle(List<Feature> features) {
    final key = _activeKey(features);
    for (final f in features) {
      if (f.key == key) return f.title;
    }
    return '';
  }

  String? _activeGroup(List<Feature> features) {
    final key = _activeKey(features);
    for (final f in features) {
      if (f.key == key) return f.group;
    }
    return null;
  }

  void _select(String key) => setState(() {
    // Dates carried over from a report apply to the move they came with only.
    ref.read(reportRangeProvider.notifier).state = null;
    _section = key;
    // Follow the new section's own group again.
    _openGroup = null;
    // Every section change drops whatever icon is up there right away,
    // unconditionally — relying on the outgoing screen's own dispose() to
    // clear it instead left a stale icon showing on whatever opened next
    // (e.g. Services' PDF icon still up once Laundry's own Hotel Laundry
    // tab, which has none, had already loaded) whenever dispose() lost the
    // race within the same build. A section that wants one puts it back
    // itself, from its own build's addPostFrameCallback, once it is
    // actually on screen — so the gap is at most a single frame.
    _headerActions.value = null;
  });

  /// Same confirmation ProfileScreen's own sign-out carries. No popUntil
  /// needed here the way that screen needs one: DashboardShell is the root
  /// AuthGate swaps out on sign-out, not a route pushed on top of it, so
  /// clearing the session is enough for AuthGate to show LoginScreen next
  /// build.
  Future<void> _confirmSignOut(BuildContext context) async {
    final ok = await showSignOutDialog(context);
    if (ok == true) {
      await ref.read(authViewModelProvider.notifier).signOut();
    }
  }

  Widget _rail(Me me, int issueCount) {
    final features = _features(me);
    if (features.isEmpty) return const SizedBox.shrink();
    final collapsed = _railCollapsed(context);
    final railWidth = collapsed ? 64.0 : 240.0;
    // Framer-style: an ease-in-out curve on the width (only layout
    // property animated), while the content cross-fades between the two
    // layouts, each laid out at its own final width and merely revealed by the
    // clip — so labels never squash or overflow mid-animation.
    return AnimatedContainer(
      duration: AppMotion.of(context, const Duration(milliseconds: 320)),
      curve: Curves.easeInOutCubic,
      width: railWidth,
      clipBehavior: Clip.hardEdge,
      // Container refuses to clip without one.
      decoration: const BoxDecoration(),
      child: AnimatedSwitcher(
        duration: AppMotion.of(context, const Duration(milliseconds: 320)),
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.leave,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.centerLeft,
          children: [...previous, if (current != null) current],
        ),
        child: OverflowBox(
          key: ValueKey(collapsed),
          alignment: Alignment.centerLeft,
          minWidth: railWidth,
          maxWidth: railWidth,
          child: _railSidebar(me, issueCount, features),
        ),
      ),
    );
  }

  Widget _railSidebar(Me me, int issueCount, List<Feature> features, {bool? collapsed}) {
    return Sidebar(
        features: features,
        activeKey: _activeKey(features),
        onSelect: _select,
        openGroup: _openGroup,
        onToggleGroup: (g) => _toggleGroup(g, _activeGroup(features)),
        issueCount: issueCount,
        me: me,
        onProfileTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const ProfileScreen()),
        ),
        onLogoutTap: () => _confirmSignOut(context),
        collapsed: collapsed ?? _railCollapsed(context),
    );
  }

  Widget _drawer(Me me, int issueCount) {
    final features = _features(me);
    return Drawer(
      width: 280,
      child: SafeArea(
        child: Sidebar(
          features: features,
          activeKey: features.isEmpty ? null : _activeKey(features),
          onSelect: (key) {
            Navigator.of(context).pop();
            _select(key);
          },
          openGroup: _openGroup,
          onToggleGroup: (g) => _toggleGroup(g, _activeGroup(features)),
          issueCount: issueCount,
          me: me,
          onProfileTap: () {
            Navigator.of(context).pop();
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ProfileScreen()),
            );
          },
          onLogoutTap: () {
            Navigator.of(context).pop();
            _confirmSignOut(context);
          },
        ),
      ),
    );
  }

  Widget _body(bool loading, String? error, Me? me) {
    if (me == null) {
      if (loading) {
        return const Center(child: CircularProgressIndicator());
      }
      return NeuNotice(
        message: error ?? 'Could not load your lodge.',
        icon: Icons.cloud_off_rounded,
        // No rail on this page, so Sign out has to be offered here: a saved
        // login whose account the server no longer knows ("Account not
        // found") can never load, and would otherwise be a dead end.
        action: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NeuButton(
                primary: true,
                onPressed: () =>
                    ref.read(authViewModelProvider.notifier).loadMe(),
                child: const Text('Try again'),
              ),
              const SizedBox(height: AppTheme.s8),
              NeuButton(
                onPressed: () =>
                    ref.read(authViewModelProvider.notifier).signOut(),
                child: const Text('Sign out'),
              ),
            ],
          ),
        ),
      );
    }

    final features = _features(me);
    if (features.isEmpty) {
      return const NeuNotice(
        message: 'This login cannot reach any section yet.\n'
            'Ask the owner to grant it a role.',
        icon: Icons.lock_outline_rounded,
      );
    }

    final active = features.firstWhere(
      (f) => f.key == _activeKey(features),
      orElse: () => features.first,
    );

    Widget section() {
    switch (active.key) {
      case 'bookings':
        return const BookingsScreen();
      case 'register':
        return const RegisterScreen();
      case 'food':
        return const FoodBillingScreen();
      case 'barMenu':
        return const BarSetupScreen();
      case 'billing':
        return const BillingScreen();
      case 'customers':
        return const CustomersScreen();
      case 'credit':
        return const CreditScreen();
      case 'enquiries':
        return const EnquiriesScreen();
      case 'eventBilling':
        return const EventBillingScreen();
      case 'rooms':
        return const RoomsRatesScreen();
      case 'housekeeping':
        return const HousekeepingScreen();
      case 'laundry':
        return LaundryScreen(headerActions: _headerActions);
      case 'otherServices':
        return ServicesScreen(headerActions: _headerActions);
      case 'menu':
        return const MenuSetupScreen();
      // The three keyed separately (not just a different initialTab on the
      // same widget) so switching between them actually resets which of
      // EventsScreen's own tabs is showing — same-type widgets otherwise
      // keep their old State across a rebuild instead of re-reading
      // initialTab.
      case 'events':
        return const EventsScreen(key: ValueKey('events'), initialTab: 'diary');
      case 'eventRegister':
        return const EventsScreen(key: ValueKey('eventRegister'), initialTab: 'list');
      case 'eventSetup':
        return const EventsScreen(key: ValueKey('eventSetup'), initialTab: 'setup');
      case 'assets':
        return const AssetsScreen();
      case 'expenses':
        return const ExpensesScreen();
      case 'income':
        return const IncomeScreen();
      case 'acc-home':
        return const AccountsHome();
      case 'acc-sales':
        return const LedgerPage(key: ValueKey('acc-sales'), kind: 'sales', title: 'Sales', hint: 'What you sold', embedded: true);
      case 'acc-online':
        return const OnlineSalesPage();
      case 'acc-money':
        return const LedgerPage(key: ValueKey('acc-money'), kind: 'money', title: 'Income & Expense', hint: 'Every payment', embedded: true);
      case 'acc-payroll':
        return const PayrollScreen();
      case 'acc-gst':
        return ReportsScreen(key: const ValueKey('acc-gst'), only: 'gst', headerActions: _headerActions);
      case 'acc-pnl':
        return ReportsScreen(key: const ValueKey('acc-pnl'), only: 'profitLoss', headerActions: _headerActions);
      case 'report-overview':
        return ReportsScreen(key: const ValueKey('report-overview'), only: 'overview', headerActions: _headerActions, onOpenSection: _select);
      case 'bookings-orders':
        return ReportRegisterPage(key: const ValueKey('bookings-orders'), tab: 'bookings', kind: 'orders', onBack: () => _select('report-sales'));
      case 'bookings-items':
        return ReportRegisterPage(key: const ValueKey('bookings-items'), tab: 'bookings', kind: 'items', onBack: () => _select('report-sales'));
      case 'events-orders':
        return ReportRegisterPage(key: const ValueKey('events-orders'), tab: 'events', kind: 'orders', onBack: () => _select('report-sales'));
      case 'events-items':
        return ReportRegisterPage(key: const ValueKey('events-items'), tab: 'events', kind: 'items', onBack: () => _select('report-sales'));
      case 'services-orders':
        return ReportRegisterPage(key: const ValueKey('services-orders'), tab: 'services', kind: 'orders', onBack: () => _select('report-sales'));
      case 'services-items':
        return ReportRegisterPage(key: const ValueKey('services-items'), tab: 'services', kind: 'items', onBack: () => _select('report-sales'));
      case 'laundry-orders':
        return ReportRegisterPage(key: const ValueKey('laundry-orders'), tab: 'laundry', kind: 'orders', onBack: () => _select('report-sales'));
      case 'laundry-items':
        return ReportRegisterPage(key: const ValueKey('laundry-items'), tab: 'laundry', kind: 'items', onBack: () => _select('report-sales'));
      case 'bar-orders':
        return BarRegisterPage(key: const ValueKey('bar-orders'), kind: 'orders', onBack: () => _select('report-sales'));
      case 'bar-items':
        return BarRegisterPage(key: const ValueKey('bar-items'), kind: 'items', onBack: () => _select('report-sales'));
      case 'food-orders':
        return FoodRegisterPage(key: const ValueKey('food-orders'), kind: 'orders', onBack: () => _select('report-sales'));
      case 'food-items':
        return FoodRegisterPage(key: const ValueKey('food-items'), kind: 'items', onBack: () => _select('report-sales'));
      case 'report-sales':
        return ReportsScreen(key: const ValueKey('report-sales'), only: 'sales', headerActions: _headerActions, onOpenSection: _select);
      case 'report-finance':
        return ReportsScreen(key: const ValueKey('report-finance'), only: 'finance', headerActions: _headerActions, onOpenSection: _select);
      case 'report-assets':
        return ReportsScreen(key: const ValueKey('report-assets'), only: 'assets', headerActions: _headerActions, onOpenSection: _select);
      case 'staff':
        return const StaffRolesScreen();
      case 'billNumbering':
        return const NumberingScreen();
      case 'whatsappSettings':
        return const WhatsAppSettingsScreen();
      default:
        // Every other section is deliberately still a stub — see the file.
        return PlaceholderScreen(feature: active);
    }
    }
    return OfflineScope(sectionKey: active.key, child: section());
  }
}

/// Slides its child away (and unmounts it once gone) when [open] turns false,
/// and back in when it turns true. Used by the maximize view: leaving is a
/// touch quicker than arriving, and flipping the flag mid-animation simply
/// retargets it. Honors the system "reduce motion" setting.
class _Collapse extends StatelessWidget {
  final bool open;
  final Axis axis;
  final Widget child;

  const _Collapse({required this.open, required this.axis, required this.child});

  @override
  Widget build(BuildContext context) {
    final horizontal = axis == Axis.horizontal;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: open ? 1.0 : 0.0),
      duration: AppMotion.of(context, open ? AppMotion.medium : AppMotion.exit),
      curve: open ? AppMotion.enter : AppMotion.leave,
      builder: (context, t, child) {
        if (t == 0) return const SizedBox.shrink();
        return ClipRect(
          child: Align(
            alignment: horizontal ? Alignment.centerLeft : Alignment.topCenter,
            widthFactor: horizontal ? t : null,
            heightFactor: horizontal ? null : t,
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// Lets a section use the whole desktop window, and keeps a narrow tablet to
/// the phone column instead of stretching every list and form full-bleed.
class _ResponsiveBody extends StatelessWidget {
  final Widget child;

  /// Drops the content-width cap, so no empty margins at the sides.
  final bool fill;

  const _ResponsiveBody({required this.child, this.fill = false});

  @override
  Widget build(BuildContext context) {
    if (AppTheme.isPhone(context)) return child;
    final desktop = AppTheme.isDesktop(context);
    final body = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          // Mirrors the web's `.dash-main` (max 1360, 1600 on a wide window,
          // centred). A tablet gets the whole pane too: each screen sizes its
          // own columns by that width, so a 768 px tablet shows two card
          // columns rather than one stretched phone column.
          maxWidth: fill ? double.infinity : AppTheme.contentMaxWidth(context),
        ),
        // Pages carry their own 12-16px gutter; +16 lands near the web's 32.
        child: desktop
            ? Padding(padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16), child: child)
            : child,
      ),
    );
    // The web page background (`--paper`) behind the content on desktop.
    return desktop ? ColoredBox(color: AppTheme.paper, child: body) : body;
  }
}

// ── Connection strip ────────────────────────────────────────────────────────

/// A slim status strip along the bottom edge, the way billing software shows
/// it: always in the same place, never a card pushing the page down, and gone
/// entirely when there is nothing to say.
///
/// The app is offline-first (see the offline plan): reads come from the
/// on-device cache and writes are saved on the device until the server can be
/// reached. So the strip reports state rather than failure — and never says
/// "error". It is the last child of the shell column, so it sits under the
/// content and never covers it; it carries its own bottom inset because the
/// body's SafeArea above deliberately leaves the bottom alone.
class ConnectionStrip extends ConsumerWidget {
  const ConnectionStrip({super.key});

  static String get _serverAddress {
    final u = Uri.parse(baseUrl);
    return u.hasPort ? '${u.host}:${u.port}' : u.host;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Loading and error both read as "assume it works": a strip that flashes on
    // every cold start is a strip the desk stops seeing.
    final offline = ref.watch(networkStatusProvider).valueOrNull == false;
    final waiting = ref.watch(pendingOutboxCountProvider).valueOrNull ?? 0;
    final attention = ref.watch(attentionOutboxCountProvider).valueOrNull ?? 0;
    final syncing = ref.watch(syncBusyProvider);

    final String? text;
    final Color color;
    final IconData icon;
    if (offline) {
      text = waiting > 0
          ? 'No connection · $waiting saved, will sync when back'
          : 'No connection';
      color = AppTheme.danger;
      icon = Icons.wifi_off_rounded;
    } else if (attention > 0) {
      text = attention == 1
          ? '1 thing needs your attention'
          : '$attention things need your attention';
      color = const Color(0xFFEA580C);
      icon = Icons.error_outline_rounded;
    } else if (syncing) {
      text = 'Syncing…';
      color = const Color(0xFF2563EB);
      icon = Icons.sync_rounded;
    } else if (waiting > 0) {
      text = '$waiting waiting to sync';
      color = const Color(0xFFB45309);
      icon = Icons.sync_rounded;
    } else {
      text = null;
      color = AppTheme.danger;
      icon = Icons.wifi_off_rounded;
    }

    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      alignment: Alignment.bottomCenter,
      child: text == null
          ? const SizedBox(width: double.infinity, height: 0)
          : Semantics(
              liveRegion: true,
              child: Tooltip(
                message: offline ? 'Server: $_serverAddress' : '',
                child: InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SyncCenterScreen()),
                  ),
                  child: Container(
                  width: double.infinity,
                  color: color,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTheme.s12,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(icon, size: 14, color: Colors.white),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                height: 1.2,
                              ),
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
    );
  }
}

// ── Top bar ─────────────────────────────────────────────────────────────────

/// A plain, flat bar — just the section title and, on a phone, the button
/// that opens the drawer. The lodge's identity and the signed-in user no
/// longer live here: they sit in the sidebar's own header and footer
/// instead, the same split professional dashboards (Linear, Notion, Vercel)
/// make between "which workspace" (rail) and "which page" (top bar).
class _TopBar extends StatelessWidget {
  final String? title;

  /// Present only on a compact width, where the rail lives behind a drawer —
  /// null hides the button rather than leaving it disabled, since a screen
  /// wide enough for the permanent rail has nothing for it to open.
  final VoidCallback? onMenuTap;

  /// Trailing buttons the active section wants shown next to its title —
  /// currently only Reports, for its PDF/Excel download icons. Null (the
  /// common case) shows nothing extra.
  final ValueNotifier<Widget?>? actions;

  /// The staff alerts bell — null when the signed-in login holds none of the
  /// permissions any alert category needs (see [_canSeeStaffAlerts]).
  final Widget? bell;

  /// Desktop only: hides the sidebar and this bar so the section fills the
  /// window (see _DashboardShellState._focus). Null on a phone.
  final VoidCallback? onToggleFocus;

  /// The web top bar's identity cluster: the signed-in profile chip with the
  /// property name. Shown from a laptop up, where the rail may be icons only
  /// and no longer says whose property this is.
  final String? lodgeName;

  final String? userName;
  final String? userRole;
  final VoidCallback? onProfileTap;

  const _TopBar({
    this.title,
    this.onMenuTap,
    this.actions,
    this.bell,
    this.onToggleFocus,
    this.lodgeName,
    this.userName,
    this.userRole,
    this.onProfileTap,
  });

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;

    return Container(
      padding: EdgeInsets.fromLTRB(
        AppTheme.s8,
        topInset,
        AppTheme.s16,
        0,
      ),
      decoration: BoxDecoration(
        color: AppTheme.navbar,
        boxShadow: AppTheme.elevated,
      ),
      child: SizedBox(
        // Web topbar is 64px on desktop (--dash-topbar-h).
        height: AppTheme.isDesktop(context) ? 64 : 56,
        child: Row(
          children: [
            if (onMenuTap != null)
              IconButton(
                tooltip: AppTheme.isPhone(context) ? 'Sections' : 'Show or hide menu (Ctrl+B)',
                icon: const Icon(Icons.menu_rounded, color: Colors.white, size: 22),
                visualDensity: VisualDensity.compact,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.16),
                  shape: const CircleBorder(),
                ),
                onPressed: onMenuTap,
              )
            else
              const SizedBox(width: AppTheme.s8),
            const SizedBox(width: AppTheme.s8),
            Expanded(
              child: Text(
                title ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
            ),
            if (actions != null)
              ValueListenableBuilder<Widget?>(
                valueListenable: actions!,
                builder: (context, child, _) => child ?? const SizedBox.shrink(),
              ),
            if (onToggleFocus != null)
              IconButton(
                tooltip: 'Maximize view (F11)',
                icon: const Icon(Icons.fullscreen_rounded, color: Colors.white, size: 24),
                onPressed: onToggleFocus,
              ),
            if (bell != null) bell!,
            if (AppTheme.atLeast(context, Tier.laptop) && userName != null)
              _ProfileChip(
                lodgeName: lodgeName,
                userName: userName!,
                userRole: userRole,
                onTap: onProfileTap,
              ),
          ],
        ),
      ),
    );
  }
}

/// Property name and the signed-in user as one tappable chip at the right of
/// the top bar (the web's profile chip). Opens the profile.
class _ProfileChip extends StatelessWidget {
  final String? lodgeName;
  final String userName;
  final String? userRole;
  final VoidCallback? onTap;

  const _ProfileChip({
    required this.userName,
    this.lodgeName,
    this.userRole,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final initial = userName.trim().isEmpty ? '?' : userName.trim()[0].toUpperCase();
    final showText = AppTheme.atLeast(context, Tier.desktop);
    return Padding(
      padding: const EdgeInsets.only(left: AppTheme.s8),
      child: Tooltip(
        message: [if (lodgeName != null) lodgeName!, userName].join(' - '),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: EdgeInsets.fromLTRB(4, 4, showText ? 14 : 4, 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: AppTheme.cta,
                  child: Text(
                    initial,
                    style: const TextStyle(
                      color: AppTheme.ctaInk,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (showText) ...[
                  const SizedBox(width: AppTheme.s8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          userName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            height: 1.15,
                          ),
                        ),
                        Text(
                          userRole ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.75),
                            fontSize: 11,
                            height: 1.15,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
