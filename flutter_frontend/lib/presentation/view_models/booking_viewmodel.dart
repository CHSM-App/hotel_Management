library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../domain/models/booking.dart';
import '../../domain/models/charge_selections.dart';
import '../../domain/models/draft.dart';
import '../../domain/models/extra_room.dart';
import '../../domain/models/guest_match.dart';
import '../../domain/models/invoice_window.dart';
import '../../domain/models/overstay.dart';
import '../../domain/models/multi_room_logic.dart';
import '../../domain/models/quote.dart';
import '../../domain/models/room.dart';
import '../../domain/models/scanned_guest.dart';
import '../../domain/models/tape_chart.dart';
import '../../domain/usecase/booking_usecase.dart';
import '../../core/network/api_error_message.dart';

/// What the desk has chosen so far, and what the server says it costs.
///
/// One state object for the whole take-a-booking flow, because every part of it
/// depends on the parts before: the rooms depend on the dates, the quote
/// depends on the room, the extras and the agreed rate, and changing a date
/// invalidates all of it.
class BookingState {
  final bool isLoading;
  final String? error;

  /// The backend's name for the field [error] is about, from
  /// [apiErrorField] — lets a form focus the exact field instead of leaving
  /// the user to guess from a banner alone. Null when the error isn't about
  /// one field (most booking conflicts are plain 409s with no field key).
  final String? errorField;

  // ── The tape chart ───────────────────────────────────────────────────────
  /// GET /bookings/tape-chart's own answer for [chartFrom, chartTo) — every
  /// active room whether or not it has a stay in the window, plus every
  /// booking that touches it. The same purpose-built fetch the web tape chart
  /// itself draws from, rather than the setup screen's room list and the
  /// register's own fetch composed together.
  final AsyncValue<TapeChartData> chart;
  final DateTime chartFrom;
  final DateTime chartTo;

  /// What the desk has typed into the chart's own search box — a guest's
  /// name, phone, ID or invoice number, matched the same way the web tape
  /// chart's search does.
  final String chartSearch;

  /// Which of the search's own hits is the active one, for the prev/next
  /// stepper. Clamped against the hit count in [chartSearchHits] rather than
  /// stored raw, so a query that now matches fewer stays cannot point past
  /// the end of them.
  final int chartHitIndex;

  // ── Taking a booking ─────────────────────────────────────────────────────

  /// Non-null once this whole flow is correcting an existing booking rather
  /// than taking a new one. Changes what [loadRooms] asks for — an edit's
  /// own room stays free rather than reading as conflicting with itself —
  /// and what [submit] eventually does with the answers.
  final int? editBookingId;

  final DateTime? checkIn;
  final DateTime? checkOut;
  final AsyncValue<List<Room>>? rooms;
  final Room? room;

  /// Which bed(s) of a dormitory [room] this stay holds — one or more, picked
  /// by tapping multiple chips. Empty with [buyout] false means nothing
  /// chosen yet (the bed picker asks before this stay can be saved); empty
  /// with [buyout] true means the whole room. Always empty on an ordinary
  /// room.
  final List<int> bedIds;
  final bool buyout;
  final AsyncValue<AvailableBeds>? availableBeds;

  /// chargeId → what the desk has set for it. Absent means the extra is off.
  final Map<int, ExtraDraft> extras;

  /// The nightly room rate reception agreed, where it is not the category's
  /// own. Held as typed text; blank means the category price.
  final String roomTotal;

  /// Whether the desk has actually typed into the room price box this
  /// session. [roomTotal] alone can't tell a box left blank on purpose apart
  /// from one nobody has touched yet — both read as "" — so a blank box is
  /// only ever flagged as a problem to fix when this is true.
  final bool roomTotalTouched;

  /// A concession off the whole quote, as typed. Blank means none.
  ///
  /// Not a re-negotiated nightly rate — that is [roomTotal]. This comes off
  /// the total after the nights and extras are priced, which is why it is sent
  /// whole rather than divided by the nights the way an agreed total is.
  final String discount;

  final Quote? quote;
  final bool quoting;
  final bool submitting;

  /// The desk's own choice between the two pills, where the dates leave room
  /// for one — null means nothing has been chosen and [bookingType] falls
  /// back to what the dates say. Cleared on every date change: the web
  /// form's own toggle re-derives from scratch each time the dates move
  /// rather than carrying a stale choice onto a different stay.
  final bool? bookingTypeOverride;

  /// Non-null once this flow is continuing a booking that was parked as a
  /// draft rather than starting fresh — "Save draft" updates this row
  /// instead of laying down a second copy, and the moment the stay is
  /// actually taken this row is thrown away: it was only ever a stand-in.
  final int? draftId;

  // ── Multi-room bookings ──────────────────────────────────────────────────
  /// Always on now, mirroring the web form: a booking can simply gain more
  /// rooms with "+ Add another room" rather than needing a switch flipped
  /// first.
  final bool multiRoomMode;

  /// False ("Same dates for all rooms") means every extra room follows
  /// [checkIn]/[checkOut] above; true lets each carry its own — the default,
  /// matching the web form's own.
  final bool multiRoomDifferentDates;

  /// Every room after the first — room 1 itself is still [room]/[bedIds]/
  /// [extras]/[roomTotal] above, the same "first room fills the existing
  /// fields" convention the web form uses.
  final List<ExtraRoomDraft> extraRooms;

  /// The last multi-room price quote, kept alongside the flattened [quote]
  /// (which is what the existing quote card actually renders) so a save can
  /// still read each room's own totalPrice/discountAmount split.
  final MultiRoomQuote? multiQuote;

  /// Editing an existing multi-room booking: room 1's own booking_rooms row
  /// id, so saving updates it in place rather than the server reading it as
  /// a brand new room being added to the party.
  final int? primaryBookingRoomId;

  /// Non-null while correcting a billed (checked-out) stay: the dates its
  /// invoice may move within. Its presence is what puts the form into
  /// "revising" mode — the invoice is restated in place on save.
  final InvoiceEditWindow? editWindow;

  bool get revising => editBookingId != null && editWindow != null;

  BookingState({
    this.isLoading = false,
    this.error,
    this.errorField,
    this.chart = const AsyncValue.loading(),
    DateTime? chartFrom,
    DateTime? chartTo,
    this.chartSearch = '',
    this.chartHitIndex = 0,
    this.editBookingId,
    this.checkIn,
    this.checkOut,
    this.rooms,
    this.room,
    this.bedIds = const [],
    this.buyout = false,
    this.availableBeds,
    this.extras = const {},
    this.roomTotal = '',
    this.roomTotalTouched = false,
    this.discount = '',
    this.quote,
    this.quoting = false,
    this.submitting = false,
    this.bookingTypeOverride,
    this.draftId,
    this.multiRoomMode = true,
    this.multiRoomDifferentDates = true,
    this.extraRooms = const [],
    this.multiQuote,
    this.primaryBookingRoomId,
    this.editWindow,
  }) : chartFrom = chartFrom ?? _startOfMonth(_today()),
       chartTo = chartTo ?? _startOfNextMonth(_today());

  static DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  static DateTime _startOfMonth(DateTime d) => DateTime(d.year, d.month, 1);

  static DateTime _startOfNextMonth(DateTime d) =>
      DateTime(d.year, d.month + 1, 1);

  BookingState copyWith({
    bool? isLoading,
    String? error,
    String? errorField,
    bool clearError = false,
    AsyncValue<TapeChartData>? chart,
    DateTime? chartFrom,
    DateTime? chartTo,
    String? chartSearch,
    int? chartHitIndex,
    int? editBookingId,
    bool clearEditBookingId = false,
    DateTime? checkIn,
    DateTime? checkOut,
    bool clearCheckOut = false,
    AsyncValue<List<Room>>? rooms,
    Room? room,
    bool clearRoom = false,
    List<int>? bedIds,
    bool clearBedIds = false,
    bool? buyout,
    AsyncValue<AvailableBeds>? availableBeds,
    bool clearAvailableBeds = false,
    Map<int, ExtraDraft>? extras,
    String? roomTotal,
    bool? roomTotalTouched,
    String? discount,
    Quote? quote,
    bool clearQuote = false,
    bool? quoting,
    bool? submitting,
    bool? bookingTypeOverride,
    bool clearBookingTypeOverride = false,
    int? draftId,
    bool clearDraftId = false,
    bool? multiRoomMode,
    bool? multiRoomDifferentDates,
    List<ExtraRoomDraft>? extraRooms,
    MultiRoomQuote? multiQuote,
    bool clearMultiQuote = false,
    int? primaryBookingRoomId,
    bool clearPrimaryBookingRoomId = false,
    InvoiceEditWindow? editWindow,
    bool clearEditWindow = false,
  }) => BookingState(
    isLoading: isLoading ?? this.isLoading,
    error: clearError ? null : (error ?? this.error),
    errorField: clearError ? null : (errorField ?? this.errorField),
    chart: chart ?? this.chart,
    chartFrom: chartFrom ?? this.chartFrom,
    chartTo: chartTo ?? this.chartTo,
    chartSearch: chartSearch ?? this.chartSearch,
    chartHitIndex: chartHitIndex ?? this.chartHitIndex,
    editBookingId: clearEditBookingId
        ? null
        : (editBookingId ?? this.editBookingId),
    checkIn: checkIn ?? this.checkIn,
    checkOut: clearCheckOut ? null : (checkOut ?? this.checkOut),
    rooms: rooms ?? this.rooms,
    room: clearRoom ? null : (room ?? this.room),
    bedIds: (clearRoom || clearBedIds) ? const [] : (bedIds ?? this.bedIds),
    buyout: clearRoom ? false : (buyout ?? this.buyout),
    availableBeds: (clearRoom || clearAvailableBeds)
        ? null
        : (availableBeds ?? this.availableBeds),
    extras: extras ?? this.extras,
    roomTotal: roomTotal ?? this.roomTotal,
    roomTotalTouched: clearRoom
        ? false
        : (roomTotalTouched ?? this.roomTotalTouched),
    discount: discount ?? this.discount,
    quote: clearQuote ? null : (quote ?? this.quote),
    quoting: quoting ?? this.quoting,
    submitting: submitting ?? this.submitting,
    bookingTypeOverride: clearBookingTypeOverride
        ? null
        : (bookingTypeOverride ?? this.bookingTypeOverride),
    draftId: clearDraftId ? null : (draftId ?? this.draftId),
    multiRoomMode: multiRoomMode ?? this.multiRoomMode,
    multiRoomDifferentDates:
        multiRoomDifferentDates ?? this.multiRoomDifferentDates,
    extraRooms: extraRooms ?? this.extraRooms,
    multiQuote: clearMultiQuote ? null : (multiQuote ?? this.multiQuote),
    primaryBookingRoomId: clearPrimaryBookingRoomId
        ? null
        : (primaryBookingRoomId ?? this.primaryBookingRoomId),
    editWindow: clearEditWindow ? null : (editWindow ?? this.editWindow),
  );

