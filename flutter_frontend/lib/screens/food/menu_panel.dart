import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constant.dart';
import '../../domain/models/menu.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'menu_excel_import.dart';
import 'menu_item_form_page.dart';

/// Menu & QR codes > Menu. One layout that adapts to its width:
/// sections as chips across the top, the picked section's dishes below (two
/// across when there is room).
/// Searching or filtering looks across every section.
class MenuPanel extends ConsumerStatefulWidget {
  const MenuPanel({super.key});

  @override
  ConsumerState<MenuPanel> createState() => _MenuPanelState();
}

const double _kTwoUp = 820; // list width from which dishes sit two across
const double _kControl = 40;

class _MenuPanelState extends ConsumerState<MenuPanel> {
  final _search = TextEditingController();
  int? _sectionId;
  String? _type; // null = all, VEG, EGG, NON_VEG
  bool _outOnly = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(menuViewModelProvider.notifier).load());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _filtering =>
      _search.text.trim().isNotEmpty || _type != null || _outOnly;

  bool _matches(MenuItem i) {
    final q = _search.text.trim().toLowerCase();
    return (q.isEmpty || i.name.toLowerCase().contains(q)) &&
        (_type == null || (i.foodType ?? 'VEG') == _type) &&
        (!_outOnly || !i.isAvailable);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(menuViewModelProvider);
    final sections = state.sections;

    if (sections.isEmpty) {
      if (state.isLoading) {
        return const Center(child: CircularProgressIndicator());
      }
      if (state.error != null) {
        return NeuNotice(
          icon: Icons.cloud_off_rounded,
          message: state.error!,
          action: NeuButton(
            onPressed: () => ref.read(menuViewModelProvider.notifier).load(),
            child: const Text('Try again'),
          ),
        );
      }
      return NeuNotice(
        icon: Icons.restaurant_menu_rounded,
        message:
            'No menu yet. Add a section like "Thali" or "Tandoor", '
            'then add a dish to it.',
        action: Wrap(
          spacing: AppTheme.s8,
          runSpacing: AppTheme.s8,
          alignment: WrapAlignment.center,
          children: [
            NeuButton(
              onPressed: () => showSectionForm(context, ref),
              child: const Text('Add a section'),
            ),
            NeuButton(
              onPressed: () => showMenuImportDialog(context),
              child: const Text('Import from Excel'),
            ),
          ],
        ),
      );
    }

    final selected = sections.firstWhere(
      (s) => s.id == _sectionId,
      orElse: () => sections.first,
    );
    // While filtering, every section with a match; otherwise just the picked one.
    final shown = <(MenuSection, List<MenuItem>)>[
      if (_filtering)
        for (final s in sections)
          if (s.items.any(_matches)) (s, s.items.where(_matches).toList()),
      if (!_filtering) (selected, selected.items),
    ];
    final all = [for (final s in sections) ...s.items];

    return LayoutBuilder(
      builder: (context, box) {
        // All sections in view on a wide screen; one swipeable line on a phone.
        final wrap = box.maxWidth >= 600;
        void pick(MenuSection s) => setState(() {
          _sectionId = s.id;
          _search.clear();
          _type = null;
          _outOnly = false;
        });

        final list = RefreshIndicator(
          onRefresh: () => ref.read(menuViewModelProvider.notifier).load(),
          color: AppTheme.sidebarBrand,
          child: LayoutBuilder(
            builder: (context, c) {
              final twoUp = c.maxWidth >= _kTwoUp;
              final narrow = c.maxWidth < 380;
              return CustomScrollView(
                // A new section or filter starts at the top.
                key: ValueKey(
                  '${_filtering ? 'f' : selected.id}-$_type-$_outOnly',
                ),
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  for (final (section, items) in shown) ...[
                    SliverToBoxAdapter(
                      child: _SectionHeader(section: section),
                    ),
                    if (items.isEmpty)
                      SliverToBoxAdapter(
                        child: NeuNotice(
                          icon: Icons.restaurant_rounded,
                          message: 'Nothing in this section yet.',
                          action: NeuButton(
                            onPressed: () => showMenuItemFormPage(
                              context,
                              defaultCategoryId: section.id,
                            ),
                            child: const Text('Add a dish'),
                          ),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppTheme.s12,
                        ),
                        sliver: SliverList.builder(
                          itemCount: twoUp
                              ? (items.length + 1) ~/ 2
                              : items.length,
                          itemBuilder: (context, i) {
                            Widget tile(MenuItem item) => _DishTile(
                              key: ValueKey(item.id),
                              item: item,
                              narrow: narrow,
                            );
                            return Padding(
                              padding: const EdgeInsets.only(
                                bottom: AppTheme.s8,
                              ),
                              child: !twoUp
                                  ? tile(items[i])
                                  : IntrinsicHeight(
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Expanded(child: tile(items[i * 2])),
                                          const SizedBox(width: AppTheme.s8),
                                          Expanded(
                                            child: i * 2 + 1 < items.length
                                                ? tile(items[i * 2 + 1])
                                                : const SizedBox.shrink(),
                                          ),
                                        ],
                                      ),
                                    ),
                            );
                          },
                        ),
                      ),
                  ],
                  if (shown.isEmpty)
                    const SliverToBoxAdapter(
                      child: NeuNotice(
                        icon: Icons.search_off_rounded,
                        message: 'No dish matches.',
                      ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 88)),
                ],
              );
            },
          ),
        );

        final chips = [
          for (final s in sections)
            _Pill(
              label: '${s.name}  ${s.items.length}',
              selected: !_filtering && s.id == selected.id,
              faded: !s.isActive,
              onTap: () => pick(s),
            ),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _toolbar(context, all, selected, box.maxWidth),
            if (wrap)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.s12,
                  0,
                  AppTheme.s12,
                  AppTheme.s8,
                ),
                // A very long menu scrolls here instead of pushing dishes off.
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 132),
                  child: SingleChildScrollView(
                    child: Wrap(spacing: 6, runSpacing: 6, children: chips),
                  ),
                ),
              )
            else
              SizedBox(
                height: _kControl,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
                  itemCount: chips.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (_, i) => chips[i],
                ),
              ),
            Expanded(child: list),
          ],
        );
      },
    );
  }

  /// Wide: search, the filter and the actions on one line. Narrow: the filter
  /// drops under the search and the secondary actions lose their labels.
  Widget _toolbar(
    BuildContext context,
    List<MenuItem> all,
    MenuSection selected,
    double width,
  ) {
    final wide = width >= 900;
    final phone = width < 600;
    final out = all.where((i) => !i.isAvailable).length;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppTheme.rSmall),
    );

    Widget segment(String label, bool on, VoidCallback onTap) => Semantics(
      selected: on,
      button: true,
      child: Material(
        color: on ? AppTheme.sidebarBrand : Colors.transparent,
        borderRadius: BorderRadius.circular(AppTheme.rSmall - 2),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTheme.rSmall - 2),
          onTap: onTap,
          child: Container(
            height: _kControl - 8,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: on ? Colors.white : AppTheme.heading,
              ),
            ),
          ),
        ),
      ),
    );

    Widget type(String label, String? value) => segment(
      label,
      !_outOnly && _type == value,
      () => setState(() {
        _type = value;
        _outOnly = false;
      }),
    );

    final filters = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Container(
        height: _kControl,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(AppTheme.rSmall),
          border: Border.all(color: AppTheme.border),
        ),
        child: Row(
          children: [
            type('All', null),
            type('Veg', 'VEG'),
            if (all.any((i) => i.foodType == 'EGG')) type('Egg', 'EGG'),
            type('Non-veg', 'NON_VEG'),
            if (out > 0 || _outOnly)
              segment(
                'Out of stock  $out',
                _outOnly,
                () => setState(() {
                  _outOnly = !_outOnly;
                  _type = null;
                }),
              ),
          ],
        ),
      ),
    );

    final search = SizedBox(
      height: _kControl,
      child: TextField(
        controller: _search,
        onChanged: (_) => setState(() {}),
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search dishes',
          isDense: true,
          filled: true,
          fillColor: AppTheme.card,
          contentPadding: EdgeInsets.zero,
          prefixIcon: const Icon(Icons.search_rounded, size: 19),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close_rounded, size: 17),
                  onPressed: () => setState(_search.clear),
                ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppTheme.rSmall),
            borderSide: const BorderSide(color: AppTheme.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppTheme.rSmall),
            borderSide: const BorderSide(
              color: AppTheme.sidebarBrand,
              width: 1.5,
            ),
          ),
        ),
      ),
    );

    Widget action(
      IconData icon,
      String label,
      String tooltip,
      VoidCallback onTap, {
      bool primary = false,
      bool labelled = true,
    }) => Padding(
      padding: const EdgeInsets.only(left: AppTheme.s8),
      child: Tooltip(
        message: tooltip,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            backgroundColor: primary ? AppTheme.cta : AppTheme.card,
            foregroundColor: primary ? AppTheme.ctaInk : AppTheme.heading,
            side: BorderSide(color: primary ? AppTheme.cta : AppTheme.border),
            minimumSize: const Size(_kControl, _kControl),
            maximumSize: const Size(double.infinity, _kControl),
            padding: EdgeInsets.symmetric(horizontal: labelled ? 14 : 0),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: shape,
          ),
          onPressed: onTap,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18),
              if (labelled) ...[const SizedBox(width: 6), Text(label)],
            ],
          ),
        ),
      ),
    );

    final actions = [
      action(
        Icons.file_upload_outlined,
        'Import',
        'Import from Excel',
        () => showMenuImportDialog(context),
        labelled: wide,
      ),
      action(
        Icons.create_new_folder_outlined,
        'Section',
        'Add section',
        () => showSectionForm(context, ref),
        labelled: wide,
      ),
      action(
        Icons.add_rounded,
        'Add dish',
        'Add dish',
        () => showMenuItemFormPage(context, defaultCategoryId: selected.id),
        primary: true,
        labelled: !phone,
      ),
    ];

    return Padding(
      padding: const EdgeInsets.all(AppTheme.s12),
      child: wide
          ? Row(
              children: [
                SizedBox(width: 300, child: search),
                const SizedBox(width: AppTheme.s12),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: filters,
                  ),
                ),
                ...actions,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: search),
                    ...actions,
                  ],
                ),
                const SizedBox(height: AppTheme.s8),
                filters,
              ],
            ),
    );
  }
}

