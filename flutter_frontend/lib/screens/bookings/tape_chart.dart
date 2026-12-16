import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/draft.dart';
import '../../domain/models/tape_chart.dart';
import '../../core/push/push_service.dart';
import '../../main.dart';
import 'register_screen.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/booking_viewmodel.dart';
import '../../widgets/format.dart';
import '../theme.dart';
import '../rooms/quotation_screen.dart';
import 'booking_detail_screen.dart';
import 'tape_quick_peek_sheet.dart';
import 'take_booking_screen.dart';
import '../../widgets/ota_widgets.dart';

/// The housekeeping statuses that mean "do not hand this room over yet", in
/// the desk's words — mirrors NOT_READY in Bookings.jsx. Ready and Occupied
/// are left out: the chart already says those on its own.
const _kNotReadyLabel = {
  'DIRTY': 'Needs cleaning',
  'CLEANING': 'Being cleaned',
  'OUT_OF_ORDER': 'Under repair',
};

/// Mirrors `--tape-notready` in tapeChart.css — the one colour every not-
/// ready state (dirty, cleaning, under repair) shares on the web chart.
const _kTapeNotReadyColor = Color(0xFF8B5E3C);

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// The tape chart: every room down the side, the chosen nights across the
/// top, coloured tiles where a stay covers a night.
///
/// The web version draws thirty columns across every category at once, which
/// a phone has no room for. This one instead shows a short window — a week by
/// default — that pages left and right, and keeps the room column pinned so a
/// long scroll never loses track of which row is which.
class TapeChart extends ConsumerStatefulWidget {
  const TapeChart({super.key});

  @override
  ConsumerState<TapeChart> createState() => _TapeChartState();
}

