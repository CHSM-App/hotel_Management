import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constant.dart';
import '../../domain/models/me.dart';
import '../../presentation/providers/channel_provider.dart';
import '../theme.dart';
import 'feature.dart';

/// The section list the web dashboard puts in its left rail — same tokens
/// (OwnerDashboard.css / index.css: --brand-wash, --brand-ink, --text-muted,
/// --radius-tile…), same grouping, same collapsible headers, so the rail
/// reads as one surface across both clients rather than a phone-flavoured
/// guess at it.
///
/// Used two ways from [DashboardShell]: as the permanent rail on a screen
/// wide enough to hold one (mirroring the web, where the rail never hides),
/// and inside a [Drawer] on a phone, opened from the top bar's hamburger —
/// there is no room to keep 240px of nav on screen at all times there.
class Sidebar extends StatelessWidget {
  final List<Feature> features;
  final String? activeKey;
  final ValueChanged<String> onSelect;

  /// Per-group open/closed overrides. A group not present here falls back to
  /// "open iff it holds the active section" — the same default the web
  /// sidebar's `groupOpen` uses.
  final Map<String, bool> groupToggle;
  final ValueChanged<String> onToggleGroup;

  /// Open housekeeping issue count — the same number the web rail's red
  /// `dash-sidebar__count` pill shows next to "Housekeeping". Zero hides it.
  final int issueCount;

  /// Who is signed in and what property this is — the property's name and
  /// the signed-in user's name/role both show in the header above the nav.
  /// Null while `/me` is still loading.
  final Me? me;

  /// Opens the profile/settings screen — the nav list's own standalone
  /// Settings row, sitting below every group rather than pinned in the
  /// footer, since Settings is still "go look at a screen" the same way a
  /// section is, just one every login has regardless of permission.
  final VoidCallback onProfileTap;

  /// Signs out — the rail's own pinned footer, the one action here that
  /// isn't a screen to visit.
  final VoidCallback onLogoutTap;

  /// Icon-only mode — the rail shrunk to just its icons, same collapse
  /// affordance VS Code/Notion/Linear give their own left rail so it costs
  /// less width once the desk knows the icons. Always false for the phone
  /// drawer, which has nothing to gain from shrinking further.
  final bool collapsed;

  /// Toggles [collapsed]. Null hides the control entirely — the drawer
  /// passes null since collapsing an already-dismissible overlay has no use.
  final VoidCallback? onToggleCollapsed;

  const Sidebar({
    super.key,
    required this.features,
    required this.activeKey,
    required this.onSelect,
    required this.groupToggle,
    required this.onToggleGroup,
    this.issueCount = 0,
    required this.me,
    required this.onProfileTap,
    required this.onLogoutTap,
    this.collapsed = false,
    this.onToggleCollapsed,
  });

  @override
  Widget build(BuildContext context) {
    // Desktop = the web's plain white rail with a soft right-edge shadow;
    // the phone drawer keeps its own wash gradient.
    final web = AppTheme.isDesktop(context);
    return Container(
      decoration: BoxDecoration(
        color: web ? Colors.white : null,
        gradient: web
            ? null
            : const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFF7FAFE), AppTheme.sidebarBrandWash],
              ),
        boxShadow: web
            ? const [BoxShadow(color: Color(0x0F16212E), offset: Offset(1, 0), blurRadius: 8)]
            : null,
      ),
      child: Column(
        children: [
          _SidebarHeader(
            me: me,
            collapsed: collapsed,
            onToggleCollapsed: onToggleCollapsed,
          ),
          Expanded(
            child: _SidebarNav(
              restaurantLabel: me?.lodge.hasBar != true
                  ? 'Restaurant'
                  : (me!.lodge.servesFood ? 'Restaurant & Bar' : 'Bar'),
              features: features,
              activeKey: activeKey,
              onSelect: onSelect,
              groupToggle: groupToggle,
              onToggleGroup: onToggleGroup,
              collapsed: collapsed,
              issueCount: issueCount,
              onProfileTap: onProfileTap,
            ),
          ),
          _SidebarFooter(
            me: me,
            onLogoutTap: onLogoutTap,
            collapsed: collapsed,
          ),
        ],
      ),
    );
  }
}

