import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/menu.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/menu_viewmodel.dart';
import '../../core/constant.dart';
import '../../widgets/format.dart';
import '../../widgets/h_scroll_table.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'menu_excel_import.dart';
import 'menu_item_form_page.dart';

/// Menu & QR codes > Menu — mirrors MenuPanel.jsx: sections, their dishes, a
/// dish's out-of-stock switch and its sizes. One section on screen at a time
/// via the pill strip, same reasoning as the web's own SectionTabs — a full
/// à la carte menu runs past a hundred dishes.
class MenuPanel extends ConsumerStatefulWidget {
  const MenuPanel({super.key});

  @override
  ConsumerState<MenuPanel> createState() => _MenuPanelState();
}

class _MenuPanelState extends ConsumerState<MenuPanel> {
  int? _activeSectionId;
  bool _isTableView = true;

  // Pins the section-pill strip to the top of the scroll view while every
  // section's dishes scroll underneath it in one long list — a real sliver
  // header, same as the counter-order screen's own sticky menu tabs —
  // instead of the old "tap a pill, only that section renders" filter.
  // Tapping a pill scrolls to its section; scrolling past a section's
  // heading swaps the highlighted pill to match.
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _scrollViewportKey = GlobalKey();
  final Map<int, GlobalKey> _sectionAnchorKeys = {};
  List<int> _renderedSectionIds = const [];

  static const double _tabsHeight = 44;

  GlobalKey _sectionAnchorKey(int id) =>
      _sectionAnchorKeys.putIfAbsent(id, GlobalKey.new);

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(menuViewModelProvider.notifier).load());
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  double? _anchorTop(GlobalKey? key) {
    final renderObject = key?.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.attached) return null;
    return renderObject.localToGlobal(Offset.zero).dy;
  }

  /// The scroll viewport's own top (fixed on screen) plus the pinned pill
  /// strip's height — the line a section heading has to climb above to
  /// count as "under the tabs."
  double _thresholdY() {
    final renderObject = _scrollViewportKey.currentContext?.findRenderObject();
    final viewportTop = (renderObject is RenderBox && renderObject.attached)
        ? renderObject.localToGlobal(Offset.zero).dy
        : 0.0;
    return viewportTop + _tabsHeight;
  }

  void _onScroll() {
    final threshold = _thresholdY();
    int? next;
    for (final id in _renderedSectionIds) {
      final top = _anchorTop(_sectionAnchorKeys[id]);
      if (top != null && top <= threshold) {
        next = id;
      } else {
        break;
      }
    }
    if (next != null && next != _activeSectionId) {
      setState(() => _activeSectionId = next);
    }
  }

  Future<void> _scrollToAnchor(GlobalKey? key) async {
    if (key == null || !_scrollController.hasClients) return;
    final renderObject = key.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.attached) return;
    final targetTop = renderObject.localToGlobal(Offset.zero).dy;
    final delta = targetTop - _thresholdY();
    final position = _scrollController.position;
    final newOffset = (_scrollController.offset + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    await _scrollController.animateTo(
      newOffset,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeInOut,
    );
  }

  /// Tapping a pill is the one case where the tap itself — not wherever the
  /// scroll settles — says which section is "selected": [_onScroll] reads
  /// anchor positions on every frame of the animation this kicks off, and a
  /// frame right as the scroll settles can misjudge which section's heading
  /// is at the threshold, leaving a different pill highlighted than the one
  /// just tapped. Re-asserting the tapped section once the scroll actually
  /// finishes makes the tap authoritative over whatever [_onScroll] guessed
  /// mid-flight.
  void _selectSection(MenuSection section) {
    setState(() => _activeSectionId = section.id);
    _scrollToAnchor(_sectionAnchorKeys[section.id]).then((_) {
      if (!mounted) return;
      setState(() => _activeSectionId = section.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(menuViewModelProvider);
    final sections = state.sections;
    _renderedSectionIds = sections.map((s) => s.id).toList();
    final selectedId = sections.any((s) => s.id == _activeSectionId)
        ? _activeSectionId
        : (sections.isNotEmpty ? sections.first.id : null);

    return Stack(
      fit: StackFit.expand,
      children: [
        RefreshIndicator(
          onRefresh: () => ref.read(menuViewModelProvider.notifier).load(),
          color: AppTheme.accent,
          child: CustomScrollView(
            key: _scrollViewportKey,
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            // A menu tops out at a few hundred dishes across a handful of
            // sections — mounting every section up front (rather than
            // Flutter's default 250px cache extent) is cheap enough to trade
            // for tap-to-scroll and scroll-highlight actually reaching a
            // section several screens down.
            cacheExtent: 20000,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.s16,
                    AppTheme.s4,
                    AppTheme.s16,
                    AppTheme.s4,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${sections.length} sections · '
                        '${sections.fold<int>(0, (n, s) => n + s.items.length)} dishes',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AppTheme.s8,
                        runSpacing: 4,
                        children: [
                          _ChipButton(
                            icon: Icons.file_upload_outlined,
                            label: 'Import',
                            color: AppTheme.muted,
                            onTap: () => showMenuImportDialog(context),
                          ),
                          _ChipButton(
                            icon: Icons.add_rounded,
                            label: 'Section',
                            color: AppTheme.accent,
                            filled: true,
                            onTap: () => _showSectionForm(context, ref),
                          ),
                          if (sections.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(
                                right: AppTheme.s8,
                              ),
                              child: _ViewToggle(
                                isTableView: _isTableView,
                                onChanged: (v) =>
                                    setState(() => _isTableView = v),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (state.isLoading && sections.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: CircularProgressIndicator(),
                    ),
                  ),
                )
              else if (state.error != null && sections.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.s16,
                    ),
                    child: NeuNotice(
                      icon: Icons.cloud_off_rounded,
                      message: state.error!,
                    ),
                  ),
                )
              else if (sections.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.s16,
                    ),
                    child: NeuNotice(
                      icon: Icons.restaurant_menu_rounded,
                      message:
                          'No menu yet. Add a section like "Thali" or "Tandoor", '
                          'then add a dish to it.',
                      action: NeuButton(
                        onPressed: () => _showSectionForm(context, ref),
                        child: const Text('Add a section'),
                      ),
                    ),
                  ),
                )
              else ...[
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _StickySectionTabsDelegate(
                    height: _tabsHeight,
                    sections: sections,
                    selectedId: selectedId,
                    onSelect: _selectSection,
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.s16,
                    AppTheme.s8,
                    AppTheme.s16,
                    96,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      for (final section in sections)
                        Padding(
                          key: _sectionAnchorKey(section.id),
                          padding: const EdgeInsets.only(bottom: AppTheme.s16),
                          child: _SectionBody(
                            section: section,
                            allSections: sections,
                            isTableView: _isTableView,
                          ),
                        ),
                    ]),
                  ),
                ),
              ],
            ],
          ),
        ),
        Positioned(
          right: AppTheme.s16,
          bottom: AppTheme.s16,
          child: FloatingActionButton(
            backgroundColor: AppTheme.ctaBg(context),
            foregroundColor: AppTheme.ctaFg(context),
            onPressed: sections.isEmpty
                ? null
                : () => showMenuItemFormPage(
                    context,
                    sections: sections,
                    defaultCategoryId: selectedId,
                  ),
            child: const Icon(Icons.add_rounded),
          ),
        ),
      ],
    );
  }
}