class _TapeChartState extends ConsumerState<TapeChart>
    with WidgetsBindingObserver, RouteAware {
  final _vScroll = ScrollController();

  /// Guards against a single drag past an edge firing [growPast] or
  /// [growFuture] many times over — one continuous overscroll emits a
  /// notification per frame.
  bool _growingPast = false;
  bool _growingFuture = false;

  /// The date header and every category's grid all scroll horizontally
  /// together, but each room row is its own draggable surface — several
  /// interactive views cannot safely share one `ScrollController` (only one
  /// of them can actually be mid-drag at a time), so this mirrors one row's
  /// drag onto every other row and the header instead of attaching them all
  /// to the same controller.
  final _hSync = _HorizontalSync();

  /// The current tile width, kept from the last build's `LayoutBuilder` so
  /// [_growPast]'s scroll compensation can convert prepended days into
  /// pixels without a `LayoutBuilder` of its own.
  double _tile = 40;

  /// A desktop-sized window (see [build]): the whole month is fitted to the
  /// width, rows are compact, and a toolbar with the status legend sits above.
  bool _desktop = false;

  /// Width the nights should fill (desktop) — see [_fillWindow].
  double _viewportW = 0;

  /// Bookings the desk has parked half-finished — what the toolbar's Drafts
  /// button lists. Refreshed on open and whenever a pushed page returns.
  List<BookingDraft> _drafts = const [];

  Future<void> _loadDrafts() async {
    try {
      final rows = await ref.read(bookingUsecaseProvider).drafts();
      if (mounted) setState(() => _drafts = rows);
    } catch (_) {
      // Quiet: the button just shows no count.
    }
  }

  Future<void> _showDrafts() async {
    await _loadDrafts();
    if (!mounted) return;
    // The dialog is a route too; its close must not snap the chart to today.
    _suppressSnapToToday = true;
    final picked = await showDialog<BookingDraft>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: AppTheme.bg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.rLarge)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 560),
          child: Padding(
            padding: const EdgeInsets.all(AppTheme.s16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Draft bookings',
                        style: TextStyle(color: AppTheme.heading, fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(dialogContext).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.s4),
                if (_drafts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: AppTheme.s24),
                    child: Center(
                      child: Text('No drafts parked.', style: TextStyle(color: AppTheme.muted)),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _drafts.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final d = _drafts[i];
                        final where = [
                          if ((d.roomNumber ?? '').isNotEmpty) 'Room ${d.roomNumber}',
                          if ((d.checkInDate ?? '').isNotEmpty)
                            '${formatIsoDate(d.checkInDate!)}${(d.checkOutDate ?? '').isNotEmpty ? ' → ${formatCheckOut(d.checkOutDate)}' : ''}',
                        ].join(' · ');
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.edit_note_rounded, color: AppTheme.draft),
                          title: Text(
                            (d.guestName ?? '').isEmpty ? 'Unnamed guest' : d.guestName!,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(where.isEmpty ? 'No room or dates yet' : where),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => Navigator.of(dialogContext).pop(d),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (picked != null && mounted) await _openDraft(context, picked.id);
  }

  /// Set once the window opened for today (see [_openingNight]) is on screen,
  /// so later rebuilds (a search hit, a chip tap, the chart regrowing past an
  /// edge) never yank the desk's own scroll position back.
  bool _scrolledToToday = false;

  /// True only for the instant [_jumpToToday] is actually moving every
  /// strip — landing on today leaves little or nothing before the view,
  /// which sits inside [_growWithinPx] of the left edge, so the
  /// jump's own scroll notification would otherwise read as a near-edge
  /// drag and immediately fire [_handleNearEdge], growing the window
  /// further into the past and fighting the very position the jump just
  /// landed on. `jumpTo` dispatches its notification synchronously, so
  /// setting this immediately before the jump and clearing it right after
  /// brackets exactly that one dispatch.
  bool _jumpingToToday = false;

  /// The one tile a quick-peek pick is currently pointing at — the app's
  /// equivalent of the web tape chart's own `flash` state (`Bookings.jsx`'s
  /// `jumpToStay`). Both null outside the ~3s a pick stays lit.
  int? _flashBookingId;
  int? _flashRoomId;
  Timer? _flashTimer;

  /// Rooms housekeeping says are not ready right now, by room id — mirrors
  /// Bookings.jsx's own `notReady` state. Empty until the board answers, and
  /// for good at a property without Housekeeping, where the request fails
  /// and the chart simply shows nothing extra.
  Map<int, ({String label, String note})> _notReady = const {};
  Timer? _hkTimer;

  Future<void> _loadNotReady() async {
    try {
      final rooms = await ref.read(housekeepingUsecaseProvider).rooms();
      if (!mounted) return;
      setState(() {
        _notReady = {
          for (final r in rooms)
            if (_kNotReadyLabel[r.status] != null)
              r.id: (label: _kNotReadyLabel[r.status]!, note: r.status == 'OUT_OF_ORDER' ? (r.outOfOrderNote ?? '') : ''),
        };
      });
    } catch (_) {
      // Silent, same as the web: a property without Housekeeping simply
      // shows nothing extra on the chart.
    }
  }

  /// Nights kept in view to the left of today.
  int get _leadDays => _desktop ? 4 : 1;

  /// The first night of the window the chart opens on. The window itself starts
  /// here, so today is in place from the first frame — loading from the 1st
  /// and scrolling afterwards showed today at the far right, then jumped.
  DateTime get _openingNight {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day - _leadDays);
  }

  /// One key per category band, so a chip tap can scroll straight to it — the
  /// same jump the web tape chart's own category chips do.
  final Map<String, GlobalKey> _sectionKeys = {};

  GlobalKey _keyFor(String category) =>
      _sectionKeys.putIfAbsent(category, () => GlobalKey());

  /// Whichever category band sits just below the pinned header right now —
  /// kept in step with [_vScroll] so the chip strip highlights the section
  /// actually on screen while dragging, not only the one last tapped. Mirrors
  /// [_DateHeaderState._onScroll]'s own sticky-month tracking, just reading
  /// the vertical controller's position against each band's key instead of
  /// the horizontal one's offset against a tile width.
  ///
  /// A notifier rather than a `setState` field: crossing a band boundary
  /// mid-scroll used to rebuild the entire chart (every room row) just to
  /// repaint one highlighted chip. Only the chip strip listens now.
  final _activeCategory = ValueNotifier<String?>(null);

  /// First and last night currently on screen (desktop) — the toolbar shows
  /// it as "start – end" instead of just a month name.
  bool _searchOpen = false;
  final _visibleRange = ValueNotifier<(DateTime, DateTime)?>(null);

  /// [BookingState.chartSections] regroups every booking on each read, and
  /// the scroll listener below reads it every frame — so it is memoised per
  /// loaded chart. It also keeps the [ChartRoom] instances stable, which is
  /// what lets their parsed-date cache survive between frames.
  Object? _sectionsFor;
  List<ChartSection> _sections = const [];

  List<ChartSection> _sectionsOf(BookingState state) {
    final data = state.chart.valueOrNull;
    if (!identical(data, _sectionsFor)) {
      _sectionsFor = data;
      _sections = state.chartSections;
    }
    return _sections;
  }

  /// True for the span of a chip-triggered [_jumpToKey] animation — guards
  /// [_updateActiveCategoryFromScroll] against overwriting the chip that was
  /// actually tapped with a stale read of its own in-flight scroll. Each
  /// frame of that animation fires the scroll listener before this frame's
  /// layout has repositioned the section boxes for the new offset, so a mid-
  /// flight read sees last frame's positions — often still naming the
  /// category being scrolled *away* from — and was winning the race against
  /// [_jumpTo]'s own immediate `setState`, landing the highlight back on the
  /// old chip once the animation settled with nothing left to correct it.
  bool _jumpingToChip = false;

  void _updateActiveCategoryFromScroll() {
    if (_jumpingToChip) return;
    if (!mounted || !_vScroll.hasClients) return;
    final sections = _sectionsOf(ref.read(bookingViewModelProvider));
    if (sections.isEmpty) return;
    final viewportBox = _scrollViewKey.currentContext?.findRenderObject();
    if (viewportBox is! RenderBox || !viewportBox.attached) return;
    final headerHeight = _DateHeaderDelegate.heightFor(sections.length > 1, datesPinned: !_desktop);
    // The active section is the band at the top of the chart: the first one
    // still reaching below the pinned header. Every band can scroll up there
    // (see the last band's minimum height in [_buildBody]).
    String? found;
    for (final section in sections) {
      final box = _sectionKeys[section.categoryName]?.currentContext
          ?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: viewportBox).dy;
      if (top + box.size.height > headerHeight + 40) {
        found = section.categoryName;
        break;
      }
    }
    found ??= sections.last.categoryName;
    _activeCategory.value = found;
  }

  /// Anchors the vertical `CustomScrollView` so a chip jump can measure a
  /// section's actual painted position instead of asking `Scrollable.
  /// ensureVisible` to work it out — that call walks every ancestor
  /// `Scrollable` it finds, which picks up the chip strip's own horizontal
  /// one too and fights [_CategoryChipsState._revealChip] over it. Measuring
  /// the section's own on-screen position and correcting it by the pinned
  /// header's *declared* extent ([_DateHeaderDelegate.heightFor], the number
  /// the sliver layout actually reserves) sidesteps that entirely — the
  /// header's inner content sits in an `OverflowBox` and can paint a little
  /// taller or shorter than that declared height, so the correction must use
  /// the declared number, not whatever the header's content box measures.
  final _scrollViewKey = GlobalKey();

  /// One key per room row, so a quick-peek pick can scroll straight to it —
  /// the same jump a category chip tap does, just landing on a row instead
  /// of a whole band.
  final Map<int, GlobalKey> _roomKeys = {};

  GlobalKey _roomKeyFor(int roomId) =>
      _roomKeys.putIfAbsent(roomId, () => GlobalKey());

  // A chip tap already names the category the desk wants highlighted — set
  // it immediately rather than waiting on [_updateActiveCategoryFromScroll]
  // to notice the destination once the jump settles. That scroll-driven
  // detector only got nudged by the unrelated 30s housekeeping poll
  // ([_hkTimer]) causing a stray rebuild, which is why the highlight used to
  // lag a tap by up to a minute instead of switching the instant it's tapped.
  void _jumpTo(String category) {
    _activeCategory.value = category;
    _jumpToKey(_sectionKeys[category], isChipTap: true, debugLabel: category);
  }

  void _jumpToKey(
    GlobalKey? key, {
    bool isChipTap = false,
    String? debugLabel,
  }) {
    if (!_vScroll.hasClients) {
      debugPrint('[chip-debug] $debugLabel: no vScroll clients, bailing');
      return;
    }
    final targetBox = key?.currentContext?.findRenderObject();
    final viewportBox = _scrollViewKey.currentContext?.findRenderObject();
    if (targetBox is! RenderBox || !targetBox.attached) {
      debugPrint('[chip-debug] $debugLabel: no targetBox, bailing');
      return;
    }
    if (viewportBox is! RenderBox || !viewportBox.attached) {
      debugPrint('[chip-debug] $debugLabel: no viewportBox, bailing');
      return;
    }
    // The section's current distance from the top of the scroll view as
    // actually painted right now.
    final sectionTop = targetBox
        .localToGlobal(Offset.zero, ancestor: viewportBox)
        .dy;
    // What the pinned header sliver actually reserves in the scroll layout —
    // not whatever its `OverflowBox`'d content happens to measure, which can
    // paint a few pixels taller or shorter and would otherwise leave the
    // target landing partly under (or with a gap below) the pinned header.
    final headerHeight = _DateHeaderDelegate.heightFor(
      _sectionsOf(ref.read(bookingViewModelProvider)).length > 1,
      datesPinned: !_desktop,
    );
    final rawTarget = _vScroll.offset + sectionTop - headerHeight;
    final target = rawTarget.clamp(
      _vScroll.position.minScrollExtent,
      _vScroll.position.maxScrollExtent,
    );
    // A short trailing band (a one-room Dormitory, say) can't be scrolled
    // far enough to tuck its own top under the header — there just isn't
    // enough content below it left to scroll past, so the clamp above cuts
    // the jump short and an earlier, taller band is still what's sitting
    // under the header when the animation settles. Re-deriving the active
    // chip from scroll position in that case would overrule the very tap
    // that triggered the jump, so skip that recompute whenever the target
    // got clamped and just trust the tapped category [_jumpTo] already set.
    final clamped = target != rawTarget;
    debugPrint('[chip-debug] $debugLabel: rawTarget=$rawTarget target=$target '
        'clamped=$clamped offset=${_vScroll.offset} '
        'max=${_vScroll.position.maxScrollExtent}');
    if (isChipTap) _jumpingToChip = true;
    _vScroll
        .animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        )
        .whenComplete(() {
          debugPrint('[chip-debug] $debugLabel: animateTo complete, '
              'isChipTap=$isChipTap clamped=$clamped '
              'activeCategory=${_activeCategory.value}');
          if (!isChipTap) return;
          _jumpingToChip = false;
          // One settled read once the boxes have actually laid out at the
          // landed offset, so dragging away afterward still tracks whatever
          // chip the chart is really showing.
          if (mounted) _updateActiveCategoryFromScroll();
        });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _vScroll.addListener(_updateActiveCategoryFromScroll);
    _snapToToday();
    _loadNotReady();
    _loadDrafts();
    // A room cleaned upstairs turns green here without a refresh — mirrors
    // the web chart's own 30s poll.
    _hkTimer = Timer.periodic(const Duration(seconds: 30), (_) => _loadNotReady());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) routeObserver.subscribe(this, route);
  }

  /// Re-centres the chart on today and clears the auto-scroll guard so the
  /// usual scroll-to-today logic in [_buildBody] fires again — used on first
  /// open and every time the desk comes back to this screen, whether that's
  /// from a pushed screen closing or the whole app returning from the
  /// background, so a stale scroll position or a day boundary crossed while
  /// away never leaves today off-screen.
  void _snapToToday() {
    _scrolledToToday = false;
    // After the first build, which is what settles [_desktop].
    Future.microtask(() async {
      if (!mounted) return;
      await ref.read(bookingViewModelProvider.notifier).resetChartFrom(_openingNight);
    });
  }

  /// Set right before the quick-peek dialog opens so the `didPopNext` its own
  /// close fires below doesn't re-snap the chart to today — that dialog is a
  /// route too, and [RouteObserver] can't tell its close apart from a real
  /// page (booking a room, opening a stay) returning. Picking a room or an
  /// upcoming stay from it deliberately scrolls the chart elsewhere
  /// ([_flashRoom]); a same-frame reset back to today would just outrace
  /// that jump and strand the chart on today's date instead of the one
  /// picked.
  bool _suppressSnapToToday = false;

  /// Called when a screen pushed on top of this one (booking a room, opening
  /// a stay, or the quick-peek dialog) is popped and the tape chart is
  /// visible again.
  @override
  void didPopNext() {
    if (_suppressSnapToToday) {
      _suppressSnapToToday = false;
      return;
    }
    if (mounted) {
      _loadDrafts();
      setState(_snapToToday);
    }
  }

  // Returning to the app (alt-tab, another window) deliberately does nothing:
  // re-snapping to today reset the window and made today flash at the far right
  // before jumping left, and it threw away where the desk had scrolled to. The
  // chart now stays exactly where it was left. Today is still the landing spot
  // on first open and when coming back from a pushed screen ([didPopNext]).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {}

  /// Jumps every strip back to today, [_leadDays] in from the left. If the
  /// loaded window doesn't reach that far back, this reopens it instead.
  void _scrollToToday() {
    final dates = ref.read(bookingViewModelProvider).chartDates;
    final index = dates.indexWhere((d) => _isSameDay(d, DateTime.now()));
    if (index >= _leadDays) {
      _jumpToToday((index - _leadDays) * _tile);
    } else {
      _scrolledToToday = false;
      ref.read(bookingViewModelProvider.notifier).resetChartFrom(_openingNight);
    }
  }

  /// The one place every landing-on-today jump goes through, so the
  /// near-edge suppression in [_jumpingToToday] always brackets it.
  void _jumpToToday(double offset) {
    _jumpingToToday = true;
    _hSync.jumpAllTo(offset);
    _jumpingToToday = false;
  }

  static const _growWithinPx = 90.0;

  /// With small square boxes a month no longer reaches across a wide window,
  /// so the loaded range is extended (once per shortfall) until the nights
  /// fill it and then some — otherwise the grid would stop short and leave an
  /// empty strip, with nothing to scroll.
  void _fillWindow(int days, double tile, [double lead = 0]) {
    if (_growingFuture || _viewportW <= 0) return;
    if (days * tile >= lead + _viewportW + 4 * tile) return;
    _growingFuture = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _growingFuture = false;
        return;
      }
      ref.read(bookingViewModelProvider.notifier).growFuture().whenComplete(() => _growingFuture = false);
    });
  }

  /// The toolbar arrows: slide one screenful instead of swapping the window.
  /// Near either end the window is grown first (as a drag would), then the
  /// slide runs over the new nights.
  Future<void> _pageChart(int dir) async {
    var c = _hSync.lead;
    if (c == null) return;
    final vp = c.position.viewportDimension;
    final vm = ref.read(bookingViewModelProvider.notifier);
    // Grow (up to three pages) until a whole screenful lies ahead, waiting a
    // frame each time for the new nights to be laid out.
    for (var i = 0; i < 3; i++) {
      c = _hSync.lead;
      if (c == null || !mounted) return;
      final room = dir > 0 ? c.position.maxScrollExtent - c.offset : c.offset;
      if (room >= vp + _tile * 3) break;
      if (dir > 0) {
        if (_growingFuture) break;
        _growingFuture = true;
        vm.growFuture().whenComplete(() => _growingFuture = false);
        await WidgetsBinding.instance.endOfFrame;
      } else {
        if (_growingPast) break;
        _growingPast = true;
        final before = ref.read(bookingViewModelProvider).chartFrom;
        vm.growPast().whenComplete(() => _growingPast = false);
        final added = before.difference(ref.read(bookingViewModelProvider).chartFrom).inDays;
        if (added <= 0) break;
        await WidgetsBinding.instance.endOfFrame;
        _hSync.shiftAllBy(added * _tile);
      }
    }
    c = _hSync.lead;
    if (c == null || !mounted) return;
    // Whole nights: the one at the far edge becomes the first after a forward
    // click, and the first becomes the last going back.
    final count = (vp / _tile).floor().clamp(2, 1000);
    final first = (c.offset / _tile).round();
    await c.animateTo(
      ((first + dir * (count - 1)) * _tile).clamp(0.0, c.position.maxScrollExtent),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeInOutCubic,
    );
  }

  void _handleNearEdge(ScrollMetrics metrics, bool towardEnd) {
    if (_jumpingToToday) return;
    if (towardEnd) {
      if (_growingFuture) return;
      _growingFuture = true;
      ref
          .read(bookingViewModelProvider.notifier)
          .growFuture()
          .whenComplete(() => _growingFuture = false);
      return;
    }
    if (_growingPast) return;
    _growingPast = true;
    final beforeFrom = ref.read(bookingViewModelProvider).chartFrom;
    ref
        .read(bookingViewModelProvider.notifier)
        .growPast()
        .whenComplete(() => _growingPast = false);
    // The chart's own `chartFrom` moves synchronously, ahead of the network
    // fetch it kicks off — so by the next frame the header and every row
    // already carry the earlier nights. Nudging the scroll offset there,
    // rather than after the fetch resolves, keeps the nights the desk was
    // already looking at in place instead of letting them jump to the newly
    // opened start for the length of the fetch.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final afterFrom = ref.read(bookingViewModelProvider).chartFrom;
      final addedDays = beforeFrom.difference(afterFrom).inDays;
      if (addedDays > 0) _hSync.shiftAllBy(addedDays * _tile);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    routeObserver.unsubscribe(this);
    _flashTimer?.cancel();
    _hkTimer?.cancel();
    _vScroll.removeListener(_updateActiveCategoryFromScroll);
    _vScroll.dispose();
    _activeCategory.dispose();
    _visibleRange.dispose();
    _hSync.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(bookingViewModelProvider);
    final dates = state.chartDates;

    return LayoutBuilder(
      builder: (context, constraints) {
        // Compact on a phone, roomier on a tablet — the same breakpoint the
        // rest of the app uses for a two-column vs one-column body.
        final wide = constraints.maxWidth >= 700;
        // The room cell needs room for two lines (number + floor), so the
        // row height stays as before — the tile matches it to come out
        // square, rather than the row being squeezed down to the tile.
        // A desktop window fits the whole month across the screen, the way the
        // web chart does, with compact rows — no sideways scrolling to see a
        // month, and every category on screen at once.
        // Judged on the window, not the chart's own width, so opening the side
        // panel doesn't flip it into the roomier tablet sizing.
        final desktop = MediaQuery.sizeOf(context).width >= AppTheme.bpChartMonth;
        _desktop = desktop;
        final rowHeight = desktop ? 27.0 : (wide ? 41.6 : 32.0);
        final roomCol = desktop ? 112.0 : (wide ? 96.0 : 44.0);
        // Square boxes (width = row height), small enough that a wide window
        // shows as many nights as possible; the rest scrolls sideways, with the
        // scrollbar along the bottom of the chart.
        final tile = rowHeight;
        // What the date strip has to span for the grid to fill the window.
        _viewportW = constraints.maxWidth - roomCol - 36;
        _tile = tile;

        return _buildBody(state, dates, tile, roomCol, rowHeight);
      },
    );
  }

  Widget _buildBody(
    BookingState state,
    List<DateTime> dates,
    double tile,
    double roomCol,
    double rowHeight,
  ) {
    if (state.chart.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.chart.hasError) {
      return Center(
        child: Text(
          BookingViewModel.messageFor(state.chart.error!),
          style: const TextStyle(color: AppTheme.muted),
        ),
      );
    }

    final sections = _sectionsOf(state);
    if (sections.isEmpty) {
      return const Center(
        child: Text(
          'No active rooms yet.',
          style: TextStyle(color: AppTheme.muted),
        ),
      );
    }

    final today = DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);

    // Until the window asked for in [_snapToToday] is the loaded one, show the
    // spinner rather than a frame of whatever window was left from before.
    if (!_scrolledToToday) {
      if (!_isSameDay(state.chartFrom, _openingNight)) {
        return const Center(child: CircularProgressIndicator());
      }
      _scrolledToToday = true;
      // Back from a pushed screen the strips may still be scrolled elsewhere.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToToday(0);
      });
    }

    if (_desktop) {
      final lead = todayDate.difference(dates.first).inDays - _leadDays;
      _fillWindow(dates.length, tile, lead > 0 ? lead * tile : 0);
    }

    final hitIds = state.chartSearchHits.map((b) => b.id).toSet();
    final activeHitId = state.chartActiveHit?.id;

    // The date band rides the same horizontal offset as every category's own
    // grid below it, via the shared controller — scrolling one moves them
    // all together, the way a single strip would, without actually being one.
    //
    // Whichever row's own `SingleChildScrollView` is actually being dragged
    // bubbles its scroll notifications up through here regardless — Flutter
    // notifications always climb to the nearest listener above them in the
    // tree, so this one `NotificationListener` sees every row's movement
    // without needing a controller of its own. [_handleNearEdge] fires the
    // moment any of them reads within a tile or so of an edge, the same way
    // the web tape chart's own onScroll grows the window before the desk
    // has scrolled all the way into the wall — waiting for an actual
    // overscroll never fires at all on a chart wide enough to fill the
    // screen with room to spare, and looks like scrolling has simply
    // stopped instead of continuing to open more nights.
    // Pulling down on the room list re-fetches the chart — the same way a
    // pull-to-refresh works everywhere else in the app, so a desk that
    // suspects a booking has changed elsewhere (another device, the web
    // front desk) has a way to force a reload instead of waiting on the
    // usual triggers (opening a stay, taking a booking) to happen to refetch.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateActiveCategoryFromScroll();
    });

    final chart = LayoutBuilder(builder: (context, box) {
    // Height left under the pinned header: the last band takes at least this,
    // so its chip can bring it to the top like any other.
    final underHeader = box.maxHeight -
        _DateHeaderDelegate.heightFor(sections.length > 1, datesPinned: !_desktop) -
        (_desktop ? AppTheme.s8 + AppTheme.s12 : AppTheme.s12 + 96);
    return RefreshIndicator(
      onRefresh: () => ref.read(bookingViewModelProvider.notifier).loadChart(),
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          final metrics = notification.metrics;
          if (metrics.axis != Axis.horizontal || metrics.maxScrollExtent <= 0) {
            return false;
          }
          if (metrics.extentAfter < _growWithinPx) {
            _handleNearEdge(metrics, true);
          } else if (metrics.extentBefore < _growWithinPx &&
              // Only when heading back: the chart opens at this edge, and
              // prepending nights mid-swipe forward would cut the swipe off.
              ((notification is ScrollUpdateNotification && (notification.scrollDelta ?? 0) < 0) ||
                  (notification is OverscrollNotification && notification.overscroll < 0))) {
            _handleNearEdge(metrics, false);
          }
          return false;
        },
        child: CustomScrollView(
          key: _scrollViewKey,
          controller: _vScroll,
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: _DateHeaderDelegate(
                sections: sections.length > 1 ? sections : null,
                activeCategory: _activeCategory,
                onTapChip: _jumpTo,
                onTapToday: _scrollToToday,
                dates: dates,
                today: todayDate,
                tile: tile,
                roomCol: roomCol,
                hSync: _hSync,
                desktop: _desktop,
                visibleRange: _desktop ? _visibleRange : null,
              ),
            ),
            SliverPadding(
              // Clears the floating New booking button — padding on the whole
              // chart would shrink the header and legend too and still leave
              // the last card's own scroll area squeezed against the button;
              // this instead gives only the trailing space the extra room.
              padding: EdgeInsets.only(top: _desktop ? AppTheme.s8 : AppTheme.s12, bottom: _desktop ? AppTheme.s12 : 96),
              // A plain Column in one SliverToBoxAdapter rather than a
              // SliverList: a SliverList's children are built lazily as they
              // scroll near the viewport, even with a fixed
              // SliverChildListDelegate, so a category several bands below the
              // fold has no mounted RenderObject — and no findRenderObject()
              // for its GlobalKey — until the desk has already scrolled most
              // of the way to it by hand. That left [_jumpTo] silently doing
              // nothing for exactly the chip taps it exists for: the ones
              // reaching past what's currently on screen. There are only ever
              // a handful of categories, so building them all up front costs
              // nothing worth lazily deferring.
              sliver: SliverToBoxAdapter(
                child: Column(
                  children: [
                    for (final section in sections) ...[
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: sections.length > 1 && section == sections.last && underHeader > 0
                              ? underHeader
                              : 0,
                        ),
                        child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: 1,
                        child: Container(
                        key: _keyFor(section.categoryName),
                        decoration: BoxDecoration(
                          color: AppTheme.card,
                          borderRadius: BorderRadius.circular(AppTheme.rLarge),
                          border: Border.all(color: AppTheme.border2),
                          boxShadow: AppTheme.elevated,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: _CategoryBand(
                          section: section,
                          dates: dates,
                          today: todayDate,
                          tile: tile,
                          roomCol: roomCol,
                          rowHeight: rowHeight,
                          hSync: _hSync,
                          notReady: _notReady,
                          onTapStay: (b, room) =>
                              _openBookingDetail(context, b),
                          onLongPressStay: (b, room) =>
                              _showStayQuickPeek(context, b),
                          onTapVacant: (roomId, day) => _takeBooking(
                            context,
                            roomId: roomId,
                            checkIn: day,
                          ),
                          onTapDraft: (d) => _openDraft(context, d.id),
                          onDormPartial: (room, day) =>
                              _showDormPartialPicker(context, room, day),
                          hitIds: hitIds,
                          activeHitId: activeHitId,
                          roomKeyFor: _roomKeyFor,
                          flashBookingId: _flashBookingId,
                          flashRoomId: _flashRoomId,
                          compact: _desktop,
                          onTapToday: _scrollToToday,
                          visibleRange: section == sections.first ? _visibleRange : null,
                        ),
                      ),
                      ),
                      ),
                      SizedBox(height: _desktop ? AppTheme.s8 : AppTheme.s12),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    });

    if (!_desktop) return chart;
    return Column(
      children: [
        _ChartToolbar(
          searchOpen: _searchOpen || state.chartSearch.isNotEmpty,
          onSearchToggle: (open) {
            setState(() => _searchOpen = open);
            if (!open) ref.read(bookingViewModelProvider.notifier).setChartSearch('');
          },
          // Guest search: an icon that opens the field on narrow layouts (iPad).
          search: _SearchBar(
                  autofocus: _searchOpen,
                  value: state.chartSearch,
                  hitCount: state.chartSearchHits.length,
                  hitIndex: state.chartHitIndex,
                  onChanged: (text) {
                    ref.read(bookingViewModelProvider.notifier).setChartSearch(text);
                    _jumpToActiveHit();
                  },
                  suggest: (text) => ref.read(bookingViewModelProvider).copyWith(chartSearch: text).chartSearchHits,
                  roomNumbers: {
                    for (final section in sections)
                      for (final r in section.rooms) r.room.id: r.room.roomNumber,
                  },
                  onPick: _pickHit,
                  onPrev: () => _stepHit(-1),
                  onNext: () => _stepHit(1),
              ),
          sections: sections,
          today: todayDate,
          from: state.chartFrom,
          visibleRange: _visibleRange,
          notReady: _notReady,
          draftCount: _drafts.length,
          onNewBooking: () => _takeBooking(context),
          onDrafts: _showDrafts,
          onQuotation: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const QuotationScreen())),
          onPrev: () => _pageChart(-1),
          onNext: () => _pageChart(1),
          onToday: _scrollToToday,
        ),
        Expanded(child: chart),
      ],
    );
  }

  /// Tapping a stay opens its full detail directly — the same one click the
  /// web tape chart's own tile takes the desk to, rather than a quick-action
  /// sheet that only leads there itself on a second tap. The detail screen
  /// refreshes the chart itself once an action there actually changes
  /// anything, so nothing further is needed here on the way back.
  Future<void> _openBookingDetail(
    BuildContext context,
    TapeChartBooking booking,
  ) {
    return Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => BookingDetailScreen(bookingId: booking.id),
      ),
    );
  }

  /// A long press's quick peek, the touch equivalent of the web tape
  /// chart's own hover tooltip. Every room of a multi-room booking, and
  /// every other booking this guest has coming up, is already sitting in
  /// the loaded chart — a filter over what is on screen, nothing fetched.
  Future<void> _showStayQuickPeek(
    BuildContext context,
    TapeChartBooking booking,
  ) async {
    final data = ref.read(bookingViewModelProvider).chart.valueOrNull;
    final allBookings = data?.bookings ?? const <TapeChartBooking>[];
    final siblings = allBookings.where((b) => b.id == booking.id).toList();
    final roomsById = {for (final r in data?.rooms ?? const []) r.id: r};

    // The same guest's other stays that haven't started yet — matched on
    // phone, or on name where no phone was taken — one per booking, soonest
    // first. Mirrors the web tape chart's own `futureStaysOf`.
    final today = DateTime.now();
    final todayKey = DateTime(
      today.year,
      today.month,
      today.day,
    ).toIso8601String();
    bool sameGuest(TapeChartBooking b) =>
        (booking.guestPhone != null && booking.guestPhone!.isNotEmpty)
        ? b.guestPhone == booking.guestPhone
        : booking.guestName != null && b.guestName == booking.guestName;
    final seenBookingIds = <int>{};
    final upcoming = <TapeChartBooking>[];
    for (final b in allBookings) {
      if (b.id == booking.id) continue;
      if (b.status == 'CANCELLED') continue;
      if ((b.checkInDate ?? '').compareTo(todayKey) <= 0) continue;
      if (!sameGuest(b)) continue;
      if (!seenBookingIds.add(b.id)) continue;
      upcoming.add(b);
    }
    upcoming.sort(
      (a, b) => (a.checkInDate ?? '').compareTo(b.checkInDate ?? ''),
    );

    _suppressSnapToToday = true;
    final picked = await showTapeQuickPeekSheet(
      context,
      tapped: booking,
      siblings: siblings.isEmpty ? [booking] : siblings,
      upcoming: upcoming,
      roomOf: (roomId) => roomsById[roomId],
    );
    if (picked != null && mounted) _flashRoom(picked);
  }

  void _stepHit(int n) {
    ref.read(bookingViewModelProvider.notifier).stepChartHit(n);
    _jumpToActiveHit();
  }

  void _pickHit(TapeChartBooking picked) {
    final state = ref.read(bookingViewModelProvider);
    final index = state.chartSearchHits.indexWhere((b) => b.id == picked.id && b.roomId == picked.roomId);
    if (index >= 0) _stepHit(index - state.chartHitIndex);
  }

  void _jumpToActiveHit() {
    final hit = ref.read(bookingViewModelProvider).chartActiveHit;
    if (hit != null) _flashRoom(hit);
  }

  /// Takes the chart to one room of a booking: its tile is highlighted and
  /// scrolled into view — the page and the row's own sideways scroller
  /// both. Nothing opens; the desk is finding the room, not editing it —
  /// mirrors the web tape chart's own `jumpToStay`. A future booking picked
  /// from the quick-peek sheet often sits in a month the chart hasn't loaded
  /// yet, so this slides the window to it first (the same refetch paging
  /// the month chips already does) rather than silently flashing nothing.
  Future<void> _flashRoom(TapeChartBooking target) async {
    final day = DateTime.tryParse(target.checkInDate ?? '');
    if (day != null) {
      final state = ref.read(bookingViewModelProvider);
      final inWindow =
          !day.isBefore(state.chartFrom) && day.isBefore(state.chartTo);
      if (!inWindow) {
        final from = DateTime(day.year, day.month, 1);
        await ref
            .read(bookingViewModelProvider.notifier)
            .setChartRange(
              from,
              DateTime(from.year, from.month + 1, 1),
              silent: true,
            );
        if (!mounted) return;
      }
    }
    _flashTimer?.cancel();
    setState(() {
      _flashBookingId = target.id;
      _flashRoomId = target.roomId;
    });
    // Waits for the frame after the setState above — when `_flashRoom` just
    // reloaded a whole month because the picked date wasn't in the window
    // already on screen, the provider's own `chartDates` already reflects
    // that wider month, but the row widgets haven't rebuilt to match until
    // this next frame. Jumping the horizontal scroll synchronously, against
    // the still-narrow row from the last frame, clamps short of a date past
    // the old window's edge and never gets corrected once the wider row
    // actually mounts — leaving the flashed tile highlighted but scrolled
    // out of view.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollToDate(target.checkInDate);
      _jumpToKey(_roomKeyFor(target.roomId));
    });
    _flashTimer = Timer(const Duration(milliseconds: 3200), () {
      if (!mounted) return;
      if (_flashBookingId == target.id && _flashRoomId == target.roomId) {
        setState(() {
          _flashBookingId = null;
          _flashRoomId = null;
        });
      }
    });
  }

  /// Scrolls every strip to the night [iso] falls on, same landing math as
  /// [_scrollToToday]. A silent no-op if that night isn't in the window
  /// currently loaded — [_flashRoom] has already made sure it is before
  /// calling this, so this only ever no-ops on a malformed date.
  void _scrollToDate(String? iso) {
    final day = DateTime.tryParse(iso ?? '');
    if (day == null) return;
    final target = DateTime(day.year, day.month, day.day);
    final dates = ref.read(bookingViewModelProvider).chartDates;
    final index = dates.indexWhere(
      (d) =>
          d.year == target.year &&
          d.month == target.month &&
          d.day == target.day,
    );
    if (index == -1) return;
    final offset = (index - 1).clamp(0, dates.length - 1) * _tile;
    _hSync.jumpAllTo(offset);
  }

  /// A tap (or long press) on a partial dormitory night — every bed for
  /// that room and night, in one place, so the desk can either finish
  /// selling the free ones or drop straight into a booking already on one
  /// of the taken ones. Mirrors the web tape chart's own click-to-open bed
  /// picker exactly.
  Future<void> _showDormPartialPicker(
    BuildContext context,
    ChartRoom room,
    DateTime day,
  ) async {
    final occupancy = room.dormitoryOccupancyOn(day);
    final bedCount = room.room.dormitoryBedCount;
    if (occupancy == null || bedCount <= 0) return;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: AppTheme.bg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.rLarge)),
        insetPadding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s24),
        child: _DormPartialPicker(
          room: room,
          day: day,
          occupancy: occupancy,
          bedCount: bedCount,
          onPickTaken: (booking) {
            Navigator.of(dialogContext).pop();
            _openBookingDetail(context, booking);
          },
          onPickFree: () {
            Navigator.of(dialogContext).pop();
            _takeBooking(context, roomId: room.room.id, checkIn: day);
          },
        ),
      ),
    );
  }

  Future<void> _takeBooking(
    BuildContext context, {
    int? roomId,
    DateTime? checkIn,
  }) async {
    // A past night can't be sold unless this property records past stays;
    // the tile stays dimmed and the tap does nothing.
    final canPast =
        ref.read(authViewModelProvider).me?.lodge.canAddPastBookings ?? false;
    if (checkIn != null && !canPast && checkIn.isBefore(earliestCheckIn())) {
      return;
    }
    final booked = await Navigator.of(context).push<bool>(
      FullWidthRoute(
        builder: (_) =>
            TakeBookingScreen(presetRoomId: roomId, presetCheckIn: checkIn),
      ),
    );
    if (booked == true) {
      ref.read(bookingViewModelProvider.notifier).loadChart();
    }
  }

  /// A tap on a yellow tile — the tile itself only ever carries the room and
  /// the dates, so the draft's own form is fetched in full before the take-
  /// booking screen can put it back on screen.
  Future<void> _openDraft(BuildContext context, int draftId) async {
    final draft = await ref
        .read(bookingViewModelProvider.notifier)
        .loadDraft(draftId);
    if (!context.mounted || draft == null) return;
    await Navigator.of(context).push<bool>(
      FullWidthRoute(builder: (_) => TakeBookingScreen(draft: draft)),
    );
    // Whatever happened in there — booked, saved again, deleted, or simply
    // backed out of — the chart's own drafts and bookings may have moved,
    // so it is always worth a refetch rather than only on a reported save.
    if (mounted) ref.read(bookingViewModelProvider.notifier).loadChart();
  }
}