/// The scrollable nav list — its own [State] so it can find and jump to the
/// active row itself, rather than leaving the desk to hunt for it.
///
/// Every open of the phone drawer mounts a brand new one of these, always
/// scrolled back to the top — so with a login that reaches every group
/// (four of them, the last one, Finance & Management, sitting well past one
/// screen's height) whatever was picked last is invisible until the desk
/// scrolls down blind to find it, mis-tapping rows along the way. The same
/// thing happens on the permanent rail after switching into a section
/// nested deep in a later group. [_scrollToActive] runs after the first
/// frame (and again whenever [activeKey] changes) and brings that row into
/// view on its own.
class _SidebarNav extends StatefulWidget {
  final List<Feature> features;
  final String? activeKey;
  final ValueChanged<String> onSelect;
  final Map<String, bool> groupToggle;
  final ValueChanged<String> onToggleGroup;
  final bool collapsed;
  final int issueCount;

  /// Opens the profile/settings screen — rendered as its own standalone row
  /// right below the last group, always visible and never collapsed with
  /// it, since Settings belongs to every login rather than to whichever
  /// permission gates the group above it.
  final VoidCallback onProfileTap;

  /// The 'Restaurant' group is headed by what the property really has
  /// (propertyProfile.js's sidebarGroupLabel); only the heading changes.
  final String restaurantLabel;

  const _SidebarNav({
    this.restaurantLabel = 'Restaurant',
    required this.features,
    required this.activeKey,
    required this.onSelect,
    required this.groupToggle,
    required this.onToggleGroup,
    required this.collapsed,
    this.issueCount = 0,
    required this.onProfileTap,
  });

  /// Same order as the web's own SIDEBAR_GROUP_ORDER.
  static const groupOrder = [
    'Rooms',
    'Restaurant',
    'Events',
    'Housekeeping',
    'Finance & Management',
    'Customers',
    'Accounts',
    'Reports & Analytics',
    'Setup',
  ];

  @override
  State<_SidebarNav> createState() => _SidebarNavState();
}

class _SidebarNavState extends State<_SidebarNav> {
  /// One [GlobalKey] per feature, created lazily and kept for the life of
  /// this State — [_scrollToActive] looks a row's key up to find its
  /// on-screen [BuildContext] and ask the [Scrollable] to reveal it.
  final Map<String, GlobalKey> _itemKeys = {};

