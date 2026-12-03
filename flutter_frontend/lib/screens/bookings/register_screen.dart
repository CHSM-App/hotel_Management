import 'package:flutter/material.dart';
import '../../widgets/compact_date_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/booking.dart';
import '../../domain/models/draft.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../reports/report_widgets.dart';
import '../theme.dart';
import 'booking_actions.dart';
import 'booking_detail_screen.dart';
import 'id_proof_viewer_screen.dart';
import 'take_booking_screen.dart';
import '../../widgets/adaptive_grid.dart';
import '../../widgets/h_scroll_table.dart';
import '../../widgets/ota_widgets.dart';
import '../../widgets/page_kit.dart';

/// The guest register: every stay whose dates overlap a range, searchable and
/// cut by status, with the same summary strip the web's own Guest register
/// page opens on. See frontend/src/pages/lodge/GuestRegister.jsx — this is
/// its list and its stat tiles, laid out as cards rather than a wide table (a
/// phone has no room for eight columns), with sorting, drafts and the deep
/// ID-proof viewer left to the web desk that already has them.
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  late String _fromDate = _startOfMonth();
  late String _toDate = _today();
  String _search = '';
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  /// Empty means "no cut" — the same meaning 'ALL' carries on the web page.
  final Set<String> _statuses = {};

  /// Desktop only: the register as a table (default) or as cards.
  bool _asTable = true;

  List<Booking>? _bookings;
  List<BookingDraft> _drafts = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    _stretchToDateForFutureBookings();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static String _today() => _iso(DateTime.now());

  static String _startOfMonth() {
    final now = DateTime.now();
    return _iso(DateTime(now.year, now.month, 1));
  }

  /// The default range's end is "today", but a lodge with reservations
  /// further out than that would open this screen already hiding them — and
  /// showing fewer rows than the web register, whose own page does this same
  /// stretch. Asks once, unfiltered, for the latest checkout on file and
  /// pulls the opening 'To' out to meet it. Only stretches forward, and only
  /// while 'To' is still the default: a range the desk has since chosen by
  /// hand is left alone.
  Future<void> _stretchToDateForFutureBookings() async {
    try {
      final all = await ref.read(bookingUsecaseProvider).bookings();
      if (!mounted) return;
      var latest = '';
      for (final b in all) {
        final co = b.checkOutDate;
        if (co != null && co.compareTo(latest) > 0) latest = co;
      }
      final today = _today();
      if (latest.compareTo(today) > 0 && _toDate == today) {
        setState(() => _toDate = latest);
        await _load();
      }
    } catch (_) {
      // Best-effort widening — a failed probe leaves the default range in
      // place rather than blocking the register the desk actually asked for.
    }
  }

  /// [silent] skips the full-list spinner — used coming back from a stay's
  /// own detail screen, where the list underneath is already on the right
  /// range and losing it to a blank loader for the moment a refetch takes
  /// would read as the whole register reloading rather than one row
  /// quietly catching up.
  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final rows = await ref
          .read(bookingUsecaseProvider)
          .bookings(fromDate: _fromDate, toDate: _toDate);
      // Drafts have no date range: some are parked before room or dates are
      // chosen. Keep them available to the register's Draft filter.
      final drafts = await ref
          .read(bookingUsecaseProvider)
          .drafts()
          .catchError((_) => <BookingDraft>[]);
      if (!mounted) return;
      setState(() {
        _bookings = rows;
        _drafts = drafts;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      // A silent refresh that fails leaves the list exactly as it was —
      // the desk didn't ask for this fetch, so it shouldn't lose the rows
      // it can already see over it failing quietly in the background.
      if (silent) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the register.';
      });
    }
  }

  void _setRange(String from, String to) {
    setState(() {
      _fromDate = from;
      _toDate = to.compareTo(from) < 0 ? from : to;
    });
    _load();
  }

  void _toggleStatus(String key) {
    setState(() {
      if (_statuses.contains(key)) {
        _statuses.remove(key);
      } else {
        _statuses.add(key);
      }
    });
  }

  void _clearStatuses() => setState(_statuses.clear);

  /// Quick date ranges for the filter sheet: key, label, and the From/To
  /// they stand for as of today.
  static const _kRangePresets = [
    ('today', 'Today'),
    ('last7', 'Last 7 days'),
    ('month', 'This month'),
    ('lastMonth', 'Last month'),
  ];

  static (String, String) _presetRange(String key) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return switch (key) {
      'today' => (_iso(today), _iso(today)),
      'last7' => (_iso(today.subtract(const Duration(days: 6))), _iso(today)),
      'lastMonth' => (
        _iso(DateTime(now.year, now.month - 1, 1)),
        _iso(DateTime(now.year, now.month, 0)),
      ),
      _ => (_iso(DateTime(now.year, now.month, 1)), _iso(today)),
    };
  }

  /// The date shortcuts and the status cut, in one bottom sheet behind the
  /// funnel icon. Statuses are multi-select, so the sheet stays open and
  /// rebuilds itself as they toggle; a date shortcut applies and closes.
  Future<void> _openFilter() {
    return showNeuFilterSheet(
      context,
      multi: true,
      (close) => StatefulBuilder(
        builder: (context, setSheet) {
          final counts = <String, int>{};
          for (final b in _searched) {
            counts[b.status ?? ''] = (counts[b.status ?? ''] ?? 0) + 1;
          }
          counts['DRAFT'] = _searchedDrafts.length;
          return NeuFilterPanel(
            title: 'DATE',
            children: [
              for (final (key, label) in _kRangePresets)
                NeuFilterRow(
                  label: label,
                  on: (_presetRange(key) == (_fromDate, _toDate)),
                  icon: Icons.event_rounded,
                  onTap: () {
                    final (from, to) = _presetRange(key);
                    _setRange(from, to);
                    close();
                  },
                ),
              const NeuFilterSection('STATUS'),
              NeuFilterRow(
                label: 'All',
                count: _searched.length + _searchedDrafts.length,
                on: _statuses.isEmpty,
                icon: Icons.apps_rounded,
                onTap: () {
                  _clearStatuses();
                  setSheet(() {});
                },
              ),
              for (final key in _kStatusOrder)
                NeuFilterRow(
                  label: kRegisterStatusLabel[key]!,
                  count: counts[key] ?? 0,
                  on: _statuses.contains(key),
                  color: BookingActions.statusColor(key),
                  icon: _kStatusIcon[key]!,
                  onTap: () {
                    _toggleStatus(key);
                    setSheet(() {});
                  },
                ),
              NeuFilterRow(
                label: 'Draft',
                count: counts['DRAFT'] ?? 0,
                on: _statuses.contains('DRAFT'),
                color: AppTheme.draft,
                icon: Icons.edit_note_rounded,
                onTap: () {
                  _toggleStatus('DRAFT');
                  setSheet(() {});
                },
              ),
            ],
          );
        },
      ),
      onReset: () {
        _clearStatuses();
        _setRange(_startOfMonth(), _today());
      },
    );
  }

  List<Booking> get _searched {
    final rows = _bookings;
    if (rows == null) return const [];
    final query = _search.trim().toLowerCase();
    if (query.isEmpty) return rows;
    return rows.where((b) {
      if ((b.guestName ?? '').toLowerCase().contains(query)) return true;
      if ((b.roomNumber ?? '').toLowerCase().contains(query)) return true;
      if ((b.invoiceNumber ?? '').toLowerCase().contains(query)) return true;
      if ((b.bookingNumber ?? '').toLowerCase().contains(query)) return true;
      // What the online platform calls the booking.
      if ((b.externalBookingId ?? '').toLowerCase().contains(query)) return true;
      if ((b.cmBookingId ?? '').toLowerCase().contains(query)) return true;
      if ((b.guestPhone ?? '').contains(query)) return true;
      return b.coGuestNames.any((n) => n.toLowerCase().contains(query));
    }).toList();
  }

  List<Booking> get _filtered {
    final rows = _searched;
    if (_statuses.isEmpty) return rows;
    return rows.where((b) => _statuses.contains(b.status)).toList();
  }

  List<BookingDraft> get _searchedDrafts {
    final query = _search.trim().toLowerCase();
    if (query.isEmpty) return _drafts;
    return _drafts.where((d) {
      final form = d.form;
      return (d.guestName ?? form.guestName).toLowerCase().contains(query) ||
          (d.roomNumber ?? '').toLowerCase().contains(query) ||
          form.guestPhone.toLowerCase().contains(query);
    }).toList();
  }

  List<BookingDraft> get _filteredDrafts =>
      _statuses.isEmpty || _statuses.contains('DRAFT')
      ? _searchedDrafts
      : const [];

  Future<void> _open(Booking b) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: b.id)),
    );
    _load(silent: true);
  }

  Future<void> _openDraft(BookingDraft d) async {
    await Navigator.of(context).push(FullWidthRoute(builder: (_) => TakeBookingScreen(draft: d)));
    _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    final showingStays =
        _statuses.isEmpty || _statuses.any((s) => s != 'DRAFT');
    final visibleBookings = showingStays ? filtered : const <Booking>[];
    final visibleDrafts = _filteredDrafts;

    return SearchShortcut(
      focusNode: _searchFocus,
      child: RefreshIndicator(
      onRefresh: _load,
      color: AppTheme.accent,
      // In table view the toolbar stays put and the table takes the rest of the
      // window; otherwise the page scrolls as one.
      child: TablePageBody(
        table: AppTheme.isDesktop(context) && _asTable,
        padding: EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s12,
          AppTheme.s16,
          AppTheme.isDesktop(context) && _asTable ? AppTheme.s12 : AppTheme.s32,
        ),
        children: [
          _RangeAndSearch(
            fromDate: _fromDate,
            toDate: _toDate,
            searchController: _searchController,
            searchFocus: _searchFocus,
            searchNotEmpty: _search.isNotEmpty,
            activeFilterCount: _statuses.length,
            onFromTo: _setRange,
            onSearch: (v) => setState(() => _search = v),
            onToggleFilter: _openFilter,
            viewSwitch: _ViewSwitch(asTable: _asTable, onChanged: (v) => setState(() => _asTable = v)),
          ),
          const SizedBox(height: AppTheme.s12),
          if (_loading)
            const ReportLoading()
          else if (_error != null)
            ReportError(message: _error!)
          else ...[
            if (visibleBookings.isEmpty && visibleDrafts.isEmpty)
              const NeuNotice(
                icon: Icons.groups_outlined,
                message: 'No guests match this range and filter.',
              )
            else ...[
              if (AppTheme.isDesktop(context))
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppTheme.s4, 0, 0, AppTheme.s8),
                  child: Text(
                    [
                      '${visibleBookings.length} ${visibleBookings.length == 1 ? 'stay' : 'stays'}',
                      if (visibleDrafts.isNotEmpty)
                        '${visibleDrafts.length} ${visibleDrafts.length == 1 ? 'draft' : 'drafts'}',
                    ].join(' · '),
                    style: const TextStyle(color: AppTheme.muted, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              if (AppTheme.isDesktop(context) && _asTable)
                _RegisterTable(
                  bookings: visibleBookings,
                  drafts: visibleDrafts,
                  onOpen: _open,
                  onOpenDraft: _openDraft,
                )
              else ...[
                // Ahead of the stays: under a long register nobody finds them.
                if (visibleDrafts.isNotEmpty) ...[
                  _SectionLabel('DRAFTS (${visibleDrafts.length})'),
                  AdaptiveGrid(
                    minTileWidth: 440,
                    children: [
                      for (final d in visibleDrafts) _DraftRegisterCard(draft: d, onTap: () => _openDraft(d)),
                    ],
                  ),
                  if (visibleBookings.isNotEmpty) ...[
                    const SizedBox(height: AppTheme.s4),
                    _SectionLabel('STAYS (${visibleBookings.length})'),
                  ],
                ],
                AdaptiveGrid(
                  minTileWidth: 440,
                  children: [
                    for (final b in visibleBookings) _RegisterCard(booking: b, onTap: () => _open(b)),
                  ],
                ),
              ],
            ],
          ],
        ],
      ),
      ),
    );
  }
}