/// The section-pill strip, pinned above the scrolling dish list — tapping a
/// pill scrolls to that section ([_MenuPanelState._selectSection]), and
/// scrolling the list past a section's heading swaps the highlighted pill to
/// match ([_MenuPanelState._onScroll]).
class _StickySectionTabsDelegate extends SliverPersistentHeaderDelegate {
  final double height;
  final List<MenuSection> sections;
  final int? selectedId;
  final ValueChanged<MenuSection> onSelect;

  _StickySectionTabsDelegate({
    required this.height,
    required this.sections,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      height: height,
      padding: const EdgeInsets.only(bottom: AppTheme.s8),
      decoration: BoxDecoration(
        color: AppTheme.bg,
        boxShadow: overlapsContent
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: SizedBox(
        height: 36,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: sections.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (context, i) {
            final s = sections[i];
            final selected = s.id == selectedId;
            final out = s.items.where((it) => !it.isAvailable).length;
            final ink = selected
                ? Colors.white
                : (s.isActive ? AppTheme.heading : AppTheme.muted);
            return Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => onSelect(s),
                borderRadius: BorderRadius.circular(999),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  padding: const EdgeInsets.only(left: 14, right: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? AppTheme.sidebarBrand : AppTheme.card,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: selected ? AppTheme.sidebarBrand : AppTheme.border,
                    ),
                    boxShadow: selected
                        ? [
                            BoxShadow(
                              color: AppTheme.sidebarBrand.withValues(alpha: 0.22),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        s.name,
                        style: TextStyle(
                          color: ink,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Count in its own small badge, so the name stays the
                      // loudest thing on the chip.
                      Container(
                        constraints: const BoxConstraints(minWidth: 20),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected
                              ? Colors.white.withValues(alpha: 0.2)
                              : AppTheme.sidebarBrandWash,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${s.items.length}',
                          style: TextStyle(
                            color: selected ? Colors.white : AppTheme.sidebarBrand,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      // Something on this section is marked out.
                      if (out > 0) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: '$out marked out',
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: AppTheme.draft,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _StickySectionTabsDelegate oldDelegate) =>
      oldDelegate.sections != sections || oldDelegate.selectedId != selectedId;
}

class _SectionBody extends ConsumerWidget {
  final MenuSection section;
  final List<MenuSection> allSections;
  final bool isTableView;
  const _SectionBody({
    required this.section,
    required this.allSections,
    required this.isTableView,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(menuViewModelProvider.notifier);
    final allOut =
        section.items.isNotEmpty && section.items.every((i) => !i.isAvailable);

    // Grouped VEG / EGG / NON-VEG, in that order, the same way the web
    // dashboard's own section card splits a menu that mixes them — a Jain
    // thali counter and a chicken counter shouldn't have to be told apart by
    // reading every mark in one long list.
    final vegItems = section.items
        .where((i) => (i.foodType ?? 'VEG') == 'VEG')
        .toList();
    final eggItems = section.items.where((i) => i.foodType == 'EGG').toList();
    final nonVegItems = section.items
        .where((i) => i.foodType == 'NON_VEG')
        .toList();

    // Faded, not hidden — same 0.68 opacity the web dashboard's own
    // .menu-section--off applies to a hidden section's whole card, so a
    // section a guest can't see still reads at a glance as "this one's off"
    // rather than looking identical to a live one.
    return Opacity(
      opacity: section.isActive ? 1 : 0.68,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Title, "Add item", "Mark all out" and the kebab all on one line —
          // same row the web dashboard's own section head puts them on,
          // rather than the actions wrapping to a row of their own below.
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  section.name,
                  style: const TextStyle(
                    color: AppTheme.heading,
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (!section.isActive) ...[
                const SizedBox(width: 6),
                const _Badge('Hidden', AppTheme.muted),
                const SizedBox(width: 4),
              ],
              // Icon-only beside the title — the labels live in each button's
              // own tooltip — so a long section name keeps most of the row
              // instead of being squeezed down to a couple of letters.
              _IconChipButton(
                icon: Icons.add_rounded,
                tooltip: 'Add item',
                color: AppTheme.accent,
                filled: true,
                onTap: () => showMenuItemFormPage(
                  context,
                  sections: allSections,
                  defaultCategoryId: section.id,
                ),
              ),
              if (section.items.isNotEmpty) ...[
                const SizedBox(width: AppTheme.s4),
                _IconChipButton(
                  icon: allOut
                      ? Icons.restart_alt_rounded
                      : Icons.block_rounded,
                  tooltip: allOut ? 'Bring all back' : 'Mark all out',
                  color: allOut ? AppTheme.vacant : AppTheme.danger,
                  onTap: () => allOut
                      ? vm.setSectionAvailability(section.id, true)
                      : _confirmMarkAllOut(context, vm),
                ),
              ],
              // Shrinks the kebab's tap target from Material's 48dp minimum
              // down to its icon size, so a one-line heading like this one
              // isn't left with a wide empty band below it to match.
              Theme(
                data: Theme.of(context).copyWith(
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: NeuRowMenu(
                  onEdit: () =>
                      _showSectionForm(context, ref, section: section),
                  onDelete: () => _confirmDeleteSection(context, ref),
                  extraLabel: section.isActive
                      ? 'Hide from guests'
                      : 'Show to guests',
                  extraIcon: section.isActive
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  onExtra: () =>
                      vm.setSectionActive(section.id, !section.isActive),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s4),
          if (section.items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppTheme.s16),
              child: Text(
                'Nothing in this section yet.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else if (isTableView) ...[
            if (vegItems.isNotEmpty)
              _FoodTypeTableGroup(
                label: 'Veg',
                color: AppTheme.vacant,
                items: vegItems,
                sections: allSections,
              ),
            if (eggItems.isNotEmpty)
              _FoodTypeTableGroup(
                label: 'Egg',
                color: AppTheme.draft,
                items: eggItems,
                sections: allSections,
              ),
            if (nonVegItems.isNotEmpty)
              _FoodTypeTableGroup(
                label: 'Non-veg',
                color: AppTheme.danger,
                items: nonVegItems,
                sections: allSections,
              ),
          ] else ...[
            if (vegItems.isNotEmpty)
              _FoodTypeGroup(
                label: 'Veg',
                color: AppTheme.vacant,
                items: vegItems,
                sections: allSections,
              ),
            if (eggItems.isNotEmpty)
              _FoodTypeGroup(
                label: 'Egg',
                color: AppTheme.draft,
                items: eggItems,
                sections: allSections,
              ),
            if (nonVegItems.isNotEmpty)
              _FoodTypeGroup(
                label: 'Non-veg',
                color: AppTheme.danger,
                items: nonVegItems,
                sections: allSections,
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmDeleteSection(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.bg,
        title: Text(
          'Delete the "${section.name}" section?',
          style: const TextStyle(color: AppTheme.heading, fontSize: 15),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: AppTheme.danger),
            ),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await ref.read(menuViewModelProvider.notifier).deleteSection(section.id);
  }

  /// Same confirm the web dashboard asks before this bulk write — it takes a
  /// whole course off the guest's menu in one tap, reached easily by a thumb
  /// in a busy kitchen, so it's asked about first rather than applied
  /// straight away like "Bring all back" (the harmless direction) is.
  Future<void> _confirmMarkAllOut(
    BuildContext context,
    MenuViewModel vm,
  ) async {
    final on = section.items.where((i) => i.isAvailable).length;
    if (on == 0) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.bg,
        title: Text(
          'Mark all $on dish${on == 1 ? '' : 'es'} in "${section.name}" '
          'out of stock?',
          style: const TextStyle(color: AppTheme.heading, fontSize: 15),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Mark all out',
              style: TextStyle(color: AppTheme.danger),
            ),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await vm.setSectionAvailability(section.id, false);
  }
}

/// One food-type band inside a section — a heading naming the group and its
/// count, then that group's dishes. Mirrors the web section card's VEG /
/// NON-VEG split.
class _FoodTypeGroup extends StatelessWidget {
  final String label;
  final Color color;
  final List<MenuItem> items;
  final List<MenuSection> sections;
  const _FoodTypeGroup({
    required this.label,
    required this.color,
    required this.items,
    required this.sections,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  label.toUpperCase(),
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${items.length}',
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s8),
          // One column on a phone, then as many as fit (each card at least
          // 400 wide, at most 3), with each row's cards the same height.
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = AppTheme.s12;
              final columns = constraints.maxWidth.isFinite
                  ? ((constraints.maxWidth + gap) / (400 + gap))
                        .floor()
                        .clamp(1, 3)
                  : 1;
              return Column(
                children: [
                  for (var i = 0; i < items.length; i += columns)
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: i + columns < items.length ? gap : 0,
                      ),
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var j = 0; j < columns; j++) ...[
                              if (j > 0) const SizedBox(width: gap),
                              Expanded(
                                child: i + j < items.length
                                    ? _DishCard(
                                        item: items[i + j],
                                        sections: sections,
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Same food-type band as [_FoodTypeGroup], but for the spreadsheet view: a
/// tappable header with an arrow that collapses its table away — useful once
/// a counter's veg and non-veg lists both run long and only one is wanted on
/// screen at a time.
class _FoodTypeTableGroup extends StatefulWidget {
  final String label;
  final Color color;
  final List<MenuItem> items;
  final List<MenuSection> sections;
  const _FoodTypeTableGroup({
    required this.label,
    required this.color,
    required this.items,
    required this.sections,
  });

  @override
  State<_FoodTypeTableGroup> createState() => _FoodTypeTableGroupState();
}

class _FoodTypeTableGroupState extends State<_FoodTypeTableGroup> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: widget.color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: widget.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    widget.label.toUpperCase(),
                    style: TextStyle(
                      color: widget.color,
                      fontWeight: FontWeight.w700,
                      fontSize: 11,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${widget.items.length}',
                    style: TextStyle(
                      color: widget.color,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: widget.color,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const SizedBox(height: AppTheme.s8),
            _DishTable(items: widget.items, sections: widget.sections),
          ],
        ],
      ),
    );
  }
}

/// A small pill button — icon plus label, either filled (the primary "Add
/// item" action) or outlined in its own color (the state-changing "Mark all
/// out"/"Bring all back"). Replaces the plain [TextButton]s these used to be,
/// which read as flat blue links rather than as things you press.
class _ChipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool filled;
  final VoidCallback onTap;
  const _ChipButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? color : color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.s8,
            vertical: 5,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: filled ? Colors.white : color),
              const SizedBox(width: 3),
              Text(
                label,
                style: TextStyle(
                  color: filled ? Colors.white : color,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round icon-only button — [_ChipButton] without the label, for a row
/// (the section head) too tight to spell every action out. The label still
/// reaches an accessibility reader / long-press hint through [tooltip].
class _IconChipButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final bool filled;
  final VoidCallback onTap;
  const _IconChipButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: filled ? color : color.withValues(alpha: 0.1),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(icon, size: 16, color: filled ? Colors.white : color),
          ),
        ),
      ),
    );
  }
}

/// Toggles a section's dishes between the card grid and a scrollable
/// spreadsheet-style table — same two pills look as the section strip above
/// it, just two icons instead of names.
class _ViewToggle extends StatelessWidget {
  final bool isTableView;
  final ValueChanged<bool> onChanged;
  const _ViewToggle({required this.isTableView, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ViewToggleIcon(
            icon: Icons.view_agenda_rounded,
            selected: !isTableView,
            onTap: () => onChanged(false),
          ),
          _ViewToggleIcon(
            icon: Icons.table_rows_rounded,
            selected: isTableView,
            onTap: () => onChanged(true),
          ),
        ],
      ),
    );
  }
}

class _ViewToggleIcon extends StatelessWidget {
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  const _ViewToggleIcon({
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppTheme.accent : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          child: Icon(
            icon,
            size: 15,
            color: selected ? Colors.white : AppTheme.muted,
          ),
        ),
      ),
    );
  }
}

/// The whole group's dishes as a real spreadsheet: fixed-width columns, a
/// header that scrolls in lockstep with its rows, and a horizontal scrollbar
/// once the columns don't fit the screen — rather than squeezing or wrapping
/// column text to fit.
class _DishTable extends StatelessWidget {
  final List<MenuItem> items;
  final List<MenuSection> sections;
  const _DishTable({required this.items, required this.sections});

  static const colMark = 24.0;
  static const colName = 260.0;
  static const colDesc = 250.0;
  static const colPrice = 230.0;
  static const colStatus = 120.0;
  static const colActions = 176.0;
  static const _gap = 16.0;
  static const _rowWidth =
      colMark +
      _gap +
      colName +
      _gap +
      colDesc +
      _gap +
      colPrice +
      _gap +
      colStatus +
      _gap +
      colActions;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF16212E).withValues(alpha: 0.05),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: HScrollTable(
        rowsScrollbar: true,
        child: TableSheet(
          width: _rowWidth + AppTheme.s16 * 2,
          child: StickyHeaderTable(
            header: const _DishTableHeader(),
            rows: [
              for (var i = 0; i < items.length; i++)
                _DishTableRow(
                  item: items[i],
                  sections: sections,
                  isLast: i == items.length - 1,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DishTableHeader extends StatelessWidget {
  const _DishTableHeader();

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: AppTheme.muted,
      fontWeight: FontWeight.w700,
      fontSize: 11,
      letterSpacing: 0.8,
    );
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.s16,
        vertical: 11,
      ),
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: [
          const TableCol(width: _DishTable.colMark),
          const SizedBox(width: _DishTable._gap),
          const TableCol(
            width: _DishTable.colName,
            child: Text('DISH', style: style),
          ),
          const SizedBox(width: _DishTable._gap),
          const TableCol(
            width: _DishTable.colDesc,
            child: Text('DESCRIPTION', style: style),
          ),
          const SizedBox(width: _DishTable._gap),
          const TableCol(
            width: _DishTable.colPrice,
            child: Text('PRICE', style: style),
          ),
          const SizedBox(width: _DishTable._gap),
          const TableCol(
            width: _DishTable.colStatus,
            child: Text('STATUS', style: style),
          ),
          const SizedBox(width: _DishTable._gap),
          const TableCol(width: _DishTable.colActions),
        ],
      ),
    );
  }
}

/// One dish's row. Name, description and status stay on one line; the price
/// cell wraps its size chips (Half / Full / Double) rather than cutting them
/// off, so a dish with several sizes simply gets a taller row.
class _DishTableRow extends ConsumerWidget {
  final MenuItem item;
  final List<MenuSection> sections;
  final bool isLast;
  const _DishTableRow({
    required this.item,
    required this.sections,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(menuViewModelProvider.notifier);
    final dimmed = !item.isAvailable || !item.isActive;
    final markColor = _foodTypeColor(item.foodType);

    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: isLast
              ? BorderSide.none
              : const BorderSide(color: AppTheme.border),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          hoverColor: AppTheme.sidebarBrandWash.withValues(alpha: 0.55),
          onTap: () =>
              showMenuItemFormPage(context, sections: sections, item: item),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.s16,
              vertical: 12,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                TableCol(
                  width: _DishTable.colMark,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _VegMark(color: markColor),
                  ),
                ),
                const SizedBox(width: _DishTable._gap),
                TableCol(
                  width: _DishTable.colName,
                  child: Row(
                    children: [
                      _DishPhoto(item: item, size: 40),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: dimmed ? AppTheme.muted : AppTheme.heading,
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: _DishTable._gap),
                TableCol(
                  width: _DishTable.colDesc,
                  child: Text(
                    (item.description ?? '').isNotEmpty
                        ? item.description!
                        : '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.muted,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                const SizedBox(width: _DishTable._gap),
                TableCol(
                  width: _DishTable.colPrice,
                  child: _DishPrice(item: item, dimmed: dimmed),
                ),
                const SizedBox(width: _DishTable._gap),
                TableCol(
                  width: _DishTable.colStatus,
                  child: _DishStatusChips(item: item),
                ),
                const SizedBox(width: _DishTable._gap),
                TableCol(
                  width: _DishTable.colActions,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _RowActionPill(
                        label: item.isAvailable ? 'Mark out' : 'Back in',
                        color: item.isAvailable
                            ? AppTheme.danger
                            : AppTheme.vacant,
                        onTap: () => vm.setItemAvailability(
                          item.id,
                          !item.isAvailable,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Theme(
                        data: Theme.of(context).copyWith(
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: NeuRowMenu(
                          onEdit: () => showMenuItemFormPage(
                            context,
                            sections: sections,
                            item: item,
                          ),
                          onDelete: () =>
                              _confirmDeleteItem(context, ref, item),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The dish's photo. Given a [size] it is a square thumbnail, with a quiet
/// placeholder tile when there is no photo (so table rows keep their
/// alignment); without one it is the card's full-width 2:1 banner and is only
/// built for a dish that has a photo. Tapping a photo opens it large.
class _DishPhoto extends StatelessWidget {
  final MenuItem item;
  final double? size;
  const _DishPhoto({required this.item, this.size});

  String get _url => '$baseUrl/menu-images/${item.image}';

  @override
  Widget build(BuildContext context) {
    final image = item.image;
    final hasPhoto = image != null && image.isNotEmpty;
    final dim = size;
    final placeholder = Container(
      width: dim,
      height: dim,
      color: AppTheme.bg,
      alignment: Alignment.center,
      child: Icon(
        Icons.restaurant_rounded,
        size: (dim ?? 48) * 0.42,
        color: AppTheme.muted.withValues(alpha: 0.6),
      ),
    );
    if (!hasPhoto) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
        child: SizedBox(width: dim, height: dim, child: placeholder),
      );
    }
    Widget img = Image.network(
      _url,
      width: dim,
      height: dim,
      fit: BoxFit.cover,
      cacheWidth: ((dim ?? 640) * 2).round(),
      errorBuilder: (_, _, _) => placeholder,
    );
    // A dish that is out drains of colour, like the web card.
    if (!item.isAvailable) {
      img = Opacity(
        opacity: 0.7,
        child: ColorFiltered(
          colorFilter: const ColorFilter.matrix(<double>[
            0.2126, 0.7152, 0.0722, 0, 0, //
            0.2126, 0.7152, 0.0722, 0, 0,
            0.2126, 0.7152, 0.0722, 0, 0,
            0, 0, 0, 1, 0,
          ]),
          child: img,
        ),
      );
    }
    final shown = dim == null
        ? AspectRatio(aspectRatio: 2, child: img)
        : ClipRRect(
            borderRadius: BorderRadius.circular(AppTheme.rSmall),
            child: img,
          );
    return MouseRegion(
      cursor: SystemMouseCursors.zoomIn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _showDishPhoto(context, item.name, _url),
        child: shown,
      ),
    );
  }
}

/// The photo large, in a pop-up: pinch or scroll to zoom, tap outside or the
/// close button to dismiss.
Future<void> _showDishPhoto(BuildContext context, String name, String url) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(AppTheme.s16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                ),
              ],
            ),
            Flexible(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.rMedium),
                child: InteractiveViewer(
                  maxScale: 4,
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    loadingBuilder: (_, child, progress) => progress == null
                        ? child
                        : const SizedBox(
                            height: 240,
                            child: Center(
                              child: CircularProgressIndicator(
                                color: Colors.white,
                              ),
                            ),
                          ),
                    errorBuilder: (_, _, _) => Container(
                      height: 240,
                      color: AppTheme.card,
                      alignment: Alignment.center,
                      child: const Text('Could not load this photo.'),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The Indian packaging convention: an outlined square with a dot, green for
/// veg and red for non-veg, so the type reads at a glance without a colour bar.
class _VegMark extends StatelessWidget {
  final Color color;
  const _VegMark({required this.color});

  @override
  Widget build(BuildContext context) => Container(
    width: 16,
    height: 16,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      border: Border.all(color: color, width: 1.4),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    ),
  );
}

/// One price in bold, or each size as a quiet chip — "Half  ₹80" — wrapped
/// rather than truncated.
class _DishPrice extends StatelessWidget {
  final MenuItem item;
  final bool dimmed;
  const _DishPrice({required this.item, required this.dimmed});

  @override
  Widget build(BuildContext context) {
    final ink = dimmed ? AppTheme.muted : AppTheme.heading;
    if (item.portions.isEmpty) {
      return Text(
        formatPrice(item.price),
        style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 14),
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final p in item.portions)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppTheme.bg,
              border: Border.all(color: AppTheme.border),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${p.label}  ',
                    style: const TextStyle(
                      color: AppTheme.muted,
                      fontSize: 11.5,
                    ),
                  ),
                  TextSpan(
                    text: formatPrice(p.price),
                    style: TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
              maxLines: 1,
            ),
          ),
      ],
    );
  }
}

/// A quiet outlined pill for the row's one-tap action.
class _RowActionPill extends StatelessWidget {
  final String label;
  final Color color;
  final VoidCallback onTap;
  const _RowActionPill({
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: color.withValues(alpha: 0.08),
    shape: StadiumBorder(
      side: BorderSide(color: color.withValues(alpha: 0.25)),
    ),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
        ),
      ),
    ),
  );
}

/// "Available" in a quiet green chip when there's nothing wrong, or the
/// specific Out/Hidden marks when there is — one glance tells which.
class _DishStatusChips extends StatelessWidget {
  final MenuItem item;
  const _DishStatusChips({required this.item});

  @override
  Widget build(BuildContext context) {
    if (item.isAvailable && item.isActive && !item.trackStock) {
      return const Align(
        alignment: Alignment.centerLeft,
        child: _SmallBadge('Available', AppTheme.vacant),
      );
    }
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        if (item.trackStock) _SmallBadge(item.stockSummary, item.stockSummary == 'Sold out' ? AppTheme.danger : AppTheme.accent),
        if (!item.isAvailable) const _SmallBadge('Out', AppTheme.danger),
        if (!item.isActive) const _SmallBadge('Hidden', AppTheme.muted),
      ],
    );
  }
}

/// A status pill: a dot and the label in the status colour on its own tint.
class _SmallBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _SmallBadge(this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _confirmDeleteItem(
  BuildContext context,
  WidgetRef ref,
  MenuItem item,
) async {
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppTheme.bg,
      title: Text(
        'Remove "${item.name}" from the menu?',
        style: const TextStyle(color: AppTheme.heading, fontSize: 15),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete', style: TextStyle(color: AppTheme.danger)),
        ),
      ],
    ),
  );
  if (sure != true) return;
  await ref.read(menuViewModelProvider.notifier).deleteItem(item.id);
}

/// A dish as a compact horizontal card: the photo (or a placeholder, so every
/// card has the same shape) on the left, the details on the right, price and
/// the one-tap action along the bottom. Every card in a row is the same height.
class _DishCard extends ConsumerWidget {
  final MenuItem item;
  final List<MenuSection> sections;
  const _DishCard({required this.item, required this.sections});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(menuViewModelProvider.notifier);
    final out = !item.isAvailable;
    final dimmed = out || !item.isActive;
    void edit() =>
        showMenuItemFormPage(context, sections: sections, item: item);

    return Container(
      decoration: BoxDecoration(
        color: out ? const Color(0xFFFBF3F2) : AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(
          color: out ? AppTheme.danger.withValues(alpha: 0.3) : AppTheme.border,
        ),
        boxShadow: out
            ? null
            : [
                BoxShadow(
                  color: const Color(0xFF16212E).withValues(alpha: 0.05),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: edit,
          hoverColor: AppTheme.sidebarBrandWash.withValues(alpha: 0.45),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s12,
              AppTheme.s12,
              AppTheme.s4,
              AppTheme.s12,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: _DishPhoto(item: item, size: 92),
                ),
                const SizedBox(width: AppTheme.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          _VegMark(color: _foodTypeColor(item.foodType)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    item.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: dimmed
                                          ? AppTheme.muted
                                          : AppTheme.heading,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14.5,
                                    ),
                                  ),
                                ),
                                if (out) ...[
                                  const SizedBox(width: 6),
                                  const _SmallBadge('Out', AppTheme.danger),
                                ],
                                if (!item.isActive) ...[
                                  const SizedBox(width: 6),
                                  const _SmallBadge('Hidden', AppTheme.muted),
                                ],
                              ],
                            ),
                          ),
                          NeuRowMenu(
                            onEdit: edit,
                            onDelete: () =>
                                _confirmDeleteItem(context, ref, item),
                          ),
                        ],
                      ),
                      if ((item.description ?? '').isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2, right: 8),
                          child: Text(
                            item.description!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppTheme.muted,
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                        ),
                      if (item.trackStock)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            'Stock: ${item.stockSummary}',
                            style: TextStyle(
                              color: item.stockSummary == 'Sold out'
                                  ? AppTheme.danger
                                  : AppTheme.muted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.only(top: 8, right: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: _DishPrice(item: item, dimmed: dimmed),
                            ),
                            const SizedBox(width: 8),
                            _RowActionPill(
                              label: out ? 'Back in' : 'Mark out',
                              color: out ? AppTheme.vacant : AppTheme.danger,
                              onTap: () =>
                                  vm.setItemAvailability(item.id, out),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Color _foodTypeColor(String? type) =>
    type == 'NON_VEG' ? AppTheme.danger : AppTheme.vacant;

class _Badge extends StatelessWidget {
  final String label;
  final Color color;
  const _Badge(this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

// ── Section add/edit sheet ────────────────────────────────────────────────

// Suggestions, not a fixed set: a lodge with a bar or a Jain counter types its
// own, and nothing here prevents that. Same list and order as the web
// dashboard's MenuPanel.jsx, so a menu built on one client reads the same
// heading order as one built on the other.
const _kSectionSuggestions = [
  'Starters',
  'Soups',
  'Main Course – Indian',
  'Rice & Biryani',
  'Indian Breads',
  'Chinese',
  'Snacks & Fast Food',
  'Desserts',
  'Beverages',
];

Future<void> _showSectionForm(
  BuildContext context,
  WidgetRef ref, {
  MenuSection? section,
}) {
  // A centered dialog, not a bottom sheet: this mirrors the web dashboard's
  // own "New section" modal, and it's a short, two-field form with nothing
  // that benefits from the sheet's drag-to-dismiss handle.
  return showDialog(
    context: context,
    builder: (_) => _SectionFormDialog(section: section),
  );
}

class _SectionFormDialog extends ConsumerStatefulWidget {
  final MenuSection? section;
  const _SectionFormDialog({this.section});

  @override
  ConsumerState<_SectionFormDialog> createState() => _SectionFormDialogState();
}

class _SectionFormDialogState extends ConsumerState<_SectionFormDialog> {
  late final _name = TextEditingController(text: widget.section?.name ?? '');
  late final _sortOrder = TextEditingController(
    text: widget.section?.sortOrder.toString() ?? '',
  );
  final _nameFocus = FocusNode();
  String? _error;
  bool _suggestionsOpen = false;

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(() {
      setState(() => _suggestionsOpen = _nameFocus.hasFocus);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _sortOrder.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  // Offered only while adding, and only for headings this menu doesn't
  // already have — suggesting "Starters" to a lodge that has one just walks
  // them into the duplicate-name error. Narrows as they type, so it doubles
  // as a "did you mean" for a half-typed name.
  List<String> get _suggestions {
    if (widget.section != null) return const [];
    final taken = ref
        .read(menuViewModelProvider)
        .sections
        .map((s) => s.name.trim().toLowerCase())
        .toSet();
    final typed = _name.text.trim().toLowerCase();
    return _kSectionSuggestions
        .where(
          (name) =>
              !taken.contains(name.toLowerCase()) &&
              (typed.isEmpty || name.toLowerCase().contains(typed)),
        )
        .toList();
  }

  void _pickSuggestion(String name) {
    setState(() {
      _name.text = name;
      if (_sortOrder.text.trim().isEmpty) {
        _sortOrder.text = (_kSectionSuggestions.indexOf(name) + 1).toString();
      }
    });
    _nameFocus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final submitting = ref.watch(menuViewModelProvider).submitting;
    final isEdit = widget.section != null;

    return Dialog(
      backgroundColor: AppTheme.card,
      insetPadding: const EdgeInsets.all(AppTheme.s16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppTheme.s24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [AppTheme.accent, Color(0xFF10499A)],
                      ),
                      borderRadius: BorderRadius.circular(AppTheme.rSmall + 2),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x331457AD),
                          offset: Offset(0, 3),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: Icon(
                      isEdit ? Icons.edit_rounded : Icons.view_agenda_rounded,
                      color: Colors.white,
                      size: 17,
                    ),
                  ),
                  const SizedBox(width: AppTheme.s12),
                  Expanded(
                    child: Text(
                      isEdit ? 'Edit section' : 'New section',
                      style: const TextStyle(
                        color: AppTheme.heading,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: submitting ? null : () => Navigator.pop(context),
                    borderRadius: BorderRadius.circular(AppTheme.rSmall),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(
                        Icons.close_rounded,
                        color: AppTheme.muted,
                        size: 20,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'A heading on the menu — Starters, Breads, Desserts. Dishes are filed under it.',
                style: TextStyle(color: AppTheme.accent, fontSize: 12),
              ),
              const SizedBox(height: AppTheme.s24),
              if (_error != null) ...[
                Text(
                  _error!,
                  style: const TextStyle(color: AppTheme.danger, fontSize: 13),
                ),
                const SizedBox(height: AppTheme.s12),
              ],
              NeuField(
                controller: _name,
                focusNode: _nameFocus,
                label: 'Section name',
                hint: 'Thali',
                required: true,
                onChanged: (_) => setState(() {}),
                forceCapitalizeWords: true,
              ),
              if (_suggestionsOpen && _suggestions.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  constraints: const BoxConstraints(maxHeight: 220),
                  decoration: BoxDecoration(
                    color: AppTheme.bg,
                    borderRadius: BorderRadius.circular(AppTheme.rSmall),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Scrollbar(
                    child: ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      children: [
                        for (final name in _suggestions)
                          InkWell(
                            // mousedown-equivalent isn't a thing on touch, but
                            // onTap still fires before the field's focus loss
                            // finishes tearing this list down, same as the
                            // web's onMouseDown does for the mouse.
                            onTap: () => _pickSuggestion(name),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppTheme.s16,
                                vertical: AppTheme.s12,
                              ),
                              child: Text(
                                name,
                                style: const TextStyle(
                                  color: AppTheme.heading,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: AppTheme.s16),
              NeuField(
                controller: _sortOrder,
                label: 'Order on the menu',
                hint: '0',
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: AppTheme.s24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: submitting ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  NeuButton(
                    primary: true,
                    onPressed: submitting ? null : _submit,
                    child: submitting
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _submit() async {
    setState(() => _error = null);
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Section name is required.');
      return;
    }
    final sortOrder = int.tryParse(_sortOrder.text.trim()) ?? 0;
    final vm = ref.read(menuViewModelProvider.notifier);
    final ok = await vm.saveSection(
      id: widget.section?.id,
      name: _name.text.trim(),
      sortOrder: sortOrder,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(
        () => _error =
            ref.read(menuViewModelProvider).error ??
            'Could not save the section.',
      );
    }
  }
}
