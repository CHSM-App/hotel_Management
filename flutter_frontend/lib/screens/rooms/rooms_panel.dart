import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constant.dart';
import '../../domain/models/room.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'add_room_page.dart';
import 'room_form_pieces.dart';
import '../../widgets/adaptive_grid.dart';

/// The room grid — same cards the web "Rooms" tab shows. Tapping a card's
/// photo opens it full-screen; tapping anywhere else edits the room.
///
/// Search is held here rather than in the view model — it never leaves the
/// screen and never touches the server, so state that only this widget's own
/// build reads has no business surviving a rebuild of something else.
class RoomsPanel extends ConsumerStatefulWidget {
  const RoomsPanel({super.key});

  @override
  ConsumerState<RoomsPanel> createState() => _RoomsPanelState();
}

class _RoomsPanelState extends ConsumerState<RoomsPanel> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<RoomListing> _filtered(List<RoomListing> rooms) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return rooms;
    return rooms.where((r) {
      final hay = '${r.roomNumber} ${r.category.name} ${r.floor ?? ''}'.toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(roomsViewModelProvider);
    final allRooms = state.rooms;
    final rooms = _filtered(allRooms);
    final noCategories = state.categories.isEmpty;
    final searching = _query.isNotEmpty;

    return Stack(
      fit: StackFit.expand,
      children: [
        RefreshIndicator(
          onRefresh: () => ref.read(roomsViewModelProvider.notifier).loadAll(),
          color: AppTheme.accent,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: AppTheme.pageMaxWidth(context)),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.s16,
                  AppTheme.s4,
                  AppTheme.s16,
                  96,
                ),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  if (noCategories)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppTheme.s12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppTheme.s16,
                          vertical: AppTheme.s12,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.warningWash,
                          borderRadius: BorderRadius.circular(AppTheme.rSmall),
                          border: Border.all(
                            color: AppTheme.warningInk.withValues(alpha: 0.25),
                          ),
                        ),
                        child: const Text(
                          'Please set up the price chart before adding rooms.',
                          style: TextStyle(color: AppTheme.heading, fontSize: 14),
                        ),
                      ),
                    ),
                  Container(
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
                            size: 15,
                            color: AppTheme.accent,
                          ),
                        ),
                        const SizedBox(width: AppTheme.s8),
                        Expanded(
                          child: TextField(
                            controller: _search,
                            onChanged: (v) => setState(() => _query = v),
                            style: const TextStyle(
                              color: AppTheme.heading,
                              fontSize: 14,
                            ),
                            decoration: const InputDecoration(
                              hintText: 'Search room, category, floor',
                              hintStyle: TextStyle(color: AppTheme.muted, fontSize: 14),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(vertical: 10),
                            ),
                          ),
                        ),
                        if (_query.isNotEmpty)
                          GestureDetector(
                            onTap: () => setState(() {
                              _search.clear();
                              _query = '';
                            }),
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
                  ),
                  const SizedBox(height: AppTheme.s16),
                  Row(
                    children: [
                      Icon(Icons.meeting_room_outlined, size: 15, color: AppTheme.muted),
                      const SizedBox(width: 6),
                      Text(
                        searching
                            ? '${rooms.length} of ${allRooms.length} room${allRooms.length == 1 ? '' : 's'}'
                            : '${allRooms.length} room${allRooms.length == 1 ? '' : 's'}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppTheme.s12),
                  if (allRooms.isEmpty)
                    const NeuNotice(
                      icon: Icons.bed_rounded,
                      message: 'No rooms yet. Add your first room to start\n'
                          'filling the chart.',
                    )
                  else if (rooms.isEmpty)
                    const NeuNotice(
                      icon: Icons.search_off_rounded,
                      message: 'Nothing matches that search.',
                    )
                  else
                    AdaptiveGrid(
                      minTileWidth: AppTheme.isDesktop(context) ? 540 : 460,
                      children: [
                        for (final room in rooms) _RoomCard(room: room),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          right: AppTheme.s16,
          bottom: AppTheme.s16,
          child: FloatingActionButton(
            backgroundColor: AppTheme.ctaBg(context),
            foregroundColor: AppTheme.ctaFg(context),
            onPressed: noCategories
                ? null
                : () => showAddRoomPage(context, categories: state.categories),
            child: const Icon(Icons.add_rounded),
          ),
        ),
      ],
    );
  }
}