// ── A partial dormitory night's bed picker ──────────────────────────────────

/// Every bed on a dormitory room for one night — who holds it, or that it's
/// still free. A [Scrollbar] with its thumb always on is what the web
/// picker gets for free from the browser's own scroll container; a plain
/// [SingleChildScrollView] here gave no hint at all that the list ran past
/// what fit on screen, which read as the dialog simply stopping short of
/// its last few beds rather than as something to scroll.
class _DormPartialPicker extends StatefulWidget {
  final ChartRoom room;
  final DateTime day;
  final DormitoryOccupancy occupancy;
  final int bedCount;
  final ValueChanged<TapeChartBooking> onPickTaken;
  final VoidCallback onPickFree;

  const _DormPartialPicker({
    required this.room,
    required this.day,
    required this.occupancy,
    required this.bedCount,
    required this.onPickTaken,
    required this.onPickFree,
  });

  @override
  State<_DormPartialPicker> createState() => _DormPartialPickerState();
}

class _DormPartialPickerState extends State<_DormPartialPicker> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: 420,
        // A dormitory can run past a dozen beds, which does not fit one
        // screen's height — the list below scrolls under this cap instead
        // of the dialog overflowing past the bottom of the screen the way
        // an unbounded Column would.
        maxHeight: MediaQuery.of(context).size.height * 0.72,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: AppTheme.s8),
              child: Text(
                'Room ${widget.room.room.roomNumber} · Dormitory',
                style: const TextStyle(color: AppTheme.heading, fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.only(right: AppTheme.s8),
              child: Text(formatDate(widget.day), style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
            ),
            const SizedBox(height: AppTheme.s12),
            Flexible(
              child: Scrollbar(
                controller: _scrollController,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: _scrollController,
                  // Room for the scrollbar itself so it doesn't sit printed
                  // over the last few millimetres of every row's own text.
                  padding: const EdgeInsets.only(right: AppTheme.s8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var n = 1; n <= widget.bedCount; n++) ...[
                        Builder(
                          builder: (_) {
                            final label = 'Bed $n';
                            TapeChartBooking? taken;
                            for (final b in widget.occupancy.stays) {
                              if (b.bedLabels.contains(label) || b.bedLabel == label) {
                                taken = b;
                                break;
                              }
                            }
                            return InkWell(
                              borderRadius: BorderRadius.circular(AppTheme.rSmall),
                              onTap: () {
                                if (taken != null) {
                                  widget.onPickTaken(taken);
                                } else {
                                  widget.onPickFree();
                                }
                              },
                              child: Container(
                                margin: const EdgeInsets.only(bottom: AppTheme.s8),
                                padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: AppTheme.card,
                                  borderRadius: BorderRadius.circular(AppTheme.rSmall),
                                  border: Border.all(color: AppTheme.border),
                                ),
                                child: Row(
                                  children: [
                                    Text(label, style: const TextStyle(color: AppTheme.heading, fontSize: 13, fontWeight: FontWeight.w600)),
                                    const SizedBox(width: AppTheme.s12),
                                    Expanded(
                                      child: Text(
                                        taken?.guestName ?? 'Free — tap to book',
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                          color: taken != null ? AppTheme.text : AppTheme.vacant,
                                          fontSize: 13,
                                          fontWeight: taken != null ? FontWeight.w400 : FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ],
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

// ── Search ───────────────────────────────────────────────────────────────────

/// Find a guest on the chart by name, phone, ID or invoice number — the same
/// fields and the same two-pass match (plain, then punctuation-stripped) the
/// web tape chart's own search box uses, so a guest answers to the same query
/// on either screen. The stepper moves between hits the way the web one does;
/// [_TapeChartState._jumpToActiveHit] is what actually scrolls to it.
class _SearchBar extends StatefulWidget {
  final String value;
  final int hitCount;
  final int hitIndex;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final List<TapeChartBooking> Function(String text) suggest;
  final Map<int, String> roomNumbers;
  final ValueChanged<TapeChartBooking> onPick;

  final bool autofocus;

  const _SearchBar({
    this.autofocus = false,
    required this.suggest,
    required this.roomNumbers,
    required this.onPick,
    required this.value,
    required this.hitCount,
    required this.hitIndex,
    required this.onChanged,
    required this.onPrev,
    required this.onNext,
  });

  @override
  State<_SearchBar> createState() => _SearchBarState();
}

class _SearchBarState extends State<_SearchBar> {
  late final _controller = TextEditingController(text: widget.value);

  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// One suggestion: who and in what state, where and when with the money,
  /// then whatever identifies the stay.
  Widget _suggestion(TapeChartBooking b) {
    final (String status, Color tone) = switch (b.status) {
      'CHECKED_IN' => ('Checked in', AppTheme.checkedIn),
      'CHECKED_OUT' => ('Stayed', AppTheme.stayed),
      _ => ('Reserved', AppTheme.reserved),
    };
    final name = (b.guestName ?? '').trim().isEmpty ? 'Unnamed guest' : b.guestName!.trim();
    final room = widget.roomNumbers[b.roomId];
    const detail = TextStyle(color: AppTheme.muted, fontSize: 12);

    Widget fact(IconData icon, String? value) => (value ?? '').isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(right: AppTheme.s12, top: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 13, color: AppTheme.muted),
                const SizedBox(width: 4),
                Flexible(child: Text(value!, style: detail, overflow: TextOverflow.ellipsis)),
              ],
            ),
          );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The room is what the desk is looking for, so it leads.
          Container(
            width: 46,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              color: tone.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppTheme.rSmall),
            ),
            child: Column(
              children: [
                const Text('ROOM', style: TextStyle(color: AppTheme.muted, fontSize: 9, fontWeight: FontWeight.w700)),
                Text(
                  room ?? '—',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppTheme.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: tone.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: tone.withValues(alpha: 0.4)),
                      ),
                      child: Text(status, style: const TextStyle(color: AppTheme.heading, fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        b.checkInDate == null ? '' : '${formatIsoDate(b.checkInDate!)} → ${formatCheckOut(b.checkOutDate)}',
                        style: const TextStyle(color: AppTheme.text, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (b.totalPrice != null)
                      Text(
                        formatPrice(b.totalPrice!),
                        style: const TextStyle(color: AppTheme.heading, fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                  ],
                ),
                Wrap(
                  children: [
                    fact(Icons.phone_outlined, b.guestPhone),
                    fact(Icons.badge_outlined, b.idProofNumber),
                    fact(Icons.confirmation_number_outlined, b.bookingNumber),
                    fact(Icons.receipt_long_outlined, b.invoiceNumber),
                    fact(Icons.group_outlined, b.coGuestNames.join(', ')),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<TapeChartBooking>(
      textEditingController: _controller,
      focusNode: _focus,
      optionsBuilder: (value) => widget.suggest(value.text),
      // Picking a stay leaves what was typed, so the stepper keeps working.
      displayStringForOption: (_) => _controller.text,
      onSelected: widget.onPick,
      fieldViewBuilder: (context, _, __, onSubmitted) => _field(context, onSubmitted),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Material(
          elevation: 10,
          shadowColor: Colors.black26,
          color: AppTheme.card,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.rMedium),
            side: const BorderSide(color: AppTheme.border2),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400, maxHeight: 380),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  color: AppTheme.sidebarBrandWash,
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 8),
                  child: Text(
                    '${options.length} ${options.length == 1 ? 'MATCH' : 'MATCHES'}',
                    style: const TextStyle(color: AppTheme.text, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.4),
                  ),
                ),
                Flexible(
                  child: ListView.separated(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              itemCount: options.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final b = options.elementAt(i);
                return InkWell(
                  onTap: () => onSelected(b),
                  // The row the keyboard arrows are on.
                  child: ColoredBox(
                    color: AutocompleteHighlightedOption.of(context) == i
                        ? AppTheme.accent.withValues(alpha: 0.08)
                        : Colors.transparent,
                    child: _suggestion(b),
                  ),
                );
              },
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

  Widget _field(BuildContext context, VoidCallback onSubmitted) {
    final hasQuery = widget.value.trim().isNotEmpty;
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: 14, right: 6),
      decoration: _ChartToolbar._pill(),
      child: Row(
        children: [
          const Icon(Icons.search_rounded, size: 18, color: AppTheme.muted),
          const SizedBox(width: AppTheme.s8),
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              autofocus: widget.autofocus,
              onSubmitted: (_) => onSubmitted(),
              onChanged: widget.onChanged,
              style: const TextStyle(color: AppTheme.heading, fontSize: 14),
              decoration: const InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                // Short enough not to be cut off in the narrow toolbar slot.
                hintText: 'Search guest, phone, ID…',
                hintStyle: TextStyle(color: AppTheme.muted, fontSize: 13),
              ),
            ),
          ),
          if (hasQuery) ...[
            Text(
              widget.hitCount == 0
                  ? 'No matches'
                  : '${widget.hitIndex + 1}/${widget.hitCount}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            IconButton(
              icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
              color: AppTheme.text,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 26, height: 32),
              onPressed: widget.hitCount == 0 ? null : widget.onPrev,
            ),
            IconButton(
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
              color: AppTheme.text,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 26, height: 32),
              onPressed: widget.hitCount == 0 ? null : widget.onNext,
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded, size: 18),
              color: AppTheme.muted,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 26, height: 32),
              onPressed: () {
                _controller.clear();
                widget.onChanged('');
              },
            ),
          ],
        ],
      ),
    );
  }
}

// ── Category chips ───────────────────────────────────────────────────────────

/// One chip per category — a name, a room count and how full it is over the
/// visible nights — that scrolls the chart straight to that band. The web
/// tape chart offers the same jump, and for the same reason: a long list of
/// categories otherwise means scrolling past every one to reach the last.
/// Tapping a chip also marks it active, the same highlight the web version
/// gives its selected chip, so it's clear which band is on screen.
class _CategoryChips extends StatefulWidget {
  final List<ChartSection> sections;
  final List<DateTime> dates;

  /// Which band is currently on screen, as tracked by the chart's own
  /// vertical scroll position — not just whichever chip was last tapped, so
  /// dragging the room list past a category boundary highlights it too, the
  /// same way a tab bar follows a scrolling page.
  final String? activeCategory;
  final ValueChanged<String> onTap;

  const _CategoryChips({
    required this.sections,
    required this.dates,
    required this.activeCategory,
    required this.onTap,
  });

  @override
  State<_CategoryChips> createState() => _CategoryChipsState();
}

class _CategoryChipsState extends State<_CategoryChips> {
  /// One key per chip, so tapping one that's only half in view (the strip
  /// scrolls sideways on a property with more categories than it's wide)
  /// can bring the whole thing on screen instead of leaving it clipped at
  /// the edge where it was tapped.
  final Map<String, GlobalKey> _chipKeys = {};

  /// This strip's own horizontal offset. Deliberately not driven through
  /// [Scrollable.ensureVisible] on the chip's context — that call doesn't
  /// stop at the nearest scrollable, it walks every ancestor Scrollable in
  /// turn, and this strip sits inside the chart's pinned header, itself
  /// inside the chart's outer *vertical* CustomScrollView. It was picking
  /// that up as a second ancestor to "reveal" and re-animating the chart's
  /// own scroll position right behind [_TapeChartState._jumpTo]'s own
  /// animateTo — the two fought over the same controller, and the chart
  /// would land wherever that second, unwanted animation left it rather
  /// than on the section the chip named. Owning this controller keeps the
  /// chip-centring animation confined to the strip it belongs to.
  final _hScroll = ScrollController();

  @override
  void dispose() {
    _hScroll.dispose();
    super.dispose();
  }

  GlobalKey _keyFor(String category) =>
      _chipKeys.putIfAbsent(category, () => GlobalKey());

  void _revealChip(String category) {
    final renderObject = _keyFor(category).currentContext?.findRenderObject();
    if (renderObject == null || !_hScroll.hasClients) return;
    final viewport = RenderAbstractViewport.of(renderObject);
    // Forcing a hard centre (alignment 0.5) was the fix's own bug: with only
    // a couple of chips, centring one near either end of the strip has to
    // scroll past where the row actually ends, and clamping that back into
    // range leaves whichever chip lands on the boundary sliced in half by
    // the viewport edge instead — the exact half-hidden-name look this was
    // supposed to fix, just relocated onto a neighbour.
    //
    // What the chip actually needs is the smallest scroll that gets it
    // fully on screen, same as a tab bar: leave it alone if it's already
    // fully visible, otherwise bring it flush to whichever edge it's
    // closest to. [start]..[end] is the whole band of offsets at which the
    // chip is fully visible at once — inside that band nothing moves.
    final start = viewport.getOffsetToReveal(renderObject, 1.0).offset;
    final end = viewport.getOffsetToReveal(renderObject, 0.0).offset;
    final current = _hScroll.offset;
    double target;
    if (current < start) {
      target = start;
    } else if (current > end) {
      target = end;
    } else {
      return; // Already fully in view — nothing to animate.
    }
    _hScroll.position.animateTo(
      target.clamp(
        _hScroll.position.minScrollExtent,
        _hScroll.position.maxScrollExtent,
      ),
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  /// Nights sold across every room in the section, over nights offered — the
  /// same occupancy figure the web chip badges with a percent.
  int _percentSold(ChartSection section) {
    final capacity = section.rooms.length * widget.dates.length;
    if (capacity == 0) return 0;
    var sold = 0;
    for (final room in section.rooms) {
      for (final d in widget.dates) {
        final stay = room.stayOn(d);
        if (stay != null && stay.status != 'CANCELLED') sold++;
      }
    }
    return ((sold / capacity) * 100).round();
  }

  @override
  void didUpdateWidget(covariant _CategoryChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Scrolling the room list into a new band moves the active chip the same
    // way tapping one does — keep it scrolled into view on this strip too,
    // rather than leaving the highlight land off-screen.
    final active = widget.activeCategory;
    if (active != null && active != oldWidget.activeCategory) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _revealChip(active);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _hScroll,
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final section in widget.sections) ...[
            _CategoryChip(
              key: _keyFor(section.categoryName),
              label: section.categoryName,
              count: section.rooms.length,
              percent: _percentSold(section),
              active: widget.activeCategory == section.categoryName,
              onTap: () {
                widget.onTap(section.categoryName);
                _revealChip(section.categoryName);
              },
            ),
            const SizedBox(width: AppTheme.s8),
          ],
        ],
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  final String label;
  final int count;
  final int percent;
  final bool active;
  final VoidCallback onTap;

  const _CategoryChip({
    super.key,
    required this.label,
    required this.count,
    required this.percent,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.s12,
            vertical: 7,
          ),
          decoration: BoxDecoration(
            gradient: active ? AppTheme.accentGradient : null,
            color: active ? null : AppTheme.card,
            borderRadius: BorderRadius.circular(999),
            border: active ? null : Border.all(color: AppTheme.border2),
            boxShadow: active ? AppTheme.floating(AppTheme.accent) : AppTheme.subtle,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: active ? Colors.white : AppTheme.heading,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '$count',
                style: TextStyle(
                  color: active ? Colors.white.withValues(alpha: 0.75) : AppTheme.muted,
                  fontSize: 11,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: active ? Colors.white.withValues(alpha: 0.2) : AppTheme.accent.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$percent%',
                  style: TextStyle(
                    color: active ? Colors.white : AppTheme.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Keeping every horizontal strip in step ──────────────────────────────────

/// The date header and every category's room rows all draw the same nights
/// in the same columns, so dragging any one of them should carry the rest
/// along. Attaching one `ScrollController` to several views the user can
/// actually drag is the fragile way to do that — only one drag can be live at
/// a time, and Flutter has no rule for which view wins. This instead gives
/// every strip its own controller and mirrors one's offset onto all the
/// others whenever it moves, whether that move came from a drag or a jump.
class _HorizontalSync {
  final List<ScrollController> _controllers = [];
  bool _syncing = false;

  /// The offset every controller in the group is meant to share right now.
  /// Kept up to date by every move, shift and jump so a controller that
  /// attaches later — a category band mounted after the chart already
  /// scrolled to today, say — has something to align to on its very first
  /// frame instead of sitting at its own default zero until the desk
  /// happens to drag it.
  double _currentOffset = 0;

  ScrollController attach() {
    final controller = ScrollController();
    controller.addListener(() => _onMoved(controller));
    _controllers.add(controller);
    // A fresh `ScrollController` has no clients until the `Scrollable` that
    // owns it finishes laying out, so the alignment jump has to wait a
    // frame. Without this, a row built after the rest of the chart already
    // moved off the window's start — a category band that mounts once its
    // card scrolls into view, or reattaches after a rebuild — opens at
    // offset zero: the same night the header shows as scrolled off to the
    // left, so its tiles quietly draw a different date under every column
    // than the pinned header above them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!controller.hasClients) return;
      final target = _currentOffset.clamp(
        0.0,
        controller.position.maxScrollExtent,
      );
      if (controller.offset != target) controller.jumpTo(target);
    });
    return controller;
  }

  void detach(ScrollController controller) {
    _controllers.remove(controller);
    controller.dispose();
  }

  void _onMoved(ScrollController source) {
    if (_syncing || !source.hasClients) return;
    _syncing = true;
    final offset = source.offset;
    _currentOffset = offset;
    for (final other in _controllers) {
      if (identical(other, source) || !other.hasClients) continue;
      if (other.offset != offset) other.jumpTo(offset);
    }
    _syncing = false;
  }

  /// Nudge every strip's offset by [delta] without touching what is on
  /// screen — used the moment more nights are prepended in front of what is
  /// currently visible, the same way the web tape chart adds the width it
  /// just prepended onto `scrollLeft` so the view does not leap back to the
  /// very start on every pull past the left edge.
  void shiftAllBy(double delta) {
    if (delta == 0) return;
    _syncing = true;
    _currentOffset += delta;
    for (final c in _controllers) {
      if (!c.hasClients) continue;
      final target = (c.offset + delta).clamp(0.0, c.position.maxScrollExtent);
      c.jumpTo(target);
    }
    _syncing = false;
  }

  /// Any attached strip; the rest follow it through [_onMoved].
  ScrollController? get lead {
    for (final c in _controllers) {
      if (c.hasClients) return c;
    }
    return null;
  }

  /// Jump every strip straight to [offset] — used once, right after the
  /// chart opens, to land on today's column instead of the window's own
  /// start. Unlike [shiftAllBy] this is an absolute position, not a delta.
  void jumpAllTo(double offset) {
    _syncing = true;
    _currentOffset = offset;
    for (final c in _controllers) {
      if (!c.hasClients) continue;
      c.jumpTo(offset.clamp(0.0, c.position.maxScrollExtent));
    }
    _syncing = false;
  }

  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    _controllers.clear();
  }
}

/// One strip's controller, registered with [sync] for its whole life and
/// released the moment this widget leaves the tree — the alternative, an
/// owner that only ever adds controllers, would leak one per room every time
/// the chart window changed.
class _SyncedController extends StatefulWidget {
  final _HorizontalSync sync;
  final Widget Function(BuildContext context, ScrollController controller)
  builder;

  const _SyncedController({required this.sync, required this.builder});

  @override
  State<_SyncedController> createState() => _SyncedControllerState();
}

class _SyncedControllerState extends State<_SyncedController> {
  late final ScrollController _controller = widget.sync.attach();

  @override
  void dispose() {
    widget.sync.detach(_controller);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}

// ── Date header row ──────────────────────────────────────────────────────────

/// Pins [_DateHeader] to the top of the chart's scroll view once the desk
/// scrolls the room list up past it — the one part of the chart that stays
/// put, the way a spreadsheet freezes its own column headings rather than
/// everything above the data.
class _DateHeaderDelegate extends SliverPersistentHeaderDelegate {
  /// Null (or a single section) when there is nothing worth a chip row for
  /// — the chip strip above the date header is skipped entirely rather than
  /// pinning an empty sliver of its own height.
  final List<ChartSection>? sections;
  final ValueListenable<String?> activeCategory;
  final ValueChanged<String>? onTapChip;
  final VoidCallback onTapToday;
  final List<DateTime> dates;
  final DateTime today;
  final double tile;
  final double roomCol;
  final _HorizontalSync hSync;

  /// Desktop: month banners name every month on screen, and the first/last
  /// night in view is published to [visibleRange] for the toolbar.
  final bool desktop;
  final ValueNotifier<(DateTime, DateTime)?>? visibleRange;

  _DateHeaderDelegate({
    required this.sections,
    required this.activeCategory,
    required this.onTapChip,
    required this.onTapToday,
    required this.dates,
    required this.today,
    required this.tile,
    required this.roomCol,
    required this.hSync,
    this.desktop = false,
    this.visibleRange,
  });

  // Both a little over the sum of `_DateHeader`'s own fixed row heights and
  // the chip pill's own natural height — extra headroom so a real device's
  // font metrics have room to differ from these numbers without visibly
  // clipping into the chip text or the date tiles; [build] backs this with
  // an `OverflowBox` regardless, so this only affects how much gets clipped
  // rather than whether an overflow warning shows.
  static const double _dateHeaderHeight = 78;
  static const double _chipsHeight = 44;

  bool get _hasChips => sections != null && sections!.isNotEmpty;

  double get _height => heightFor(_hasChips, datesPinned: !desktop);

  /// The exact pinned extent this delegate reserves for a given chip-row
  /// state — the number the sliver layout actually uses, as opposed to
  /// whatever the header's own `OverflowBox`'d content measures at paint
  /// time. [_TapeChartState._jumpTo] needs this precise figure to land a
  /// chip jump flush under the header instead of a few pixels off.
  ///
  /// [datesPinned] is false on desktop, where every category card carries its
  /// own date header and only the chip strip stays pinned.
  static double heightFor(bool hasChips, {bool datesPinned = true}) =>
      (datesPinned ? _dateHeaderHeight : 0) + (hasChips ? _chipsHeight + AppTheme.s8 : 0);

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    // A pinned sliver's height is fixed the moment it's laid out — it can't
    // grow later the way a normal box can. The chip pills and the date
    // header's own tiles are all sized off fixed pixel heights assuming a
    // 1.0 text scale, so on a phone set to a larger system font size, that
    // text no longer fits and the whole header overflows. Pinning the
    // scale here keeps this one header legible-but-fixed rather than
    // fluid-but-broken; nothing else on the chart is pinned, so everywhere
    // else still respects the device's own text size.
    final content = MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: const TextScaler.linear(1.0)),
      // An opaque backdrop the full height of the pinned block — without
      // one, the chip row (which has no background of its own) lets the
      // room rows scrolling past underneath show straight through it,
      // which reads as the chips sinking into the list instead of sitting
      // fixed above it.
      child: Container(
        color: AppTheme.bg,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_hasChips) ...[
              SizedBox(
                height: _chipsHeight,
                child: ClipRect(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ValueListenableBuilder<String?>(
                      valueListenable: activeCategory,
                      builder: (_, active, __) => _CategoryChips(
                        sections: sections!,
                        dates: dates,
                        activeCategory: active,
                        onTap: onTapChip!,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppTheme.s8),
            ],
            if (!desktop)
              Container(
                decoration: BoxDecoration(
                  color: AppTheme.card,
                  borderRadius: BorderRadius.circular(AppTheme.rMedium),
                  border: Border.all(color: AppTheme.border2),
                  boxShadow: AppTheme.extruded,
                ),
                clipBehavior: Clip.antiAlias,
                child: _DateHeader(
                  dates: dates,
                  today: today,
                  tile: tile,
                  roomCol: roomCol,
                  hSync: hSync,
                  onTapToday: onTapToday,
                ),
              ),
          ],
        ),
      ),
    );

    // However tall this actually wants to be, the sliver above it was told
    // exactly `_height` and won't ask again — an `OverflowBox` lets the
    // content size itself free of that constraint instead of fighting it,
    // and `ClipRect` trims anything past `_height` cleanly instead of the
    // usual yellow-and-black overflow banner painting over the chart.
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topCenter,
        minHeight: 0,
        maxHeight: double.infinity,
        child: content,
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _DateHeaderDelegate oldDelegate) {
    return oldDelegate.sections != sections ||
        oldDelegate.activeCategory != activeCategory ||
        oldDelegate.dates != dates ||
        oldDelegate.today != today ||
        oldDelegate.tile != tile ||
        oldDelegate.roomCol != roomCol ||
        oldDelegate.hSync != hSync ||
        oldDelegate.desktop != desktop;
  }
}

class _DateHeader extends StatefulWidget {
  final List<DateTime> dates;
  final DateTime today;
  final double tile;
  final double roomCol;
  final _HorizontalSync hSync;
  final VoidCallback onTapToday;
  final bool desktop;
  final ValueNotifier<(DateTime, DateTime)?>? visibleRange;

  const _DateHeader({
    required this.dates,
    required this.today,
    required this.tile,
    required this.roomCol,
    required this.hSync,
    required this.onTapToday,
    this.desktop = false,
    this.visibleRange,
  });

  static const _weekdayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  static const _months = [
    'JANUARY',
    'FEBRUARY',
    'MARCH',
    'APRIL',
    'MAY',
    'JUNE',
    'JULY',
    'AUGUST',
    'SEPTEMBER',
    'OCTOBER',
    'NOVEMBER',
    'DECEMBER',
  ];

  @override
  State<_DateHeader> createState() => _DateHeaderState();
}

class _DateHeaderState extends State<_DateHeader> {
  // A controller of its own, synced like every strip's, purely to read the
  // shared scroll offset — nothing ever drags this one directly. Without it
  // the month banner would only be known at build time (the window's own
  // start), and once the desk scrolls a month or more past that, the label
  // overhead keeps naming a month no longer on screen at all.
  late final ScrollController _tracker = widget.hSync.attach();

  /// The last tile index this rebuilt for. A drag fires this listener on
  /// every sub-pixel move — many times a frame — but the sticky month label
  /// and the today-button's visibility only ever change once a whole tile of
  /// movement has gone by. Rebuilding the header on every one of those
  /// intermediate notifications was pure wasted work fighting the drag for
  /// frame time; gating on the index actually changing cuts that down to
  /// once per tile, which is what was stuttering the drag in the first place.
  int? _lastVisibleIndex;

  @override
  void initState() {
    super.initState();
    _tracker.addListener(_onScroll);
  }

  @override
  void dispose() {
    _tracker.removeListener(_onScroll);
    widget.hSync.detach(_tracker);
    super.dispose();
  }

  /// Width of the night strip, noted from the banner row's own layout.
  double _viewW = 0;

  void _noteViewport(double w) {
    if (!widget.desktop || widget.visibleRange == null || w == _viewW) return;
    _viewW = w;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _publishRange();
    });
  }

  @override
  void didUpdateWidget(covariant _DateHeader old) {
    super.didUpdateWidget(old);
    if (old.dates != widget.dates || old.tile != widget.tile) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _publishRange();
      });
    }
  }

  /// First and last night on screen right now (a partly visible night counts),
  /// for the toolbar's "start – end" label.
  void _publishRange() {
    final notifier = widget.visibleRange;
    final dates = widget.dates;
    final tile = widget.tile;
    if (!widget.desktop || notifier == null) return;
    if (dates.isEmpty || tile <= 0 || _viewW <= 0) return;
    final off = _tracker.hasClients ? _tracker.offset : 0.0;
    final first = (off / tile).floor().clamp(0, dates.length - 1);
    final last = (((off + _viewW) / tile).ceil() - 1).clamp(first, dates.length - 1);
    notifier.value = (dates[first], dates[last]);
  }

  void _onScroll() {
    final dates = widget.dates;
    final tile = widget.tile;
    if (dates.isEmpty || tile <= 0 || !_tracker.hasClients) return;
    _publishRange();
    final index = (_tracker.offset / tile).floor().clamp(0, dates.length - 1);
    if (index == _lastVisibleIndex) return;
    _lastVisibleIndex = index;
    setState(() {});
  }

  bool _isWeekend(DateTime d) =>
      d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;

  @override
  Widget build(BuildContext context) {
    final dates = widget.dates;
    final today = widget.today;
    final tile = widget.tile;
    final roomCol = widget.roomCol;
    final hSync = widget.hSync;

    // One label per distinct month in the window, spanning exactly the
    // dates that fall in it — the same banner the web tape chart draws over
    // its own header row, so a page that crosses a month boundary shows both.
    final monthSpans = <(String, int)>[];
    for (final d in dates) {
      final label = '${_DateHeader._months[d.month - 1]} ${d.year}';
      if (monthSpans.isNotEmpty && monthSpans.last.$1 == label) {
        monthSpans[monthSpans.length - 1] = (label, monthSpans.last.$2 + 1);
      } else {
        monthSpans.add((label, 1));
      }
    }

    // Whichever date sits at the left edge of the visible window right now
    // names the sticky label — the same date the room grid itself is
    // scrolled to, so the two never disagree about what's on screen.
    final offset = _tracker.hasClients ? _tracker.offset : 0.0;
    final visibleIndex = dates.isEmpty
        ? 0
        : (offset / tile).floor().clamp(0, dates.length - 1);
    final stickyLabel = dates.isEmpty
        ? ''
        : '${_DateHeader._months[dates[visibleIndex].month - 1]} '
              '${dates[visibleIndex].year}';

    final todayIndex = dates.indexWhere((d) => _isSameDay(d, today));

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Container(width: roomCol, height: 26, color: AppTheme.card),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  _noteViewport(constraints.maxWidth);
                  // Only worth a button once today has actually scrolled out
                  // of the visible window — while it's still on screen the
                  // ring drawn on its own tile already says where it is.
                  final visibleCount = tile <= 0
                      ? 0
                      : (constraints.maxWidth / tile).ceil();
                  final todayVisible =
                      todayIndex != -1 &&
                      todayIndex >= visibleIndex &&
                      todayIndex < visibleIndex + visibleCount;
                  return Stack(
                    children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        controller: _tracker,
                        physics: const NeverScrollableScrollPhysics(),
                        child: Row(
                          children: [
                            for (final span in monthSpans)
                              Container(
                                width: tile * span.$2,
                                height: 26,
                                decoration: const BoxDecoration(
                                  color: AppTheme.card,
                                  border: Border(
                                    bottom: BorderSide(color: AppTheme.border),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      // The sticky label itself never scrolls — it sits pinned at
                      // the left edge of this strip and simply changes text as
                      // [_onScroll] fires, the same way a spreadsheet's own frozen
                      // corner reads off whatever is scrolled beneath it rather
                      // than moving with the data.
                      // Desktop names every month in view instead: each label
                      // centred in the visible part of its month, a hairline
                      // where one month ends and the next begins — like the web
                      // chart's NOVEMBER 2026 | DECEMBER 2026 banner.
                      if (widget.desktop)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: AnimatedBuilder(
                              animation: _tracker,
                              builder: (context, _) {
                                final off = _tracker.hasClients ? _tracker.offset : 0.0;
                                final maxW = constraints.maxWidth;
                                final labels = <Widget>[];
                                var startIdx = 0;
                                for (final span in monthSpans) {
                                  final left = startIdx * tile - off;
                                  final right = left + span.$2 * tile;
                                  startIdx += span.$2;
                                  final vl = left.clamp(0.0, maxW);
                                  final vr = right.clamp(0.0, maxW);
                                  if (vr - vl <= 0) continue;
                                  labels.add(
                                    Positioned(
                                      left: vl,
                                      width: vr - vl,
                                      top: 0,
                                      bottom: 0,
                                      child: Container(
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          border: left > 0.5
                                              ? const Border(left: BorderSide(color: AppTheme.border))
                                              : null,
                                        ),
                                        child: Text(
                                          span.$1,
                                          maxLines: 1,
                                          overflow: TextOverflow.clip,
                                          style: const TextStyle(
                                            color: AppTheme.muted,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 1,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }
                                return Stack(children: labels);
                              },
                            ),
                          ),
                        )
                      else
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        child: Container(
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(
                            stickyLabel,
                            style: const TextStyle(
                              color: AppTheme.heading,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      // A quick way back once today has actually scrolled out of
                      // view — sits pinned at the right for the same reason the
                      // month label is pinned at the left, so it stays reachable
                      // no matter how far the grid itself has scrolled.
                      // Desktop has the toolbar's own Today button above.
                      if (!todayVisible && !widget.desktop)
                        Positioned(
                          right: 0,
                          top: 0,
                          bottom: 0,
                          child: Container(
                            color: AppTheme.card,
                            padding: const EdgeInsets.only(left: 8),
                            child: Center(
                              child: GestureDetector(
                                onTap: widget.onTapToday,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppTheme.accent.withValues(
                                      alpha: 0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: AppTheme.accent.withValues(
                                        alpha: 0.4,
                                      ),
                                    ),
                                  ),
                                  child: const Text(
                                    'Today',
                                    style: TextStyle(
                                      color: AppTheme.accent,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
        Row(
          children: [
            Container(
              width: roomCol,
              height: 44,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: AppTheme.s12),
              decoration: const BoxDecoration(
                color: AppTheme.card,
                border: Border(right: BorderSide(color: AppTheme.border)),
              ),
              child: Text(
                widget.desktop ? 'ROOM' : 'Room',
                style: TextStyle(
                  color: AppTheme.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: widget.desktop ? 1 : 0,
                ),
              ),
            ),
            Expanded(
              child: _SyncedController(
                sync: hSync,
                builder: (context, controller) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  controller: controller,
                  // The header follows whichever row the desk actually
                  // dragged — it does not itself need to be draggable.
                  physics: const NeverScrollableScrollPhysics(),
                  child: Row(
                    children: [
                      for (final d in dates)
                        Container(
                          width: tile,
                          height: 44,
                          color: _isSameDay(d, today)
                              ? AppTheme.accent.withValues(alpha: 0.08)
                              : _isWeekend(d)
                              ? AppTheme.muted.withValues(alpha: 0.06)
                              : AppTheme.card,
                          alignment: Alignment.center,
                          child: // Scales down rather than overflowing the 44px cell at large text.
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                _DateHeader._weekdayLetters[d.weekday - 1],
                                style: TextStyle(
                                  color: _isWeekend(d)
                                      ? AppTheme.draft
                                      : AppTheme.muted,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              _isSameDay(d, today)
                                  ? Container(
                                      width: 22,
                                      height: 22,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        gradient: AppTheme.accentGradient,
                                        shape: BoxShape.circle,
                                        boxShadow: AppTheme.floating(AppTheme.accent),
                                      ),
                                      child: Text(
                                        '${d.day}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    )
                                  : Text(
                                      '${d.day}',
                                      style: TextStyle(
                                        color: _isWeekend(d)
                                            ? AppTheme.draft
                                            : AppTheme.heading,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                            ],
                          ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ── One category's band ─────────────────────────────────────────────────────

class _CategoryBand extends StatelessWidget {
  final ChartSection section;
  final List<DateTime> dates;
  final DateTime today;
  final double tile;
  final double roomCol;
  final double rowHeight;
  final _HorizontalSync hSync;
  final void Function(TapeChartBooking booking, ChartRoom room) onTapStay;
  final void Function(TapeChartBooking booking, ChartRoom room)
  onLongPressStay;
  final void Function(int roomId, DateTime day) onTapVacant;
  final ValueChanged<TapeChartDraft> onTapDraft;
  final void Function(ChartRoom room, DateTime day) onDormPartial;
  final Set<int> hitIds;
  final int? activeHitId;
  final GlobalKey Function(int roomId) roomKeyFor;
  final int? flashBookingId;
  final int? flashRoomId;
  final Map<int, ({String label, String note})> notReady;

  /// Desktop: a slimmer header, with the date calendar repeated in every card
  /// (like the web chart) and the card's own scrollbar lane.
  final bool compact;
  final VoidCallback? onTapToday;

  /// Only one card publishes the on-screen date range to the toolbar.
  final ValueNotifier<(DateTime, DateTime)?>? visibleRange;

  const _CategoryBand({
    required this.section,
    required this.dates,
    required this.today,
    required this.tile,
    required this.roomCol,
    required this.rowHeight,
    required this.hSync,
    required this.hitIds,
    required this.activeHitId,
    required this.onTapStay,
    required this.onLongPressStay,
    required this.onTapVacant,
    required this.onTapDraft,
    required this.onDormPartial,
    required this.roomKeyFor,
    required this.flashBookingId,
    required this.flashRoomId,
    required this.notReady,
    this.compact = false,
    this.onTapToday,
    this.visibleRange,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(
            horizontal: AppTheme.s16,
            vertical: compact ? AppTheme.s8 : AppTheme.s12,
          ),
          decoration: BoxDecoration(
            color: AppTheme.card,
            border: const Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.only(right: AppTheme.s8),
                decoration: const BoxDecoration(
                  color: AppTheme.accent,
                  shape: BoxShape.circle,
                ),
              ),
              Text(
                section.categoryName,
                style: const TextStyle(
                  color: AppTheme.heading,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.1,
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.accent.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${section.rooms.length} room${section.rooms.length == 1 ? '' : 's'}',
                  style: const TextStyle(
                    color: AppTheme.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (compact)
          Container(
            decoration: const BoxDecoration(
              color: AppTheme.card,
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: _DateHeader(
              dates: dates,
              today: today,
              tile: tile,
              roomCol: roomCol,
              hSync: hSync,
              onTapToday: onTapToday ?? () {},
              desktop: true,
              visibleRange: visibleRange,
            ),
          ),
        for (final room in section.rooms)
          // Every room row is mounted up front, not lazily (see the
          // SliverToBoxAdapter note above) — a large property can be dozens
          // of these stacked in one Column. A boundary per row keeps
          // scrolling the outer vertical list a matter of repositioning
          // already-rasterised layers instead of repainting every row's
          // tiles again each frame.
          RepaintBoundary(
            key: roomKeyFor(room.room.id),
            child: _RoomRow(
              room: room,
              dates: dates,
              today: today,
              tile: tile,
              roomCol: roomCol,
              rowHeight: rowHeight,
              hSync: hSync,
              onTapStay: onTapStay,
              onLongPressStay: onLongPressStay,
              onTapVacant: onTapVacant,
              onTapDraft: onTapDraft,
              onDormPartial: onDormPartial,
              hitIds: hitIds,
              activeHitId: activeHitId,
              isFlashRoom: flashRoomId != null && room.room.id == flashRoomId,
              flashBookingId: flashBookingId,
              notReady: notReady[room.room.id],
            ),
          ),
        // The web tape chart's own scroller is a plain `overflow-x: auto`
        // div, so the browser draws its own thumb under it for free — there
        // is nothing else marking a card as horizontally scrollable there.
        // Flutter draws nothing on its own, so without this a card gave no
        // sign it had more nights off to the side at all. A dedicated strip
        // rather than a `Scrollbar` wrapped around a room row: the thumb
        // would otherwise sit on top of that row's own tiles instead of in
        // a lane of its own underneath them.
        Padding(
          // Top gap keeps the thumb clear of the last row's tiles (on iOS it
          // otherwise sat on them).
          padding: const EdgeInsets.only(
            top: AppTheme.s8,
            left: AppTheme.s4,
            right: AppTheme.s4,
            bottom: AppTheme.s8,
          ),
          child: SizedBox(
            height: 14,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: roomCol),
                Expanded(
                  child: _SyncedController(
                    sync: hSync,
                    builder: (context, controller) => Scrollbar(
                      controller: controller,
                      thumbVisibility: true,
                      trackVisibility: true,
                      thickness: 6,
                      radius: const Radius.circular(3),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        controller: controller,
                        // A track exactly `dates.length * tile` wide, the
                        // same width every row's own strip already scrolls
                        // — the scrollbar is what this exists to draw, not
                        // content of its own.
                        child: SizedBox(width: tile * dates.length),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RoomRow extends StatelessWidget {
  final ChartRoom room;
  final List<DateTime> dates;
  final DateTime today;
  final double tile;
  final double roomCol;
  final double rowHeight;
  final _HorizontalSync hSync;
  final void Function(TapeChartBooking booking, ChartRoom room) onTapStay;
  final void Function(TapeChartBooking booking, ChartRoom room)
  onLongPressStay;
  final void Function(int roomId, DateTime day) onTapVacant;
  final ValueChanged<TapeChartDraft> onTapDraft;
  final void Function(ChartRoom room, DateTime day) onDormPartial;
  final Set<int> hitIds;
  final int? activeHitId;

  /// True when this row is the one room a quick-peek pick is pointing at —
  /// [flashBookingId] then narrows it down to the one tile on that room's
  /// own stay, same as [isHit]/[activeHitId] narrow a search hit.
  final bool isFlashRoom;
  final int? flashBookingId;

  /// What housekeeping says about this room right now — a fact about today,
  /// so it marks the room's name only, not any particular night. Null where
  /// the room is ready (or Housekeeping is off). Mirrors `hk` in
  /// Bookings.jsx's own renderRoomRow.
  final ({String label, String note})? notReady;

  const _RoomRow({
    required this.room,
    required this.dates,
    required this.today,
    required this.tile,
    required this.roomCol,
    required this.rowHeight,
    required this.hSync,
    required this.onTapStay,
    required this.onLongPressStay,
    required this.onTapVacant,
    required this.onTapDraft,
    required this.onDormPartial,
    required this.hitIds,
    required this.activeHitId,
    required this.isFlashRoom,
    required this.flashBookingId,
    required this.notReady,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppTheme.border, width: 0.6)),
      ),
      child: Row(
        children: [
          Tooltip(
            message: notReady != null ? '${notReady!.label}${notReady!.note.isNotEmpty ? ' · ${notReady!.note}' : ''}' : '',
            waitDuration: const Duration(milliseconds: 400),
            child: Container(
              width: roomCol,
              height: rowHeight,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: AppTheme.s12),
              decoration: const BoxDecoration(
                border: Border(right: BorderSide(color: AppTheme.border)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Not ready, by housekeeping's word: the name alone takes
                  // the colour — mirrors .tape-month__room--notready strong
                  // in tapeChart.css.
                  Text(
                    room.room.roomNumber,
                    style: TextStyle(
                      color: notReady != null ? _kTapeNotReadyColor : AppTheme.heading,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.1,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if ((room.room.floor ?? '').isNotEmpty)
                    Text(
                      formatFloor(room.room.floor),
                      style: const TextStyle(
                        color: AppTheme.muted,
                        fontSize: 9,
                        height: 1.1,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _SyncedController(
              sync: hSync,
              // A lazy list with a fixed item extent, not a Row of every
              // night: only the handful of tiles on screen (plus a small
              // cache) are ever built, laid out and painted per row, instead
              // of the whole window for every room. Scroll extents stay exact
              // because the extent is fixed, so the shared-offset sync and
              // the jump-to-today maths are unchanged.
              builder: (context, controller) => SizedBox(
                height: rowHeight,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  controller: controller,
                  itemExtent: tile,
                  itemCount: dates.length,
                  itemBuilder: (context, i) {
                    final d = dates[i];
                    final stay = room.stayOn(d);
                    final prevDay = d.subtract(const Duration(days: 1));
                    final nextDay = d.add(const Duration(days: 1));
                    final prevStay = room.stayOn(prevDay);
                    final nextStay = room.stayOn(nextDay);
                    // draftOnRaw: the stay for each night is already known
                    // above, so draftOn's own repeat stayOn scan is skipped.
                    final draft = stay == null ? room.draftOnRaw(d) : null;
                    final prevDraft = prevStay == null ? room.draftOnRaw(prevDay) : null;
                    final nextDraft = nextStay == null ? room.draftOnRaw(nextDay) : null;
                    final isToday = _isSameDay(d, today);
                    return _Tile(
                          stay: stay,
                          dormitoryOccupancy: room.dormitoryOccupancyOn(d),
                          draft: draft,
                          room: room.room,
                          date: d,
                          // A run of nights on the same stay draws as one
                          // unbroken bar — rounded only where the bar itself
                          // starts or ends, square everywhere it butts
                          // against its own next or previous night — the
                          // same continuous block the web tape chart draws,
                          // rather than a row of separately rounded, gapped
                          // boxes.
                          isRunStart: prevStay?.id != stay?.id,
                          isRunEnd: nextStay?.id != stay?.id,
                          // Same continuity check as a real stay's run, but
                          // against the draft parked on the night — without
                          // this a multi-night draft drew as a row of
                          // separately rounded, gapped boxes instead of the
                          // one unbroken bar a run of the same draft's own
                          // nights should read as.
                          isDraftRunStart: prevDraft?.id != draft?.id,
                          isDraftRunEnd: nextDraft?.id != draft?.id,
                          isToday: isToday,
                          notReady: isToday ? notReady : null,
                          isPast: d.isBefore(today),
                          isWeekend:
                              d.weekday == DateTime.saturday ||
                              d.weekday == DateTime.sunday,
                          isHit: hitIds.contains(stay?.id),
                          isActiveHit:
                              activeHitId != null && stay?.id == activeHitId,
                          isFlash:
                              isFlashRoom &&
                              flashBookingId != null &&
                              stay?.id == flashBookingId,
                          size: tile,
                          height: rowHeight,
                          onTapStay: (b) => onTapStay(b, room),
                          onLongPressStay: (b) => onLongPressStay(b, room),
                          onTapVacant: () => onTapVacant(room.room.id, d),
                          onTapDraft: onTapDraft,
                          onDormPartial: () => onDormPartial(room, d),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── One night's tile ─────────────────────────────────────────────────────────

class _Tile extends StatefulWidget {
  final TapeChartBooking? stay;

  /// Set only on a dormitory room's night, and only when at least one bed on
  /// it is held — how full it is, for the partial-occupancy fill and the
  /// "2/10" fraction below.
  final DormitoryOccupancy? dormitoryOccupancy;
  final TapeChartDraft? draft;
  // The room and the exact night this tile stands for — only needed for the
  // long-press info card a vacant or drafted night shows (a real stay's own
  // long press opens the fuller quick-peek sheet instead, which already
  // carries this from the chart's own data).
  final TapeChartRoom room;
  final DateTime date;
  final bool isRunStart;
  final bool isRunEnd;

  final bool isDraftRunStart;
  final bool isDraftRunEnd;
  final bool isToday;
  // A vacant night today, on a room housekeeping says isn't ready — mirrors
  // `.tape-tile--vacant.tape-tile--notready` in tapeChart.css. Only today's
  // night carries it; it's a fact about now, not every future night.
  final ({String label, String note})? notReady;
  final bool isPast;
  final bool isWeekend;
  final bool isHit;
  final bool isActiveHit;
  final double size;
  final double height;
  final ValueChanged<TapeChartBooking> onTapStay;
  final ValueChanged<TapeChartBooking> onLongPressStay;
  final VoidCallback onTapVacant;
  final ValueChanged<TapeChartDraft> onTapDraft;

  /// A tap (or long press) on a partial dormitory night — the same
  /// click-to-open bed picker the web tape chart shows, listing every bed
  /// on the room so the desk can jump straight to whichever one is already
  /// taken instead of only ever starting a fresh booking against it.
  final VoidCallback onDormPartial;

  /// The one tile a quick-peek pick just sent the chart to — filled a flat
  /// amber for a few seconds, same moment the web tape chart's own
  /// `.tape-tile--flash` marks, then fades back to its usual fill.
  final bool isFlash;

  static const _flashColor = Color(0xFFFFA726);

  const _Tile({
    required this.stay,
    this.dormitoryOccupancy,
    required this.draft,
    required this.room,
    required this.date,
    required this.isRunStart,
    required this.isRunEnd,
    required this.isDraftRunStart,
    required this.isDraftRunEnd,
    required this.isToday,
    required this.notReady,
    required this.isPast,
    required this.isWeekend,
    required this.isHit,
    required this.isActiveHit,
    required this.isFlash,
    required this.size,
    required this.height,
    required this.onTapStay,
    required this.onLongPressStay,
    required this.onTapVacant,
    required this.onTapDraft,
    required this.onDormPartial,
  });

  @override
  State<_Tile> createState() => _TileState();
}

/// A stay tile's long press has to survive sitting inside the row's own
/// horizontal [SingleChildScrollView] — [GestureDetector]'s built-in
/// long-press recognizer and the scroll view's drag recognizer are both in
/// the same gesture arena, and the tiniest finger wobble during a real
/// long-press routinely lets the drag recognizer win first, silently
/// swallowing the press before the quick-peek dialog ever opens. [Listener]
/// sits outside that arena entirely — it sees every raw pointer event
/// regardless of who wins it — so the long press is timed by hand here
/// instead of trusting [GestureDetector.onLongPress] to survive the
/// scrollable around it.
class _TileState extends State<_Tile> {
  static const _longPressDuration = Duration(milliseconds: 500);
  // A bit more forgiving than the default touch slop (18px): a long press
  // held against a chart the desk may also be mid-scroll of needs more
  // wobble room than a tap does before it's fairly called a drag instead.
  static const _moveSlop = 20.0;

  Offset? _downPosition;
  Timer? _longPressTimer;
  bool _longPressFired = false;

  @override
  void dispose() {
    _longPressTimer?.cancel();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    _downPosition = event.position;
    _longPressFired = false;
    _longPressTimer?.cancel();
    _longPressTimer = Timer(_longPressDuration, () {
      _longPressTimer = null;
      _longPressFired = true;
      // Checked before widget.stay: stayOn() always names one "winner"
      // booking even on a partial dormitory night (several share the same
      // tile), so a partial night must route to the bed picker first — not
      // the quick-peek sheet for whichever single stay happened to win.
      if (widget.dormitoryOccupancy?.isPartial ?? false) {
        // Mirrors the web tape chart's own click on a partial dormitory
        // tile — a bed picker, not the plain vacant-night info card below,
        // since several different bookings can share this one night.
        widget.onDormPartial();
        return;
      }
      final s = widget.stay;
      if (s != null) {
        widget.onLongPressStay(s);
      } else {
        _showNightInfo();
      }
    });
  }

  /// The touch equivalent of the web chart's own hover tooltip for a night
  /// with no booking on it — a vacant night (ready or not) or a drafted
  /// one. A real stay's long press opens the fuller quick-peek sheet
  /// instead (via [_TapeChartState._showStayQuickPeek]), which already
  /// knows about sibling rooms and the guest's other upcoming stays; this
  /// one just states what's on the night and what tapping it would do.
  void _showNightInfo() {
    if (!mounted) return;
    final draft = widget.draft;
    final notReady = widget.notReady;
    final (String topLabel, Color topColor) = draft != null
        ? ('Draft', AppTheme.draft)
        : notReady != null
        ? ('Vacant · ${notReady.label}', _kTapeNotReadyColor)
        : widget.isPast
        ? ('Nobody stayed', AppTheme.muted)
        : ('Vacant', AppTheme.vacant);
    final hint = draft != null
        ? 'Tap to finish or delete this draft'
        : widget.isPast
        ? 'This night has passed — it can’t be booked'
        : 'Tap to book this night';

    // Same dialog shell as the booked-stay quick-peek sheet
    // (showTapeQuickPeekSheet) — a light AppTheme.bg card, not a dark
    // tooltip popover, so every long-press on the chart looks like one
    // family regardless of what the tile holds.
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: AppTheme.bg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.rLarge)),
        insetPadding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(AppTheme.s16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(width: 8, height: 8, decoration: BoxDecoration(color: topColor, shape: BoxShape.circle)),
                    const SizedBox(width: AppTheme.s8),
                    Text(topLabel, style: TextStyle(color: topColor, fontSize: 12, fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  draft != null && (draft.guestName ?? '').isNotEmpty ? draft.guestName! : 'Room ${widget.room.roomNumber}',
                  style: const TextStyle(color: AppTheme.heading, fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  draft != null ? 'Room ${widget.room.roomNumber} · ${widget.room.categoryName}' : widget.room.categoryName,
                  style: const TextStyle(color: AppTheme.muted, fontSize: 13),
                ),
                if (notReady != null && notReady.note.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(notReady.note, style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
                ],
                const SizedBox(height: 6),
                Text(formatDate(widget.date), style: const TextStyle(color: AppTheme.text, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: AppTheme.s16),
                Text(hint, style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _onPointerMove(PointerMoveEvent event) {
    final start = _downPosition;
    if (start == null || _longPressTimer == null) return;
    if ((event.position - start).distance > _moveSlop) {
      _longPressTimer?.cancel();
      _longPressTimer = null;
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    _longPressTimer?.cancel();
    _longPressTimer = null;
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _longPressTimer?.cancel();
    _longPressTimer = null;
  }

  Color get _fill {
    final s = widget.stay;
    // Only asked for a bar, so no stay means a draft; empty nights are
    // coloured in [_tile].
    if (s == null) return AppTheme.draft;
    switch (s.status) {
      case 'CHECKED_IN':
        return AppTheme.checkedIn;
      case 'CHECKED_OUT':
        return AppTheme.stayed;
      default:
        return AppTheme.reserved;
    }
  }

  @override
  Widget build(BuildContext context) =>
      widget.isActiveHit ? _Blink(child: _tile(context)) : _tile(context);

  Widget _tile(BuildContext context) {
    final s = widget.stay;
    final d = widget.draft;
    final occ = widget.dormitoryOccupancy;
    // A partial dormitory night — some beds held, some still free — is drawn
    // and tapped like a vacant night with a headcount on it, not like a
    // single stay's bar: several different bookings can share it, and a tap
    // opens a new booking against whichever beds are still free rather than
    // any one of them.
    final isPartial = occ?.isPartial ?? false;
    // An empty night, drawn with tapeChart.css's own vacant / weekend / past /
    // not-ready colours.
    final empty = s == null && d == null && !isPartial && !widget.isFlash;
    final emptyFill = widget.notReady != null
        ? _kTapeNotReadyColor
        : widget.isPast
        ? const Color(0xFFECEEF1)
        : widget.isWeekend
        ? const Color(0xFFDCEFE3)
        : const Color(0xFFE8F5EC);
    final emptyEdge = widget.notReady != null
        ? _kTapeNotReadyColor
        : widget.isPast
        ? Colors.transparent
        : const Color(0xFF9FCFB2);
    final bar = !empty && !isPartial && !widget.isFlash;
    // A night the guest stayed past the booked check-out: same fill, striped,
    // and ringed red on the last night when another guest is booked in next.
    final bookedOut = DateTime.tryParse(s?.checkOutDate ?? '');
    final overNight =
        s != null &&
        s.overstayNights > 0 &&
        bookedOut != null &&
        !widget.date.isBefore(bookedOut);
    final overConflict =
        overNight && s.overstayConflictGuest != null && widget.isRunEnd;

    // A vacant night stands alone — each is its own small rounded box, the
    // way the web tape chart draws an empty grid. A stay's own nights are
    // never rounded or gapped except at the two ends of the run itself, so
    // they read as one continuous bar the whole length of the booking
    // rather than a row of separately boxed nights — a run of nights parked
    // under the same draft reads the same way. A partial dormitory night
    // stands alone the same way a vacant one does — several bookings can
    // share it, so there is no one run to draw as a continuous bar.
    final roundLeft =
        isPartial ||
        (s != null ? widget.isRunStart : (d != null ? widget.isDraftRunStart : true));
    final roundRight =
        isPartial ||
        (s != null ? widget.isRunEnd : (d != null ? widget.isDraftRunEnd : true));
    // A vacant night in the past still opens a booking, exactly as the web
    // tape chart's own click does — a stay taken on paper over the weekend
    // has to be enterable against the nights it actually happened on. Past
    // only dims the tile; it never locks it.
    //
    // A draft on the night opens that draft rather than starting a new
    // booking, the same as the web tape chart's own draft tile — the room is
    // still sellable, but whoever parked it should be finished or thrown
    // away before the night is sold from under them.
    return Listener(
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: GestureDetector(
        onTap: () {
          // A long press that just fired must not also register as the tap
          // its own pointer-up otherwise completes — opening the stay's
          // detail screen right behind the quick-peek dialog it just opened.
          if (_longPressFired) {
            _longPressFired = false;
            return;
          }
          if (isPartial) {
            // Mirrors the web tape chart's own click on a partial dormitory
            // tile: several different bookings can share this one night, so
            // a tap opens the bed picker rather than guessing which bed —
            // free or already taken — the desk meant.
            widget.onDormPartial();
          } else if (s != null) {
            widget.onTapStay(s);
          } else if (d != null) {
            widget.onTapDraft(d);
          } else {
            widget.onTapVacant();
          }
        },
        child: Container(
          width: widget.size,
          height: widget.height,
          padding: EdgeInsets.only(
            // The web's 26px box in a 30px column, bars inset 2px at the ends.
            top: 2,
            bottom: 2,
            left: roundLeft ? (bar ? 2 : 1.5) : 0,
            right: roundRight ? (bar ? 2 : 1.5) : 0,
          ),
          // A stay's bar is one tile per night; at fractional display scales
          // (Windows 125%/150%) the joins anti-alias into faint vertical
          // lines. Joined edges bleed half a pixel into the neighbour so the
          // bar reads as one unbroken piece.
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                top: 0,
                bottom: 0,
                left: bar && !roundLeft ? -0.5 : 0,
                right: bar && !roundRight ? -0.5 : 0,
                child: Container(
                  decoration: BoxDecoration(
                    // A quick-peek pick lights the tile up a flat, unmistakable
                    // amber — distinct from every other colour the chart already
                    // uses for status, search or today — rather than only ringing
                    // it, so it still reads clearly against a tile already its own
                    // bright fill (checked-in green, reserved orange-brown, …).
                    color: widget.isFlash
                        ? _Tile._flashColor
                        : (isPartial || bar ? null : emptyFill),
                    boxShadow: widget.isFlash
                        ? [
                            BoxShadow(
                              color: _Tile._flashColor.withValues(alpha: 0.65),
                              blurRadius: 6,
                              spreadRadius: 1,
                            ),
                          ]
                        : null,
                    gradient: isPartial && !widget.isFlash
                        ? LinearGradient(
                            colors: [
                              AppTheme.reserved,
                              AppTheme.reserved,
                              AppTheme.vacant.withValues(alpha: 0.16),
                              AppTheme.vacant.withValues(alpha: 0.16),
                            ],
                            stops: [
                              0,
                              occ!.occupied / occ.total,
                              occ.occupied / occ.total,
                              1,
                            ],
                          )
                        // A stay's bar: its colour under a soft top highlight.
                        : bar
                        ? LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color.alphaBlend(
                                Colors.white.withValues(alpha: 0.16),
                                _fill,
                              ),
                              Color.alphaBlend(
                                Colors.black.withValues(alpha: 0.04),
                                _fill,
                              ),
                            ],
                          )
                        : null,
                    borderRadius: BorderRadius.horizontal(
                      left: roundLeft
                          ? Radius.circular(bar ? 6 : 4)
                          : Radius.zero,
                      right: roundRight
                          ? Radius.circular(bar ? 6 : 4)
                          : Radius.zero,
                    ),
                    // A search hit rings violet — a colour nothing else on the chart
                    // uses, the same way the web tape chart marks it — brighter and
                    // thicker on the one hit the stepper is actually on. Today's own
                    // ring is skipped once a stay or a draft already fills the
                    // night: the fill colour already says the room is taken (or
                    // parked), and a ring drawn on just one night of a run would cut
                    // a notch into an otherwise unbroken bar.
                    border: widget.isFlash
                        ? Border.all(color: const Color(0xFFB8540A), width: 2.5)
                        : widget.isActiveHit
                        ? Border.all(color: const Color(0xFF7C3AED), width: 2.2)
                        : widget.isHit
                        ? Border.all(
                            color: const Color(
                              0xFF7C3AED,
                            ).withValues(alpha: 0.55),
                            width: 1.6,
                          )
                        : overConflict
                        ? Border.all(color: const Color(0xFFE0453C), width: 2)
                        // Today is marked in the date header only, as on the web.
                        : empty
                        ? Border.all(color: emptyEdge)
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: isPartial && widget.size >= 34
                      ? Text(
                          '${occ!.occupied}/${occ.total}',
                          style: const TextStyle(
                            color: AppTheme.heading,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        )
                      // An online stay carries its platform's letter on the first
                      // night only, like the web chart's chip: one mark per stay.
                      : (s != null && s.isOta && widget.isRunStart)
                      ? OtaChip(channel: s.channel)
                      // Overstay keeps the stay's own colour; the extra-night count
                      // sits on the bar's last night, like the web chip past its end.
                      : (overNight && widget.isRunEnd)
                      ? Center(
                          child: Text(
                            '+${s.overstayNights}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        )
                      : empty && (!widget.isPast || widget.notReady != null)
                      ? CustomPaint(
                          size: Size.infinite,
                          painter: widget.notReady != null
                              ? const TapeCarvePainter(Color(0x38000000), null)
                              : const TapeCarvePainter(
                                  Color(0xFFBFD8C7),
                                  Colors.white,
                                ),
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The web's inset box-shadows (`.tape-tile--vacant`): [shade] along the top
/// and left, [light] along the bottom and right, so an empty night looks carved.
class TapeCarvePainter extends CustomPainter {
  final Color shade;
  final Color? light;
  const TapeCarvePainter(this.shade, this.light);

  @override
  void paint(Canvas canvas, Size size) {
    final box = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(3));
    canvas.clipRRect(box);
    // Everything outside the box, shifted in by [shift] and blurred: only the
    // soft edge that lands inside the clip shows.
    void edge(Color color, double shift, double blur) => canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(box.outerRect.inflate(8))
        ..addRRect(box.shift(Offset(shift, shift))),
      Paint()
        ..color = color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur),
    );
    edge(shade, 1.5, 1.4);
    if (light != null) edge(light!, -1, 0.9);
  }

  @override
  bool shouldRepaint(TapeCarvePainter old) => old.shade != shade || old.light != light;
}

/// The blinking ring on the stay picked in the search, the app's version of
/// the web chart's pulse. Holds still when the system asks for no animations.
class _Blink extends StatefulWidget {
  final Widget child;
  const _Blink({required this.child});

  @override
  State<_Blink> createState() => _BlinkState();
}

class _BlinkState extends State<_Blink> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 600))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _pulse,
      child: widget.child,
      builder: (context, child) {
        final t = still ? 1.0 : _pulse.value;
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            color: const Color(0xFF7C3AED).withValues(alpha: 0.35 * t),
            border: Border.all(color: const Color(0xFF7C3AED).withValues(alpha: t), width: 2.5),
            borderRadius: BorderRadius.circular(6),
          ),
          child: child,
        );
      },
    );
  }
}

// ── Desktop toolbar: month, today, the two ways in, and the colour key ──────

/// Above the chart on a desktop window, laid out like the web's: month stepper
/// and Today on the left, the Drafts and New booking buttons on the right,
/// and under them the colour key as pills — what each tile colour means and
/// how many rooms are in that state today, plus the day's occupancy.
class _ChartToolbar extends StatelessWidget {
  final List<ChartSection> sections;
  final DateTime today;
  final DateTime from;
  final ValueListenable<(DateTime, DateTime)?> visibleRange;
  final Map<int, ({String label, String note})> notReady;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onToday;
  final int draftCount;
  final VoidCallback onNewBooking;
  final VoidCallback onDrafts;
  final VoidCallback onQuotation;

  final Widget? search;

  /// Narrow window only: the search field is standing in for the month
  /// stepper and Today.
  final bool searchOpen;
  final ValueChanged<bool> onSearchToggle;

  const _ChartToolbar({
    this.search,
    required this.searchOpen,
    required this.onSearchToggle,
    required this.sections,
    required this.today,
    required this.from,
    required this.visibleRange,
    required this.notReady,
    required this.draftCount,
    required this.onNewBooking,
    required this.onDrafts,
    required this.onQuotation,
    required this.onPrev,
    required this.onNext,
    required this.onToday,
  });

  static const _short = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "14 Nov – 23 Dec 2026", or with both years when the range crosses one.
  static String _rangeLabel(DateTime a, DateTime b) {
    String d(DateTime x, {bool year = false}) => '${x.day} ${_short[x.month - 1]}${year ? ' ${x.year}' : ''}';
    return a.year == b.year ? '${d(a)} – ${d(b, year: true)}' : '${d(a, year: true)} – ${d(b, year: true)}';
  }

  static BoxDecoration _pill() => BoxDecoration(
    color: AppTheme.card,
    borderRadius: BorderRadius.circular(999),
    border: Border.all(color: AppTheme.border2),
    boxShadow: AppTheme.extruded,
  );

  /// The legend following a colour into the Guest Register's cut of it, the
  /// way the web does: the shell is told through the same hand-off a push uses.
  static void _openRegister(BuildContext context, String status, {bool today = false}) {
    ProviderScope.containerOf(context).read(registerPresetProvider.notifier).state = (status: status, today: today);
    PushService.opened.value = 'register';
  }

  @override
  Widget build(BuildContext context) {
    var reserved = 0, checkedIn = 0, stayed = 0, blocked = 0, vacant = 0, total = 0;
    for (final section in sections) {
      for (final r in section.rooms) {
        total++;
        final stay = r.stayOn(today);
        if (stay != null) {
          switch (stay.status) {
            case 'CHECKED_IN':
              checkedIn++;
            case 'CHECKED_OUT':
              stayed++;
            default:
              reserved++;
          }
        } else if (r.draftOn(today) != null) {
          // A drafted room is neither vacant nor counted here; the Draft chip counts parked drafts.
        } else if (notReady.containsKey(r.room.id)) {
          blocked++;
        } else {
          vacant++;
        }
      }
    }
    final sold = total == 0 ? 0 : (((reserved + checkedIn + stayed) * 100) / total).round();

    final navButtonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.rMedium));

    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(builder: (context, box) {
          // Too narrow for a search field beside full-size buttons: it becomes
          // an icon, and opens over the month stepper and Today.
          final inline = box.maxWidth >= 1000;
          final iconSearch = !inline && search != null;
          final open = iconSearch && searchOpen;
          return Row(
            children: [
              Stack(
                children: [
                  // Hidden but still sized, so the field gets exactly this space.
                  Visibility(
                    visible: !open,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                    // Month stepper pill.
                    Container(
                      decoration: _pill(),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Previous month',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.chevron_left_rounded),
                            onPressed: onPrev,
                          ),
                          SizedBox(
                            // Narrower on a 1100-1300 px window (rail takes 240).
                            width: MediaQuery.sizeOf(context).width < AppTheme.bpChartRoomy ? 210 : 250,
                            child: ValueListenableBuilder<(DateTime, DateTime)?>(
                              valueListenable: visibleRange,
                              builder: (_, range, __) => Text(
                                range == null
                                    ? '${_DateHeader._months[from.month - 1]} ${from.year}'
                                    : _rangeLabel(range.$1, range.$2),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Next month',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.chevron_right_rounded),
                            onPressed: onNext,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppTheme.s12),
                    InkWell(
                      onTap: onToday,
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        decoration: _pill(),
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                        child: const Text(
                          'Today',
                          style: TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                        if (iconSearch) ...[
                          const SizedBox(width: AppTheme.s12),
                          DecoratedBox(
                            decoration: _pill(),
                            child: IconButton(
                              tooltip: 'Search guest, phone, ID',
                              icon: const Icon(Icons.search_rounded, color: AppTheme.heading),
                              onPressed: () => onSearchToggle(true),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (open)
                    Positioned.fill(
                      child: Row(
                        children: [
                          Expanded(child: search!),
                          IconButton(
                            tooltip: 'Close search',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => onSearchToggle(false),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              if (inline && search != null) ...[
                const SizedBox(width: AppTheme.s12),
                SizedBox(width: (box.maxWidth - 800).clamp(200.0, 340.0), child: search),
              ],
              const SizedBox(width: AppTheme.s12),
              // The actions right-aligned; they scale down together rather
              // than overflow when large text leaves no room.
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
              // Quotation: price a stay for a guest, without leaving the register.
              OutlinedButton.icon(
                onPressed: onQuotation,
                icon: const Icon(Icons.request_quote_rounded, size: 20),
                label: const Text('Quotation'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.sidebarBrand,
                  backgroundColor: AppTheme.card,
                  side: const BorderSide(color: AppTheme.sidebarBrand, width: 1.4),
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  shape: navButtonShape,
                ),
              ),
              const SizedBox(width: AppTheme.s12),
              // New booking: the primary action.
              FilledButton.icon(
                onPressed: onNewBooking,
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text('New booking'),
                // The web chart's blue (`.bookings-panel__toolbar-actions .btn-accent`).
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF3B5A8C),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  shape: navButtonShape,
                  elevation: 3,
                  shadowColor: const Color(0xFF1B2A42).withValues(alpha: 0.5),
                ),
              ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
          }),
          const SizedBox(height: AppTheme.s8),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _LegendItem(color: AppTheme.vacant.withValues(alpha: 0.35), label: 'Vacant', count: vacant, outlined: true),
                    _LegendItem(color: _kTapeNotReadyColor, label: 'Not ready', count: blocked),
                    _LegendItem(color: AppTheme.reserved, label: 'Reserved', count: reserved, onTap: () => _openRegister(context, 'BOOKED')),
                    _LegendItem(color: AppTheme.checkedIn, label: 'Checked in', count: checkedIn, onTap: () => _openRegister(context, 'CHECKED_IN', today: true)),
                    _LegendItem(color: AppTheme.stayed, label: 'Stayed', count: stayed, onTap: () => _openRegister(context, 'CHECKED_OUT')),
                    _LegendItem(color: AppTheme.draft, label: 'Draft', count: draftCount, onTap: onDrafts),
                  ],
                ),
              ),
              const SizedBox(width: AppTheme.s12),
              Text(
                '$sold% sold today',
                style: const TextStyle(color: AppTheme.muted, fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One colour-key pill: swatch, the status's name, and today's room count.
class _LegendItem extends StatelessWidget {
  final Color color;
  final String label;
  final int count;
  final bool outlined;
  final VoidCallback? onTap;

  const _LegendItem({
    required this.color,
    required this.label,
    required this.count,
    this.outlined = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: _ChartToolbar._pill(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 13,
            height: 13,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(3),
              border: outlined ? Border.all(color: AppTheme.vacant.withValues(alpha: 0.6)) : null,
            ),
          ),
          const SizedBox(width: 7),
          Text(
            label,
            style: const TextStyle(color: AppTheme.heading, fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: const TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
    if (onTap == null) return pill;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: pill),
    );
  }
}
