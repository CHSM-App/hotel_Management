import 'package:flutter/material.dart';

import '../../domain/models/me.dart';

/// The same sections the web dashboard puts in its sidebar, gated the same way.
///
/// Kept as one list mirroring frontend/src/lib/propertyProfile.js so the two
/// clients cannot drift about who may see what: a section appears only if the
/// login carries its permission AND the property has the capability it needs.
/// A restaurant hides the rooms sections even for an owner who can reach
/// everything.
class Feature {
  final String key;
  final String title;
  final IconData icon;

  /// The permission that unlocks this section, or the first of several when
  /// more than one role can reach it (any-of, same as web's `permission: [...]`).
  final String permission;

  /// Extra permissions that also unlock this section, beyond [permission].
  final List<String> altPermissions;

  /// The lodge flag this section needs, or null for the universal ones.
  final String? capability;

  /// Alternative to [capability] for a section any one of several lodge
  /// flags unlocks (mirrors propertyProfile.js's `capability: [...]` on
  /// 'report-sales' — a property that sells rooms, food or events earns the
  /// row, not just one that has all three). Empty means "use [capability]
  /// instead".
  final List<String> anyCapabilities;

  /// Clusters this section under a collapsible header in the sidebar —
  /// mirrors the web sidebar's own grouping (propertyProfile.js's `group`,
  /// SIDEBAR_GROUP_ORDER). Null for a section that lists on its own.
  final String? group;

  /// A page reached only from a link (a report's full register), never listed in the sidebar.
  final bool hidden;

  const Feature({
    required this.key,
    required this.title,
    required this.icon,
    required this.permission,
    this.altPermissions = const [],
    this.capability,
    this.anyCapabilities = const [],
    this.group,
    this.hidden = false,
  });

  bool availableTo(Me me) {
    if (!me.user.canAny([permission, ...altPermissions])) return false;
    if (anyCapabilities.isNotEmpty) {
      return anyCapabilities.any((c) => _hasCapability(me, c));
    }
    if (capability == null) return true;
    return _hasCapability(me, capability!);
  }

  static bool _hasCapability(Me me, String capability) => switch (capability) {
    'hasRooms' => me.lodge.hasRooms,
    'servesFood' => me.lodge.servesFood,
    'hasEvents' => me.lodge.hasEvents,
    'hasAssets' => me.lodge.hasAssets,
    'hasExpenses' => me.lodge.hasExpenses,
    'hasLaundry' => me.lodge.hasLaundry,
    'hasBar' => me.lodge.hasBar,
    'hasHousekeeping' => me.lodge.hasHousekeeping,
    'hasOtherServices' => me.lodge.hasOtherServices,
    'channelManager' => me.lodge.channelManager,
    _ => true,
  };
}