class _RoomCard extends ConsumerStatefulWidget {
  final RoomListing room;

  const _RoomCard({required this.room});

  @override
  ConsumerState<_RoomCard> createState() => _RoomCardState();
}

class _RoomCardState extends ConsumerState<_RoomCard> {
  bool _down = false;

  RoomListing get room => widget.room;

  String? get _bedSummary {
    if (room.beds.isEmpty) return null;
    const labels = {
      'SINGLE': 'Single',
      'DOUBLE': 'Double',
      'QUEEN': 'Queen',
      'KING': 'King',
    };
    return room.beds.map((b) => '${b.count} ${labels[b.size] ?? b.size}').join(' + ');
  }

  String? get _bathroomLabel => switch (room.bathroomType) {
    'ATTACHED' => 'Attached bathroom',
    'COMMON' => 'Common bathroom',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    // Read at arm's length on a monitor, so a step up from the phone's sizes.
    final desktop = AppTheme.isDesktop(context);
    return GestureDetector(
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: () => showRoomFormSheet(
        context,
        categories: ref.read(roomsViewModelProvider).categories,
        room: room,
      ),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 120),
        opacity: _down ? 0.85 : 1,
        child: NeuCard(
          padding: const EdgeInsets.all(AppTheme.s12),
          radius: AppTheme.rMedium,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CoverImage(
                room: room,
                size: desktop ? 96 : 72,
                onToggleActive: () => _confirmToggleActive(context, ref),
              ),
              const SizedBox(width: AppTheme.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Room ${room.roomNumber}',
                                style: TextStyle(
                                  color: AppTheme.heading,
                                  fontWeight: FontWeight.w700,
                                  fontSize: desktop ? 18 : 15,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 3),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.accent.withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  room.category.name,
                                  style: TextStyle(
                                    color: AppTheme.accent,
                                    fontWeight: FontWeight.w600,
                                    fontSize: desktop ? 13 : 11,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppTheme.s8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              formatPrice(room.price),
                              style: TextStyle(
                                color: AppTheme.heading,
                                fontWeight: FontWeight.w700,
                                fontSize: desktop ? 19 : 15,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'per night',
                              style: TextStyle(
                                color: AppTheme.muted,
                                fontSize: desktop ? 13 : 10,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                        NeuRowMenu(
                          onEdit: () => showRoomFormSheet(
                            context,
                            categories: ref.read(roomsViewModelProvider).categories,
                            room: room,
                          ),
                          onDelete: () => _confirmDelete(context, ref),
                        ),
                      ],
                    ),
                    SizedBox(height: desktop ? 10 : 6),
                    Wrap(
                      spacing: desktop ? 8 : 6,
                      runSpacing: desktop ? 6 : 4,
                      children: [
                        if (room.floor != null && room.floor!.isNotEmpty)
                          _Chip(Icons.layers_outlined, room.floor!.trim()),
                        if (room.isDormitory) ...[
                          _Chip(
                            Icons.groups_outlined,
                            room.dormitoryBeds.isEmpty
                                ? 'Dormitory'
                                : 'Dormitory · ${room.dormitoryBeds.length} bed${room.dormitoryBeds.length == 1 ? '' : 's'}',
                          ),
                          if (room.dormitoryGender != null)
                            _Chip(Icons.wc_outlined, dormitoryGenderLabel[room.dormitoryGender!] ?? room.dormitoryGender!),
                          if (room.dormitoryIsAc != null)
                            _Chip(Icons.ac_unit_outlined, dormitoryAcLabel[room.dormitoryIsAc!] ?? room.dormitoryIsAc!),
                        ] else ...[
                          if (_bedSummary != null) _Chip(Icons.bed_outlined, _bedSummary!),
                          if (room.maxOccupancy != null)
                            _Chip(Icons.people_alt_outlined, 'Max ${room.maxOccupancy}'),
                        ],
                        if (_bathroomLabel != null) _Chip(Icons.bathtub_outlined, _bathroomLabel!),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Tapping the Active/Inactive badge on the photo — the same spot the web
  /// room card puts it — asks to flip just that one flag, separately from
  /// the fuller delete sheet which also offers a permanent delete.
  Future<void> _confirmToggleActive(BuildContext context, WidgetRef ref) async {
    final activating = !room.isActive;
    final tint = activating ? AppTheme.vacant : AppTheme.danger;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: AppTheme.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.rLarge),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.s24,
            AppTheme.s24,
            AppTheme.s24,
            AppTheme.s16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  activating
                      ? Icons.power_settings_new_rounded
                      : Icons.visibility_off_rounded,
                  color: tint,
                  size: 24,
                ),
              ),
              const SizedBox(height: AppTheme.s16),
              Text(
                '${activating ? 'Activate' : 'Deactivate'} room ${room.roomNumber}?',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.heading,
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: AppTheme.s8),
              Text(
                activating
                    ? 'Make it available for new bookings again.'
                    : 'Hide it from new bookings, but keep its history.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.muted,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: AppTheme.s24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context, false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.text,
                        side: const BorderSide(color: AppTheme.shadowDark),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppTheme.s12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(context, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: tint,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      child: Text(
                        activating ? 'Activate' : 'Deactivate',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (sure != true || !context.mounted) return;

    final ok = await ref
        .read(roomsViewModelProvider.notifier)
        .setRoomActive(room.id, activating);
    if (!context.mounted) return;
    if (!ok) {
      _say(context, ref.read(roomsViewModelProvider).error ?? 'Could not update this room.');
    }
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: AppTheme.card,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: AppTheme.danger.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.delete_outline_rounded, size: 28, color: AppTheme.danger),
              ),
              const SizedBox(height: 16),
              Text(
                'Delete room ${room.roomNumber}?',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.heading,
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                room.isActive
                    ? 'Deactivate to hide it from new bookings but keep its history, or delete it permanently. '
                        "Permanent delete can't be undone and only works if it has no bookings."
                    : 'Activate to make it available for bookings again, or delete it permanently. '
                        "Permanent delete can't be undone and only works if it has no bookings.",
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.muted, fontSize: 14, height: 1.4),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.danger,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => Navigator.pop(context, 'delete'),
                  child: const Text('Permanently delete'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.heading,
                    side: const BorderSide(color: AppTheme.border),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => Navigator.pop(context, 'deactivate'),
                  child: Text(room.isActive ? 'Deactivate' : 'Activate'),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel', style: TextStyle(color: AppTheme.muted)),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !context.mounted) return;

    final vm = ref.read(roomsViewModelProvider.notifier);
    final ok = choice == 'delete'
        ? await vm.deleteRoom(room.id)
        : await vm.setRoomActive(room.id, !room.isActive);
    if (!context.mounted) return;
    if (!ok) {
      _say(context, ref.read(roomsViewModelProvider).error ?? 'Could not update this room.');
    }
  }

  void _say(BuildContext context, String message) =>
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: AppTheme.heading),
      );
}

/// The room's photo as a small square thumbnail alongside the card's details
/// — compact rather than a full-width banner, with a count badge when there
/// is more than one photo. A room with no photo yet gets a placeholder
/// rather than collapsing to a bare text card.
class _CoverImage extends StatelessWidget {
  final RoomListing room;
  final double size;
  final VoidCallback onToggleActive;

  const _CoverImage({
    required this.room,
    required this.size,
    required this.onToggleActive,
  });

  @override
  Widget build(BuildContext context) {
    final desktop = AppTheme.isDesktop(context);
    final hasPhoto = room.images.isNotEmpty;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppTheme.rSmall),
      child: SizedBox(
        height: size,
        width: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasPhoto)
              // Wins over the card's own tap. A room with no photo falls
              // through to the card.
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => showDialog<void>(context: context, builder: (_) => _RoomPhotos(room: room)),
                  child: Image.network(
                    _photoUrl(room.images.first),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => _CoverPlaceholder(roomNumber: room.roomNumber),
                  ),
                ),
              )
            else
              _CoverPlaceholder(roomNumber: room.roomNumber),

            if (room.images.length > 1)
              Positioned(
                right: 3,
                bottom: 3,
                child: IgnorePointer(child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${room.images.length}',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: desktop ? 11 : 9,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )),
              ),

            // Tappable status badge over the photo — the same spot and the
            // same one-tap toggle the web room card's own "Active"/"Inactive"
            // badge offers, rather than a dot too small to read or hit.
            Positioned(
              left: 2,
              top: 2,
              child: GestureDetector(
                onTap: onToggleActive,
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: desktop ? 7 : 4, vertical: desktop ? 2.5 : 1.5),
                  decoration: BoxDecoration(
                    color: room.isActive ? AppTheme.vacant : AppTheme.muted,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    room.isActive ? 'Active' : 'Inactive',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: desktop ? 10.5 : 7.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _photoUrl(RoomImage image) => '$baseUrl/room-images/${image.filename}';

/// A room's photos full-screen: pinch or scroll to zoom; swipe, the arrows or
/// the arrow keys to move between them. Esc or the cross closes it.
class _RoomPhotos extends StatefulWidget {
  final RoomListing room;

  const _RoomPhotos({required this.room});

  @override
  State<_RoomPhotos> createState() => _RoomPhotosState();
}

class _RoomPhotosState extends State<_RoomPhotos> {
  final _pages = PageController();
  int _index = 0;

  List<RoomImage> get _images => widget.room.images;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int index) {
    if (index < 0 || index >= _images.length) return;
    _pages.animateToPage(index, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  Widget _arrow(IconData icon, String tip, int target) => IconButton.filled(
    tooltip: tip,
    style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
    onPressed: () => _go(target),
    icon: Icon(icon, size: 28),
  );

  @override
  Widget build(BuildContext context) {
    final many = _images.length > 1;
    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(_index - 1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(_index + 1),
        },
        child: Focus(
          autofocus: true,
          child: SafeArea(
            child: Stack(
              children: [
                PageView.builder(
                  controller: _pages,
                  itemCount: _images.length,
                  onPageChanged: (i) => setState(() => _index = i),
                  itemBuilder: (_, i) => InteractiveViewer(
                    maxScale: 4,
                    child: Image.network(
                      _photoUrl(_images[i]),
                      fit: BoxFit.contain,
                      width: double.infinity,
                      height: double.infinity,
                      loadingBuilder: (_, child, progress) => progress == null
                          ? child
                          : const Center(child: CircularProgressIndicator(color: Colors.white)),
                      errorBuilder: (_, __, ___) => const Center(
                        child: Text('Could not load this photo.', style: TextStyle(color: Colors.white70)),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: AppTheme.s16,
                  top: AppTheme.s16,
                  child: Text(
                    'Room ${widget.room.roomNumber}${many ? '  ·  ${_index + 1} of ${_images.length}' : ''}',
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                Positioned(
                  right: AppTheme.s8,
                  top: AppTheme.s8,
                  child: IconButton.filled(
                    tooltip: 'Close',
                    style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
                if (many && _index > 0)
                  Positioned(
                    left: AppTheme.s8,
                    top: 0,
                    bottom: 0,
                    child: Center(child: _arrow(Icons.chevron_left_rounded, 'Previous photo', _index - 1)),
                  ),
                if (many && _index < _images.length - 1)
                  Positioned(
                    right: AppTheme.s8,
                    top: 0,
                    bottom: 0,
                    child: Center(child: _arrow(Icons.chevron_right_rounded, 'Next photo', _index + 1)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  final String roomNumber;

  const _CoverPlaceholder({required this.roomNumber});

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppTheme.accent.withValues(alpha: 0.14),
            AppTheme.accent.withValues(alpha: 0.05),
          ],
        ),
      ),
      child: Text(
        roomNumber,
        style: TextStyle(
          color: AppTheme.accent,
          fontWeight: FontWeight.w700,
          fontSize: AppTheme.isDesktop(context) ? 20 : 15,
        ),
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final IconData icon;
  final String label;

  const _Chip(this.icon, this.label);

  @override
  Widget build(BuildContext context) {
    final desktop = AppTheme.isDesktop(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: desktop ? 10 : 7, vertical: desktop ? 5 : 3),
      decoration: BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.circular(999),
        border: desktop ? Border.all(color: AppTheme.border) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: desktop ? 15 : 10.5, color: desktop ? AppTheme.accent : AppTheme.muted),
          SizedBox(width: desktop ? 5 : 3.5),
          // A long bed list shortens rather than spilling out of the card.
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: desktop ? AppTheme.heading : AppTheme.text,
                fontSize: desktop ? 13 : 10,
                fontWeight: desktop ? FontWeight.w500 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