  int get nights => (checkIn != null && checkOut != null)
      ? checkOut!.difference(checkIn!).inDays
      : 0;

  /// Both dates, at least one night — a check-out date is always required.
  bool get datesChosen => nights > 0;

  /// A stay starting later than today.
  ///
  /// Compared as whole days, not as instants: a booking made at 9pm for
  /// tomorrow is a reservation, and one made at 9pm for tonight is not.
  bool get isFutureCheckIn {
    final start = checkIn;
    if (start == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return DateTime(start.year, start.month, start.day).isAfter(today);
  }

  /// What kind of stay this is.
  ///
  /// The dates decide the default the moment they are chosen — a stay whose
  /// first night is tonight defaults to somebody standing at the desk, and one
  /// starting later defaults to a reservation — but the desk can still flip
  /// the pill between them the same way the web form's own toggle does,
  /// except onto Walk-in for a future date: that one is never on offer,
  /// because a walk-in is checked in the moment it is created.
  String get bookingType {
    if (isFutureCheckIn) return 'RESERVATION';
    if (bookingTypeOverride != null) {
      return bookingTypeOverride! ? 'WALK_IN' : 'RESERVATION';
    }
    return 'WALK_IN';
  }

  bool get isWalkIn => bookingType == 'WALK_IN';

  /// Whether this booking actually holds more than one room — [multiRoomMode]
  /// alone just means the picker is showing; a room has to have been picked
  /// in it too.
  bool get isMultiRoom => multiRoomMode && extraRooms.any((r) => r.isPicked);

  /// Every room on the booking — room 1 (if picked) plus every picked extra.
  List<Room> get pickedRooms => [
    if (room != null) room!,
    for (final r in extraRooms)
      if (r.room != null) r.room!,
  ];

  int get totalRoomCount => pickedRooms.isEmpty ? 1 : pickedRooms.length;

  /// The chart's nights, [chartFrom, chartTo) — a stay is drawn on a night if
  /// it covers that night at all, so the last date is exclusive the way a
  /// check-out date already is everywhere else in this app.
  List<DateTime> get chartDates {
    final days = chartTo.difference(chartFrom).inDays;
    return [for (var i = 0; i < days; i++) chartFrom.add(Duration(days: i))];
  }

  /// The roster grouped by category, each room carrying only the stays that
  /// touch [chartFrom, chartTo) — the server sends every active room already;
  /// this only sorts stays onto them and bands them by category, the same
  /// grouping the web tape chart draws.
  ///
  /// A dormitory room's pricing category (Standard, Deluxe, ...) still prices
  /// it, but grouping it there would scatter dormitories across whichever
  /// categories they happen to share with private rooms — the desk wants
  /// every dormitory in one place regardless of its category, the same way
  /// "sold bed by bed" is a different kind of room to book, not a different
  /// grade of room. So every dormitory room lands in its own "Dormitory"
  /// section instead, kept last — the same split the web tape chart draws
  /// (Bookings.jsx's own categorySections) — so the ordinary categories the
  /// desk sells most still lead.
  List<ChartSection> get chartSections {
    final data = chart.valueOrNull;
    if (data == null) return const [];

    final byRoom = <int, List<TapeChartBooking>>{};
    for (final b in data.bookings) {
      if (b.status == 'CANCELLED') continue;
      (byRoom[b.roomId] ??= []).add(b);
    }

    final draftsByRoom = <int, List<TapeChartDraft>>{};
    for (final d in data.drafts) {
      (draftsByRoom[d.roomId] ??= []).add(d);
    }

    final byCategory = <String, List<ChartRoom>>{};
    final dormitoryRooms = <ChartRoom>[];
    for (final room in data.rooms) {
      final chartRoom = ChartRoom(
        room: room,
        stays: byRoom[room.id] ?? const [],
        drafts: draftsByRoom[room.id] ?? const [],
      );
      if (room.isDormitory) {
        dormitoryRooms.add(chartRoom);
      } else {
        (byCategory[room.categoryName] ??= []).add(chartRoom);
      }
    }

    // data.rooms already arrives from the API ordered by each category's
    // configured tape_order. Keep the first-seen category order here so the
    // app matches Rooms & Rates and the web booking chart.
    final sections = byCategory.entries
        .map((e) => ChartSection(categoryName: e.key, rooms: e.value))
        .toList();
    if (dormitoryRooms.isNotEmpty) {
      sections.add(
        ChartSection(categoryName: 'Dormitory', rooms: dormitoryRooms),
      );
    }
    return sections;
  }

  /// Every stay the chart's search box currently answers to, across every
  /// room and category — not just the ones on screen, the same way the web
  /// search reaches the whole window rather than only the visible card.
  List<TapeChartBooking> get chartSearchHits {
    final needle = chartSearch.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    final data = chart.valueOrNull;
    if (data == null) return const [];
    final squashedNeedle = _squash(needle);
    return data.bookings.where((b) {
      if (b.status == 'CANCELLED') return false;
      final fields = b.searchFields;
      if (fields.any((f) => f.contains(needle))) return true;
      return squashedNeedle.isNotEmpty &&
          fields.any((f) => _squash(f).contains(squashedNeedle));
    }).toList();
  }

  /// The hit the prev/next stepper is currently on, clamped to the list —
  /// a query that now matches fewer stays should not point past the end.
  TapeChartBooking? get chartActiveHit {
    final hits = chartSearchHits;
    if (hits.isEmpty) return null;
    return hits[chartHitIndex.clamp(0, hits.length - 1)];
  }

  /// The same string with everything but letters and digits stripped — an
  /// invoice or ID number gets written down half a dozen punctuated ways, and
  /// none of them is wrong, so both sides of a search are squashed before the
  /// second comparison the way the web search box does it.
  static String _squash(String text) =>
      text.replaceAll(RegExp(r'[^a-z0-9]'), '');
}

/// One room's row on the tape chart, with only the stays inside the visible
/// window — a night with none of them is vacant.
class ChartRoom {
  final TapeChartRoom room;
  final List<TapeChartBooking> stays;
  final List<TapeChartDraft> drafts;

  const ChartRoom({
    required this.room,
    required this.stays,
    this.drafts = const [],
  });

  /// The stay covering this night, if any. [day] is a bare date — nights are
  /// compared as whole days, never as instants.
  ///
  /// The room a booking occupies is not always exactly `[checkInDate,
  /// checkOutDate)` — the same adjustment the web tape chart's own tile
  /// renderer makes:
  ///  - A CHECKED_OUT stay holds no night from today on, even if it was sold
  ///    further — someone who left early should not still tint nights they
  ///    never used.
  ///
  /// An overdue CHECKED_IN guest (past their sold checkout date but not yet
  /// checked out) is *not* drawn past that date either: the web tape chart
  /// only extends such a stay in its internal occupancy map (to block new
  /// bookings on those nights), but its rendered tile stops at the original
  /// checkOutDate regardless. Since this method only feeds the visible tile
  /// here, it mirrors that render-time cutoff rather than the occupancy-map
  /// extension.
  ///
  /// Where two stays both technically claim a night — a newer booking placed
  /// into a room whose prior stay hasn't been checked out yet — the later one
  /// in [stays] wins, the same way the web tape chart's own occupancy map
  /// does: it writes one booking per day into a map in server order, so
  /// whichever booking is listed later simply overwrites the earlier one's
  /// claim on a shared night. The last match here is that same overwrite,
  /// without building a map of its own.
  TapeChartBooking? stayOn(DateTime day) {
    final today = _today();
    TapeChartBooking? found;
    for (final s in _spans) {
      var outDate = s.out;
      if (s.booking.status == 'CHECKED_OUT' && outDate.isAfter(today)) {
        outDate = today;
      }
      if (!day.isBefore(s.inn) && day.isBefore(outDate)) found = s.booking;
    }
    return found;
  }

  /// The stays' dates parsed once per [ChartRoom] instead of on every call —
  /// each tile asks [stayOn] several times a build, so re-parsing the ISO
  /// strings each time was most of the cost of drawing a row.
  static final _spanCache = Expando<List<_Span>>();
  static final _draftSpanCache = Expando<List<_DraftSpan>>();

  List<_Span> get _spans => _spanCache[this] ??= [
    for (final b in stays)
      if (DateTime.tryParse(b.checkInDate ?? '') case final inn?)
        // An overstaying guest's strip grows to today (server-derived), so the
        // desk sees they are still in. Later nights stay free to book.
        if (DateTime.tryParse(
              b.overstayNights > 0 ? (b.overstayUntil ?? '') : (b.checkOutDate ?? ''),
            )
            case final out?)
          _Span(b, inn, out),
  ];

  List<_DraftSpan> get _draftSpans => _draftSpanCache[this] ??= [
    for (final d in drafts)
      if (DateTime.tryParse(d.checkInDate ?? '') case final inn?)
        if (DateTime.tryParse(d.checkOutDate ?? '') case final out?)
          _DraftSpan(d, inn, out),
  ];

  /// Every stay holding a bed on [day] — unlike [stayOn] (which picks one
  /// "winner" the way an ordinary room's single occupant does), a dormitory
  /// night can have several bookings at once, one per bed, and the tile
  /// needs all of them to fan out how full the room actually is.
  List<TapeChartBooking> bedStaysOn(DateTime day) {
    final today = _today();
    final result = <TapeChartBooking>[];
    for (final s in _spans) {
      var outDate = s.out;
      if (s.booking.status == 'CHECKED_OUT' && outDate.isAfter(today)) {
        outDate = today;
      }
      if (!day.isBefore(s.inn) && day.isBefore(outDate)) result.add(s.booking);
    }
    return result;
  }