const kFeatures = <Feature>[
  // ── Rooms ────────────────────────────────────────────────────────────────
  // Same web sidebar group (propertyProfile.js's 'Rooms'): Room Chart, Room
  // billing, Guest Register and Rooms & rates sit together under one
  // collapsible header, same four rows and titles the web has.
  Feature(
    key: 'bookings',
    // Same title the web sidebar's own 'bookings' row carries
    // (propertyProfile.js) — not "& tape chart": the chart is the one thing
    // this app deliberately does not carry. Thirty columns of nights across
    // five categories is a wall-screen artefact — on a phone it is a grid
    // nobody can read or tap. The same job is done here by choosing dates
    // and being shown what is free, which is what the desk actually asks
    // the chart.
    title: 'Room Chart',
    icon: Icons.calendar_month_rounded,
    permission: 'bookings.manage',
    capability: 'hasRooms',
    group: 'Rooms',
  ),
  Feature(
    key: 'billing',
    title: 'Room billing',
    icon: Icons.receipt_long_rounded,
    permission: 'billing.manage',
    group: 'Rooms',
  ),
  // Same web module (Customers.jsx): the guest list a property builds up
  // across room stays and event bookings — search, opt-in filter and a
  // profile with stay history. Own group, same as the web sidebar
  // (propertyProfile.js's 'Customers') — a restaurant with no rooms or
  // events has no customer list to keep, so it's gated the same way the
  // web gates it: either capability earns the row.
  Feature(
    key: 'customers',
    title: 'Customers',
    icon: Icons.people_alt_rounded,
    permission: 'customers.manage',
    anyCapabilities: ['hasRooms', 'hasEvents'],
    group: 'Customers',
  ),
  // Same web module (CreditPage.jsx): bills left to pay later, ageing and payments received.
  Feature(
    key: 'credit',
    title: 'Credit accounts',
    icon: Icons.account_balance_wallet_rounded,
    permission: 'credit.manage',
    group: 'Customers',
  ),
  // The web's own Guest register ('guests') — every stay's booking details
  // in one searchable, filterable list, with the same summary tiles that
  // page opens on.
  // Same web module (Enquiries.jsx): what guests send from the public page,
  // to follow up and mark Converted. Sits in the Customers group like the web
  // sidebar (propertyProfile.js), earned by either rooms or events.
  Feature(
    key: 'enquiries',
    title: 'Enquiries',
    icon: Icons.mark_chat_unread_rounded,
    permission: 'enquiries.manage',
    anyCapabilities: ['hasRooms', 'hasEvents'],
    group: 'Customers',
  ),
  Feature(
    key: 'register',
    title: 'Guest Register',
    icon: Icons.fact_check_outlined,
    permission: 'bookings.manage',
    capability: 'hasRooms',
    group: 'Rooms',
  ),
  // One row for the restaurant and the bar (propertyProfile.js's 'food'):
  // orders, kitchen queue and billing for both. Either side earns it;
  // food_billing_screen.dart shows only what the property and login have.
  // Declared right after Guest Register to match propertyProfile.js's order,
  // so a KITCHEN login lands here and not on Restaurant Setup.
  Feature(
    key: 'food',
    title: 'Orders & Billing',
    icon: Icons.room_service_rounded,
    permission: 'orders.manage',
    altPermissions: ['orders.take', 'billing.manage', 'bar.take', 'bar.bill'],
    anyCapabilities: ['servesFood', 'hasBar'],
    group: 'Restaurant',
  ),
  // Same web sidebar group (propertyProfile.js's 'Events'): Event Chart,
  // Event billing, Event register and Event setup sit together under one
  // collapsible header, same four rows and titles the web has — Chart,
  // register and setup are the same EventsScreen underneath (Events.jsx's
  // own Diary/List/Setup switch), just landed on a different tab; billing
  // is its own screen (event_billing_screen.dart), the same way Restaurant
  // billing sits apart from the room queue.
  Feature(
    key: 'events',
    title: 'Event Chart',
    icon: Icons.celebration_rounded,
    permission: 'events.manage',
    capability: 'hasEvents',
    group: 'Events',
  ),
  Feature(
    key: 'eventBilling',
    title: 'Event billing',
    icon: Icons.receipt_long_rounded,
    permission: 'billing.manage',
    capability: 'hasEvents',
    group: 'Events',
  ),
  Feature(
    key: 'eventRegister',
    title: 'Event register',
    icon: Icons.people_alt_rounded,
    permission: 'events.manage',
    capability: 'hasEvents',
    group: 'Events',
  ),
  Feature(
    key: 'eventSetup',
    title: 'Event setup',
    icon: Icons.build_rounded,
    permission: 'events.manage',
    capability: 'hasEvents',
    group: 'Events',
  ),
  // ── Setup ────────────────────────────────────────────────────────────────
  // Rooms and Menu & QR codes are both setup screens touched far less often
  // than the four above once a property's rooms and menu exist, so both sit
  // under their own collapsible header (Rooms, Restaurant) in the sidebar
  // rather than as flat rows.
  Feature(
    key: 'rooms',
    title: 'Rooms & rates',
    icon: Icons.bed_rounded,
    permission: 'rooms.manage',
    capability: 'hasRooms',
    group: 'Rooms',
  ),
  // Same web module (HousekeepingPanel.jsx): the room cleaning board — which
  // rooms to clean, which are ready — plus the problems and found items
  // cleaners report while finishing a room. An add-on, separate from
  // Laundry (frontend/src/lib/propertyProfile.js). The Housekeeping role
  // holds only housekeeping.manage; reception and the owner reach it
  // through bookings.manage/rooms.manage, same as the web.
  Feature(
    key: 'housekeeping',
    title: 'Housekeeping',
    icon: Icons.cleaning_services_rounded,
    permission: 'housekeeping.manage',
    altPermissions: ['bookings.manage', 'rooms.manage'],
    capability: 'hasHousekeeping',
    // Its own group, not under Rooms (frontend/src/lib/propertyProfile.js):
    // it looks after event venues too, and a restaurant with a party hall
    // has no Rooms group to put it in.
    group: 'Housekeeping',
  ),
  // Same web module (LaundryPanel.jsx): hotel linen sent for washing and
  // received back, plus guests' own laundry taken in at the desk. Its own
  // add-on, separate from Housekeeping — a property can have either without
  // the other (frontend/src/lib/propertyProfile.js). The Laundry role holds
  // only laundry.manage; reception and the owner reach it through
  // bookings.manage/rooms.manage, same as the web.
  Feature(
    key: 'laundry',
    title: 'Laundry',
    icon: Icons.local_laundry_service_rounded,
    permission: 'laundry.manage',
    altPermissions: ['bookings.manage', 'rooms.manage'],
    capability: 'hasLaundry',
    // Its own add-on, separate from Housekeeping: a property can have either
    // without the other (frontend/src/lib/propertyProfile.js).
    group: 'Housekeeping',
  ),
  // Same web module (ServicesPanel.jsx): a private pool, a gaming area,
  // anything a lodge sells per use and bills like food. An add-on, separate
  // from Laundry/Housekeeping (frontend/src/lib/propertyProfile.js). The
  // catalogue is priced by whoever prices the rooms; running a use is front
  // desk work, so reception and the billing desk can do it too.
  Feature(
    key: 'otherServices',
    title: 'Other services',
    icon: Icons.spa_rounded,
    permission: 'rooms.manage',
    altPermissions: ['bookings.manage', 'billing.manage'],
    capability: 'hasOtherServices',
    group: 'Rooms',
  ),
  // Same web sidebar group (propertyProfile.js's 'Restaurant'): Menu & QR
  // codes and Food orders sit together under one collapsible "Restaurant"
  // header — tapping it expands in place to show both rows, rather than the
  // desk having to open one to reach the other.
  Feature(
    key: 'menu',
    title: 'Restaurant Setup',
    icon: Icons.restaurant_menu_rounded,
    permission: 'food.manage',
    capability: 'servesFood',
    group: 'Restaurant',
  ),
  Feature(
    key: 'barMenu',
    title: 'Bar Setup',
    icon: Icons.liquor_rounded,
    permission: 'bar.manage',
    capability: 'hasBar',
    group: 'Restaurant',
  ),
  // Same web sidebar group (propertyProfile.js's 'Setup', SIDEBAR_GROUP_ORDER):
  // staff logins and what each role can reach — its own screen
  // (staff_roles_screen.dart), same two tabs (Staff, Roles & access) the web
  // carries. Declared here, right after Menu & QR codes, to match
  // propertyProfile.js's own FEATURES order.
  Feature(
    key: 'staff',
    title: 'Staff & roles',
    icon: Icons.badge_rounded,
    permission: 'staff.manage',
    group: 'Setup',
  ),
  // Same web module (BillNumberingPanel.jsx): where the next bill and
  // advance receipt continue from (propertyProfile.js's 'billNumbering').
  Feature(
    key: 'billNumbering',
    title: 'Bill Numbering',
    icon: Icons.tag_rounded,
    permission: 'billing.manage',
    group: 'Setup',
  ),
  // Same web module (propertyProfile.js's 'whatsappSettings'); owner-only on
  // the server (PATCH /me/settings).
  Feature(
    key: 'whatsappSettings',
    title: 'WhatsApp Messages',
    icon: Icons.chat_bubble_rounded,
    permission: 'staff.manage',
    group: 'Setup',
  ),
  // Same web sidebar group (propertyProfile.js's 'Finance & Management'):
  // Asset inventory, Expenses, Other Income and Reports sit together under
  // one collapsible header rather than as four flat rows.
  //
  // Same web module (AssetsPanel.jsx): register, work orders and warranty/AMC
  // coverage for the property's physical assets. An add-on, same as Events:
  // off until switched on for the property (frontend/src/lib/propertyProfile.js).
  Feature(
    key: 'assets',
    title: 'Asset Inventory',
    icon: Icons.inventory_2_rounded,
    permission: 'assets.manage',
    capability: 'hasAssets',
    group: 'Finance & Management',
  ),
  // Same web module (ExpensesPanel.jsx): log spends, recurring schedules and
  // the monthly/by-category summary. An add-on, same as Assets: off until
  // switched on for the property (frontend/src/lib/propertyProfile.js).
  // Same web module (IncomePanel.jsx): log, recurring schedules and payers
  // for income outside room/food/function billing (interest, scrap sale,
  // rent received). Gated on the same hasExpenses flag as Expenses on the
  // web (frontend/src/lib/propertyProfile.js) — a property that logs
  // expenses almost certainly wants to log this kind of income too, and
  // there is no separate add-on toggle for it.
  Feature(
    key: 'income',
    title: 'Other Income',
    icon: Icons.savings_rounded,
    permission: 'income.manage',
    capability: 'hasExpenses',
    group: 'Finance & Management',
  ),
  // ── Accounts ───────────────────────────────────────────────────
  // One sidebar group for the books (day-wise ledgers) and the reports. The
  // ledgers reuse the Expenses permission and flag; Reports opens the full
  // ReportsScreen, whose tabs gate themselves.
  Feature(
    key: 'acc-home',
    title: 'Overview',
    icon: Icons.space_dashboard_rounded,
    permission: 'expenses.manage',
    capability: 'hasExpenses',
    group: 'Accounting Ledgers',
  ),
  Feature(
    key: 'acc-sales',
    title: 'Sales',
    icon: Icons.sell_rounded,
    permission: 'expenses.manage',
    capability: 'hasExpenses',
    group: 'Accounting Ledgers',
  ),
  // Online-platform bookings, their sales and what the platforms still owe.
  Feature(
    key: 'acc-online',
    title: 'Indirect Sales',
    icon: Icons.public_rounded,
    permission: 'expenses.manage',
    group: 'Accounting Ledgers',
  ),
  // Expenses lives under Accounts: the list (add, edit, delete), a day-wise
  // view of the same entries, recurring schedules, vendors and categories.
  Feature(
    key: 'expenses',
    title: 'Expenses',
    icon: Icons.receipt_long_rounded,
    permission: 'expenses.manage',
    capability: 'hasExpenses',
    group: 'Accounting Ledgers',
  ),
  Feature(
    key: 'acc-money',
    title: 'Income & Expense',
    icon: Icons.swap_vert_rounded,
    permission: 'expenses.manage',
    capability: 'hasExpenses',
    group: 'Accounting Ledgers',
  ),
  Feature(
    key: 'acc-payroll',
    title: 'Staff Salaries',
    icon: Icons.badge_rounded,
    permission: 'expenses.manage',
    capability: 'hasExpenses',
    group: 'Accounting Ledgers',
  ),
  Feature(
    key: 'acc-gst',
    title: 'Tax & GST',
    icon: Icons.receipt_rounded,
    permission: 'reports.view',
    group: 'Accounting Ledgers',
  ),
  Feature(
    key: 'acc-pnl',
    title: 'Profit & Loss',
    icon: Icons.trending_up_rounded,
    permission: 'profitLoss.view',
    capability: 'hasExpenses',
    group: 'Accounting Ledgers',
  ),
  // ── Reports & Analytics ──────────────────────────────────────────────────
  // Its own sidebar group (propertyProfile.js's 'Reports & Analytics'): four
  // rows, each opening reports_screen.dart scoped to one of REPORT_SECTIONS'
  // tab clusters. Tax & GST and Profit & Loss sit under Accounts.
  Feature(
    key: 'report-overview',
    title: 'Overview',
    icon: Icons.bar_chart_rounded,
    permission: 'reports.view',
    group: 'Reports & Analytics',
  ),
  // Room bookings, restaurant orders, events and bar: any one capability earns
  // the row; the tabs inside show only what the property actually has.
  Feature(
    key: 'report-sales',
    title: 'Sales reports',
    icon: Icons.bar_chart_rounded,
    permission: 'reports.view',
    altPermissions: ['bar.report'],
    anyCapabilities: ['hasRooms', 'servesFood', 'hasEvents', 'hasBar'],
    group: 'Reports & Analytics',
  ),
  // Bills, Expenses and Other Income.
  // The Restaurant report's full registers; opened from its links, not the sidebar.
  Feature(
    key: 'food-orders',
    title: 'View all orders',
    icon: Icons.receipt_long_rounded,
    permission: 'reports.view',
    capability: 'servesFood',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'food-items',
    title: 'View item wise sale',
    icon: Icons.restaurant_menu_rounded,
    permission: 'reports.view',
    capability: 'servesFood',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'bar-orders',
    title: 'View all orders',
    icon: Icons.receipt_long_rounded,
    permission: 'bar.report',
    altPermissions: ['bar.manage'],
    capability: 'hasBar',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'bar-items',
    title: 'View item wise sale',
    icon: Icons.local_bar_rounded,
    permission: 'bar.report',
    altPermissions: ['bar.manage'],
    capability: 'hasBar',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'bookings-orders',
    title: 'View all bookings',
    icon: Icons.receipt_long_rounded,
    permission: 'reports.view',
    capability: 'hasRooms',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'bookings-items',
    title: 'View room wise sale',
    icon: Icons.bar_chart_rounded,
    permission: 'reports.view',
    capability: 'hasRooms',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'events-orders',
    title: 'View all events',
    icon: Icons.receipt_long_rounded,
    permission: 'reports.view',
    capability: 'hasEvents',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'events-items',
    title: 'View event type wise sale',
    icon: Icons.bar_chart_rounded,
    permission: 'reports.view',
    capability: 'hasEvents',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'services-orders',
    title: 'View all uses',
    icon: Icons.receipt_long_rounded,
    permission: 'reports.view',
    capability: 'hasOtherServices',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'services-items',
    title: 'View service wise sale',
    icon: Icons.bar_chart_rounded,
    permission: 'reports.view',
    capability: 'hasOtherServices',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'laundry-orders',
    title: 'View all orders',
    icon: Icons.receipt_long_rounded,
    permission: 'reports.view',
    capability: 'hasLaundry',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'laundry-items',
    title: 'View item wise report',
    icon: Icons.bar_chart_rounded,
    permission: 'reports.view',
    capability: 'hasLaundry',
    group: 'Reports & Analytics',
    hidden: true,
  ),
  Feature(
    key: 'report-finance',
    title: 'Finance reports',
    icon: Icons.account_balance_wallet_rounded,
    permission: 'reports.view',
    group: 'Reports & Analytics',
  ),
  Feature(
    key: 'report-assets',
    title: 'Assets report',
    icon: Icons.build_rounded,
    permission: 'reports.view',
    capability: 'hasAssets',
    group: 'Reports & Analytics',
  ),
];