/// A section chip.
class _Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final bool faded;
  final VoidCallback onTap;
  const _Pill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.faded = false,
  });

  @override
  Widget build(BuildContext context) => Center(
    widthFactor: 1,
    heightFactor: 1,
    child: Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? AppTheme.sidebarBrand : AppTheme.card,
        shape: StadiumBorder(
          side: BorderSide(
            color: selected ? AppTheme.sidebarBrand : AppTheme.border,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: selected
                    ? Colors.white
                    : (faded ? AppTheme.muted : AppTheme.heading),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A section's name and every action on the section.
class _SectionHeader extends ConsumerWidget {
  final MenuSection section;
  const _SectionHeader({required this.section});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(menuViewModelProvider.notifier);
    final allOut =
        section.items.isNotEmpty && section.items.every((i) => !i.isAvailable);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.s16,
        AppTheme.s4,
        AppTheme.s8,
        AppTheme.s4,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              section.isActive
                  ? section.name
                  : '${section.name} (hidden from guests)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppTheme.heading,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
          ),
          NeuActionMenu<String>(
            actions: [
              const NeuMenuAction('add', Icons.add_rounded, 'Add item'),
              const NeuMenuAction('edit', Icons.edit_outlined, 'Edit'),
              if (section.items.isNotEmpty)
                NeuMenuAction(
                  'stock',
                  allOut ? Icons.restart_alt_rounded : Icons.block_rounded,
                  allOut ? 'Bring all back' : 'Mark all out',
                ),
              NeuMenuAction(
                'visibility',
                section.isActive
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                section.isActive ? 'Hide from guests' : 'Show to guests',
              ),
              const NeuMenuAction(
                'delete',
                Icons.delete_outline_rounded,
                'Delete',
                danger: true,
              ),
            ],
            onSelected: (v) async {
              switch (v) {
                case 'add':
                  showMenuItemFormPage(context, defaultCategoryId: section.id);
                case 'edit':
                  showSectionForm(context, ref, section: section);
                case 'stock':
                  if (allOut) {
                    vm.setSectionAvailability(section.id, true);
                    return;
                  }
                  final on = section.items.where((i) => i.isAvailable).length;
                  if (await _confirm(
                    context,
                    'Mark all $on dish${on == 1 ? '' : 'es'} in '
                        '"${section.name}" out of stock?',
                    'Mark all out',
                  )) {
                    vm.setSectionAvailability(section.id, false);
                  }
                case 'visibility':
                  vm.setSectionActive(section.id, !section.isActive);
                default:
                  if (await _confirm(
                    context,
                    'Delete the "${section.name}" section?',
                    'Delete',
                  )) {
                    vm.deleteSection(section.id);
                  }
              }
            },
          ),
        ],
      ),
    );
  }
}