/// The register's own words for a status — "Reserved" and "Stayed" rather
/// than "Booked" and "Checked out", the way the web page's own filter chips
/// and status column word it (STAY_STATUS_CHIP_LABEL). Kept apart from
/// [BookingActions.statusLabel], which is what the detail screen's header
/// still uses.
const kRegisterStatusLabel = <String, String>{
  'BOOKED': 'Reserved',
  'CHECKED_IN': 'Checked in',
  'CHECKED_OUT': 'Stayed',
  'CANCELLED': 'Cancelled',
};

const _kStatusOrder = ['CHECKED_IN', 'BOOKED', 'CHECKED_OUT', 'CANCELLED'];

/// One icon per status — a chip carries its type at a glance rather than
/// relying on the label alone, the same way the tape chart's own tiles are
/// told apart by more than colour.
const _kStatusIcon = <String, IconData>{
  'CHECKED_IN': Icons.login_rounded,
  'BOOKED': Icons.event_available_rounded,
  'CHECKED_OUT': Icons.logout_rounded,
  'CANCELLED': Icons.cancel_rounded,
};

// ── Range + search ───────────────────────────────────────────────────────────

/// Dates, search, filter and the view switch share one height and one frame, so
/// the toolbar reads as a single row of controls.
const double _kControlHeight = 44;