  /// How full a dormitory room is on [day] — null on an ordinary room, and
  /// null on a dormitory night nobody holds a bed on (that reads as plain
  /// vacant, same as [stayOn] returning null).
  DormitoryOccupancy? dormitoryOccupancyOn(DateTime day) {
    if (!room.isDormitory) return null;
    final bs = bedStaysOn(day);
    if (bs.isEmpty) return null;
    // A buyout (no bedIds at all on a dormitory booking) holds every bed at
    // once, whatever the bed count says — the same as the server's own
    // "roomAvailableForBuyout" check treats it.
    final buyout = bs.any((b) => b.bedIds.isEmpty);
    // How many beds these stays actually occupy — not how many booking rows
    // there are, since one booking can hold several beds at once. Falls back
    // to 1 per stay for a row that predates bedIds.
    final occupied = buyout
        ? room.dormitoryBedCount
        : bs.fold<int>(
            0,
            (sum, b) => sum + (b.bedIds.isNotEmpty ? b.bedIds.length : 1),
          );
    return DormitoryOccupancy(
      occupied: occupied,
      total: room.dormitoryBedCount,
      buyout: buyout,
      stays: bs,
    );
  }

  /// The draft parked on this night, if any and if no real booking already
  /// holds it — a draft reserves nothing, so a night a booking covers always
  /// reads as that booking, never as the draft underneath it.
  TapeChartDraft? draftOn(DateTime day) {
    if (stayOn(day) != null) return null;
    return draftOnRaw(day);
  }

  /// [draftOn] without re-checking for a stay — for callers (the chart row)
  /// that already looked the night's stay up and know it is null.
  TapeChartDraft? draftOnRaw(DateTime day) {
    for (final s in _draftSpans) {
      if (!day.isBefore(s.inn) && day.isBefore(s.out)) return s.draft;
    }
    return null;
  }

  static DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }
}

class _Span {
  final TapeChartBooking booking;
  final DateTime inn;
  final DateTime out;
  const _Span(this.booking, this.inn, this.out);
}

class _DraftSpan {
  final TapeChartDraft draft;
  final DateTime inn;
  final DateTime out;
  const _DraftSpan(this.draft, this.inn, this.out);
}

/// How full a dormitory room is on one night — [occupied] beds out of
/// [total], whether that is a whole-room [buyout], and which bookings make
/// it up (for the tile's own hover/search behaviour).
class DormitoryOccupancy {
  final int occupied;
  final int total;
  final bool buyout;
  final List<TapeChartBooking> stays;

  const DormitoryOccupancy({
    required this.occupied,
    required this.total,
    required this.buyout,
    required this.stays,
  });

  bool get isFull => total > 0 && occupied >= total;
  bool get isPartial => occupied > 0 && !isFull;
}

/// One category's band on the chart — the web groups the same way, so a room
/// reads in the same place on both screens.
class ChartSection {
  final String categoryName;
  final List<ChartRoom> rooms;

  const ChartSection({required this.categoryName, required this.rooms});
}

class BookingViewModel extends StateNotifier<BookingState> {
  final BookingUsecase usecase;

  /// The chart's own window and step size — the web tape chart's own
  /// WINDOW_DAYS, so a step here lands on the same nights a step there would.
  static const chartWindowDays = 30;

  /// How far the window can grow from repeated pulls into the past or future
  /// — the web tape chart's own MAX_WINDOW_DAYS. A season's worth of nights
  /// (April through October, say) is a real desk question, so growth stops
  /// well past that rather than fetching an unbounded span.
  static const chartMaxSpanDays = 400;

  /// What the last successful revising save restated on the invoice — read by
  /// the screen for its "₹X more collected / ₹Y to refund" message.
  BookingRevision? lastRevision;

  /// True for a desk that may not change prices: a save then names none, and
  /// the server keeps whatever the booking already holds.
  final bool Function()? pricesLocked;

  BookingViewModel(this.usecase, {this.pricesLocked}) : super(BookingState());

  bool get _locked => pricesLocked?.call() ?? false;

  /// A room of the `rooms[]` payload, or the flat fields, without its prices.
  Map<String, dynamic> _priced(Map<String, dynamic> room) {
    if (!_locked) return room;
    return {
      ...room,
      if (room['switchableCharges'] != null)
        'switchableCharges': [
          for (final c in room['switchableCharges'] as List)
            Map<String, dynamic>.of(c as Map<String, dynamic>)..remove('agreedAmount'),
        ],
    }..remove('basePriceOverride');
  }

  /// A stored per-night figure as the whole-stay total the price boxes hold.
  static String stayTotal(num? perNight, int nights) {
    if (perNight == null) return '';
    final total = (perNight * (nights <= 0 ? 1 : nights) * 100).round() / 100;
    return total == total.roundToDouble() ? '${total.round()}' : '$total';
  }

  /// Counts each [refreshQuote] call so a reply that lands after a newer one
  /// was already fired — the desk typed again before the first reply came
  /// back — is dropped instead of clobbering the total with stale figures.
  /// Mirrors the website's own `current` flag on its price-quote effect.
  int _quoteRequestId = 0;

  void _refreshQuoteDebounced() {
    refreshQuote();
  }

  static String iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// Divide a whole-stay total into the per-night figure the server stores.
  ///
  /// Reception negotiates a total — "call it 350 for the two nights" — and the
  /// booking stores a rate. Divided by the nights alone, never by the count: an
  /// agreed figure is what the whole line costs, so three beds at an agreed 100
  /// is 100, not three times 33.33. A typed `0` is a deliberate "free", not
  /// "no override" — only a blank or negative box falls back to the category's
  /// own rate.
  static num? perNight(String typed, int nights) {
    final total = num.tryParse(typed.trim());
    if (total == null || total < 0) return null;
    final per = nights <= 0 ? 1 : nights;
    return (total / per * 100).round() / 100;
  }

  // ── The tape chart ───────────────────────────────────────────────────────

  /// Load the chart's own window from GET /bookings/tape-chart — every active
  /// room and every stay touching it in one fetch, refetched in full rather
  /// than cached past its first load: a room added or retired on the setup
  /// screen, or a stay taken since, should show up without the desk needing
  /// to know to come back here.
  ///
  /// [silent] keeps whatever is already drawn on screen while the fetch is
  /// in flight instead of swapping the whole chart for a spinner — a window
  /// grown from scrolling near an edge only adds a few more days to what is
  /// already there, and tearing the whole tree down for that would unmount
  /// every row's `ScrollController` mid-drag, snapping the chart back to its
  /// start and making the scroll that asked for more nights look like it did
  /// nothing at all.
  Future<void> loadChart({bool silent = false}) async {
    if (!silent || !state.chart.hasValue) {
      state = state.copyWith(chart: const AsyncValue.loading());
    }
    try {
      final data = await usecase.tapeChart(
        startDate: iso(state.chartFrom),
        endDate: iso(state.chartTo),
      );
      state = state.copyWith(chart: AsyncValue.data(data));
    } catch (e, st) {
      state = state.copyWith(
        error: messageFor(e),
        errorField: fieldFor(e),
        chart: AsyncValue.error(e, st),
      );
    }
  }

  /// Opens the window at [from] — the chart asks for a few nights before today.
  ///
  /// Silent, like a near-edge grow: this fires on every remount, so it
  /// revalidates quietly. A spinner here would tear down the chart tree and
  /// every row's `ScrollController` with it.
  Future<void> resetChartFrom(DateTime from) => setChartRange(
    from,
    from.add(const Duration(days: chartWindowDays)),
    silent: true,
  );

  /// Slide the chart to a different window and refetch.
  Future<void> setChartRange(
    DateTime from,
    DateTime to, {
    bool silent = false,
  }) async {
    state = state.copyWith(chartFrom: from, chartTo: to);
    await loadChart(silent: silent);
  }

  /// What the desk has typed into the chart's own search box. Resets the
  /// stepper to the first hit — an index held from a longer, more specific
  /// query would otherwise point past the end of a shorter one's results.
  void setChartSearch(String text) =>
      state = state.copyWith(chartSearch: text, chartHitIndex: 0);

  /// Step the prev/next stepper by [n], wrapping — stepping past the last hit
  /// returns to the first, the way the web search's own stepper does.
  void stepChartHit(int n) {
    final count = state.chartSearchHits.length;
    if (count == 0) return;
    final next = (state.chartHitIndex + n) % count;
    state = state.copyWith(chartHitIndex: next < 0 ? next + count : next);
  }

  /// Step to the previous or next calendar month — the chart opens on the
  /// current month by default, so paging keeps that same whole-month framing
  /// rather than sliding by a fixed day count that would drift off the
  /// month boundary, and always back to a full month rather than whatever
  /// span the desk had scrolled to, the way stepping there resets a window
  /// that had grown from scrolling.
  Future<void> shiftChart(int direction) {
    final from = DateTime(
      state.chartFrom.year,
      state.chartFrom.month + direction,
      1,
    );
    return setChartRange(from, DateTime(from.year, from.month + 1, 1));
  }

  /// Pull the window's start further into the past, growing the span rather
  /// than sliding it — the same way the web tape chart prepends earlier
  /// nights when scrolled hard against its left edge, for a stay that has to
  /// be entered against a night further back than the window opened on. Kept
  /// the same nights already on screen, and does nothing once the span has
  /// already grown to [chartMaxSpanDays].
  Future<void> growPast() {
    final span = state.chartTo.difference(state.chartFrom).inDays;
    final remaining = chartMaxSpanDays - span;
    if (remaining <= 0) return Future.value();
    final grow = remaining < chartWindowDays ? remaining : chartWindowDays;
    return setChartRange(
      state.chartFrom.subtract(Duration(days: grow)),
      state.chartTo,
      silent: true,
    );
  }