  GlobalKey _keyFor(String featureKey) =>
      _itemKeys.putIfAbsent(featureKey, GlobalKey.new);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
  }

  @override
  void didUpdateWidget(covariant _SidebarNav oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeKey != widget.activeKey) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
    }
  }

  void _scrollToActive() {
    final key = widget.activeKey;
    if (key == null || !mounted) return;
    final activeContext = _itemKeys[key]?.currentContext;
    if (activeContext == null) return;
    Scrollable.ensureVisible(
      activeContext,
      alignment: 0.5,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  bool _groupOpen(String group, String? activeGroup) =>
      widget.groupToggle[group] ?? (group == activeGroup);

  Widget _item(Feature f) => KeyedSubtree(
    key: _keyFor(f.key),
    // Rooms & Rates carries the red count of online bookings that need the desk
    // (zero for a hotel without online bookings), read here so it needs no
    // plumbing through the shell.
    child: Consumer(
      builder: (context, ref, _) => _SidebarItem(
        feature: f,
        selected: f.key == widget.activeKey,
        collapsed: widget.collapsed,
        badgeCount: f.key == 'housekeeping'
            ? widget.issueCount
            : f.key == 'rooms'
            ? ref.watch(onlineBadgeProvider)
            : 0,
        onTap: () => widget.onSelect(f.key),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final features = widget.features;
    final collapsed = widget.collapsed;

    String? activeGroup;
    for (final f in features) {
      if (f.key == widget.activeKey) {
        activeGroup = f.group;
        break;
      }
    }

    final ungrouped = features.where((f) => f.group == null).toList();
    final groups = [
      for (final g in _SidebarNav.groupOrder)
        if (features.any((f) => f.group == g)) g,
    ];

    // A SingleChildScrollView + Column rather than a lazy ListView: every row
    // must exist for [_scrollToActive] to find its context, and a group far
    // down (Accounts) is never built by a ListView until scrolled to.
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(
        vertical: AppTheme.s16 + 2,
        horizontal: collapsed ? AppTheme.s8 : AppTheme.s12 + 2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (ungrouped.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s12),
              child: Column(children: [for (final f in ungrouped) _item(f)]),
            ),
          for (int i = 0; i < groups.length; i++)
            Padding(
              padding: EdgeInsets.only(
                bottom: i == groups.length - 1 ? 0 : AppTheme.s8,
              ),
              child: Column(
                children: [
                  // Collapsed mode has no room for a group label, so rows sit
                  // flat with a hairline divider between clusters instead —
                  // the grouping still reads, just without the text that
                  // would otherwise wrap or clip at 72px.
                  if (collapsed) ...[
                    if (i > 0)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: AppTheme.s8),
                        child: Divider(
                          height: 1,
                          thickness: 1,
                          color: AppTheme.sidebarBorder,
                        ),
                      ),
                    for (final f in features.where((f) => f.group == groups[i]))
                      _item(f),
                  ] else ...[
                    _GroupHeader(
                      title: groups[i] == 'Restaurant' ? widget.restaurantLabel : groups[i],
                      expanded: _groupOpen(groups[i], activeGroup),
                      onTap: () => widget.onToggleGroup(groups[i]),
                      // Mirrors the web rail: the group-level badge only shows
                      // while the group is collapsed — once it's open, the
                      // Housekeeping row itself carries the count instead.
                      badgeCount:
                          groups[i] == 'Housekeeping' &&
                              !_groupOpen(groups[i], activeGroup)
                          ? widget.issueCount
                          : 0,
                    ),
                    if (_groupOpen(groups[i], activeGroup))
                      for (final f in features.where(
                        (f) => f.group == groups[i],
                      ))
                        _item(f),
                  ],
                ],
              ),
            ),
          // Below every group, its own row rather than folded into any of
          // them — Settings isn't gated by a permission the way the groups
          // above it are, so it never collapses with one and never needs its
          // own header.
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppTheme.s8),
            child: const Divider(
              height: 1,
              thickness: 1,
              color: AppTheme.sidebarBorder,
            ),
          ),
          _SettingsNavRow(collapsed: collapsed, onTap: widget.onProfileTap),
        ],
      ),
    );
  }
}

/// The rail's own header: the property's name on top and, directly below
/// it, who is signed into it — the same "which workspace, which account"
/// pairing Slack/Notion put at the head of their own rail, now anchored here
/// instead of floating in a gradient top bar. Also carries the collapse
/// toggle, so shrinking the rail is reachable from the same place its
/// identity lives.
class _SidebarHeader extends StatelessWidget {
  final Me? me;
  final bool collapsed;
  final VoidCallback? onToggleCollapsed;

  const _SidebarHeader({
    required this.me,
    required this.collapsed,
    required this.onToggleCollapsed,
  });