BoxDecoration _controlBox(BuildContext context) => BoxDecoration(
  color: AppTheme.card,
  borderRadius: AppTheme.searchRadius(context),
  border: AppTheme.searchBorder(context),
  boxShadow: AppTheme.subtle,
);

class _RangeAndSearch extends StatelessWidget {
  final String fromDate;
  final String toDate;
  final TextEditingController searchController;
  final FocusNode searchFocus;
  final bool searchNotEmpty;
  final int activeFilterCount;
  final void Function(String from, String to) onFromTo;
  final ValueChanged<String> onSearch;
  final VoidCallback onToggleFilter;

  const _RangeAndSearch({
    required this.fromDate,
    required this.toDate,
    required this.searchController,
    required this.searchFocus,
    required this.searchNotEmpty,
    required this.activeFilterCount,
    required this.onFromTo,
    required this.onSearch,
    required this.onToggleFilter,
    required this.viewSwitch,
  });

  /// Table / cards, shown at the end of the row on a desktop.
  final Widget viewSwitch;

  @override
  Widget build(BuildContext context) {
    final from = _DateField(
      label: 'From',
      value: fromDate,
      onPick: (v) => onFromTo(v, toDate),
    );
    final to = _DateField(
      label: 'To',
      value: toDate,
      minDate: fromDate,
      onPick: (v) => onFromTo(fromDate, v),
    );
    final search = Container(
                height: _kControlHeight,
                padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
                decoration: _controlBox(context),
                child: Row(
                  children: [
                    const Icon(Icons.search_rounded, size: 18, color: AppTheme.muted),
                    const SizedBox(width: AppTheme.s8),
                    Expanded(
                      child: TextField(
                        onChanged: onSearch,
                        controller: searchController,
                        focusNode: searchFocus,
                        style: const TextStyle(
                          color: AppTheme.heading,
                          fontSize: 14,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Name, room, phone or bill number',
                          hintStyle: TextStyle(
                            color: AppTheme.muted,
                            fontSize: 14,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(vertical: 10),
                        ),
                      ),
                    ),
                    if (searchNotEmpty)
                      GestureDetector(
                        onTap: () {
                          searchController.clear();
                          onSearch('');
                        },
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
    final filter = _FilterButton(
      count: activeFilterCount,
      onTap: onToggleFilter,
    );
    if (AppTheme.isDesktop(context)) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(width: 180, child: from),
          const SizedBox(width: AppTheme.s8),
          SizedBox(width: 180, child: to),
          const SizedBox(width: AppTheme.s12),
          Expanded(child: search),
          const SizedBox(width: AppTheme.s8),
          filter,
          const SizedBox(width: AppTheme.s8),
          viewSwitch,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: from),
            const SizedBox(width: AppTheme.s8),
            Expanded(child: to),
          ],
        ),
        const SizedBox(height: AppTheme.s8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: search),
            const SizedBox(width: AppTheme.s8),
            filter,
          ],
        ),
      ],
    );
  }
}