Future<bool> _confirm(BuildContext context, String title, String yes) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.bg,
        title: Text(
          title,
          style: const TextStyle(color: AppTheme.heading, fontSize: 15),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(yes, style: const TextStyle(color: AppTheme.danger)),
          ),
        ],
      ),
    ) ??
    false;

/// One dish: photo, name, description and prices, with the in-stock switch at
/// the right. Tapping the row edits it. A [narrow] screen drops the empty photo
/// placeholder to give the name room.
class _DishTile extends ConsumerWidget {
  final MenuItem item;
  final bool narrow;
  const _DishTile({super.key, required this.item, required this.narrow});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(menuViewModelProvider.notifier);
    final out = !item.isAvailable;
    final ink = out || !item.isActive ? AppTheme.muted : AppTheme.heading;
    final hasPhoto = (item.image ?? '').isNotEmpty;
    final description = item.description ?? '';
    final notes = [
      if (out) 'Out of stock',
      if (!item.isActive) 'Hidden',
      if (item.trackStock) 'Stock: ${item.stockSummary}',
    ].join(' · ');
    void edit() => showMenuItemFormPage(context, item: item);

    return Material(
      color: AppTheme.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        side: BorderSide(
          color: out
              ? AppTheme.danger.withValues(alpha: 0.35)
              : AppTheme.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: edit,
        hoverColor: AppTheme.sidebarBrandWash.withValues(alpha: 0.45),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(
            children: [
              if (hasPhoto || !narrow) ...[
                _DishPhoto(item: item),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        _FoodMark(type: item.foodType),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ink,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (description.isNotEmpty)
                      Text(
                        description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.muted,
                          fontSize: 12,
                        ),
                      ),
                    const SizedBox(height: 4),
                    // Every size stays visible; they wrap rather than hide.
                    Wrap(
                      spacing: 12,
                      runSpacing: 2,
                      children: [
                        if (item.portions.isEmpty)
                          _price(null, item.price, ink),
                        for (final p in item.portions)
                          _price(p.label, p.price, ink),
                      ],
                    ),
                    if (notes.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          notes,
                          style: TextStyle(
                            color: out || item.stockSummary == 'Sold out'
                                ? AppTheme.danger
                                : AppTheme.muted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Tooltip(
                message: out ? 'Back in stock' : 'Mark out of stock',
                child: Transform.scale(
                  scale: 0.8,
                  child: Switch(
                    value: !out,
                    activeTrackColor: AppTheme.vacant,
                    onChanged: (v) => vm.setItemAvailability(item.id, v),
                  ),
                ),
              ),
              NeuRowMenu(
                onEdit: edit,
                onDelete: () async {
                  if (await _confirm(
                    context,
                    'Remove "${item.name}" from the menu?',
                    'Delete',
                  )) {
                    vm.deleteItem(item.id);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _price(String? size, num price, Color ink) => Text.rich(
    TextSpan(
      children: [
        if (size != null)
          TextSpan(
            text: '$size ',
            style: const TextStyle(color: AppTheme.muted, fontSize: 12),
          ),
        TextSpan(
          text: formatPrice(price),
          style: TextStyle(
            color: ink,
            fontWeight: FontWeight.w700,
            fontSize: 13,
          ),
        ),
      ],
    ),
  );
}

/// The Indian packaging mark: an outlined square with a dot.
class _FoodMark extends StatelessWidget {
  final String? type;
  const _FoodMark({required this.type});

  @override
  Widget build(BuildContext context) {
    final (color, label) = switch (type) {
      'NON_VEG' => (AppTheme.danger, 'Non-veg'),
      'EGG' => (AppTheme.draft, 'Egg'),
      _ => (AppTheme.vacant, 'Veg'),
    };
    return Semantics(
      label: label,
      child: Container(
        width: 14,
        height: 14,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 1.4),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

/// A square thumbnail, greyed when the dish is out. Tapping opens it large.
class _DishPhoto extends StatelessWidget {
  final MenuItem item;
  const _DishPhoto({required this.item});

  @override
  Widget build(BuildContext context) {
    const size = 56.0;
    const placeholder = ColoredBox(
      color: AppTheme.bg,
      child: SizedBox.square(
        dimension: size,
        child: Icon(Icons.restaurant_rounded, size: 22, color: AppTheme.muted),
      ),
    );
    final hasPhoto = (item.image ?? '').isNotEmpty;
    final url = '$baseUrl/menu-images/${item.image}';
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(AppTheme.rSmall),
      child: !hasPhoto
          ? placeholder
          : Image.network(
              url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: 112,
              color: item.isAvailable ? null : Colors.grey,
              colorBlendMode: item.isAvailable ? null : BlendMode.saturation,
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
    if (!hasPhoto) return image;
    return MouseRegion(
      cursor: SystemMouseCursors.zoomIn,
      child: GestureDetector(
        onTap: () => showDishPhoto(context, item.name, NetworkImage(url)),
        child: image,
      ),
    );
  }
}

/// The photo large, in a pop-up: pinch or scroll to zoom, tap outside or the
/// close button to dismiss.
Future<void> showDishPhoto(
  BuildContext context,
  String name,
  ImageProvider image,
) {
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
                  child: Image(
                    image: image,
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

Future<void> showSectionForm(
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
                        colors: [AppTheme.sidebarBrand, AppTheme.sidebarBrand],
                      ),
                      borderRadius: BorderRadius.circular(AppTheme.rSmall + 2),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x330B2E5C),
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
                style: TextStyle(color: AppTheme.sidebarBrand, fontSize: 12),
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