  @override
  Widget build(BuildContext context) {
    final lodgeName = me?.lodge.name ?? 'Loading…';
    final initial = lodgeName.isNotEmpty ? lodgeName[0].toUpperCase() : '?';
    final user = me?.user;

    // The property's own logo when it has one; the first letter on the brand
    // gradient otherwise (and if the logo cannot be loaded).
    final logoUrl = me?.lodge.logoUrl;
    final hasLogo = logoUrl != null && logoUrl.trim().isNotEmpty;
    final monogram = Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppTheme.sidebarBrand, AppTheme.sidebarBrandInk],
        ),
      ),
      child: Text(
        initial,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final badge = Container(
      width: 34,
      height: 34,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
        border: hasLogo ? Border.all(color: AppTheme.sidebarBorder) : null,
        boxShadow: [
          BoxShadow(
            color: AppTheme.sidebarBrand.withValues(alpha: hasLogo ? 0.12 : 0.28),
            offset: const Offset(0, 2),
            blurRadius: 6,
          ),
        ],
      ),
      child: hasLogo
          ? Image.network(
              '$baseUrl$logoUrl',
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => monogram,
            )
          : monogram,
    );

    if (collapsed) {
      return Container(
        padding: const EdgeInsets.symmetric(
          vertical: AppTheme.s16,
          horizontal: AppTheme.s8,
        ),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppTheme.sidebarBorder)),
        ),
        child: Column(
          children: [
            Tooltip(message: lodgeName, child: badge),
            if (onToggleCollapsed != null) ...[
              const SizedBox(height: AppTheme.s12),
              _RailToggle(collapsed: true, onTap: onToggleCollapsed!),
            ],
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.s16,
        AppTheme.s16,
        AppTheme.s12,
        AppTheme.s12,
      ),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.sidebarBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              badge,
              const SizedBox(width: AppTheme.s12 - 2),
              Expanded(
                child: Text(
                  lodgeName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.heading,
                    height: 1.25,
                  ),
                ),
              ),
              if (onToggleCollapsed != null)
                _RailToggle(collapsed: false, onTap: onToggleCollapsed!),
            ],
          ),
          // Who is logged in, right below the property name — its own line
          // rather than folded into the row above, so both read clearly at
          // a glance instead of competing for one line's width.
          // Desktop's top bar chip already names the signed-in user.
          if (user != null && !AppTheme.isDesktop(context)) ...[
            const SizedBox(height: AppTheme.s12),
            Container(
              padding: const EdgeInsets.all(AppTheme.s8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(AppTheme.rMedium),
                border: Border.all(color: AppTheme.sidebarBrandWashEdge),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 15,
                    backgroundColor: AppTheme.sidebarBrandWash,
                    child: Text(
                      user.name.isNotEmpty ? user.name[0].toUpperCase() : '?',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.sidebarBrandInk,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppTheme.s8 + 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.heading,
                            height: 1.2,
                          ),
                        ),
                        Text(
                          user.roleName ?? user.role,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                            color: AppTheme.sidebarTextMuted,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The small square button that shrinks/restores the rail — a chevron pair
/// rather than a hamburger, so it reads as "collapse this panel" rather than
/// "open a menu" (the phone drawer already owns that icon in the top bar).
class _RailToggle extends StatelessWidget {
  final bool collapsed;
  final VoidCallback onTap;

  const _RailToggle({required this.collapsed, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppTheme.rSmall),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
        hoverColor: AppTheme.bg,
        onTap: onTap,
        child: Tooltip(
          message: collapsed ? 'Expand sidebar' : 'Collapse sidebar',
          child: Padding(
            padding: const EdgeInsets.all(AppTheme.s4),
            child: Icon(
              collapsed
                  ? Icons.keyboard_double_arrow_right_rounded
                  : Icons.keyboard_double_arrow_left_rounded,
              size: 18,
              color: AppTheme.sidebarTextMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Pinned to the very bottom of the rail regardless of how the nav above
/// scrolls — Sign out, and nothing else. Settings lives just above the nav
/// list's own [_SettingsNavRow] instead: this footer is the one action left
/// that isn't "go look at a screen", so it stays on its own down here.
class _SidebarFooter extends StatelessWidget {
  final Me? me;
  final VoidCallback onLogoutTap;
  final bool collapsed;

  const _SidebarFooter({
    required this.me,
    required this.onLogoutTap,
    required this.collapsed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = me != null;
    const icon = Icon(Icons.logout_rounded, size: 18, color: AppTheme.danger);

    final content = collapsed
        ? const Padding(
            padding: EdgeInsets.symmetric(vertical: AppTheme.s12 - 2),
            child: Center(child: icon),
          )
        : const Padding(
            padding: EdgeInsets.symmetric(
              horizontal: AppTheme.s12 - 2,
              vertical: AppTheme.s12 - 2,
            ),
            child: Row(
              children: [
                SizedBox(width: AppTheme.s8),
                icon,
                SizedBox(width: AppTheme.s12 - 2),
                Text(
                  'Sign out',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.danger,
                  ),
                ),
              ],
            ),
          );

    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppTheme.sidebarBorder)),
      ),
      padding: const EdgeInsets.all(AppTheme.s8 + 2),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTheme.rMedium),
          hoverColor: AppTheme.danger.withValues(alpha: 0.08),
          onTap: enabled ? onLogoutTap : null,
          child: collapsed
              ? Tooltip(message: 'Sign out', child: content)
              : content,
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  final Feature feature;
  final bool selected;
  final bool collapsed;
  final int badgeCount;
  final VoidCallback onTap;

  const _SidebarItem({
    required this.feature,
    required this.selected,
    required this.collapsed,
    this.badgeCount = 0,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // Web look on desktop: selected row = light-blue wash, blue text and a
    // 3px blue bar (OwnerDashboard.css aria-current). Phone keeps navy fill.
    final web = AppTheme.isDesktop(context);
    final radius = BorderRadius.circular(web ? AppTheme.rSmall : AppTheme.rLarge - 6);
    final selFg = web ? AppTheme.link : Colors.white;
    final icon = Icon(
      feature.icon,
      size: collapsed ? 20 : 18,
      color: selected ? selFg : AppTheme.sidebarTextMuted,
    );

    final row = collapsed
        ? SizedBox(
            height: 40,
            child: Center(
              child: badgeCount <= 0
                  ? icon
                  : Stack(
                      clipBehavior: Clip.none,
                      children: [
                        icon,
                        Positioned(
                          right: -6,
                          top: -4,
                          child: _CountBadge(count: badgeCount),
                        ),
                      ],
                    ),
            ),
          )
        : Row(
            children: [
              // The web's own short left-edge bar on the selected row — a
              // 3×18 rounded pill rather than a full-height border, so it
              // reads as a marker rather than a second, thinner card
              // outline sitting inside the first.
              SizedBox(
                width: 3,
                height: 18,
                child: selected
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: web ? AppTheme.focus : Colors.white,
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(3),
                          ),
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: AppTheme.s8),
              icon,
              const SizedBox(width: AppTheme.s12 - 2),
              Expanded(
                child: Text(
                  feature.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? selFg : AppTheme.sidebarText,
                  ),
                ),
              ),
              if (badgeCount > 0) ...[
                const SizedBox(width: AppTheme.s8),
                _CountBadge(count: badgeCount),
              ],
            ],
          );

    final selBg = web ? AppTheme.focusWash : AppTheme.sidebarBrand;
    final button = Material(
      color: selected ? selBg : Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        hoverColor: selected
            ? selBg
            : (web
                ? const Color(0x0A000000)
                : AppTheme.sidebarBrandWashEdge.withValues(alpha: 0.4)),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: selected && web ? Border.all(color: AppTheme.focusWashEdge) : null,
          ),
          padding: collapsed
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(
                  horizontal: AppTheme.s12,
                  vertical: AppTheme.s8 + 1,
                ),
          child: row,
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: collapsed
          ? Tooltip(message: feature.title, child: button)
          : button,
    );
  }
}

/// The nav list's own last row — Settings, opening the profile screen.
/// Styled the same as [_GroupHeader] above it (same uppercase label, same
/// type) so it reads as one more section of the rail rather than a
/// leftover item tacked on below the real groups — the one difference is
/// the trailing icon: a plain chevron rather than the rotating one, since
/// tapping this pushes a new screen instead of expanding rows in place.
class _SettingsNavRow extends StatefulWidget {
  final bool collapsed;
  final VoidCallback onTap;

  const _SettingsNavRow({required this.collapsed, required this.onTap});

  @override
  State<_SettingsNavRow> createState() => _SettingsNavRowState();
}

class _SettingsNavRowState extends State<_SettingsNavRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTap;
    if (widget.collapsed) {
      final button = Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppTheme.rLarge - 6),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTheme.rLarge - 6),
          hoverColor: AppTheme.bg,
          onTap: onTap,
          child: const SizedBox(
            height: 40,
            child: Center(
              child: Icon(
                Icons.settings_outlined,
                size: 20,
                color: AppTheme.sidebarTextMuted,
              ),
            ),
          ),
        ),
      );
      return Tooltip(message: 'Settings', child: button);
    }

    // Same grammar as [_GroupHeader]: the header only expands, and the
    // Profile row inside it is what actually opens the screen.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppTheme.rSmall),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppTheme.rSmall),
            hoverColor: AppTheme.bg,
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.s12,
                AppTheme.s4,
                AppTheme.s12,
                AppTheme.s8,
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'SETTINGS',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.sidebarTextMuted,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _open ? 0.25 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: const Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: AppTheme.sidebarTextMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(AppTheme.rLarge - 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppTheme.rLarge - 6),
                hoverColor: AppTheme.bg,
                onTap: onTap,
                child: const Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppTheme.s12,
                    vertical: AppTheme.s8 + 1,
                  ),
                  child: Row(
                    children: [
                      SizedBox(width: AppTheme.s8 + 3),
                      Icon(
                        Icons.person_outline_rounded,
                        size: 18,
                        color: AppTheme.sidebarTextMuted,
                      ),
                      SizedBox(width: AppTheme.s12 - 2),
                      Text(
                        'Profile',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          color: AppTheme.sidebarText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A group's own header row — its name and a chevron that flips to say
/// whether the rows under it are showing, same grammar as the web sidebar's
/// dropdown groups.
class _GroupHeader extends StatelessWidget {
  final String title;
  final bool expanded;
  final int badgeCount;
  final VoidCallback onTap;

  const _GroupHeader({
    required this.title,
    required this.expanded,
    this.badgeCount = 0,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppTheme.rSmall),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
        hoverColor: AppTheme.bg,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.s12,
            AppTheme.s4,
            AppTheme.s12,
            AppTheme.s8,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title.toUpperCase(),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: AppTheme.isDesktop(context) ? FontWeight.w700 : FontWeight.w700,
                    // Web group labels are brand navy, not muted grey.
                    color: AppTheme.isDesktop(context)
                        ? AppTheme.sidebarBrand
                        : AppTheme.sidebarTextMuted,
                    letterSpacing: 1.1,
                  ),
                ),
              ),
              if (badgeCount > 0) ...[
                _CountBadge(count: badgeCount),
                const SizedBox(width: AppTheme.s8),
              ],
              AnimatedRotation(
                duration: const Duration(milliseconds: 150),
                turns: expanded ? 0.5 : 0,
                child: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: AppTheme.sidebarTextMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The small red count pill both the item row and the group header use —
/// same red (`AppTheme.danger`) pill the Housekeeping screen's own "Issues"
/// sub-tab badge already uses, so the number reads the same wherever it
/// shows up in the app.
class _CountBadge extends StatelessWidget {
  final int count;

  const _CountBadge({required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 18),
      height: 18,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: const BoxDecoration(
        color: AppTheme.danger,
        borderRadius: BorderRadius.all(Radius.circular(999)),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );
  }
}