/// The status cut's own door — a funnel icon with a badge naming how many
/// statuses are on, right beside the search box and stretched to match its
/// height exactly ([IntrinsicHeight] on the row that holds both). Tapping it
/// folds the status chips open directly underneath, rather than opening a
/// sheet over the rest of the screen.
class _FilterButton extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const _FilterButton({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final on = count > 0;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: _kControlHeight,
        height: _kControlHeight,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: on
              ? const LinearGradient(
                  colors: [AppTheme.accent, AppTheme.sidebarBrand],
                )
              : null,
          color: on ? null : AppTheme.card,
          borderRadius: AppTheme.searchRadius(context),
          border: on ? null : AppTheme.searchBorder(context),
          boxShadow: on
              ? [
                  BoxShadow(
                    color: AppTheme.accent.withValues(alpha: 0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : AppTheme.subtle,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Icon(
              Icons.filter_alt_rounded,
              size: 17,
              color: on ? Colors.white : AppTheme.accent,
            ),
            if (count > 0)
              Positioned(
                top: -4,
                right: -6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppTheme.accent, width: 1.2),
                  ),
                  constraints: const BoxConstraints(
                    minWidth: 16,
                    minHeight: 16,
                  ),
                  child: Text(
                    '$count',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppTheme.accent,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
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

class _DateField extends StatelessWidget {
  final String label;
  final String value;
  final String? minDate;
  final ValueChanged<String> onPick;

  const _DateField({
    required this.label,
    required this.value,
    required this.onPick,
    this.minDate,
  });

  static const _months = [
    '',
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  @override
  Widget build(BuildContext context) {
    final parsed = DateTime.tryParse(value);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () async {
          final now = DateTime.now();
          final min = minDate != null ? DateTime.tryParse(minDate!) : null;
          final picked = await showAppDatePicker(
            context: context,
            initialDate: parsed ?? now,
            firstDate: min ?? DateTime(now.year - 5),
            lastDate: DateTime(now.year + 1),
          );
          if (picked == null) return;
          onPick(_RegisterScreenState._iso(picked));
        },
        child: Container(
          height: _kControlHeight,
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
          decoration: _controlBox(context),
          child: Row(
            children: [
              const Icon(Icons.calendar_today_rounded, size: 16, color: AppTheme.accent),
              const SizedBox(width: AppTheme.s8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(color: AppTheme.muted, fontSize: 10, height: 1.2, fontWeight: FontWeight.w600),
                    ),
                    Text(
                      parsed == null ? value : '${parsed.day} ${_months[parsed.month]} ${parsed.year}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppTheme.heading, fontSize: 13, height: 1.25, fontWeight: FontWeight.w700),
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
}

class _SectionLabel extends StatelessWidget {
  final String text;

  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(AppTheme.s4, 0, 0, AppTheme.s8),
    child: Text(
      text,
      style: const TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.6),
    ),
  );
}

class _DraftRegisterCard extends StatelessWidget {
  final BookingDraft draft;
  final VoidCallback onTap;

  const _DraftRegisterCard({required this.draft, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final form = draft.form;
    final name = (draft.guestName ?? form.guestName).trim();
    final dates = [
      draft.checkInDate,
      draft.checkOutDate,
    ].whereType<String>().where((d) => d.isNotEmpty).map(formatIsoDate).join(' – ');
    return GestureDetector(
      onTap: onTap,
      child: NeuCard(
        radius: AppTheme.rMedium,
        shadow: AppTheme.extruded,
        padding: const EdgeInsets.all(AppTheme.s16),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 52,
              decoration: BoxDecoration(
                color: AppTheme.draft,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(width: AppTheme.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name.isEmpty ? 'Draft booking' : name,
                    style: const TextStyle(
                      color: AppTheme.heading,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (draft.roomNumber != null) 'Room ${draft.roomNumber}',
                      if (dates.isNotEmpty) dates,
                      'Draft',
                    ].join(' · '),
                    style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
          ],
        ),
      ),
    );
  }
}

// ── One row ───────────────────────────────────────────────────────────────

// ── Desktop: count + cards/table toggle, and the register table ─────────────

class _ViewSwitch extends StatelessWidget {
  final bool asTable;
  final ValueChanged<bool> onChanged;

  const _ViewSwitch({required this.asTable, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    Widget seg(bool table, IconData icon, String tip) {
      final on = asTable == table;
      return Tooltip(
        message: tip,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTheme.rSmall),
          onTap: () => onChanged(table),
          child: AnimatedContainer(
            duration: AppMotion.short,
            width: 36,
            height: _kControlHeight - 8,
            decoration: BoxDecoration(
              color: on ? AppTheme.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(AppTheme.rSmall),
            ),
            child: Icon(icon, size: 18, color: on ? Colors.white : AppTheme.muted),
          ),
        ),
      );
    }

    return Container(
      height: _kControlHeight,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: _controlBox(context),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg(true, Icons.table_rows_rounded, 'Table'),
          seg(false, Icons.view_agenda_rounded, 'Cards'),
        ],
      ),
    );
  }
}

class _RegisterTable extends StatelessWidget {
  final List<Booking> bookings;
  final List<BookingDraft> drafts;
  final ValueChanged<Booking> onOpen;
  final ValueChanged<BookingDraft> onOpenDraft;

  const _RegisterTable({
    required this.bookings,
    required this.drafts,
    required this.onOpen,
    required this.onOpenDraft,
  });

  static const _cols = <(String, double, bool)>[
    ('Booking no.', 120, false), // low priority
    ('Guest', 200, false),
    ('Phone', 120, false),
    ('Room', 170, false),
    ('Came in', 160, false),
    ('Left', 160, false),
    ('Status', 120, false),
    ('Amount', 110, true),
  ];

  /// Booking no. and Left are dropped on a tablet/laptop (low priority).
  static bool hidden(BuildContext context, int i) =>
      (i == 0 || i == 5) && !AppTheme.showLowPriorityColumns(context);

  @override
  Widget build(BuildContext context) {
    final width = [
      for (var i = 0; i < _cols.length; i++)
        if (!hidden(context, i)) _cols[i].$2,
    ].fold<double>(0, (sum, w) => sum + w);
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
                    for (var i = 0; i < _cols.length; i++)
                      if (!hidden(context, i))
                      TableCol(
                        width: _cols[i].$2,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppTheme.s8,
                            vertical: 10,
                          ),
                          child: Text(
                            _cols[i].$1.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: _cols[i].$3 ? TextAlign.right : TextAlign.left,
                            style: const TextStyle(
                              color: AppTheme.muted,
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
                for (final d in drafts) _draftRow(context, d, () => onOpenDraft(d)),
                for (final b in bookings) _bookingRow(context, b, () => onOpen(b)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _cell(BuildContext context, int i, Widget child) => _RegisterTable.hidden(context, i)
    ? const SizedBox.shrink()
    : TableCol(
        width: _RegisterTable._cols[i].$2,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: 12),
          child: child,
        ),
      );

Widget _txt(String t, {Color c = AppTheme.text, FontWeight w = FontWeight.w400, TextAlign? a}) => Text(
  t,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  textAlign: a,
  style: TextStyle(color: c, fontSize: 13, fontWeight: w),
);

Widget _roomTag(String room) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
  decoration: BoxDecoration(color: AppTheme.sidebarBrandWash, borderRadius: BorderRadius.circular(6)),
  child: Text(room, style: const TextStyle(color: AppTheme.sidebarBrandInk, fontSize: 12, fontWeight: FontWeight.w700)),
);

Widget _statusTag(IconData icon, String label, Color color, {Color? ink}) => Align(
  alignment: Alignment.centerLeft,
  child: Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(999)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 11, color: ink ?? color),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(color: ink ?? color, fontSize: 11, fontWeight: FontWeight.w700)),
      ],
    ),
  ),
);

Widget _bookingRow(BuildContext context, Booking b, VoidCallback onTap) {
  final cameIn = b.actualCheckInAt;
  final left = b.actualCheckOutAt;
  final statusColor = BookingActions.statusColor(b.status);
  Widget cell(int i, Widget child) => _cell(context, i, child);
  const txt = _txt;

  return _HoverRow(
    onTap: onTap,
    children: [
      cell(0, txt(b.bookingNumber ?? '—', c: AppTheme.muted, w: FontWeight.w700)),
      cell(
        1,
        Row(
          children: [
            Flexible(
              child: txt(
                (b.guestName ?? '').trim().isEmpty
                    ? 'Guest'
                    : capitalizeWords(b.guestName),
                c: AppTheme.heading,
                w: FontWeight.w700,
              ),
            ),
            if (b.isOta) ...[
              const SizedBox(width: 6),
              OtaPill(isOta: true, channel: b.channel),
            ],
            if (b.hasIdProofDocument) _IdChip(booking: b),
          ],
        ),
      ),
      cell(2, txt((b.guestPhone ?? '').isEmpty ? '—' : b.guestPhone!)),
      cell(
        3,
        Row(
          children: [
            _roomTag(b.roomNumber ?? '—'),
            if ((b.categoryName ?? '').isNotEmpty) ...[
              const SizedBox(width: 6),
              Flexible(child: txt(b.categoryName!, c: AppTheme.muted)),
            ],
          ],
        ),
      ),
      cell(
        4,
        txt(
          cameIn != null
              ? formatDateTime(cameIn)
              : 'Due ${formatIsoDate(b.checkInDate)}',
          c: cameIn != null ? AppTheme.text : AppTheme.muted,
        ),
      ),
      cell(
        5,
        txt(
          left != null
              ? formatDateTime(left)
              : cameIn != null
              ? 'Still staying'
              : 'Due ${formatCheckOut(b.checkOutDate)}',
          c: left != null ? AppTheme.text : AppTheme.muted,
        ),
      ),
      cell(6, _statusTag(_kStatusIcon[b.status] ?? Icons.circle, kRegisterStatusLabel[b.status] ?? b.status ?? '', statusColor)),
      cell(
        7,
        txt(
          formatPrice(b.billAmount ?? b.totalPrice),
          c: AppTheme.accent,
          w: FontWeight.w700,
          a: TextAlign.right,
        ),
      ),
    ],
  );
}

/// A parked booking in the same columns as the stays, tinted and tagged so it
/// is never mistaken for one. It has no number or bill yet.
Widget _draftRow(BuildContext context, BookingDraft d, VoidCallback onTap) {
  final name = (d.guestName ?? d.form.guestName).trim();
  final phone = d.form.guestPhone;
  String day(String? iso) => (iso ?? '').isEmpty ? '—' : 'Due ${formatIsoDate(iso!)}';
  Widget cell(int i, Widget child) => _cell(context, i, child);

  return _HoverRow(
    onTap: onTap,
    color: AppTheme.draft.withValues(alpha: 0.07),
    children: [
      cell(0, _txt('—', c: AppTheme.muted)),
      cell(1, _txt(name.isEmpty ? 'Unnamed guest' : capitalizeWords(name), c: AppTheme.heading, w: FontWeight.w700)),
      cell(2, _txt(phone.isEmpty ? '—' : phone)),
      cell(
        3,
        Row(
          children: [
            _roomTag(d.roomNumber ?? '—'),
            if ((d.categoryName ?? '').isNotEmpty) ...[
              const SizedBox(width: 6),
              Flexible(child: _txt(d.categoryName!, c: AppTheme.muted)),
            ],
          ],
        ),
      ),
      cell(4, _txt(day(d.checkInDate), c: AppTheme.muted)),
      cell(5, _txt(day(d.checkOutDate), c: AppTheme.muted)),
      // Dark amber ink: the draft yellow itself is unreadable as text.
      cell(6, _statusTag(Icons.edit_note_rounded, 'Draft', AppTheme.draft, ink: const Color(0xFF8A5A00))),
      cell(7, _txt('—', c: AppTheme.muted, a: TextAlign.right)),
    ],
  );
}

class _HoverRow extends StatefulWidget {
  final VoidCallback onTap;
  final Color color;
  final List<Widget> children;

  const _HoverRow({required this.onTap, required this.children, this.color = AppTheme.card});

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppMotion.short,
          decoration: BoxDecoration(
            color: _hover ? AppTheme.sidebarBrandWash.withValues(alpha: 0.5) : widget.color,
            border: const Border(bottom: BorderSide(color: AppTheme.border, width: 0.8)),
          ),
          child: Row(children: widget.children),
        ),
      ),
    );
  }
}