  /// Push the window's end further into the future, growing the span rather
  /// than sliding it — the same way the web tape chart appends later nights
  /// once scrolled hard against its right edge, so scrolling forward keeps
  /// opening more nights the same way scrolling back does, rather than
  /// stopping dead at whatever the window opened on. Kept the same nights
  /// already on screen, and does nothing once the span has already grown to
  /// [chartMaxSpanDays].
  Future<void> growFuture() {
    final span = state.chartTo.difference(state.chartFrom).inDays;
    final remaining = chartMaxSpanDays - span;
    if (remaining <= 0) return Future.value();
    final grow = remaining < chartWindowDays ? remaining : chartWindowDays;
    return setChartRange(
      state.chartFrom,
      state.chartTo.add(Duration(days: grow)),
      silent: true,
    );
  }

  // ── Checking out ─────────────────────────────────────────────────────────

  /// Ask whether the guest has stayed past the booked nights.
  ///
  /// A guest who left on time never sees the detour — the caller checks
  /// [Overstay.overstayNights] and goes straight through.
  Future<Overstay?> askOverstay(int bookingId) async {
    state = state.copyWith(clearError: true);
    try {
      return await usecase.overstay(bookingId);
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: fieldFor(e));
      return null;
    }
  }

  /// Bill the overstay's extra nights (room check-out moves to [checkOutDate]). False on
  /// failure — e.g. the room is already booked by someone else — with the
  /// server's reason in [state.error].
  Future<bool> extendOverstay(int bookingId, int roomId, String checkOutDate) async {
    state = state.copyWith(clearError: true);
    try {
      await usecase.extendOverstay(bookingId, roomId, checkOutDate);
      await loadChart();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: fieldFor(e));
      return false;
    }
  }

  /// Check the guest out.
  Future<Booking?> checkOut(int bookingId) async {
    if (state.submitting) return null;
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final booking = await usecase.checkOut(bookingId);
      state = state.copyWith(submitting: false);
      await loadChart();
      return booking;
    } catch (e) {
      state = state.copyWith(
        submitting: false,
        error: messageFor(e),
        errorField: fieldFor(e),
      );
      return null;
    }
  }

  /// Ask whether one room of a multi-room stay overstayed, on its own.
  Future<Overstay?> askRoomOverstay(int bookingId, int roomId) async {
    state = state.copyWith(clearError: true);
    try {
      return await usecase.roomOverstay(bookingId, roomId);
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: fieldFor(e));
      return null;
    }
  }

  /// Check one room out on its own, while the rest of the stay carries on.
  Future<Booking?> checkOutRoom(int bookingId, int roomId) async {
    if (state.submitting) return null;
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final booking = await usecase.checkOutRoom(bookingId, roomId);
      state = state.copyWith(submitting: false);
      await loadChart();
      return booking;
    } catch (e) {
      state = state.copyWith(
        submitting: false,
        error: messageFor(e),
        errorField: fieldFor(e),
      );
      return null;
    }
  }

  // ── Advancing a reservation ──────────────────────────────────────────────

  /// Check a reservation in at the door.
  ///
  /// A walk-in is checked in by [submit] the moment it is created, but a
  /// reservation waits — and without this it waited forever: it could never
  /// reach CHECKED_IN, so it could never be checked out, so it could never be
  /// billed. The phone could take a booking it had no way to finish.
  ///
  /// The ID proof is optional here and mandatory at the server, which is not a
  /// contradiction: a stay booked on this app already sent one, and the server
  /// only insists when nothing is on file. Sending blanks would overwrite what
  /// is there, so untouched fields are left out entirely.
  Future<Booking?> checkInReservation(
    int bookingId, {
    String? idProofType,
    String? idProofNumber,
    XFile? idProofFile,
    String? guestAddress,
    List<PaymentDraft> advanceLines = const [],
    List<GuestDraft> guests = const [],
    List<VehicleDraft> vehicles = const [],
  }) async {
    if (state.submitting) return null;
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final paid = advanceLines.where((l) => l.value > 0).toList();
      final advance = sumPayments(paid);

      final form = FormData.fromMap({
        if (guestAddress != null && guestAddress.trim().isNotEmpty)
          'guestAddress': guestAddress.trim(),
        if (idProofType != null) 'idProofType': idProofType,
        if (idProofNumber != null && idProofNumber.trim().isNotEmpty)
          'idProofNumber': idProofNumber.trim(),
        if (advance > 0) ...{
          'advanceAmount': '$advance',
          'advancePaymentMethod': paid.first.method!,
          if (needsPaymentReference(paid.first.method) &&
              paid.first.reference.trim().isNotEmpty)
            'advanceReference': paid.first.reference.trim(),
          if (paid.length > 1)
            'advanceLines': _jsonList(paid.map((l) => l.toJson())),
        },
        'guests': _jsonList(guests.map((g) => g.toJson())),
        'vehicles': _jsonList(
          vehicles.where((v) => !v.isEmpty).map((v) => v.toJson()),
        ),
        ..._idProofParts(idProofFile, guests),
      });

      final booking = await usecase.checkIn(bookingId, form);
      state = state.copyWith(submitting: false);
      await loadChart();
      return booking;
    } catch (e) {
      state = state.copyWith(
        submitting: false,
        error: messageFor(e),
        errorField: fieldFor(e),
      );
      return null;
    }
  }

  /// Call off a reservation nobody came for.
  ///
  /// Only offered on a stay still at BOOKED — the server refuses anything
  /// further along, and a guest already in the room leaves by checking out.
  ///
  /// [refundAmount]/[refundMethod] settle an advance that was on file — what
  /// goes back to the guest; whatever is left of it is kept as the
  /// cancellation charge automatically, by the server's own arithmetic, not
  /// sent as a separate figure. [cancellationCharge]/[chargeMethod] are the
  /// other shape of the same settlement, for a stay that held no advance to
  /// refund and is instead charged a fee on the spot.
  Future<Booking?> cancelBooking(
    int bookingId, {
    String? reason,
    num? refundAmount,
    String? refundMethod,
    num? cancellationCharge,
    String? chargeMethod,
  }) async {
    if (state.submitting) return null;
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final body = <String, dynamic>{
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        if (refundAmount != null) 'refundAmount': refundAmount,
        if (refundAmount != null && refundAmount > 0 && refundMethod != null)
          'refundPaymentMethod': refundMethod,
        if (cancellationCharge != null)
          'cancellationCharge': cancellationCharge,
        if (cancellationCharge != null && chargeMethod != null)
          'cancellationChargePaymentMethod': chargeMethod,
      };
      final booking = await usecase.cancel(
        bookingId,
        body.isEmpty ? null : body,
      );
      state = state.copyWith(submitting: false);
      await loadChart();
      return booking;
    } catch (e) {
      state = state.copyWith(
        submitting: false,
        error: messageFor(e),
        errorField: fieldFor(e),
      );
      return null;
    }
  }

  /// One stay, in full — the detail endpoint carries what a register row does
  /// not, such as every tender the advance actually arrived by.
  Future<Booking?> loadBooking(int id) async {
    try {
      return await usecase.booking(id);
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: fieldFor(e));
      return null;
    }
  }

  /// Returning guests matching what's been typed so far. A convenience, not
  /// a field the form depends on — a failed lookup leaves the desk typing
  /// the name out, which is what they were doing anyway, so nothing here
  /// touches [state.error].
  Future<List<GuestMatch>> searchGuests(String query) async {
    try {
      return await usecase.searchGuests(query);
    } catch (_) {
      return [];
    }
  }

  /// AI reads the ID photos. Unlike [searchGuests] this lets the error out:
  /// the desk needs to be told why nothing was filled in.
  Future<List<ScannedGuest>> scanIds(List<XFile> photos) =>
      usecase.scanIds(photos);

  // ── Taking a booking ─────────────────────────────────────────────────────

  /// Choose the nights. Anything chosen after the dates is invalidated by
  /// changing them — a room free last week may not be free this one, and a
  /// quote for three nights means nothing once it is four.
  Future<void> setDates(DateTime checkIn, DateTime? checkOut) async {
    // Moving the dates keeps the picked room, its extras and agreed rate, as
    // long as the room is still free for the new nights.
    final keep = state.room;
    final keepBeds = state.bedIds;
    final keepBuyout = state.buyout;
    // A locked desk's extras stand for the server's per-night figure, so the
    // total shown has to follow the nights.
    final nightsBefore = state.nights;
    final keepExtras = state.extras;
    final rate = perNight(state.roomTotal, state.nights);
    final rateTouched = state.roomTotalTouched;
    await _setDates(checkIn, checkOut);
    if (keep == null) return;
    final match = state.rooms?.valueOrNull
        ?.where((r) => r.id == keep.id)
        .firstOrNull;
    if (match == null) {
      state = state.copyWith(
        error:
            'Room ${keep.roomNumber} is no longer available for the selected '
            'dates. Please choose another room.',
      );
      return;
    }
    await selectRoom(match);
    final total = rate == null ? null : rate * state.nights;
    state = state.copyWith(
      extras: _locked
          ? {
              for (final e in keepExtras.entries)
                e.key: ExtraDraft(
                  quantity: e.value.quantity,
                  agreedTotal: stayTotal(
                    ChargeSelections.selectionAgreed(keepExtras, e.key, nightsBefore),
                    state.nights,
                  ),
                ),
            }
          : keepExtras,
      roomTotal: total == null
          ? ''
          : '${total == total.roundToDouble() ? total.round() : total}',
      roomTotalTouched: rateTouched,
      bedIds: match.isDormitory ? keepBeds : null,
      clearBedIds: !match.isDormitory || keepBeds.isEmpty,
      buyout: match.isDormitory ? keepBuyout : null,
    );
    await refreshQuote();
  }

  Future<void> _setDates(DateTime checkIn, DateTime? checkOut) async {
    state = state.copyWith(
      checkIn: checkIn,
      checkOut: checkOut,
      clearCheckOut: checkOut == null,
      clearRoom: true,
      clearQuote: true,
      extras: const {},
      roomTotal: '',
      clearError: true,
      clearBookingTypeOverride: true,
    );
    await loadRooms();
  }

  /// The desk overriding which pill applies — only meaningful where both are
  /// on offer, so an attempt to force Walk-in onto a future check-in date
  /// (never shown as a button, but reachable if the dates moved out from
  /// under an already-open toggle) is simply ignored.
  void setBookingType(String type) {
    if (state.isFutureCheckIn) return;
    state = state.copyWith(bookingTypeOverride: type == 'WALK_IN');
  }

  /// Open this whole flow onto a booking that already exists — the room, the
  /// nights and the extras it was taken with, ready to change. Same state,
  /// same fields [submit] already reads, because an edit is a booking whose
  /// questions have been answered once already; the only real difference is
  /// what happens at the end.
  ///
  /// [revise] is for a checked-out, billed stay: the invoice's date window is
  /// fetched first, and the save restates the invoice in place.
  Future<void> startEdit(Booking booking, {bool revise = false}) async {
    final checkIn = DateTime.tryParse(booking.checkInDate ?? '');
    final checkOut = DateTime.tryParse(booking.checkOutDate ?? '');
    if (checkIn == null) return;

    final isMulti = booking.isMultiRoom;
    final primaryRoom = isMulti ? booking.rooms.first : null;

    int nightsOf(String? from, String? to) {
      final a = DateTime.tryParse(from ?? '');
      final b = DateTime.tryParse(to ?? '');
      return a == null || b == null ? 1 : b.difference(a).inDays;
    }

    final nights = nightsOf(
      primaryRoom?.checkInDate ?? booking.checkInDate,
      primaryRoom?.checkOutDate ?? booking.checkOutDate,
    );
    final extras = <int, ExtraDraft>{
      for (final c in booking.switchableCharges)
        c.id: ExtraDraft(
          quantity: c.quantity.round(),
          agreedTotal: stayTotal(c.agreedAmount, nights),
        ),
    };

    InvoiceEditWindow? window;
    if (revise) {
      try {
        window = await usecase.invoiceEditWindow(booking.id);
      } catch (e) {
        state = state.copyWith(error: messageFor(e), errorField: fieldFor(e));
        return;
      }
    }

    state = state.copyWith(
      editBookingId: booking.id,
      // A draft opened earlier must not follow into a real booking: its banner
      // would show, and "Delete draft" would delete that other draft.
      clearDraftId: true,
      editWindow: window,
      clearEditWindow: window == null,
      checkIn: checkIn,
      checkOut: checkOut,
      clearCheckOut: checkOut == null,
      clearRoom: true,
      clearQuote: true,
      extras: extras,
      roomTotal: stayTotal(booking.basePriceOverride, nights),
      discount: booking.discountAmount == null || booking.discountAmount == 0
          ? ''
          : '${booking.discountAmount}',
      clearError: true,
      multiRoomMode: isMulti,
      primaryBookingRoomId: primaryRoom?.bookingRoomId,
      clearPrimaryBookingRoomId: !isMulti,
      // "Different dates per room" if any further room's own dates differ
      // from room 1's.
      multiRoomDifferentDates:
          isMulti &&
          booking.rooms
              .skip(1)
              .any(
                (r) =>
                    r.checkInDate != booking.checkInDate ||
                    r.checkOutDate != booking.checkOutDate,
              ),
      extraRooms: isMulti
          ? [
              for (final r in booking.rooms.skip(1))
                ExtraRoomDraft(
                  bookingRoomId: r.bookingRoomId,
                  bedIds: r.bedIds,
                  buyout: r.isDormitory && r.bedIds.isEmpty,
                  checkIn: DateTime.tryParse(r.checkInDate ?? ''),
                  checkOut: DateTime.tryParse(r.checkOutDate ?? ''),
                  roomTotal: stayTotal(
                    r.basePriceOverride,
                    nightsOf(r.checkInDate, r.checkOutDate),
                  ),
                  status: r.status,
                  extras: {
                    for (final c in r.switchableCharges)
                      c.id: ExtraDraft(
                        quantity: c.quantity.round(),
                        agreedTotal: stayTotal(
                          c.agreedAmount,
                          nightsOf(r.checkInDate, r.checkOutDate),
                        ),
                      ),
                  },
                ),
            ]
          : const [],
    );
    await loadRooms();
    if (!state.isLoading) {
      final rooms = state.rooms?.valueOrNull;
      final match = rooms?.where((r) => r.id == booking.roomId).firstOrNull;
      if (match != null) {
        await selectRoom(match);
        // selectRoom clears the extras and the agreed room rate (a freshly picked
        // room quotes on its own), so what this stay was taken with is put back
        // and re-quoted — otherwise an edit opens with every extra unticked.
        state = state.copyWith(
          extras: extras,
          roomTotal: stayTotal(booking.basePriceOverride, nights),
        );
        // Preselect the bed (or buyout) this stay already holds — selectRoom
        // clears both, since a freshly picked room starts with neither.
        if (match.isDormitory) {
          state = state.copyWith(
            bedIds: booking.bedIds,
            clearBedIds: booking.bedIds.isEmpty,
            buyout: booking.bedIds.isEmpty,
          );
        }
        await refreshQuote();
      }
      // selectRoom() clears extraRooms' quotes but not the list itself — the
      // extra rooms seeded above survive it. Match each extra room's Room
      // object from the freshly loaded list, and fetch its own beds/rooms
      // list where the different-dates path needs one.
      if (isMulti) {
        for (var i = 0; i < state.extraRooms.length; i++) {
          final r = booking.rooms[i + 1];
          final roomMatch = rooms
              ?.where((room) => room.id == r.roomId)
              .firstOrNull;
          _updateExtraRoom(i, (draft) => draft.copyWith(room: roomMatch));
          if (state.multiRoomDifferentDates) {
            await loadExtraRoomAvailableRooms(i);
          }
        }
        await refreshQuote();
      }
    }
  }

  /// Open this flow onto a booking parked earlier — the dates it was typed
  /// against, ready to pick up where the desk left off. Everything else the
  /// draft carried (the guest, the extras, what was already put down) is not
  /// state this view model owns; the screen reads it straight off
  /// [BookingDraft.form] and sets it locally, the same way [startEdit]'s own
  /// caller fills the guest fields from the booking it is handed.
  Future<void> beginFromDraft(BookingDraft draft) async {
    final form = draft.form;
    state = state.copyWith(
      draftId: draft.id,
      clearEditBookingId: true,
      checkIn: form.checkInDate,
      checkOut: form.checkOutDate,
      clearCheckOut: form.checkOutDate == null,
      clearRoom: true,
      clearQuote: true,
      extras: const {},
      roomTotal: '',
      discount: '',
      clearError: true,
      clearBookingTypeOverride: true,
    );
    if (!state.datesChosen) return;
    await loadRooms();
    final roomId = form.roomId;
    if (roomId == null) return;
    final rooms = state.rooms?.valueOrNull;
    final match = rooms?.where((r) => r.id == roomId).firstOrNull;
    if (match == null) return;
    // selectRoom clears extras/roomTotal (a fresh room quotes on its own
    // rate), so whatever the draft agreed is put back only once the room —
    // and the quote it starts — actually exists.
    await selectRoom(match);
    state = state.copyWith(
      extras: _locked
          ? {
              for (final e in form.extras.entries)
                e.key: ExtraDraft(quantity: e.value.quantity),
            }
          : form.extras,
      roomTotal: _locked ? '' : form.roomTotal,
      discount: _locked ? '' : form.discount,
    );
    await refreshQuote();
  }

  /// One parked booking, in full — for reopening it from a tap on the tape
  /// chart's own yellow tile, which only ever carries the room and the dates.
  Future<BookingDraft?> loadDraft(int id) async {
    try {
      return await usecase.draft(id);
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: fieldFor(e));
      return null;
    }
  }

  /// Park what is on screen so far. Updates the same row if this flow is
  /// already continuing one — reopening a draft and saving it again should
  /// not lay down a second copy of the same half-finished booking.
  Future<bool> saveDraft(DraftForm form) async {
    // Deliberately not `submitting`: that flag drives the main "Add and check
    // in" button's spinner, which made saving a draft look like a check-in
    // in progress. The screen tracks its own in-flight flag for this.
    if (state.submitting) return false;
    state = state.copyWith(clearError: true);
    try {
      final saved = state.draftId == null
          ? await usecase.createDraft(form.toJson())
          : await usecase.updateDraft(state.draftId!, form.toJson());
      state = state.copyWith(draftId: saved.id);
      await loadChart();
      return true;
    } catch (e) {
      state = state.copyWith(
        error: messageFor(e),
        errorField: fieldFor(e),
      );
      return false;
    }
  }

  /// Throw away a parked booking form — nothing agreed with a guest is lost,
  /// so this goes without confirmation the same way the web drafts panel's
  /// own delete does.
  Future<bool> deleteDraft(int id) async {
    try {
      await usecase.deleteDraft(id);
      await loadChart();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: fieldFor(e));
      return false;
    }
  }

  /// A date for the server, or null when none is set.
  static String? _isoOrNull(DateTime? d) => d == null ? null : iso(d);

  Future<void> loadRooms() async {
    if (!state.datesChosen) return;
    state = state.copyWith(rooms: const AsyncValue.loading());
    try {
      final editId = state.editBookingId;
      final rooms = editId == null
          ? await usecase.availableRooms(
              iso(state.checkIn!),
              _isoOrNull(state.checkOut),
            )
          : await usecase.availableRoomsForBooking(
              editId,
              checkOutDate: _isoOrNull(state.checkOut),
              checkInDate: iso(state.checkIn!),
            );
      state = state.copyWith(rooms: AsyncValue.data(rooms));
    } catch (e, st) {
      state = state.copyWith(
        rooms: AsyncValue.error(e, st),
        error: messageFor(e),
        errorField: fieldFor(e),
      );
    }
  }

  Future<void> selectRoom(Room room) async {
    state = state.copyWith(
      room: room,
      clearBedIds: true,
      clearAvailableBeds: true,
      extras: const {},
      roomTotal: '',
      roomTotalTouched: false,
      clearQuote: true,
    );
    if (room.isDormitory) await loadAvailableBeds();
    await refreshQuote();
  }

  /// The bed picker's own fetch, for the currently selected dormitory room
  /// and the chosen nights — who's free, and whether the whole room can
  /// still be bought out.
  Future<void> loadAvailableBeds() async {
    final room = state.room;
    if (room == null || !room.isDormitory || !state.datesChosen) return;
    state = state.copyWith(availableBeds: const AsyncValue.loading());
    try {
      final beds = await usecase.availableBeds(
        roomId: room.id,
        checkInDate: iso(state.checkIn!),
        checkOutDate: _isoOrNull(state.checkOut),
      );
      state = state.copyWith(availableBeds: AsyncValue.data(beds));
    } catch (e, st) {
      state = state.copyWith(availableBeds: AsyncValue.error(e, st));
    }
  }

  /// The desk's pick from the bed picker — toggles one bed in or out of the
  /// set this stay holds; several can be held at once for a group booking.
  /// Re-quotes against it: each bed's price is the dormitory's own rate, and
  /// only the server works out the total for however many are picked.
  Future<void> toggleBed(int bedId) async {
    final next = state.bedIds.contains(bedId)
        ? state.bedIds.where((id) => id != bedId).toList()
        : [...state.bedIds, bedId];
    state = next.isEmpty
        ? state.copyWith(clearBedIds: true, buyout: false)
        : state.copyWith(bedIds: next, buyout: false);
    await refreshQuote();
  }

  /// Turn an extra on or off.
  Future<void> toggleExtra(int chargeId, bool on) async {
    final next = ChargeSelections.toggleSelection(
      state.extras,
      chargeId,
      on,
      state.room?.switchableCharges ?? const [],
    );
    state = state.copyWith(extras: next);
    await refreshQuote();
  }

  /// How many of a counted extra.
  Future<void> setExtraQuantity(int chargeId, int quantity) async {
    if (quantity <= 0) return toggleExtra(chargeId, false);
    final next = Map<int, ExtraDraft>.from(state.extras);
    final current = next[chargeId] ?? ExtraDraft();
    next[chargeId] = ExtraDraft(
      quantity: quantity,
      // The agreed figure is for the line, not per unit, so it survives a
      // change of count untouched.
      agreedTotal: _locked ? '' : current.agreedTotal,
      agreedTotalTouched: current.agreedTotalTouched,
    );
    state = state.copyWith(extras: next);
    await refreshQuote();
  }

  /// What reception agreed for this extra across the whole stay. Blank puts it
  /// back on the lodge's own rate.
  Future<void> setExtraTotal(int chargeId, String total) async {
    state = state.copyWith(
      extras: ChargeSelections.withAgreedAmount(state.extras, chargeId, total),
    );
    _refreshQuoteDebounced();
  }

  /// What reception agreed for the room across the whole stay. Blank puts it
  /// back on the category's own rate.
  Future<void> setRoomTotal(String total) async {
    state = state.copyWith(roomTotal: total, roomTotalTouched: true);
    _refreshQuoteDebounced();
  }

  /// Take a concession off the whole stay. Blank means none.
  Future<void> setDiscount(String amount) async {
    state = state.copyWith(discount: amount);
    _refreshQuoteDebounced();
  }

  // ── Multi-room bookings ──────────────────────────────────────────────────

  /// "Book multiple rooms" switch. Turning it off drops every extra room —
  /// room 1 alone stays the whole booking, same as the plain single-room flow
  /// always was.
  Future<void> toggleMultiRoomMode(bool on) async {
    state = state.copyWith(
      multiRoomMode: on,
      extraRooms: on ? state.extraRooms : const [],
      discount: '',
      clearQuote: true,
    );
    await refreshQuote();
  }

  /// "Same dates for all rooms" vs "different dates per room". Switching to
  /// "same dates" drops whatever dates each extra room had set on its own.
  Future<void> setMultiRoomDifferentDates(bool different) async {
    state = state.copyWith(
      multiRoomDifferentDates: different,
      extraRooms: different
          ? state.extraRooms
          : [for (final r in state.extraRooms) r.copyWith(clearDates: true)],
      discount: '',
      clearQuote: true,
    );
    await refreshQuote();
  }

  /// Drives the room chooser's ticks — the first room ticked fills room 1,
  /// every further tick becomes an extra room, and un-ticking removes it
  /// wherever it is.
  Future<void> toggleRoomChoice(Room room) async {
    state = MultiRoomLogic.toggleRoomChoice(state, room);
    final selectedAsRoom1 = state.room?.id == room.id;
    if (selectedAsRoom1 && room.isDormitory) await loadAvailableBeds();
    await refreshQuote();
  }

  /// "+ Add another room" — starts the new room on the last room's dates (or
  /// the stay's own, for the first extra room), since that is the ordinary
  /// case; its own date fields stay editable for the desk to change just
  /// that room's nights. Dates arriving pre-filled still have to trigger the
  /// same available-rooms fetch a picked date would — otherwise the card
  /// has dates but never asks which rooms are free for them, and its
  /// dropdown never appears.
  Future<void> addExtraRoom() async {
    final last = state.extraRooms.isNotEmpty ? state.extraRooms.last : null;
    final checkIn = last?.checkIn ?? state.checkIn;
    final checkOut = last?.checkOut ?? state.checkOut;
    state = state.copyWith(
      extraRooms: [
        ...state.extraRooms,
        MultiRoomLogic.blankExtraRoom(checkIn: checkIn, checkOut: checkOut),
      ],
    );
    if (checkIn != null && checkOut != null) {
      await loadExtraRoomAvailableRooms(state.extraRooms.length - 1);
    }
  }

  /// Remove one extra room. Only a room still at BOOKED may be removed — the
  /// screen is expected to have already checked this before calling.
  Future<void> removeExtraRoom(int index) async {
    if (index < 0 || index >= state.extraRooms.length) return;
    final next = List<ExtraRoomDraft>.from(state.extraRooms)..removeAt(index);
    state = state.copyWith(extraRooms: next, discount: '', clearQuote: true);
    await refreshQuote();
  }

  /// This extra room card's own available-rooms fetch, for the different-
  /// dates path where each card asks against its own dates.
  Future<void> loadExtraRoomAvailableRooms(int index) async {
    if (index < 0 || index >= state.extraRooms.length) return;
    final draft = state.extraRooms[index];
    final dates = MultiRoomLogic.roomDates(state, draft);
    if (dates == null) return;
    // Keep the current options visible while dates are rechecked, like the
    // website. Show a loader only on the card's first availability request.
    if (draft.availableRooms is! AsyncData<List<Room>>) {
      _updateExtraRoom(
        index,
        (r) => r.copyWith(availableRooms: const AsyncValue.loading()),
      );
    }
    try {
      final editId = state.editBookingId;
      final taken = MultiRoomLogic.pickedRoomIds(
        state,
      ).where((id) => id != draft.room?.id).toSet();
      final rooms = editId == null
          ? await usecase.availableRooms(iso(dates.$1), iso(dates.$2))
          : await usecase.availableRoomsForBooking(
              editId,
              checkOutDate: iso(dates.$2),
              checkInDate: iso(dates.$1),
            );
      final free = rooms.where((r) => !taken.contains(r.id)).toList();
      // Keep the selected room while dates are rechecked. Retain it if it is
      // still free; clear it only when the new date range makes it unavailable.
      final stillAvailable =
          draft.room == null || free.any((r) => r.id == draft.room!.id);
      _updateExtraRoom(
        index,
        (r) => r.copyWith(
          availableRooms: AsyncValue.data(free),
          clearRoom: !stillAvailable,
        ),
      );
    } catch (e, st) {
      _updateExtraRoom(
        index,
        (r) => r.copyWith(availableRooms: AsyncValue.error(e, st)),
      );
    }
  }

  Future<void> setExtraRoomDates(
    int index,
    DateTime checkIn,
    DateTime checkOut,
  ) async {
    if (index < 0 || index >= state.extraRooms.length) return;
    _updateExtraRoom(
      index,
      (r) => r.copyWith(checkIn: checkIn, checkOut: checkOut),
    );
    await loadExtraRoomAvailableRooms(index);
    // Keep the previous quote visible while the replacement is calculated.
    state = state.copyWith(discount: '');
    await refreshQuote();
  }

  Future<void> selectExtraRoomRoom(int index, Room room) async {
    if (index < 0 || index >= state.extraRooms.length) return;
    _updateExtraRoom(
      index,
      (r) => r.copyWith(
        room: room,
        clearBedIds: true,
        clearAvailableBeds: true,
        extras: const {},
        roomTotal: '',
        roomTotalTouched: false,
      ),
    );
    if (room.isDormitory) await _loadExtraRoomBeds(index);
    // The web form keeps its quote card in place during re-pricing.
    state = state.copyWith(discount: '');
    await refreshQuote();
  }

  Future<void> _loadExtraRoomBeds(int index) async {
    final draft = state.extraRooms[index];
    final room = draft.room;
    final dates = MultiRoomLogic.roomDates(state, draft);
    if (room == null || !room.isDormitory || dates == null) return;
    _updateExtraRoom(
      index,
      (r) => r.copyWith(availableBeds: const AsyncValue.loading()),
    );
    try {
      final beds = await usecase.availableBeds(
        roomId: room.id,
        checkInDate: iso(dates.$1),
        checkOutDate: iso(dates.$2),
      );
      final freeIds = beds.beds
          .where((b) => !b.isTaken)
          .map((b) => b.id)
          .toSet();
      _updateExtraRoom(
        index,
        (r) => r.copyWith(
          bedIds: r.bedIds.where(freeIds.contains).toList(),
          availableBeds: AsyncValue.data(beds),
        ),
      );
    } catch (e, st) {
      _updateExtraRoom(
        index,
        (r) => r.copyWith(availableBeds: AsyncValue.error(e, st)),
      );
    }
  }

  Future<void> toggleExtraRoomBed(int index, int bedId) async {
    if (index < 0 || index >= state.extraRooms.length) return;
    final draft = state.extraRooms[index];
    final next = draft.bedIds.contains(bedId)
        ? draft.bedIds.where((id) => id != bedId).toList()
        : [...draft.bedIds, bedId];
    _updateExtraRoom(
      index,
      (r) => next.isEmpty
          ? r.copyWith(clearBedIds: true, buyout: false)
          : r.copyWith(bedIds: next, buyout: false),
    );
    await refreshQuote();
  }

  Future<void> toggleExtraRoomExtra(int index, int chargeId, bool on) async {
    if (index < 0 || index >= state.extraRooms.length) return;
    _updateExtraRoom(
      index,
      (r) => r.copyWith(
        extras: ChargeSelections.toggleSelection(
          r.extras,
          chargeId,
          on,
          r.room?.switchableCharges ?? const [],
        ),
      ),
    );
    await refreshQuote();
  }

  Future<void> setExtraRoomExtraQuantity(
    int index,
    int chargeId,
    int quantity,
  ) async {
    if (index < 0 || index >= state.extraRooms.length) return;
    if (quantity <= 0) return toggleExtraRoomExtra(index, chargeId, false);
    _updateExtraRoom(
      index,
      (r) => r.copyWith(
        extras: ChargeSelections.withQuantity(
          _locked
              ? ChargeSelections.withAgreedAmount(r.extras, chargeId, '')
              : r.extras,
          chargeId,
          quantity,
        ),
      ),
    );
    await refreshQuote();
  }

  Future<void> setExtraRoomExtraTotal(
    int index,
    int chargeId,
    String total,
  ) async {
    if (index < 0 || index >= state.extraRooms.length) return;
    _updateExtraRoom(
      index,
      (r) => r.copyWith(
        extras: ChargeSelections.withAgreedAmount(r.extras, chargeId, total),
      ),
    );
    _refreshQuoteDebounced();
  }

  Future<void> setExtraRoomTotal(int index, String total) async {
    if (index < 0 || index >= state.extraRooms.length) return;
    _updateExtraRoom(
      index,
      (r) => r.copyWith(roomTotal: total, roomTotalTouched: true),
    );
    _refreshQuoteDebounced();
  }

  void _updateExtraRoom(
    int index,
    ExtraRoomDraft Function(ExtraRoomDraft) update,
  ) {
    final next = List<ExtraRoomDraft>.from(state.extraRooms);
    next[index] = update(next[index]);
    state = state.copyWith(extraRooms: next);
  }

  /// The concession as a number, or null when nothing was typed.
  ///
  /// Whole, not per night: a concession is against the total the nights and
  /// extras came to, which is why it does not go through [perNight] the way an
  /// agreed room total does.
  static num? wholeAmount(String typed) {
    final value = num.tryParse(typed.trim());
    return (value == null || value <= 0) ? null : value;
  }

  /// Ask the server what it costs.
  ///
  /// Never worked out here. Taking money off can move a night into a different
  /// GST band and change the rounding, so the only total that can be trusted is
  /// the one the server returns — and it is the same figure the bill will use.
  Future<void> refreshQuote() async {
    final room = state.room;
    if (room == null || !state.datesChosen) return;

    if (state.isMultiRoom) return _refreshMultiRoomQuote();

    final requestId = ++_quoteRequestId;
    state = state.copyWith(quoting: true, clearError: true);
    try {
      final quote = await usecase.priceQuote(
        roomId: room.id,
        checkInDate: iso(state.checkIn!),
        checkOutDate: _isoOrNull(state.checkOut),
        chargeIds: chargeIdsParam(),
        basePriceOverride: perNight(state.roomTotal, state.nights),
        discountAmount: wholeAmount(state.discount),
        bedIds: state.bedIds,
      );
      if (requestId != _quoteRequestId) return;
      state = state.copyWith(quoting: false, quote: quote);
    } catch (e) {
      if (requestId != _quoteRequestId) return;
      state = state.copyWith(
        quoting: false,
        error: messageFor(e),
        errorField: fieldFor(e),
      );
    }
  }

  /// [refreshQuote]'s multi-room branch — one call pricing every picked room
  /// at once, flattened back into [BookingState.quote] so the existing quote
  /// card needs no changes at all to render it.
  Future<void> _refreshMultiRoomQuote() async {
    final window = MultiRoomLogic.bookingWindow(state);
    if (window == null) return;
    final requestId = ++_quoteRequestId;
    state = state.copyWith(quoting: true, clearError: true);
    try {
      final rooms = MultiRoomLogic.roomsPayload(state);
      final response = await usecase.multiRoomPriceQuote(
        rooms: rooms,
        checkInDate: iso(window.$1),
        checkOutDate: _isoOrNull(window.$2),
        discountAmount: wholeAmount(state.discount),
      );
      if (requestId != _quoteRequestId) return;
      final roomNumbers = MultiRoomLogic.pickedExtraRooms(
        state,
      ).map((r) => r.room!.roomNumber).toList();
      final flattened = MultiRoomLogic.combineQuote(response, [
        state.room?.roomNumber ?? '',
        ...roomNumbers,
      ]);
      state = state.copyWith(
        quoting: false,
        quote: flattened,
        multiQuote: response,
      );
    } catch (e) {
      if (requestId != _quoteRequestId) return;
      state = state.copyWith(
        quoting: false,
        error: messageFor(e),
        errorField: fieldFor(e),
      );
    }
  }

  /// The extras, in the wire format the pricing engine parses:
  /// `id:quantity@agreedRate`, comma separated. The rate is omitted entirely
  /// when nothing was agreed, which the server reads as "charge whatever the
  /// lodge charges" — sending an empty value would be a different thing.
  String? chargeIdsParam() =>
      ChargeSelections.chargesParam(state.extras, state.nights);

  /// Take the booking.
  ///
  /// Returns the stay on success, null on failure with [BookingState.error]
  /// set. Guarded against a second tap: the server holds a lock that stops two
  /// devices booking one room, but nothing stops one device asking twice.
  Future<Booking?> submit({
    required String guestName,
    required String guestPhone,
    // Null leaves it unsent; on an edit, blank clears it.
    String? guestAddress,
    required int numGuests,
    int? numChildren,
    String? idProofType,
    String? idProofNumber,
    XFile? idProofFile,
    int? idProofFromBookingId,
    List<GuestDraft> guests = const [],
    List<VehicleDraft> vehicles = const [],
    List<PaymentDraft> advanceLines = const [],
    bool sendWhatsApp = false,
    int? enquiryId,
    PastStay? past,
    // A platform booking (OtaDraft.toJson): its amount is the price.
    Map<String, dynamic>? ota,
  }) async {
    if (state.submitting) return null;
    final room = state.room;
    if (room == null || !state.datesChosen) return null;

    state = state.copyWith(submitting: true, clearError: true);
    try {
      final paid = advanceLines.where((l) => l.value > 0).toList();
      final advance = sumPayments(paid);
      final rate = ota == null ? perNight(state.roomTotal, state.nights) : null;
      final discount = ota == null ? wholeAmount(state.discount) : null;
      final multiRoom = state.isMultiRoom;
      final window = multiRoom ? MultiRoomLogic.bookingWindow(state) : null;
      final tripCheckIn = window?.$1 ?? state.checkIn!;
      final tripCheckOut = multiRoom ? window?.$2 : state.checkOut;

      final formMap = <String, dynamic>{
        if (ota != null) 'ota': jsonEncode(ota),
        if (multiRoom)
          'rooms': _jsonList(MultiRoomLogic.roomsPayload(state).map(_priced).map(
            (r) => ota == null
                ? r
                : (Map.of(r)
                    ..remove('basePriceOverride')
                    ..remove('switchableCharges')),
          ))
        else ...{
          'roomId': '${room.id}',
          // A dormitory always sends this — an empty list means buyout — the
          // same as the web form; meaningless (and simply omitted) on an
          // ordinary room. A list of plain numbers, so no escaping is needed.
          if (room.isDormitory) 'bedIds': '[${state.bedIds.join(',')}]',
          if (rate != null && !_locked) 'basePriceOverride': '$rate',
          if (ota == null) 'switchableCharges': _extrasJson(),
        },
        'checkInDate': iso(tripCheckIn),
        if (tripCheckOut != null) 'checkOutDate': iso(tripCheckOut),
        'numGuests': '$numGuests',
        if (numChildren != null) 'numChildren': '$numChildren',
        'guestName': guestName.trim(),
        'guestPhone': guestPhone.trim(),
        if (guestAddress != null) 'guestAddress': guestAddress.trim(),
        // Saving never sends the guest's WhatsApp confirmation by itself; the
        // "Booking saved" card has its own button for that.
        'sendWhatsApp': '$sendWhatsApp',
        // Not a fixed value: a stay starting today is a walk-in and is checked
        // in below, a later one is a reservation and waits.
        'bookingType': state.bookingType,
        // Set only when the form was opened from an enquiry's "Confirm
        // booking" — the server links it and marks it Converted.
        if (enquiryId != null) 'enquiryId': '$enquiryId',
        // Sent whole. The quote the desk agreed to was priced with this off
        // it, so leaving it out here would book the stay at a total nobody
        // was shown.
        if (discount != null && !_locked) 'discountAmount': '$discount',
        if (idProofType != null) 'idProofType': idProofType,
        if (idProofNumber != null && idProofNumber.trim().isNotEmpty)
          'idProofNumber': idProofNumber.trim(),
        // A returning guest with no new photo: the server copies their ID
        // document from this past stay, same as the web form.
        if (idProofFile == null && idProofFromBookingId != null)
          'idProofFromBookingId': '$idProofFromBookingId',
        // The array parts of this multipart body ride as JSON strings, which is
        // how the controller parses them.
        'guests': _jsonList(guests.map((g) => g.toJson())),
        'vehicles': _jsonList(
          vehicles.where((v) => !v.isEmpty).map((v) => v.toJson()),
        ),
        if (advance > 0) ...{
          'advanceAmount': '$advance',
          // The first tender. The booking row keeps one method whatever the
          // rows say, and the register reads it.
          'advancePaymentMethod': paid.first.method!,
          if (needsPaymentReference(paid.first.method) &&
              paid.first.reference.trim().isNotEmpty)
            'advanceReference': paid.first.reference.trim(),
          // Only on a real split. One line is what the server already
          // synthesises from the method above.
          if (paid.length > 1)
            'advanceLines': _jsonList(paid.map((l) => l.toJson())),
        },
        ..._idProofParts(idProofFile, guests),
        if (past != null) ...past.toFormFields(),
      };

      final form = FormData.fromMap(formMap);

      if (past != null) {
        // Saved checked out and billed in one go — nothing to check in, and
        // no draft stand-in to clean up.
        final id = await usecase.createPastBooking(form);
        final saved = await usecase.booking(id);
        state = state.copyWith(submitting: false);
        await loadChart();
        return saved;
      }

      final booking = await usecase.createBooking(form);

      // The draft was only ever a stand-in for this booking; it exists now,
      // so the stand-in goes — otherwise the chart would carry both, one of
      // them stale, for a night that is actually settled. Failure here is
      // not the desk's problem: the booking is real either way.
      final parkedDraftId = state.draftId;
      if (parkedDraftId != null) {
        state = state.copyWith(clearDraftId: true);
        unawaited(usecase.deleteDraft(parkedDraftId).catchError((_) {}));
      }

      // A walk-in is somebody at the desk, so the stay is checked in as soon
      // as it exists rather than left sitting as a reservation nobody will
      // ever come back to advance.
      //
      // Deliberately after the booking, and deliberately unable to undo it: if
      // the check-in fails the stay is still real and still correct, and the
      // desk can advance it by hand. Throwing here would report a booking that
      // was taken as one that failed, which is the worse of the two lies.
      if (state.isWalkIn) {
        try {
          final checkedIn = await usecase.checkIn(
            booking.id,
            // Tells the server this is a walk-in, so the guest gets one
            // combined WhatsApp message rather than confirmation + welcome.
            FormData.fromMap({'walkIn': 'true'}),
          );
          state = state.copyWith(submitting: false);
          return checkedIn;
        } catch (_) {
          state = state.copyWith(submitting: false);
          return booking;
        }
      }

      state = state.copyWith(submitting: false);
      return booking;
    } catch (e) {
      state = state.copyWith(
        submitting: false,
        error: messageFor(e),
        errorField: fieldFor(e),
      );
      // A 409 here means someone else took this room out from under the
      // desk between opening this form and pressing Save. Leaving it
      // selected would let Save be pressed again against the very room that
      // just failed, showing the same message forever — so it's dropped and
      // the list refreshed, forcing a different room to be picked.
      if (e is DioException && e.response?.statusCode == 409) {
        state = state.copyWith(clearRoom: true, clearQuote: true);
        await loadRooms();
      }
      return null;
    }
  }

  /// Save the corrections against a booking already on file.
  ///
  /// Every field rides independently — omitted means "leave this alone",
  /// which is why this sends only what an edit actually touches rather than
  /// the whole shape [submit] always does: a save that only fixed a phone
  /// number must not also silently clear the vehicles nobody was shown.
  Future<Booking?> updateBooking({
    required int bookingId,
    required String guestName,
    required String guestPhone,
    // Null leaves it unsent; on an edit, blank clears it.
    String? guestAddress,
    required int numGuests,
    int? numChildren,
    String? idProofType,
    String? idProofNumber,
    XFile? idProofFile,
    List<GuestDraft> guests = const [],
    List<VehicleDraft> vehicles = const [],
    // Null leaves the advance on file alone; a zero amount clears it.
    PaymentDraft? advance,
    // ISO date. A guest already checked in is moved to a different room from
    // this night; the nights before it stay priced in the old room.
    String? moveDate,
    // A platform booking's details, only when the desk changed them.
    Map<String, dynamic>? ota,
  }) async {
    if (state.submitting) return null;
    final room = state.room;
    if (room == null || !state.datesChosen) return null;

    lastRevision = null;
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final rate = perNight(state.roomTotal, state.nights);
      final discount = wholeAmount(state.discount);
      final multiRoom = state.isMultiRoom;
      final window = multiRoom ? MultiRoomLogic.bookingWindow(state) : null;
      final tripCheckIn = window?.$1 ?? state.checkIn!;
      final tripCheckOut = multiRoom ? window?.$2 : state.checkOut;

      final formMap = <String, dynamic>{
        if (multiRoom)
          'rooms': _jsonList(MultiRoomLogic.roomsPayload(state).map(_priced))
        else ...{
          'roomId': '${room.id}',
          if (moveDate != null) 'moveDate': moveDate,
          if (rate != null && !_locked) 'basePriceOverride': '$rate',
          // Always sent for a dormitory room — state.bedIds was preloaded
          // with whatever this stay already held (see selectRoom's caller in
          // startEdit), so it reflects either that or whatever the picker
          // was since changed to, same as the web form's edit path.
          if (room.isDormitory) 'bedIds': '[${state.bedIds.join(',')}]',
          'switchableCharges': _extrasJson(),
        },
        'checkInDate': iso(tripCheckIn),
        if (tripCheckOut != null) 'checkOutDate': iso(tripCheckOut),
        'numGuests': '$numGuests',
        if (numChildren != null) 'numChildren': '$numChildren',
        'guestName': guestName.trim(),
        // Blank only on a platform booking, which may have none: left as it is.
        if (guestPhone.trim().isNotEmpty) 'guestPhone': guestPhone.trim(),
        if (ota != null) 'ota': jsonEncode(ota),
        if (guestAddress != null) 'guestAddress': guestAddress.trim(),
        // Set either way, never omitted — blank is how a concession already
        // agreed gets taken back, and that has to reach the server as an
        // explicit 0 rather than being read as "leave it alone".
        if (!_locked) 'discountAmount': '${discount ?? 0}',
        // An edit SETS the advance; blank is how the server is told to clear it.
        if (advance != null) ...{
          'advanceAmount': advance.value > 0 ? '${advance.value}' : '',
          'advancePaymentMethod': advance.value > 0 ? advance.method ?? '' : '',
          'advanceReference':
              advance.value > 0 && needsPaymentReference(advance.method)
              ? advance.reference.trim()
              : '',
        },
        if (idProofType != null) 'idProofType': idProofType,
        if (idProofNumber != null && idProofNumber.trim().isNotEmpty)
          'idProofNumber': idProofNumber.trim(),
        'guests': _jsonList(guests.map((g) => g.toJson())),
        'vehicles': _jsonList(
          vehicles.where((v) => !v.isEmpty).map((v) => v.toJson()),
        ),
        ..._idProofParts(idProofFile, guests),
      };

      final form = FormData.fromMap(formMap);

      final Booking booking;
      if (state.revising) {
        final rev = await usecase.reviseBooking(bookingId, form);
        lastRevision = rev;
        booking = rev.booking;
      } else {
        booking = await usecase.updateBooking(bookingId, form);
      }
      state = state.copyWith(submitting: false);
      await loadChart();
      return booking;
    } catch (e) {
      state = state.copyWith(
        submitting: false,
        error: messageFor(e),
        errorField: fieldFor(e),
      );
      // Same as in submit(): a 409 means the room just chosen is no longer
      // free, and refreshing the list is what drops it out of the picker so
      // Save can't be pressed again against it unchanged.
      if (e is DioException && e.response?.statusCode == 409) {
        await loadRooms();
      }
      return null;
    }
  }

  /// The multipart fields carrying whatever ID proof photos were taken or
  /// picked this session — `idProofDocument` for the primary guest and
  /// `guestIdProofDocument_<index>` for each additional one, matching the
  /// position that guest holds in the `guests` JSON array itself, which is
  /// the only thing that tells the server which row a file belongs to.
  Map<String, dynamic> _idProofParts(XFile? primary, List<GuestDraft> guests) {
    final parts = <String, dynamic>{
      if (primary != null)
        'idProofDocument': MultipartFile.fromFileSync(
          primary.path,
          filename: primary.name,
        ),
    };
    for (var i = 0; i < guests.length; i++) {
      final file = guests[i].idProofFile;
      if (file != null) {
        parts['guestIdProofDocument_$i'] = MultipartFile.fromFileSync(
          file.path,
          filename: file.name,
        );
      }
    }
    return parts;
  }

  /// Hand-rolled rather than dart:convert, so a string never lands unescaped.
  /// Handles nested lists/maps (a room's own `switchableCharges` array,
  /// inside the `rooms` array itself) as well as the flat rows every other
  /// caller passes.
  String _jsonValue(dynamic v) {
    if (v == null) return 'null';
    if (v is num) return '$v';
    if (v is bool) return '$v';
    if (v is Map) {
      final entries = v.entries
          .map((e) => '"${e.key}":${_jsonValue(e.value)}')
          .join(',');
      return '{$entries}';
    }
    if (v is Iterable) {
      return '[${v.map(_jsonValue).join(',')}]';
    }
    final escaped = v
        .toString()
        .replaceAll('\\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n');
    return '"$escaped"';
  }

  String _jsonList(Iterable<Map<String, dynamic>> rows) => _jsonValue(rows);

  String _extrasJson() => _jsonList([
    for (final c in ChargeSelections.chargesPayload(state.extras, state.nights))
      _locked ? (Map.of(c)..remove('agreedAmount')) : c,
  ]);

  /// Clear the flow, for starting another booking. The chart is kept — it
  /// belongs to the screen behind this one.
  void reset() => state = BookingState(
    chart: state.chart,
    chartFrom: state.chartFrom,
    chartTo: state.chartTo,
    chartSearch: state.chartSearch,
    chartHitIndex: state.chartHitIndex,
  );

  /// The server's own words where it sent any — "This room is already booked
  /// for part of that date range" is the whole answer, and no generic string
  /// can replace it.
  static String messageFor(Object e) => apiErrorMessage(e);

  /// Companion to [messageFor] — the backend's own field name for the error,
  /// when it is about one field.
  static String? fieldFor(Object e) => apiErrorField(e);
}

/// A stay that already happened, for POST /bookings/past: when each room was
/// really occupied (IST, `YYYY-MM-DDTHH:mm`), what was paid at the end, and
/// which numbering series the invoice goes in.
class PastStay {
  final String billingSide;
  final String checkedInAt;
  final String checkedOutAt;
  final List<Map<String, dynamic>> roomTimes;
  final List<PaymentDraft> finalLines;

  const PastStay({
    required this.billingSide,
    required this.checkedInAt,
    required this.checkedOutAt,
    required this.roomTimes,
    required this.finalLines,
  });

  Map<String, String> toFormFields() => {
    'checkedInAt': checkedInAt,
    'checkedOutAt': checkedOutAt,
    'roomTimes': jsonEncode(roomTimes),
    'paymentLines': jsonEncode(
      finalLines.where((l) => l.value > 0).map((l) => l.toJson()).toList(),
    ),
    'billingSide': billingSide,
  };
}