class _RegisterCard extends StatelessWidget {
  final Booking booking;
  final VoidCallback onTap;

  const _RegisterCard({required this.booking, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final b = booking;
    final cameIn = b.actualCheckInAt;
    final left = b.actualCheckOutAt;
    final amount = b.billAmount ?? b.totalPrice;
    final statusColor = BookingActions.statusColor(b.status);

    return GestureDetector(
      onTap: onTap,
      child: NeuCard(
        radius: AppTheme.rMedium,
        shadow: AppTheme.extruded,
        padding: EdgeInsets.zero,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.s16,
                    AppTheme.s12,
                    AppTheme.s12,
                    AppTheme.s12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              (b.guestName ?? '').trim().isEmpty
                                  ? 'Guest'
                                  : capitalizeWords(b.guestName),
                              style: const TextStyle(
                                color: AppTheme.heading,
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                                letterSpacing: -0.1,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (b.isOta) ...[
                            const SizedBox(width: 6),
                            OtaPill(isOta: true, channel: b.channel),
                          ],
                          if (b.hasIdProofDocument) _IdChip(booking: b),
                          const SizedBox(width: AppTheme.s8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _kStatusIcon[b.status] ?? Icons.circle,
                                  size: 11,
                                  color: statusColor,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  kRegisterStatusLabel[b.status] ??
                                      b.status ??
                                      '',
                                  style: TextStyle(
                                    color: statusColor,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${b.bookingNumber != null ? '${b.bookingNumber} · ' : ''}'
                        'Room ${b.roomNumber ?? '—'}'
                        '${b.categoryName != null ? ' · ${b.categoryName}' : ''}'
                        '${(b.guestPhone ?? '').isNotEmpty ? ' · ${b.guestPhone}' : ''}',
                        style: const TextStyle(
                          color: AppTheme.muted,
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: AppTheme.s12),
                      Container(height: 1, color: AppTheme.border),
                      const SizedBox(height: AppTheme.s12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: _Field(
                              label: 'Came in',
                              value: cameIn != null
                                  ? formatDateTime(cameIn)
                                  : 'Due ${formatIsoDate(b.checkInDate)}',
                            ),
                          ),
                          const SizedBox(width: AppTheme.s8),
                          Expanded(
                            flex: 3,
                            child: _Field(
                              label: 'Left',
                              value: left != null
                                  ? formatDateTime(left)
                                  : cameIn != null
                                  ? 'Still staying'
                                  : 'Due ${formatCheckOut(b.checkOutDate)}',
                            ),
                          ),
                          const SizedBox(width: AppTheme.s8),
                          Expanded(
                            flex: 2,
                            child: _Field(
                              label: 'Amount',
                              value: formatPrice(amount),
                              accent: true,
                              alignEnd: true,
                            ),
                          ),
                        ],
                      ),
                    ],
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

class _Field extends StatelessWidget {
  final String label;
  final String value;
  final bool accent;
  final bool alignEnd;

  const _Field({
    required this.label,
    required this.value,
    this.accent = false,
    this.alignEnd = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: alignEnd
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppTheme.muted,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: alignEnd ? TextAlign.end : TextAlign.start,
          style: TextStyle(
            color: accent ? AppTheme.accent : AppTheme.heading,
            fontSize: accent ? 13 : 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}


/// Tap to open the guest's stored ID proof straight from the register.
class _IdChip extends ConsumerWidget {
  final Booking booking;
  const _IdChip({required this.booking});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.only(left: 6),
    child: InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => openBookingIdProof(
        context,
        ref,
        booking.id,
        title: 'ID proof · ${capitalizeWords(booking.guestName)}',
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: AppTheme.accent.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.visibility_outlined, size: 12, color: AppTheme.accent),
            SizedBox(width: 3),
            Text(
              'ID',
              style: TextStyle(
                color: AppTheme.accent,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
