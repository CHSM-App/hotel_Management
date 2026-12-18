import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import '../../widgets/compact_date_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../domain/models/enquiry.dart';
import '../../domain/models/booking.dart';
import '../../domain/models/charge_selections.dart';
import '../../domain/models/draft.dart';
import '../../domain/models/extra_room.dart';
import '../../domain/models/guest_match.dart';
import '../../domain/models/invoice_window.dart';
import '../../domain/models/me.dart';
import '../../domain/models/multi_room_logic.dart';
import '../../domain/models/quote.dart';
import '../../domain/models/room.dart';
import '../../domain/models/scanned_guest.dart';
import '../../core/network/api_error_message.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/booking_viewmodel.dart';
import '../../widgets/format.dart';
import '../../widgets/id_proof_fields.dart';
import '../../widgets/id_stitch.dart';
import '../../widgets/neu.dart';
import '../../widgets/payment_row.dart';
import '../rooms/room_form_pieces.dart';
import '../../widgets/pending_credit_notice.dart';
import '../theme.dart';
import 'form_c.dart';
import '../../core/network/dio_provider.dart';
import 'advance_receipt_screen.dart';
import 'billed_edit_panels.dart';
import 'booking_actions.dart';
import 'check_in_room_status.dart';
import 'id_proof_viewer_screen.dart';
import 'ota_booking_card.dart';

/// Aliases onto the shared widgets in widgets/id_proof_fields.dart, kept so
/// every call site below reads exactly as it did before the pieces moved out
/// to be shared with the check-in form.
typedef _RequiredLabel = RequiredLabel;
typedef _IdProofFields = IdProofFields;

/// Taking a booking, in the order the desk actually does it: which nights,
/// which room, what it costs, who is staying, and what they paid.
///
/// One scrolling page rather than a wizard. The desk changes its mind halfway
/// through constantly — a different room, one more night, "call it 1,500" —
/// and a wizard makes going back a chore. Every later step simply stays shut
/// until the one before it is answered.
///
/// The same page also handles correcting a booking that already exists — an
/// edit is a booking whose questions have been answered once already, so it
/// asks them again pre-filled rather than being a form of its own. [editBooking]
/// is what tells the two apart.
class TakeBookingScreen extends ConsumerStatefulWidget {
  /// Where the tape chart was tapped, if it was — a click on a vacant tile
  /// starts the form already on that room and night, the same way the web
  /// tape chart's own click-to-book does.
  final int? presetRoomId;
  final DateTime? presetCheckIn;

  /// The stay this page is correcting, if it is correcting one at all.
  final Booking? editBooking;

  /// The parked booking this page is picking back up, if it was opened from
  /// the tape chart's own yellow tile rather than starting fresh.
  final BookingDraft? draft;

  /// An enquiry the desk tapped "Confirm booking" on — opens a fresh
  /// pre-reservation with the guest's name, phone, dates and head count
  /// already filled in. Nothing is saved until the desk saves the form, and
  /// the enquiry's id rides along so the server marks it Converted.
  final Enquiry? prefillEnquiry;

  /// The extras that enquiry asked for, by name — shown as a reminder only,
  /// never auto-ticked (picking a room resets the extras checklist).
  final String? prefillExtrasNote;

  /// A saved quotation the desk tapped "Convert to booking" on — opens a fresh
  /// pre-reservation with its guest, first room and nights filled in. Once the
  /// booking saves, the quotation is marked Booked.
  final int? quotationId;
  final String? prefillName;
  final String? prefillPhone;
  final DateTime? presetCheckOut;

  /// [editBooking] is a checked-out, billed stay: the invoice's date window is
  /// loaded and the save restates the invoice in place.
  final bool revise;

  /// Opened to enter a platform booking: the platform fields show and one has
  /// to be chosen.
  final bool otaEntry;

  const TakeBookingScreen({
    super.key,
    this.otaEntry = false,
    this.presetRoomId,
    this.presetCheckIn,
    this.editBooking,
    this.draft,
    this.prefillEnquiry,
    this.prefillExtrasNote,
    this.quotationId,
    this.prefillName,
    this.prefillPhone,
    this.presetCheckOut,
    this.revise = false,
  });

  @override
  ConsumerState<TakeBookingScreen> createState() => _TakeBookingScreenState();
}

class _TakeBookingScreenState extends ConsumerState<TakeBookingScreen> {
  final _scrollController = ScrollController();

  // One key per required section, in the order the form asks them — so a
  // failed submit can jump straight to the first thing wrong instead of
  // leaving the desk to scroll around looking for a red line it may not
  // have noticed.
  final _datesKey = GlobalKey();
  final _roomKey = GlobalKey();
  final _nameKey = GlobalKey();
  final _phoneKey = GlobalKey();
  final _idProofKey = GlobalKey();
  final _advanceKey = GlobalKey();
  final _bedKey = GlobalKey();
  final _extraRoomsKey = GlobalKey();
  final _priceKey = GlobalKey();

  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  String? _idProofType;
  final _idProofNumber = TextEditingController();

  // ── Returning-guest suggestions on the primary name field ────────────────
  //
  // Mirrors the web booking form's own typeahead (Bookings.jsx's
  // GuestNameField): a name typed against this property's guest history
  // offers back who it likely is, so the desk stops re-typing a phone number
  // and an ID that are already on file. Offered only on a fresh booking — an
  // edit is correcting one guest already on this stay, not choosing among
  // past ones.
  final _nameLink = LayerLink();
  final _namePortal = OverlayPortalController();
  final _nameFieldKey = GlobalKey();
  Timer? _nameSearchDebounce;
  List<GuestMatch> _nameMatches = [];

  // The same suggestions, offered from the mobile box once three digits are in.
  final _phoneLink = LayerLink();
  final _phonePortal = OverlayPortalController();
  final _phoneFieldKey = GlobalKey();
  List<GuestMatch> _phoneMatches = [];
  Timer? _phoneSearchDebounce;
  int _phoneSearchToken = 0;
  String _phonePicked = '';
  GuestMatch?
  _pickedGuest; // stays/revenue line under the name, while still theirs
  int _nameSearchToken = 0;

  /// The name a suggestion was just taken under — the same keystroke's own
  /// fetch would otherwise reopen the list over the name just chosen.
  String _namePicked = '';

  /// Set right after a suggestion fills the ID fields, so typing over the
  /// name afterwards can tell the ID details no longer describe whoever is
  /// now being typed and drop them, rather than leave a stranger's number
  /// attached to a different name.
  String? _idFieldsPickedFor;

  /// A photo of the primary guest's document, taken or picked this session —
  /// never pre-filled on an edit, since a stay with one already on file has
  /// nothing here to re-send.
  XFile? _idProofFile;

  /// Everybody else in the room. The one named above is the booking's own
  /// guest; these are the rest of the party, each with their own ID, because a
  /// register that records one of four people is not a register.
  final List<GuestDraft> _guests = [];

  /// The party as two head counts — adults (the primary guest included) and
  /// children — set with the steppers. The rows in [_guests] are optional
  /// details for some of those heads, and a row past the count raises it, so
  /// the counts are never below the rows. Mirrors adultCount/childCount in
  /// Bookings.jsx.
  int _adultCount = 1;
  int _childCount = 0;

  int get _namedAdults => 1 + _guests.where((g) => !g.isChild).length;
  int get _namedChildren => _guests.where((g) => g.isChild).length;
  int get _adultN => _adultCount < _namedAdults ? _namedAdults : _adultCount;
  int get _childN =>
      _childCount < _namedChildren ? _namedChildren : _childCount;

  /// The rows as they are sent: a child needs no details, so a row left empty
  /// is dropped (the count already holds that child), and one with only an ID
  /// typed gets a placeholder name so the record still has something to show.
  /// Form C particulars of foreign guests, by guest row; null is the primary
  /// guest. Saved right after the booking is created.
  final Map<GuestDraft?, FormCData> _foreign = {};

  /// The rows [_guestsForSave] sends, in its order — what the server's guest
  /// ids line up with.
  List<GuestDraft> _guestsSent() => [
    for (final g in _guests)
      if (!g.isChild ||
          g.name.trim().isNotEmpty ||
          g.idProofType != null ||
          g.idProofNumber.trim().isNotEmpty ||
          g.idProofFile != null ||
          _foreign.containsKey(g))
        g,
  ];

  /// Best-effort, as on the web: the booking is already safe.
  Future<void> _saveFormC(int bookingId) async {
    try {
      final api = ref.read(apiServiceProvider);
      final sent = _guestsSent();
      final saved = (await ref.read(bookingUsecaseProvider).booking(bookingId)).guests;
      await api.saveFormC(bookingId, [
        for (final e in _foreign.entries)
          if (e.key == null)
            formCPayload(e.value, null)
          else if (sent.contains(e.key) && sent.indexOf(e.key!) < saved.length)
            formCPayload(e.value, saved[sent.indexOf(e.key!)].id),
      ]);
    } catch (_) {
      if (mounted) _warn('Booking saved, but Form C was not. Open the stay and use Form C.');
    }
  }

  /// The Form C section. New bookings only; a saved stay has its own button.
  List<Widget> _formCWidgets() => [
    _SectionLabel(
      'Foreign guests (Form C)',
      number: 5,
      trailing: _foreign.isEmpty ? null : '${_foreign.length}',
    ),
    for (final (g, name) in <(GuestDraft?, String)>[
      (null, _name.text.trim().isEmpty ? 'Primary guest' : _name.text.trim()),
      for (final (i, g) in _guests.indexed)
        (g, g.name.trim().isEmpty ? 'Guest ${i + 2}' : g.name.trim()),
    ])
      ForeignGuestCard(
        key: ObjectKey(g ?? _foreign),
        name: name,
        value: _foreign[g],
        hint: (g == null ? _idProofType : g.idProofType) == 'PASSPORT'
            ? 'Passport chosen as ID — foreign national?'
            : null,
        onToggle: (on) => setState(() => on ? _foreign[g] = {} : _foreign.remove(g)),
      ),
  ];

  List<GuestDraft> _guestsForSave() {
    final out = <GuestDraft>[];
    var childNo = 0;
    for (final g in _guests) {
      if (!g.isChild) {
        out.add(g);
        continue;
      }
      final hasDetail =
          g.name.trim().isNotEmpty ||
          g.idProofType != null ||
          g.idProofNumber.trim().isNotEmpty ||
          g.idProofFile != null ||
          _foreign.containsKey(g);
      if (!hasDetail) continue;
      childNo++;
      out.add(
        GuestDraft(
          id: g.id,
          name: g.name.trim().isEmpty ? 'Child $childNo' : g.name,
          idProofType: g.idProofType,
          idProofNumber: g.idProofNumber,
          isChild: true,
          idProofFile: g.idProofFile,
        ),
      );
    }
    return out;
  }

  final _capacityBannerKey = GlobalKey();

  /// Whether the party was already over capacity the last time the banner
  /// was checked — a toast (plus a scroll to the banner) fires once on a
  /// genuine crossing into over-capacity, not on every rebuild it stays
  /// there. Starts true so loading an edit that's already over capacity
  /// doesn't fire on arrival; [_start] flips it to the real baseline once
  /// the edit/draft/preset room has finished loading.
  bool _wasOverOccupancy = true;
  bool _capacityBaselineConfirmed = false;

  final List<VehicleDraft> _vehicles = [];

  /// How the advance arrived. Starts as one row, which is the ordinary case.
  /// Left untouched during an edit: an edit sets the record straight, it
  /// does not take money — that is what the advance-receipt screen is for.
  final List<PaymentDraft> _advance = [PaymentDraft()];

  /// The single advance row follows the stay total (like the web form) until
  /// the desk types their own amount, adds a row, or a draft supplies one.
  bool _advanceAuto = true;

  /// Set only when the desk types in the advance amount; until then the
  /// amount follows the quote total.
  bool _advanceTyped = false;

  bool get _editing => widget.editBooking != null;

  // ── A platform (OTA) booking typed in at the desk ─────────────────────────
  OtaDraft _ota = OtaDraft();

  /// Rebuilds the platform card when [_ota] is replaced (a draft reopened).
  int _otaSeed = 0;

  /// The details an edit opened with, to send them only when changed.
  String _otaWas = '';
  final _otaKey = GlobalKey();

  bool get _isOta =>
      _editing ? widget.editBooking!.isOta : widget.otaEntry || _ota.platform != null;

  /// Already paid to the platform, so the desk takes nothing now.
  bool get _otaPrepaid =>
      _isOta && !_ota.payAtHotel && (widget.editBooking?.advanceAmount ?? 0) == 0;

  num? get _stayTotal => _isOta
      ? (_ota.value > 0 ? _ota.value : null)
      : ref.read(bookingViewModelProvider).quote?.totalPrice;

  String? get _otaError => _submitAttempted && _isOta ? _ota.problem : null;

  void _onOtaChanged() {
    // The advance filled in from the rate card means nothing on a platform booking.
    if (!_editing && !_advanceTyped) _advance[0].amount = '';
    setState(() {});
  }

  // -- Billed-stay revision / past booking ----------------------------------

  final _pastKey = GlobalKey();
  String _pastSide = 'NON_GST';
  PastWindow? _pastWindow;
  bool _pastLoading = false;
  String? _pastWindowFor;
  TimeOfDay _pastIn = const TimeOfDay(hour: 14, minute: 0);
  TimeOfDay _pastOut = const TimeOfDay(hour: 11, minute: 0);
  final List<PaymentDraft> _pastFinal = [PaymentDraft()];
  String? _pastError;

  /// Check-in time box: any new booking whose check-in is before today, on
  /// a property that records past stays. (Check-out's own box needs the stay
  /// to have ended too — see [_pastRequested].)
  bool _pastCheckInShown(BookingState s) =>
      !_editing &&
      (_lodge?.canAddPastBookings ?? false) &&
      s.checkIn != null &&
      s.checkIn!.isBefore(_today());

  Widget _pastTimeField(bool isIn) => _TimeBox(
    label: isIn ? 'Check-in time' : 'Check-out time',
    time: isIn ? _pastIn : _pastOut,
    onTap: () => _pickTime(isIn),
  );

  Future<void> _pickTime(bool isIn) async {
    final t = await showTimePicker(
      context: context,
      initialTime: isIn ? _pastIn : _pastOut,
    );
    if (t != null) setState(() => isIn ? _pastIn = t : _pastOut = t);
  }

  Lodge? get _lodge => ref.read(authViewModelProvider).me?.lodge;
  bool get _isGst => _lodge?.isGstRegistered ?? false;

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  /// A new booking that ends today or earlier, on a property allowed to
  /// record past stays - saved checked out and billed at once.
  bool _pastRequested(BookingState s) =>
      !_editing &&
      (_lodge?.canAddPastBookings ?? false) &&
      s.datesChosen &&
      s.checkOut != null &&
      !s.checkOut!.isAfter(_today());

  bool _pastClosed(BookingState s) {
    final min = _pastWindow?.minDate;
    return _pastRequested(s) && min != null && s.checkOut!.isBefore(min);
  }

  bool _pastMode(BookingState s) => _pastRequested(s) && !_pastClosed(s);

  /// Fetch the invoice-numbering bound once per billing side, from build.
  void _syncPastWindow(BookingState s) {
    if (!_pastRequested(s) || _pastWindowFor == _pastSide) return;
    _pastWindowFor = _pastSide;
    Future.microtask(_loadPastWindow);
  }

  Future<void> _loadPastWindow() async {
    if (!mounted) return;
    setState(() => _pastLoading = true);
    try {
      final w = await ref.read(bookingUsecaseProvider).pastWindow(_pastSide);
      if (mounted) setState(() => _pastWindow = w);
    } catch (e) {
      if (mounted) _say(BookingViewModel.messageFor(e));
    } finally {
      if (mounted) setState(() => _pastLoading = false);
    }
  }

  /// Stay total less what was put down - what the final payment must be.
  num? _pastDue(BookingState s) {
    final total = s.quote?.totalPrice;
    if (total == null) return null;
    final adv = sumPayments(_advance.where((l) => l.value > 0).toList());
    final due = total - adv;
    return due < 0 ? 0 : (due * 100).round() / 100;
  }

  String _ts(DateTime d, TimeOfDay t) =>
      '${BookingViewModel.iso(d)}T'
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  PastStay _buildPastStay(BookingState s) {
    // Each room on its own dates, all at the same clock times.
    final dates = s.isMultiRoom
        ? [
            for (final r in MultiRoomLogic.roomsPayload(s))
              (
                r['roomId'],
                DateTime.parse(r['checkInDate'] as String),
                DateTime.parse(r['checkOutDate'] as String),
              ),
          ]
        : [(s.room!.id, s.checkIn!, s.checkOut!)];
    final times = [
      for (final (id, i, o) in dates)
        {
          'roomId': id,
          'checkedInAt': _ts(i, _pastIn),
          'checkedOutAt': _ts(o, _pastOut),
        },
    ];
    final ins = times.map((t) => t['checkedInAt'] as String).toList()..sort();
    final outs = times.map((t) => t['checkedOutAt'] as String).toList()..sort();
    return PastStay(
      billingSide: _pastSide,
      checkedInAt: ins.first,
      checkedOutAt: outs.last,
      roomTimes: times,
      finalLines: _pastFinal.where((l) => l.value > 0).toList(),
    );
  }

  /// Mirrors the web form's own `paidInFull`: no separate toggle, just
  /// whatever the desk has typed into the advance rows compared against the
  /// quote. Equal to the stay total and it reads as a payment in full rather
  /// than a partial advance.
  bool get _paidInFull {
    final quoteTotal = _stayTotal;
    if (quoteTotal == null) return false;
    final total = sumPayments(_advance.where((l) => l.value > 0).toList());
    return total > 0 && (total - quoteTotal).abs() <= 0.005;
  }

  /// Whether Save has been pressed at least once — the same moment the web
  /// form's own `fieldErr()` starts showing anything. A field that has never
  /// been submitted has nothing to be wrong about yet; showing "Enter the
  /// guest's name." under an empty box the desk hasn't reached is a scold,
  /// not a help.
  bool _submitAttempted = false;

  String? get _nameError => _submitAttempted && _name.text.trim().isEmpty
      ? 'Enter the guest name.'
      : null;

  String? get _phoneError {
    if (!_submitAttempted) return null;
    final phone = _phone.text.trim();
    // Platforms often hide the guest's number.
    if (phone.isEmpty) return _isOta ? null : 'Enter the mobile number.';
    if (phone.length != 10 || int.tryParse(phone) == null) {
      return 'A mobile number is 10 digits.';
    }
    return null;
  }

  String? get _datesError {
    if (!_submitAttempted) return null;
    final state = ref.read(bookingViewModelProvider);
    return state.datesChosen
        ? null
        : 'Choose the check-in and check-out dates.';
  }

  String? get _roomError {
    if (!_submitAttempted) return null;
    final state = ref.read(bookingViewModelProvider);
    if (!state.datesChosen) return null;
    return state.room == null ? 'Choose a room.' : null;
  }

  String? get _bedError {
    if (!_submitAttempted) return null;
    final state = ref.read(bookingViewModelProvider);
    final room = state.room;
    if (room == null || !room.isDormitory) return null;
    return (state.bedIds.isEmpty && !state.buyout) ? 'Choose a bed.' : null;
  }

  /// A picked extra room missing a required detail — a bed if it's a
  /// dormitory, or its own dates in the different-dates path. A slot nobody
  /// put a room in yet is not an error; [MultiRoomLogic.pickedExtraRooms]
  /// simply drops it from what gets saved.
  String? get _extraRoomsError {
    if (!_submitAttempted) return null;
    final state = ref.read(bookingViewModelProvider);
    if (!state.multiRoomMode) return null;
    for (final r in state.extraRooms) {
      if (r.room == null) continue;
      if (r.room!.isDormitory && r.bedIds.isEmpty && !r.buyout) {
        return 'Choose a bed for every extra room.';
      }
      if (state.multiRoomDifferentDates &&
          (r.checkIn == null || r.checkOut == null)) {
        return 'Choose the dates for every extra room.';
      }
    }
    return null;
  }

  /// Any amount box — the room rate or an extra's — the desk actually typed
  /// into and then cleared, never one simply sitting on its default, which
  /// is the normal, untouched state for most of these boxes. The `*Touched`
  /// flags are what tell the two apart.
  String? get _roomPriceError {
    if (!_submitAttempted || _isOta) return null;
    final state = ref.read(bookingViewModelProvider);
    const message = 'Enter a price, or tap away to keep the listed rate.';
    if (state.roomTotalTouched && state.roomTotal.trim().isEmpty) {
      return message;
    }
    for (final e in state.extras.values) {
      if (e.agreedTotalTouched && e.agreedTotal.trim().isEmpty) {
        return message;
      }
    }
    for (final r in state.extraRooms) {
      if (!r.isPicked) continue;
      if (r.roomTotalTouched && r.roomTotal.trim().isEmpty) return message;
      for (final e in r.extras.values) {
        if (e.agreedTotalTouched && e.agreedTotal.trim().isEmpty) {
          return message;
        }
      }
    }
    return null;
  }

  /// Whether the chosen check-in is today — housekeeping's status is only
  /// worth showing for a room the desk is about to hand over right now, not
  /// one reserved for a future date. Mirrors the web form's own
  /// `bookingForm.checkInDate === today` gate.
  /// Single-room picker (not the multi-room chooser) with a room picked and a
  /// stay starting today: its housekeeping status sits beside the dropdown.
  bool _statusBesideDropdown(BookingState state) =>
      state.room != null && _roomInDatesRow(state) && _isCheckInToday(state);

  /// Desktop + single-room picker (not the multi-room chooser): the room
  /// dropdown moves up into the dates row.
  bool _roomInDatesRow(BookingState state) =>
      AppTheme.isDesktop(context) &&
      state.datesChosen &&
      !(state.multiRoomMode && !state.multiRoomDifferentDates);

  /// Removes the primary guest row: the adult at [guestIndex] moves up into
  /// the primary fields and leaves the extra-guest list.
  void _removePrimary(BookingState state, int guestIndex) {
    final g = _guests[guestIndex];
    setState(() {
      _name.text = g.name;
      _phone.text = g.phone;
      _address.text = g.address;
      _idProofType = g.idProofType;
      _idProofNumber.text = g.idProofNumber;
      _idProofFile = g.idProofFile;
      _guests.removeAt(guestIndex);
      _foreign.remove(null);
      final chosen = _foreign.remove(g);
      if (chosen != null) _foreign[null] = chosen;
    });
    _checkCapacityCrossing(state);
  }

  bool _isCheckInToday(BookingState state) {
    final checkIn = state.checkIn;
    if (checkIn == null) return false;
    final now = DateTime.now();
    return checkIn.year == now.year &&
        checkIn.month == now.month &&
        checkIn.day == now.day;
  }

  /// The advance row as an edit should save it, or null to leave what is on
  /// file alone (untouched, or a billed stay where it is locked). An untouched
  /// advance is not re-sent so a split one keeps its other methods.
  PaymentDraft? _editedAdvance() {
    if (ref.read(bookingViewModelProvider).revising) return null;
    final edit = widget.editBooking!;
    final row = _advance.first;
    final unchanged =
        row.value == (edit.advanceAmount ?? 0) &&
        (row.value == 0 ||
            (row.method == edit.advancePaymentMethod &&
                row.reference.trim() == (edit.advanceReference ?? '').trim()));
    return unchanged ? null : row;
  }

  // Mirrors the web form's own client-side checks on the advance rows,
  // measured against the quote's payable total — otherwise the desk only
  // learns the advance was too big from the server's generic refusal.
  String? get _advanceError {
    if (!_submitAttempted) return null;
    if (ref.read(bookingViewModelProvider).revising) return null;
    final paid = _advance.where((l) => l.value > 0).toList();
    if (paid.isEmpty) return null;
    final problem = paymentLinesError(paid);
    if (problem != null) return problem;
    if (_otaPrepaid) return null;
    final quoteTotal = _stayTotal;
    if (quoteTotal == null) return null;
    final total = sumPayments(paid);
    if (total > quoteTotal) {
      return "An advance can't be more than the stay total of ${formatPrice(quoteTotal)}.";
    }
    return null;
  }

  String? get _idProofTypeError {
    if (!_submitAttempted || _editing) return null;
    final state = ref.read(bookingViewModelProvider);
    return (state.isWalkIn && _idProofType == null)
        ? 'Choose the ID type.'
        : null;
  }

  // Mirrors the web form: either the number or a photo of the document is
  // enough, and this is the one field in the pair that carries the message.
  String? get _idProofNumberError {
    if (!_submitAttempted || _editing) return null;
    final state = ref.read(bookingViewModelProvider);
    return (state.isWalkIn &&
            _idProofNumber.text.trim().isEmpty &&
            _idProofFile == null)
        ? 'Enter the ID number, or upload the document.'
        : null;
  }

  @override
  void initState() {
    super.initState();
    // Filled before the first build: PaymentRow only reads the reference once.
    final edit = widget.editBooking;
    if (edit != null && edit.isOta) {
      _ota = OtaDraft.fromJson({
        'channel': edit.channel,
        'externalBookingId': edit.externalBookingId,
        'amount': edit.otaPrepaidAmount ?? edit.totalPrice,
        'pah': edit.payAtHotel ?? false,
        'commission': edit.otaCommission,
        'mealPlan': edit.mealPlan,
      });
      _otaWas = jsonEncode(_ota.toJson());
    }
    if (edit != null && (edit.advanceAmount ?? 0) > 0) {
      _advance[0] = PaymentDraft(
        method: edit.advancePaymentMethod,
        amount: '${edit.advanceAmount}',
        reference: edit.advanceReference ?? '',
      );
    }
    Future.microtask(_start);
  }

  /// A plain reset for the FAB; a preset room and night for a tape-chart tap;
  /// or, editing an existing stay, everything it was taken with.
  Future<void> _start() async {
    final vm = ref.read(bookingViewModelProvider.notifier);
    final edit = widget.editBooking;

    if (edit != null) {
      _name.text = edit.guestName ?? '';
      _phone.text = edit.guestPhone ?? '';
      _address.text = edit.guestAddress ?? '';
      _idProofType = edit.idProofType;
      _idProofNumber.text = edit.idProofNumber ?? '';
      _guests
        ..clear()
        ..addAll(
          edit.guests.map(
            (g) => GuestDraft(
              id: g.id,
              name: g.name,
              phone: g.phone ?? '',
              address: g.address ?? '',
              idProofType: g.idProofType,
              idProofNumber: g.idProofNumber ?? '',
              isChild: g.isChild,
              hasDocument: g.hasIdProofDocument,
            ),
          ),
        );
      _vehicles
        ..clear()
        ..addAll(
          edit.vehicles.map(
            (v) => VehicleDraft(number: v.number, type: v.type),
          ),
        );
      // The counts on file, which can sit above the named rows: heads whose
      // details weren't taken are kept rather than silently dropped here.
      _childCount = edit.childCount;
      _adultCount = ((edit.numGuests ?? 1) - edit.childCount).clamp(1, 999);
      await vm.startEdit(edit, revise: widget.revise);
      if (widget.revise &&
          ref.read(bookingViewModelProvider).editWindow == null) {
        // No issued invoice, or the property hasn't enabled this - say why
        // and go back rather than leave a form that would only be refused.
        if (mounted) {
          _say(
            ref.read(bookingViewModelProvider).error ??
                "This stay's invoice can't be edited.",
          );
          Navigator.of(context).pop(false);
        }
        return;
      }
      _confirmCapacityBaseline();
      return;
    }

    final draft = widget.draft;
    if (draft != null) {
      // A clean slate first — a draft with no room or no dates yet must not
      // inherit whatever the flow happened to be holding from a previous
      // visit to this screen.
      vm.reset();
      final form = draft.form;
      _name.text = form.guestName;
      _phone.text = form.guestPhone;
      _address.text = form.guestAddress;
      _idProofType = form.idProofType;
      _idProofNumber.text = form.idProofNumber;
      if (form.ota != null) {
        setState(() {
          _ota = OtaDraft.fromJson(form.ota!);
          _otaSeed++;
        });
      }
      _guests
        ..clear()
        ..addAll(form.guests);
      _adultCount = form.adultCount ?? 1;
      _childCount = form.childCount ?? 0;
      _vehicles
        ..clear()
        ..addAll(form.vehicles);
      if (form.advanceLines.isNotEmpty) {
        _advance
          ..clear()
          ..addAll(form.advanceLines);
        _advanceAuto = false;
      }
      await vm.beginFromDraft(draft);
      _confirmCapacityBaseline();
      return;
    }

    vm.reset();
    _pastSide = _isGst ? 'GST' : 'NON_GST';
    final now = DateTime.now();
    // Today and tomorrow, the same default the web form's own state opens
    // with — a fresh "New booking" is a walk-in for one night until the desk
    // says otherwise, not a blank pair of boxes waiting to be filled first.
    final enquiry = widget.prefillEnquiry;
    // A DATE comes back as a full ISO timestamp; the first 10 characters are
    // the day itself.
    DateTime? day(String? iso) => iso == null || iso.length < 10
        ? null
        : DateTime.tryParse(iso.substring(0, 10));
    final today = DateTime(now.year, now.month, now.day);
    final checkIn = widget.presetCheckIn ?? day(enquiry?.checkInDate) ?? today;
    final enquiryOut = widget.presetCheckOut ?? day(enquiry?.checkOutDate);
    // The enquiry's or the caller's check-out when it names one, else one night.
    final DateTime checkOut = enquiryOut != null && enquiryOut.isAfter(checkIn)
        ? enquiryOut
        : checkIn.add(const Duration(days: 1));
    final roomId = widget.presetRoomId;

    final fromQuotation = widget.quotationId != null;
    if (fromQuotation) {
      setState(() {
        _name.text = widget.prefillName ?? '';
        _phone.text = widget.prefillPhone ?? '';
      });
    }

    if (enquiry != null) {
      setState(() {
        _name.text = enquiry.name;
        _phone.text = enquiry.phone;
        // The enquiry only names a head count, never a children split — the
        // whole figure is the adult count; the desk can move some across.
        if ((enquiry.guests ?? 0) > 0) _adultCount = enquiry.guests!;
      });
    }

    await vm.setDates(checkIn, checkOut);
    // Always a pre-reservation: the guest is being booked ahead from an
    // enquiry, not standing at the desk, even if the dates start today.
    if (enquiry != null || fromQuotation) vm.setBookingType('RESERVATION');
    // A fresh booking starts with nobody over anything, so the baseline is
    // confirmed up front — any later crossing (including the preset room
    // just below) is a genuine one worth a toast.
    _confirmCapacityBaseline();
    if (roomId == null || !mounted) return;

    final rooms = ref.read(bookingViewModelProvider).rooms?.valueOrNull;
    final match = rooms?.where((r) => r.id == roomId).firstOrNull;
    if (match != null) {
      await vm.selectRoom(match);
      if (mounted) _checkCapacityCrossing(ref.read(bookingViewModelProvider));
    }
  }

  /// Marks that the form has finished loading whatever it opened with (a
  /// blank form, an edit, or a draft) — the capacity-crossing check below
  /// this point compares against the real room/guest count instead of
  /// silently resyncing to it. Mirrors formOpenSeq's role in Bookings.jsx.
  void _confirmCapacityBaseline() {
    if (!mounted) return;
    setState(() {
      _wasOverOccupancy = _computeOverOccupancy(
        ref.read(bookingViewModelProvider),
      );
      _capacityBaselineConfirmed = true;
    });
  }

  bool _computeOverOccupancy(BookingState state) => _overOccupancy(state);

  /// Advice against the rooms' combined capacity — a party of five over two
  /// rooms that sleep three each is fine. A room whose capacity isn't
  /// recorded can't be counted, so no warning rather than a wrong one.
  bool _overOccupancy(BookingState state) {
    final totalCapacity = MultiRoomLogic.totalCapacity(state);
    return totalCapacity != null && _numGuests > totalCapacity;
  }

  int get _numGuests => _adultN + _childN;

  /// Checks whether the party just crossed into over-capacity and, if so,
  /// fires the toast and scrolls the banner into view — once per crossing,
  /// never for a party that was already over when the baseline above was
  /// set. Call after anything that can change the room(s) or the guest
  /// count: adding/removing a guest, the extra-guests stepper, picking a
  /// room.
  void _checkCapacityCrossing(BookingState state) {
    if (!_capacityBaselineConfirmed) return;
    final totalCapacity = MultiRoomLogic.totalCapacity(state);
    final rooms = MultiRoomLogic.capacityRooms(state);
    final overOccupancy = totalCapacity != null && _numGuests > totalCapacity;
    if (overOccupancy && !_wasOverOccupancy) {
      _warn(
        rooms.length > 1
            ? 'Over capacity — these ${rooms.length} rooms accommodate up to $totalCapacity guests, this booking has $_numGuests.'
            : 'Over capacity — Room ${rooms.first.roomNumber} accommodates up to $totalCapacity guests, this booking has $_numGuests.',
      );
      final ctx = _capacityBannerKey.currentContext;
      if (ctx != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            alignment: 0.3,
          );
        });
      }
    }
    _wasOverOccupancy = overOccupancy;
  }

  void _warn(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(color: AppTheme.warningInk),
        ),
        backgroundColor: AppTheme.warningWash,
      ),
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _nameSearchDebounce?.cancel();
    _name.dispose();
    _phoneSearchDebounce?.cancel();
    _phone.dispose();
    _address.dispose();
    _idProofNumber.dispose();
    super.dispose();
  }

  // ── Returning-guest suggestions ──────────────────────────────────────────

  void _onNameTyped(String value) {
    setState(() {
      if (_pickedGuest != null && value.trim() != _pickedGuest!.name) {
        _pickedGuest = null;
      }
    }); // re-derive _nameError as the web's own field does
    // Typing over a name a suggestion filled means the fields it filled no
    // longer describe whoever is being typed now.
    if (_idFieldsPickedFor != null && value != _idFieldsPickedFor) {
      _idFieldsPickedFor = null;
      _idProofType = null;
      _idProofNumber.clear();
    }

    _nameSearchDebounce?.cancel();
    final term = value.trim();
    if (term.length < 2 || term == _namePicked) {
      _nameMatches = [];
      _namePortal.hide();
      return;
    }
    // A query per keystroke would be a query per keystroke. A quarter second
    // is below the threshold where a suggestion list feels like it lagged,
    // and above the speed anyone types a name.
    final token = ++_nameSearchToken;
    _nameSearchDebounce = Timer(const Duration(milliseconds: 250), () async {
      final matches = await ref
          .read(bookingViewModelProvider.notifier)
          .searchGuests(term);
      // Two keystrokes in flight can land out of order; the later one owns
      // the list, so an answer to a name already typed past is dropped.
      if (!mounted || token != _nameSearchToken) return;
      setState(() => _nameMatches = matches);
      if (matches.isNotEmpty) {
        _namePortal.show();
      } else {
        _namePortal.hide();
      }
    });
  }

  /// The mobile box: re-derive its error as before, and offer the guests whose number starts like this.
  void _onPhoneTyped(String value) {
    setState(() {});
    _phoneSearchDebounce?.cancel();
    final term = value.trim();
    if (term.length < 3 || term == _phonePicked) {
      _phoneMatches = [];
      _phonePortal.hide();
      return;
    }
    final token = ++_phoneSearchToken;
    _phoneSearchDebounce = Timer(const Duration(milliseconds: 250), () async {
      final matches = await ref
          .read(bookingViewModelProvider.notifier)
          .searchGuests(term);
      // A later keystroke owns the list; an answer to a number already typed past is dropped.
      if (!mounted || token != _phoneSearchToken) return;
      setState(() => _phoneMatches = matches);
      if (matches.isNotEmpty) {
        _phonePortal.show();
      } else {
        _phonePortal.hide();
      }
    });
  }

  /// The Mobile field with its suggestion list, laid out like the name field's.
  Widget _phoneSuggestField() {
    return CompositedTransformTarget(
      link: _phoneLink,
      child: OverlayPortal(
        controller: _phonePortal,
        overlayChildBuilder: (context) {
          final box =
              _phoneFieldKey.currentContext?.findRenderObject() as RenderBox?;
          final width = box?.size.width ?? 280;
          return Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _phonePortal.hide,
                ),
              ),
              CompositedTransformFollower(
                link: _phoneLink,
                showWhenUnlinked: false,
                targetAnchor: Alignment.bottomLeft,
                followerAnchor: Alignment.topLeft,
                offset: const Offset(0, AppTheme.s4),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Material(
                    color: Colors.transparent,
                    child: SizedBox(
                      width: width,
                      child: _GuestSuggestions(
                        matches: _phoneMatches,
                        onPick: _pickGuest,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
        child: KeyedSubtree(
          key: _phoneFieldKey,
          child: NeuField(
            key: _phoneKey,
            controller: _phone,
            label: 'Mobile',
            hint: '10-digit mobile',
            keyboardType: TextInputType.phone,
            maxLength: 10,
            required: true,
            errorText: _phoneError,
            onChanged: _onPhoneTyped,
            dense: true,
            onTap: () {
              if (_phoneMatches.isNotEmpty) _phonePortal.show();
            },
          ),
        ),
      ),
    );
  }

  /// Swaps the adult at [guestIndex] with the primary guest. The row gets a new
  /// draft object, so its card (keyed by it) rebuilds with the swapped values.
  void _makePrimary(int guestIndex) {
    final g = _guests[guestIndex];
    final old = GuestDraft(
      name: _name.text,
      phone: _phone.text,
      address: _address.text,
      idProofType: _idProofType,
      idProofNumber: _idProofNumber.text,
      idProofFile: _idProofFile,
    );
    _namePortal.hide();
    _phonePortal.hide();
    setState(() {
      _name.text = g.name;
      _phone.text = g.phone;
      _address.text = g.address;
      _idProofType = g.idProofType;
      _idProofNumber.text = g.idProofNumber;
      _idProofFile = g.idProofFile;
      // The returning-guest line and stored scan belonged to the old primary.
      _pickedGuest = null;
      _idFieldsPickedFor = null;
      _namePicked = g.name;
      _phonePicked = g.phone;
      _nameMatches = [];
      _phoneMatches = [];
      _guests[guestIndex] = old;
      final wasPrimary = _foreign.remove(null);
      final chosen = _foreign.remove(g);
      if (chosen != null) _foreign[null] = chosen;
      if (wasPrimary != null) _foreign[old] = wasPrimary;
    });
  }

  /// The stay holding a stored ID scan for the primary guest, if any.
  int? get _storedIdBookingId {
    final edit = widget.editBooking;
    if (edit != null) return edit.hasIdProofDocument ? edit.id : null;
    final g = _pickedGuest;
    return (g != null && g.hasIdProofDocument && _idFieldsPickedFor == g.name)
        ? g.bookingId
        : null;
  }

  void _pickGuest(GuestMatch guest) {
    _namePicked = guest.name;
    _phonePicked = guest.phone ?? '';
    _phonePortal.hide();
    _phoneMatches = [];
    _namePortal.hide();
    setState(() {
      _nameMatches = [];
      _pickedGuest = guest;
      _name.text = guest.name;
      _phone.text = guest.phone ?? '';
      _address.text = guest.address ?? '';
      _idProofType = guest.idProofType;
      _idProofNumber.text = guest.idProofNumber ?? '';
      _idFieldsPickedFor = guest.name;
    });
  }

  // ── AI ID scan ────────────────────────────────────────────────────────────

  bool _scanning = false;

  /// Pick many ID photos, let the AI read them, and fill the form.
  Future<void> _scanIds() async {
    // No credit left: say so straight away instead of uploading photos.
    if ((_lodge?.aiScanRemaining ?? 0) <= 0) {
      _warn(
        'Insufficient credits for AI ID scan. Ask VengurlaTech to add credits, or enter the IDs by hand.',
      );
      return;
    }
    final photos = await pickIdScanPhotos(context);
    if (photos.isEmpty || !mounted) return;
    if (photos.length > kMaxScanPhotos) {
      _warn(
        'Scan at most $kMaxScanPhotos photos at a time (10 cards, front and back).',
      );
      return;
    }
    setState(() => _scanning = true);
    try {
      final found = await ref
          .read(bookingViewModelProvider.notifier)
          .scanIds(photos);
      if (mounted) await _applyScan(found, photos);
    } catch (e) {
      if (mounted) _warn(apiErrorMessage(e));
    } finally {
      if (mounted) setState(() => _scanning = false);
      // Refresh the credit shown in the top bar (and used by the check above).
      ref.read(authViewModelProvider.notifier).loadMe();
    }
  }

  /// Fills straight away; every field stays editable. The first person goes
  /// on the booking's own guest if that is still blank, everyone else becomes
  /// an additional adult row — existing rows are never overwritten.
  Future<void> _applyScan(List<ScannedGuest> found, List<XFile> photos) async {
    if (found.isEmpty) {
      _warn('No ID cards found in those photos. Try clearer, closer photos.');
      return;
    }
    // Front and back of one card (first two photos of that person) become the
    // one stored document.
    final docs = <ScannedGuest, XFile?>{
      for (final g in found)
        g: await stitchIdSides([for (final i in g.imageIndexes) photos[i]]),
    };
    if (!mounted) return;
    XFile? photoOf(ScannedGuest g) => docs[g];
    var rest = found;
    setState(() {
      if (_name.text.trim().isEmpty && _idProofNumber.text.trim().isEmpty) {
        final g = found.first;
        rest = found.sublist(1);
        _name.text = capitalizeWords(g.name);
        _idProofType = g.idProofType;
        _idProofNumber.text = g.idProofNumber;
        if (_phone.text.trim().isEmpty) _phone.text = g.phone;
        if (_address.text.trim().isEmpty) _address.text = g.address;
        _idProofFile = photoOf(g);
      }
      for (final g in rest) {
        _guests.add(
          GuestDraft(
            name: capitalizeWords(g.name),
            phone: g.phone,
            address: g.address,
            idProofType: g.idProofType,
            idProofNumber: g.idProofNumber,
            idProofFile: photoOf(g),
          ),
        );
      }
    });
    final review = found.where((g) => g.needsReview).length;
    _warn(
      review == 0
          ? '${found.length} guest${found.length == 1 ? '' : 's'} filled from ID. Please check them.'
          : '${found.length - review} of ${found.length} read. $review need the name or ID number typed in.',
    );
  }

  // ── Save ──────────────────────────────────────────────────────────────────

  /// Jumps the page to [key]'s section so a failed submit lands the desk on
  /// the very box that stopped it, rather than trusting them to spot a red
  /// line somewhere on the screen.
  void _scrollToError(GlobalKey key) {
    final context = key.currentContext;
    if (context == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
        alignment: 0.1,
      );
    });
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final vm = ref.read(bookingViewModelProvider.notifier);

    // From here on every required field shows its own message under its own
    // box, the way the web form's fields do — a submit that stops silently
    // (or only says so in a snackbar the desk has to connect back to a box
    // themselves) is the thing this replaced.
    setState(() => _submitAttempted = true);
    // Checked in the order the form asks them, so the scroll lands on
    // whichever one the desk would hit first reading top to bottom.
    if (_datesError != null) {
      _scrollToError(_datesKey);
      return;
    }
    if (_roomError != null) {
      _scrollToError(_roomKey);
      return;
    }
    if (_bedError != null) {
      _scrollToError(_bedKey);
      return;
    }
    if (_extraRoomsError != null) {
      _scrollToError(_extraRoomsKey);
      return;
    }
    if (_roomPriceError != null) {
      _scrollToError(_priceKey);
      return;
    }
    if (_otaError != null) {
      _scrollToError(_otaKey);
      return;
    }
    if (_nameError != null) {
      _scrollToError(_nameKey);
      return;
    }
    if (_phoneError != null) {
      _scrollToError(_phoneKey);
      return;
    }
    if (_idProofTypeError != null || _idProofNumberError != null) {
      _scrollToError(_idProofKey);
      return;
    }
    if (_advanceError != null) {
      _scrollToError(_advanceKey);
      return;
    }
    // A removed guest's particulars go with them.
    _foreign.removeWhere((g, _) => g != null && !_guests.contains(g));
    final formCProblem = _editing ? null : formCError(_foreign.values);
    if (formCProblem != null) return _warn(formCProblem);

    final state0 = ref.read(bookingViewModelProvider);

    if (!_editing && _isOta && _pastRequested(state0)) {
      return _say('A platform booking can’t be added as a past booking.');
    }

    final pastMode = _pastMode(state0);
    PastStay? past;
    if (!_editing && (_lodge?.canAddPastBookings ?? false)) {
      final today = _today();
      if (state0.checkIn!.isBefore(today) &&
          state0.checkOut != null &&
          state0.checkOut!.isAfter(today)) {
        return _say(
          'A stay that began in the past must also have ended. Set the '
          'check-out to today or earlier to record it as a past booking, or '
          'start it today.',
        );
      }
    }
    if (_pastClosed(state0)) {
      return _say(
        'Those days are already invoiced. A past booking must end on or after '
        '${formatDate(_pastWindow?.minDate)}.',
      );
    }
    if (pastMode) {
      past = _buildPastStay(state0);
      String? problem;
      if (!DateTime.parse(
        past.checkedOutAt,
      ).isAfter(DateTime.parse(past.checkedInAt))) {
        problem = 'Check-out must be after check-in.';
      } else if (DateTime.parse(past.checkedOutAt).isAfter(DateTime.now())) {
        problem = "A past booking can't end in the future.";
      } else {
        final rows = _pastFinal.where((l) => l.value > 0).toList();
        final due = _pastDue(state0);
        problem =
            paymentLinesError(rows) ??
            ((due != null && (sumPayments(rows) - due).abs() > 0.005)
                ? 'The final payment must be ${formatPrice(due)} (stay total '
                      'less the advance); ${formatPrice(sumPayments(rows))} '
                      'entered.'
                : null);
        if (rows.isEmpty && (due ?? 0) > 0) {
          problem = 'Enter the final payment of ${formatPrice(due)}.';
        }
      }
      if (problem != null) {
        setState(() => _pastError = problem);
        _scrollToError(_pastKey);
        return;
      }
      setState(() => _pastError = null);
    }

    if (pastMode) {
      final ok = await confirmMoneyChange(
        context,
        title: 'Save past booking?',
        confirmLabel: 'Save past booking',
        rows: [
          (
            'Stay',
            '${formatDate(state0.checkIn)} → ${formatDate(state0.checkOut)}',
          ),
          ('Total', formatPrice(state0.quote?.totalPrice)),
          (
            'Advance',
            formatPrice(
              sumPayments(_advance.where((l) => l.value > 0).toList()),
            ),
          ),
          ('Final payment', formatPrice(sumPayments(past!.finalLines))),
          if (_isGst) ('Invoice type', _pastSide == 'GST' ? 'GST' : 'Non-GST'),
        ],
      );
      if (!ok || !mounted) return;
    }

    final phone = _phone.text.trim();

    for (final g in _guests) {
      if (!g.isChild && g.isEmpty) {
        return _say(
          'Enter a name for each additional adult, or remove the row.',
        );
      }
    }
    final saveGuests = _guestsForSave();

    for (final v in _vehicles) {
      if (v.isEmpty) continue;
      if (v.type == null) return _say('Choose a type for each vehicle.');
    }

    // A guest already in the room being sent to another one: ask from which
    // night, so the nights spent so far stay priced in the old room.
    String? moveDate;
    if (_editing && !state0.isMultiRoom) {
      final edit = widget.editBooking!;
      final current = edit.rooms
          .where((r) => r.status == 'CHECKED_IN')
          .firstOrNull;
      final newRoom = state0.room;
      if (current != null && newRoom != null && newRoom.id != current.roomId) {
        final today = DateTime.now();
        final inDate = DateTime.tryParse(current.checkInDate ?? '');
        final outDate = DateTime.tryParse(current.checkOutDate ?? '');
        if (inDate != null && outDate != null) {
          final first = inDate.add(const Duration(days: 1));
          final last = outDate.subtract(const Duration(days: 1));
          if (!last.isBefore(first)) {
            var initial = DateTime(today.year, today.month, today.day);
            if (initial.isBefore(first)) initial = first;
            if (initial.isAfter(last)) initial = last;
            final picked = await showAppDatePicker(
              context: context,
              firstDate: first,
              lastDate: last,
              initialDate: initial,
              helpText: 'Move to room ${newRoom.roomNumber} from',
            );
            if (picked == null || !mounted) return;
            moveDate = BookingViewModel.iso(picked);
          }
        }
      }
    }

    setState(() => _saveError = null);

    final Booking? booking;
    if (_editing) {
      booking = await vm.updateBooking(
        moveDate: moveDate,
        bookingId: widget.editBooking!.id,
        guestName: capitalizeWords(_name.text),
        guestPhone: phone,
        guestAddress: widget.editBooking!.isOta ? null : _address.text,
        numGuests: _numGuests,
        numChildren: _childN,
        idProofType: _idProofType,
        idProofNumber: _idProofNumber.text,
        idProofFile: _idProofFile,
        guests: saveGuests,
        vehicles: _vehicles,
        advance: _editedAdvance(),
        ota: _isOta && jsonEncode(_ota.toJson()) != _otaWas ? _ota.toJson() : null,
      );
    } else {
      // Only rows with money on them count; an untouched row is not a
      // payment.
      final paid = _otaPrepaid ? <PaymentDraft>[] : _advance.where((l) => l.value > 0).toList();
      booking = await vm.submit(
        guestName: capitalizeWords(_name.text),
        guestPhone: phone,
        guestAddress: _address.text,
        // The party is the two stepper counts, never below the named rows.
        numGuests: _numGuests,
        numChildren: _childN,
        idProofType: _idProofType,
        idProofNumber: _idProofNumber.text,
        idProofFile: _idProofFile,
        idProofFromBookingId: _storedIdBookingId,
        guests: saveGuests,
        vehicles: _vehicles,
        advanceLines: paid,
        enquiryId: widget.prefillEnquiry?.id,
        past: past,
        ota: _isOta ? _ota.toJson() : null,
      );
    }

    if (!mounted) return;
    if (booking == null) {
      // Stays on screen until the next save or a different room or date.
      final after = ref.read(bookingViewModelProvider);
      setState(() {
        _saveError = after.error ?? 'Could not save.';
        _saveErrorFor = (after.room?.id, after.checkIn);
      });
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.error_rounded, color: AppTheme.danger),
          title: const Text(
            'Booking not saved',
            style: TextStyle(color: AppTheme.danger),
          ),
          content: Text(
            _saveError!,
            style: const TextStyle(color: AppTheme.danger),
          ),
          actions: [
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    // Opened from a saved quotation: now that the stay exists, the quotation
    // reads Booked instead of waiting to expire. Best-effort — the booking is
    // already safe, so a failed tag must not block the confirmation below.
    final quotationId = widget.quotationId;
    if (quotationId != null) {
      try {
        await ref
            .read(roomsViewModelProvider.notifier)
            .markQuotationBooked(quotationId, booking.id);
      } catch (_) {}
      if (!mounted) return;
    }
    if (!_editing && past == null && _foreign.isNotEmpty) {
      await _saveFormC(booking.id);
      if (!mounted) return;
    }
    // The web form's own "Booking saved" card, offered on a fresh booking
    // only — an edit returns straight to the stay that was being corrected,
    // which already shows what the save produced.
    if (past != null) {
      _say(
        'Past booking saved. Invoice ${booking.invoiceNumber ?? ''} issued.',
      );
      Navigator.of(context).pop(true);
      return;
    }
    if (vm.lastRevision != null) _say('Invoice updated.');
    if (!_editing) {
      final paid = _otaPrepaid ? <PaymentDraft>[] : _advance.where((l) => l.value > 0).toList();
      await _showBookingSaved(
        booking,
        advance: sumPayments(paid),
        advanceMethod: paid.isNotEmpty ? paid.first.method : null,
      );
      return;
    }
    Navigator.of(context).pop(true);
  }

  /// What is on screen right now, in the shape a parked draft is saved as.
  /// Read straight off the same controllers and lists [_submit] reads, plus
  /// whatever the view model is holding for the room and the quote.
  DraftForm _draftForm() {
    final state = ref.read(bookingViewModelProvider);
    return DraftForm(
      roomId: state.room?.id,
      checkInDate: state.checkIn,
      checkOutDate: state.checkOut,
      guestName: _name.text,
      guestPhone: _phone.text,
      guestAddress: _address.text,
      idProofType: _idProofType,
      idProofNumber: _idProofNumber.text,
      guests: List.of(_guests),
      vehicles: List.of(_vehicles),
      advanceLines: List.of(_advance),
      roomTotal: state.roomTotal,
      discount: state.discount,
      adultCount: _adultN,
      childCount: _childN,
      extras: Map.of(state.extras),
      ota: _isOta ? _ota.toJson() : null,
    );
  }

  /// Parks what's on screen and closes — offered only on a new booking, the
  /// same restriction the web form's own "Save draft" carries: a booking
  /// already on file has somewhere to keep its corrections already, the
  /// booking itself.
  ///
  /// Re-saving a draft that was opened from the tape chart's own yellow tile
  /// updates that same row rather than parking a second copy of it.
  bool _savingDraft = false;

  bool get _hasContent =>
      _name.text.trim().isNotEmpty ||
      _phone.text.trim().isNotEmpty ||
      _address.text.trim().isNotEmpty ||
      ref.read(bookingViewModelProvider).room != null ||
      _guests.isNotEmpty ||
      _adultN > 1 ||
      _childN > 0 ||
      _vehicles.any((v) => !v.isEmpty) ||
      _advance.any((l) => l.value > 0) ||
      _ota.platform != null;

  /// Close button / back gesture. Like the web form: closes straight away when
  /// there is nothing to lose (or on an edit), otherwise asks first.
  Future<void> _requestClose() async {
    if (ref.read(bookingViewModelProvider).submitting || _savingDraft) return;
    if (_editing || !_hasContent) {
      Navigator.of(context).pop(false);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Close without booking?'),
        content: const Text(
          'This booking hasn’t been created yet. Save it as a draft to pick '
          'up later, or close and discard what has been entered.',
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.black),
            onPressed: () => Navigator.of(ctx).pop('edit'),
            child: const Text('Continue editing'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppTheme.danger),
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: const Text('Discard & close'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.draft,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: Text(
              ref.read(bookingViewModelProvider).draftId != null
                  ? 'Update draft & close'
                  : 'Save as draft & close',
            ),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'save') {
      await _saveDraft();
    } else if (choice == 'discard') {
      Navigator.of(context).pop(false);
    }
  }

  String? _saveError;
  (int?, DateTime?)? _saveErrorFor;

  Future<void> _saveDraft() async {
    final state = ref.read(bookingViewModelProvider);
    if (state.submitting || _savingDraft) return;
    final form = _draftForm();
    if (!_hasContent) {
      _say('There is nothing to save yet — fill in a detail or two first.');
      return;
    }
    setState(() => _savingDraft = true);
    final ok = await ref
        .read(bookingViewModelProvider.notifier)
        .saveDraft(form);
    if (!mounted) return;
    setState(() => _savingDraft = false);
    if (!ok) {
      _say(
        ref.read(bookingViewModelProvider).error ??
            'Could not save this draft.',
      );
      return;
    }
    Navigator.of(context).pop(true);
  }

  /// Throws the parked draft away and closes — nothing agreed with a guest
  /// is lost, so, like the web drafts panel's own delete, this goes without
  /// a confirmation step.
  Future<void> _deleteDraft() async {
    final draftId = ref.read(bookingViewModelProvider).draftId;
    if (draftId == null) return;
    final ok = await ref
        .read(bookingViewModelProvider.notifier)
        .deleteDraft(draftId);
    if (!mounted) return;
    if (!ok) {
      _say(
        ref.read(bookingViewModelProvider).error ??
            'Could not delete this draft.',
      );
      return;
    }
    Navigator.of(context).pop(true);
  }

  /// The check-in/check-out boxes, the room picker (dropdown or chooser
  /// grid) and today's housekeeping status — room 1's own share of "Stay &
  /// room", factored out so it can be dropped either straight into the
  /// section (a single room, or a multi-room booking on shared dates) or
  /// inside room 1's own bordered box (separate dates).
  List<Widget> _buildDatesAndRoomPicker(BookingState state) => [
    KeyedSubtree(
      key: _datesKey,
      child: _DatesRow(
        state: state,
        widgetBooking: widget.editBooking,
        required: true,
        inTime: _pastCheckInShown(state) ? _pastTimeField(true) : null,
        outTime: _pastRequested(state) ? _pastTimeField(false) : null,
        // Desktop, single room picker: dates and room share one row.
        trailing: _roomInDatesRow(state)
            ? KeyedSubtree(
                key: _roomKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _RequiredLabel('Available rooms'),
                    const SizedBox(height: AppTheme.s4),
                    _RoomPicker(
                      state: state,
                      onRoomsChanged: () => _checkCapacityCrossing(
                        ref.read(bookingViewModelProvider),
                      ),
                    ),
                    if (_statusBesideDropdown(state))
                      CheckInRoomStatus(
                        inline: true,
                        rooms: [
                          CheckInRoomStatusEntry(
                            roomId: state.room!.id,
                            roomNumber: state.room!.roomNumber,
                          ),
                        ],
                      ),
                  ],
                ),
              )
            : null,
      ),
    ),
    if (_datesError != null) ...[
      const SizedBox(height: AppTheme.s4),
      Text(
        _datesError!,
        style: const TextStyle(color: AppTheme.danger, fontSize: 12),
      ),
    ],

    if (state.revising) ...[
      const SizedBox(height: AppTheme.s4),
      const Text(
        'Moving either date re-prices the stay and re-checks the room for '
        'those nights.',
        style: TextStyle(color: AppTheme.muted, fontSize: 12),
      ),
    ],

    if (state.datesChosen && _roomInDatesRow(state)) ...[
      if (_roomError != null) ...[
        const SizedBox(height: AppTheme.s4),
        Text(
          _roomError!,
          style: const TextStyle(color: AppTheme.danger, fontSize: 12),
        ),
      ],
    ] else if (state.datesChosen) ...[
      const SizedBox(height: AppTheme.s4),
      Row(
        children: [
          _RequiredLabel(
            state.multiRoomMode && !state.multiRoomDifferentDates
                ? 'Choose rooms'
                : 'Available rooms',
          ),
          if (state.multiRoomMode && !state.multiRoomDifferentDates) ...[
            const Spacer(),
            Text(
              MultiRoomLogic.pickedRoomIds(state).isEmpty
                  ? 'none selected yet'
                  : '${MultiRoomLogic.pickedRoomIds(state).length} selected',
              style: const TextStyle(
                color: AppTheme.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: AppTheme.s4),
      KeyedSubtree(
        key: _roomKey,
        child: (state.multiRoomMode && !state.multiRoomDifferentDates)
            ? _RoomChooser(
                state: state,
                onRoomsChanged: () =>
                    _checkCapacityCrossing(ref.read(bookingViewModelProvider)),
              )
            : _RoomPicker(
                state: state,
                onRoomsChanged: () =>
                    _checkCapacityCrossing(ref.read(bookingViewModelProvider)),
              ),
      ),
      if (_roomError != null) ...[
        const SizedBox(height: AppTheme.s4),
        Text(
          _roomError!,
          style: const TextStyle(color: AppTheme.danger, fontSize: 12),
        ),
      ],
    ],
  ];

  /// The picked room's own facts — its price/category/bed/bathroom chips,
  /// its bed picker if it's a dormitory, and its switchable extras. Assumes
  /// [BookingState.room] is already set.
  List<Widget> _buildRoomFacts(BookingState state) => [
    const SizedBox(height: AppTheme.s4),
    // Commented out for now, not deleted — uncomment to bring the
    // price/category/bed/bathroom chip row back under a picked room.
    // _RoomChips(room: state.room!),

    // Only for a stay starting today, and only this room's own status — a
    // room reserved for next week has nothing housekeeping can say about it
    // yet, and a second room's status belongs under that room, not here.
    if (_isCheckInToday(state) && !_statusBesideDropdown(state))
      CheckInRoomStatus(
        rooms: [
          CheckInRoomStatusEntry(
            roomId: state.room!.id,
            roomNumber: state.room!.roomNumber,
          ),
        ],
      ),

    if (state.room!.isDormitory) ...[
      const SizedBox(height: AppTheme.s4),
      KeyedSubtree(
        key: _bedKey,
        child: _BedPicker(state: state),
      ),
      if (_bedError != null) ...[
        const SizedBox(height: AppTheme.s4),
        Text(
          _bedError!,
          style: const TextStyle(color: AppTheme.danger, fontSize: 12),
        ),
      ],
    ],

    // A new platform booking is priced by the platform; extras come later.
    if ((_editing || !_isOta) &&
        !state.room!.isDormitory &&
        state.room!.switchableCharges.isNotEmpty) ...[
      const SizedBox(height: AppTheme.s4),
      const Text(
        'EXTRAS',
        style: TextStyle(
          color: AppTheme.muted,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
      const SizedBox(height: AppTheme.s4),
      _ExtrasCard(state: state),
    ],
  ];

  void _say(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppTheme.heading),
    );
  }

  Future<void> _showBookingSaved(
    Booking booking, {
    required num advance,
    required String? advanceMethod,
  }) async {
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _BookingSavedDialog(
        booking: booking,
        advance: advance,
        advanceMethod: advanceMethod,
        onSendWhatsApp: () =>
            ref.read(bookingUsecaseProvider).sendWhatsApp(booking.id),
        onPrintReceipt: () => Navigator.of(dialogContext).pop('print'),
        onDone: () => Navigator.of(dialogContext).pop('done'),
      ),
    );
    if (!mounted) return;
    if (action == 'print') {
      // Replaces this screen rather than stacking the receipt on top of it —
      // the booking is already saved and done with, so closing the receipt
      // should land back on the list, not on the form that made it.
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => AdvanceReceiptScreen(booking: booking),
        ),
        result: true,
      );
    } else {
      Navigator.of(context).pop(true);
    }
  }

  /// The additional adults — everyone in [_guests] who is not a child. The
  /// primary guest (name/mobile/ID at the top of the form) is index 0 of the
  /// web page's own "adults" array and is not part of this list at all; it
  /// has its own fields already.
  List<int> get _adultIndexes => [
    for (var i = 0; i < _guests.length; i++)
      if (!_guests[i].isChild) i,
  ];

  List<int> get _childIndexes => [
    for (var i = 0; i < _guests.length; i++)
      if (_guests[i].isChild) i,
  ];

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(bookingViewModelProvider);
    final adults = _adultIndexes;
    final children = _childIndexes;
    final vehiclesNumber = state.revising || _otaPrepaid ? 3 : 4;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestClose();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _editing
                    ? 'Edit booking · ${widget.editBooking!.roomNumber ?? ''}'
                    : widget.otaEntry
                    ? 'New OTA booking'
                    : 'New booking',
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: const TextStyle(
                  color: AppTheme.heading,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
              Text(
                _editing
                    ? 'Update guest, stay and payment'
                    : 'Guest, stay and payment details',
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: const TextStyle(color: AppTheme.muted, fontSize: 12),
              ),
            ],
          ),
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              // A wide window gets the live price in a column of its own, so the
              // desk sees the quote change as they fill the form instead of
              // scrolling back to it.
              final split = constraints.maxWidth >= 1100;
              _syncPastWindow(state);
              final desktop = AppTheme.isDesktop(context);
              final autoTotal = state.quote?.totalPrice;
              if (_advanceAuto &&
                  !_isOta &&
                  !_advanceTyped &&
                  !_editing &&
                  !_pastMode(state) &&
                  _advance.length == 1 &&
                  autoTotal != null &&
                  autoTotal > 0) {
                _advance[0].amount = '$autoTotal';
              }
              // The two sections that share a row on a wide window.
              final paymentWidgets = <Widget>[
                Builder(
                  builder: (context) {
                    final advanceTotal = sumPayments(
                      _advance.where((l) => l.value > 0).toList(),
                    );
                    return _SectionLabel(
                      _paidInFull ? 'Payment' : 'Advance payment',
                      number: 3,
                      trailing: _paidInFull
                          ? 'Paid in full · ${formatPrice(advanceTotal)}'
                          : (advanceTotal > 0
                                ? formatPrice(advanceTotal)
                                : null),
                      trailingFull: _paidInFull,
                    );
                  },
                ),
                KeyedSubtree(
                  key: _advanceKey,
                  child: _AdvanceCard(
                    lines: _advance,
                    errorText: _advanceError,
                    // An edit sets the advance as one figure, same as the
                    // web form, so it can't be split here.
                    canAdd: !_editing,
                    onAdd: () => setState(() => _advance.add(PaymentDraft())),
                    onRemove: (i) => setState(() => _advance.removeAt(i)),
                    onAmountEdited: () => _advanceTyped = true,
                    onChanged: () => setState(() {}),
                  ),
                ),
              ];
              final vehicleWidgets = <Widget>[
                _SectionLabel(
                  'Vehicles',
                  number: vehiclesNumber,
                  trailing: _vehicles.isEmpty ? null : '${_vehicles.length}',
                ),
                _VehicleList(
                  vehicles: _vehicles,
                  onAdd: () => setState(() => _vehicles.add(VehicleDraft())),
                  onRemove: (i) => setState(() => _vehicles.removeAt(i)),
                  onChanged: () => setState(() {}),
                ),
              ];
              Widget addGuestBtn(BookingState s, bool child) => _AddButton(
                label: child
                    ? 'Add child details (optional)'
                    : 'Add adult details (optional)',
                onPressed: () {
                  setState(() => _guests.add(GuestDraft(isChild: child)));
                  _checkCapacityCrossing(s);
                },
              );
              Widget addAdultBtn(BookingState s) => addGuestBtn(s, false);
              Widget addChildBtn(BookingState s) => addGuestBtn(s, true);
              // Close / Save draft / primary, stacked. Wide: under the price
              // summary. Narrow: under the form.
              Widget actions() {
                final busy = state.submitting;
                final close = NeuButton(
                  expand: true,
                  minHeight: 46,
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8),
                  onPressed: busy ? null : _requestClose,
                  child: const Text('Close'),
                );
                // Held shut while the request is in flight, and until there is
                // a room to save against. The server holds a lock that stops two
                // devices booking one room; nothing stops one device asking twice.
                final primary = _PrimaryCta(
                  onPressed: (busy || _savingDraft || state.room == null)
                      ? null
                      : _submit,
                  loading: busy,
                  icon: _editing
                      ? Icons.save_rounded
                      : _pastMode(state)
                      ? Icons.history_rounded
                      : state.isWalkIn
                      ? Icons.how_to_reg_rounded
                      : Icons.event_available_rounded,
                  label: _editing
                      ? (state.revising ? 'Update invoice' : 'Save changes')
                      : _pastMode(state)
                      ? 'Save past booking'
                      : state.isWalkIn
                      ? 'Add and check in'
                      : 'Create reservation',
                );
                final error =
                    _saveErrorFor == (state.room?.id, state.checkIn)
                    ? _saveError
                    : null;
                final banner = error == null
                    ? null
                    : Semantics(
                        liveRegion: true,
                        child: Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: AppTheme.s8),
                          padding: const EdgeInsets.all(AppTheme.s12),
                          decoration: BoxDecoration(
                            color: AppTheme.danger.withValues(alpha: 0.08),
                            border: Border.all(color: AppTheme.danger),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            error,
                            style: const TextStyle(
                              color: AppTheme.danger,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ?banner,
                    close,
                    const SizedBox(height: AppTheme.s4),
                    primary,
                  ],
                );
              }

              final list = RoomyForm(
                child: ListView(
                  controller: _scrollController,
                  padding: EdgeInsets.fromLTRB(
                    desktop ? AppTheme.s24 : AppTheme.s8,
                    desktop ? AppTheme.s16 : AppTheme.s4,
                    desktop ? AppTheme.s8 : AppTheme.s8,
                    AppTheme.s24,
                  ),
                  children: [
                    // Not a choice the desk makes on an edit — the stay it is
                    // correcting already exists, and asking again would be asking
                    // about the past.
                    if (!_editing) ...[
                      _BookingTypeHeader(state: state),
                      SizedBox(height: desktop ? AppTheme.s12 : AppTheme.s4),
                    ],

                    // Where the stay was sold. Fixed once saved as direct.
                    if (!_editing || widget.editBooking!.isOta) ...[
                      KeyedSubtree(
                        key: _otaKey,
                        child: OtaBookingCard(
                          key: ValueKey(_otaSeed),
                          ota: _ota,
                          editing: _editing,
                          platformRequired: _editing || widget.otaEntry,
                          error: _otaError,
                          onChanged: _onOtaChanged,
                        ),
                      ),
                      const SizedBox(height: AppTheme.s4),
                    ],

                    if (!_editing &&
                        (widget.prefillExtrasNote ?? '').isNotEmpty) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppTheme.s12,
                          vertical: AppTheme.s8,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.accent.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(AppTheme.rSmall),
                          border: Border.all(
                            color: AppTheme.accent.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Text(
                          'Guest also asked about: ${widget.prefillExtrasNote} — tick '
                          'these below once a room is picked, if it offers them.',
                          style: const TextStyle(
                            color: AppTheme.text,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppTheme.s4),
                    ],

                    // Says which draft this is and offers the way out of it — a
                    // parked booking that can't be thrown away accumulates, the
                    // same banner the web form shows while working one.
                    if (state.draftId != null) ...[
                      _DraftBanner(
                        submitting: state.submitting,
                        onDelete: _deleteDraft,
                      ),
                      const SizedBox(height: AppTheme.s4),
                    ],

                    // One card per numbered step; a [_SectionDivider] in the list
                    // is where one card ends and the next begins.
                    ..._sectionCards(
                      desktop,
                      [
                          const _SectionLabel('Stay & room', number: 1),

                          // On a multi-room booking, room 1 reads as one of a set
                          // rather than as the form itself — the same bordered box
                          // every extra room gets, mirroring the web form's own
                          // `.booking-form__extra-room` wrapping. With separate
                          // dates the whole block (dates, room picker, facts) sits
                          // inside it under a "Room 1" head; with shared dates the
                          // room was already ticked in the chooser above, so only
                          // the picked room's facts get boxed, under its own number.
                          if (state.multiRoomMode &&
                              state.multiRoomDifferentDates) ...[
                            NeuCard(
                              shadow: AppTheme.subtle,
                              color: AppTheme.bg,
                              borderColor: AppTheme.border2,
                              padding: const EdgeInsets.all(AppTheme.s12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _RoomCardHead(
                                    title: state.room != null
                                        ? 'Room ${state.room!.roomNumber}'
                                        : 'Room 1',
                                    subtitle: state.room?.categoryName,
                                    count: '1 of ${1 + state.extraRooms.length}',
                                  ),
                                  ..._buildDatesAndRoomPicker(state),
                                  if (state.room != null)
                                    ..._buildRoomFacts(state),
                                ],
                              ),
                            ),
                          ] else ...[
                            ..._buildDatesAndRoomPicker(state),
                            if (state.room != null) ...[
                              if (state.multiRoomMode) ...[
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: AppTheme.s8,
                                  ),
                                  child: NeuCard(
                                    shadow: AppTheme.subtle,
                                    color: AppTheme.bg,
                                    borderColor: AppTheme.border2,
                                    padding: const EdgeInsets.all(AppTheme.s12),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Room ${state.room!.roomNumber}',
                                          style: const TextStyle(
                                            color: AppTheme.heading,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14,
                                          ),
                                        ),
                                        ..._buildRoomFacts(state),
                                      ],
                                    ),
                                  ),
                                ),
                              ] else ...[
                                ..._buildRoomFacts(state),
                              ],
                            ],
                          ],

                          // The whole form shows with or without a room picked.
                          ...[
                            if (state.multiRoomMode) ...[
                              const SizedBox(height: AppTheme.s8),
                              KeyedSubtree(
                                key: _extraRoomsKey,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (
                                      var i = 0;
                                      i < state.extraRooms.length;
                                      i++
                                    )
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: AppTheme.s12,
                                        ),
                                        child: _ExtraRoomCard(
                                          index: i,
                                          draft: state.extraRooms[i],
                                          hideExtras: !_editing && _isOta,
                                          showDatePickers:
                                              state.multiRoomDifferentDates,
                                          onRoomsChanged: () =>
                                              _checkCapacityCrossing(
                                                ref.read(
                                                  bookingViewModelProvider,
                                                ),
                                              ),
                                        ),
                                      ),
                                    if (!state.revising)
                                      _AddButton(
                                        label: 'Add another room',
                                        onPressed: () => ref
                                            .read(
                                              bookingViewModelProvider.notifier,
                                            )
                                            .addExtraRoom(),
                                      ),
                                  ],
                                ),
                              ),
                              if (_extraRoomsError != null) ...[
                                const SizedBox(height: AppTheme.s4),
                                Text(
                                  _extraRoomsError!,
                                  style: const TextStyle(
                                    color: AppTheme.danger,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],

                            if (_editing &&
                                state.revising &&
                                state.editWindow != null) ...[
                              const SizedBox(height: AppTheme.s12),
                              InvoiceRevisionPanel(window: state.editWindow!),
                            ],
                            if (_pastRequested(state)) ...[
                              const SizedBox(height: AppTheme.s12),
                              KeyedSubtree(
                                key: _pastKey,
                                child: PastBookingPanel(
                                  window: _pastWindow,
                                  loading: _pastLoading,
                                  closed: _pastClosed(state),
                                  showSide: _isGst,
                                  billingSide: _pastSide,
                                  onSide: (v) => setState(() {
                                    _pastSide = v;
                                    _pastWindow = null;
                                  }),
                                  finalLines: _pastFinal,
                                  onAddLine: () => setState(
                                    () => _pastFinal.add(PaymentDraft()),
                                  ),
                                  onRemoveLine: (i) =>
                                      setState(() => _pastFinal.removeAt(i)),
                                  onChanged: () => setState(() {}),
                                  due: _pastDue(state),
                                  error: _pastError,
                                ),
                              ),
                            ],

                            // On a wide window the quote sits in its own column beside
                            // the form instead (see the split below).
                            if (!split && state.room != null) ...[
                              const SizedBox(height: AppTheme.s4),
                              KeyedSubtree(
                                key: _priceKey,
                                child: _isOta
                                    ? OtaSummary(ota: _ota, advance: _otaPrepaid ? 0 : sumPayments(_advance))
                                    : _QuoteCard(
                                        state: state,
                                        advance: sumPayments(_advance.where((l) => l.value > 0).toList()),
                                        submitAttempted: _submitAttempted,
                                      ),
                              ),
                            ],
                            if (_roomPriceError != null) ...[
                              const SizedBox(height: AppTheme.s4),
                              Text(
                                _roomPriceError!,
                                style: const TextStyle(
                                  color: AppTheme.danger,
                                  fontSize: 12,
                                ),
                              ),
                            ],

                            const _SectionDivider(),
                            _SectionLabel(
                              'Guest details',
                              number: 2,
                              trailing:
                                  '$_numGuests guest${_numGuests == 1 ? '' : 's'}',
                            ),
                            if (!_editing && (_lodge?.aiIdScan ?? false)) ...[
                              const SizedBox(height: AppTheme.s4),
                              Wrap(
                                alignment: WrapAlignment.end,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 12,
                                runSpacing: 8,
                                children: [
                                  _AiBalanceChip(
                                    balance: _lodge?.aiScanRemaining ?? 0,
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: _scanning ? null : _scanIds,
                                    icon: _scanning
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.auto_awesome,
                                            size: 18,
                                          ),
                                    label: Text(
                                      _scanning
                                          ? 'Reading IDs…'
                                          : 'Scan ID with AI',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            if (_overOccupancy(state)) ...[
                              const SizedBox(height: AppTheme.s4),
                              _CapacityBanner(
                                key: _capacityBannerKey,
                                rooms: MultiRoomLogic.capacityRooms(state),
                                totalCapacity: MultiRoomLogic.totalCapacity(
                                  state,
                                )!,
                                numGuests: _numGuests,
                              ),
                            ],
                            const SizedBox(height: AppTheme.s4),

                            _PartyCounts(
                              total: _numGuests,
                              adults: _adultN,
                              children: _childN,
                              minAdults: _namedAdults,
                              minChildren: _namedChildren,
                              onAdults: (v) {
                                setState(() => _adultCount = v);
                                _checkCapacityCrossing(state);
                              },
                              onChildren: (v) {
                                setState(() => _childCount = v);
                                _checkCapacityCrossing(state);
                              },
                            ),
                            const SizedBox(height: AppTheme.s4),
                            _SectionLabel(
                              'Adults',
                              trailing: '${1 + adults.length}',
                            ),
                            const SizedBox(height: AppTheme.s4),
                            // Name, mobile and (unless an OTA stay) address lead the ID trio.
                            Builder(builder: (context) {
                            final primaryLeading =
                                (widget.editBooking?.isOta ?? false) ? 2 : 3;
                            return NeuCard(
                              shadow: AppTheme.subtle,
                              padding: const EdgeInsets.all(AppTheme.s8),
                              child: Column(
                                children: [
                                  _PartyRow(
                                    leading: primaryLeading,
                                    tag: const _PartyTag('Primary', filled: true),
                                    child: LayoutBuilder(
                                    builder: (context, box) {
                                      final fields = KeyedSubtree(
                                        key: _idProofKey,
                                        child: _IdProofFields(
                                          leading: [
                                            KeyedSubtree(
                                              key: _nameKey,
                                              child: _editing
                                                  ? NeuField(
                                                      controller: _name,
                                                      label:
                                                          'Name',
                                                      required: true,
                                                      errorText: _nameError,
                                                      onChanged: (_) =>
                                                          setState(() {}),
                                                      forceCapitalizeWords:
                                                          true,
                                                      dense: true,
                                                    )
                                                  : CompositedTransformTarget(
                                                      link: _nameLink,
                                                      child: OverlayPortal(
                                                        controller: _namePortal,
                                                        overlayChildBuilder: (context) {
                                                          final box =
                                                              _nameFieldKey
                                                                      .currentContext
                                                                      ?.findRenderObject()
                                                                  as RenderBox?;
                                                          final width =
                                                              box?.size.width ??
                                                              280;
                                                          return Stack(
                                                            children: [
                                                              Positioned.fill(
                                                                child: GestureDetector(
                                                                  behavior:
                                                                      HitTestBehavior
                                                                          .translucent,
                                                                  onTap:
                                                                      _namePortal
                                                                          .hide,
                                                                ),
                                                              ),
                                                              CompositedTransformFollower(
                                                                link: _nameLink,
                                                                showWhenUnlinked:
                                                                    false,
                                                                targetAnchor:
                                                                    Alignment
                                                                        .bottomLeft,
                                                                followerAnchor:
                                                                    Alignment
                                                                        .topLeft,
                                                                offset:
                                                                    const Offset(
                                                                      0,
                                                                      AppTheme
                                                                          .s4,
                                                                    ),
                                                                child: Align(
                                                                  alignment:
                                                                      Alignment
                                                                          .topLeft,
                                                                  child: Material(
                                                                    color: Colors
                                                                        .transparent,
                                                                    child: SizedBox(
                                                                      width:
                                                                          width,
                                                                      child: _GuestSuggestions(
                                                                        matches:
                                                                            _nameMatches,
                                                                        onPick:
                                                                            _pickGuest,
                                                                      ),
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          );
                                                        },
                                                        child: KeyedSubtree(
                                                          key: _nameFieldKey,
                                                          child: NeuField(
                                                            controller: _name,
                                                            label:
                                                                'Name',
                                                            required: true,
                                                            errorText:
                                                                _nameError,
                                                            onChanged:
                                                                _onNameTyped,
                                                            forceCapitalizeWords:
                                                                true,
                                                            dense: true,
                                                            onTap: () {
                                                              if (_nameMatches
                                                                  .isNotEmpty) {
                                                                _namePortal
                                                                    .show();
                                                              }
                                                            },
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                            ),
                                            _phoneSuggestField(),
                                            if (!(widget.editBooking?.isOta ??
                                                false))
                                              NeuField(
                                                controller: _address,
                                                label: 'Address (optional)',
                                                keyboardType:
                                                    TextInputType.streetAddress,
                                                textCapitalization:
                                                    TextCapitalization.words,
                                                maxLength: 500,
                                                dense: true,
                                              ),
                                          ],
                                          type: _idProofType,
                                          number: _idProofNumber,
                                          // Required on a walk-in, deferred on a
                                          // reservation — and never forced open on an
                                          // edit, where a stay that has one on file has
                                          // nothing to require.
                                          required: !_editing && state.isWalkIn,
                                          errorText: _idProofTypeError,
                                          numberErrorText: _idProofNumberError,
                                          onType: (t) =>
                                              setState(() => _idProofType = t),
                                          file: _idProofFile,
                                          onFile: (f) =>
                                              setState(() => _idProofFile = f),
                                          // The stored scan: the stay being edited, or
                                          // the last stay of the guest just picked.
                                          onViewStored:
                                              _storedIdBookingId == null
                                              ? null
                                              : () => openBookingIdProof(
                                                  context,
                                                  ref,
                                                  _storedIdBookingId!,
                                                  title:
                                                      _name.text.trim().isEmpty
                                                      ? 'ID proof'
                                                      : 'ID proof · ${_name.text.trim()}',
                                                ),
                                        ),
                                      );
                                      // With more adults below, the primary row can
                                      // be removed too: the next adult takes over.
                                      if (_editing ||
                                          adults.isEmpty ||
                                          box.maxWidth < _guestRowWide(primaryLeading)) {
                                        return fields;
                                      }
                                      return Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(child: fields),
                                          const SizedBox(width: AppTheme.s8),
                                          _GuestDeleteButton(
                                            onPressed: () => _removePrimary(
                                              state,
                                              adults.first,
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                  ),
                                  // Across the whole guest card, not squeezed beside the Mobile field.
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: AppTheme.s8,
                                    ),
                                    child: PendingCreditNotice(
                                      phone: _phone.text,
                                    ),
                                  ),
                                  if (_pickedGuest != null)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        top: AppTheme.s8,
                                      ),
                                      child: SizedBox(
                                        width: double.infinity,
                                        child: Wrap(
                                          alignment: WrapAlignment.start,
                                          spacing: AppTheme.s8,
                                          runSpacing: AppTheme.s4,
                                          children: [
                                            _GuestStatPill(
                                              label: 'Total stays',
                                              value:
                                                  '${_pickedGuest!.stayCount}',
                                            ),
                                            _GuestStatPill(
                                              label: 'Total revenue',
                                              value: formatPrice(
                                                _pickedGuest!.totalBusiness,
                                              ),
                                              filled: true,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                            }),
                            for (final i in adults)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: AppTheme.s4,
                                ),
                                child: _GuestCard(
                                  key: ObjectKey(_guests[i]),
                                  guest: _guests[i],
                                  bookingId: widget.editBooking?.id,
                                  index: i,
                                  // A new booking only, as on the web: an
                                  // edit's primary guest is already fixed.
                                  onMakePrimary: _editing ? null : () => _makePrimary(i),
                                  addressColumn:
                                      !(widget.editBooking?.isOta ?? false),
                                  onRemove: () {
                                    setState(() => _guests.removeAt(i));
                                    _checkCapacityCrossing(state);
                                  },
                                  onChanged: () => setState(() {}),
                                ),
                              ),
                            const SizedBox(height: AppTheme.s4),
                            // Desktop, no children yet: both add buttons share a row
                            // and the empty "Children" heading is skipped.
                            if (desktop && children.isEmpty) ...[
                              Row(
                                children: [
                                  Expanded(child: addAdultBtn(state)),
                                  const SizedBox(width: AppTheme.s8),
                                  Expanded(child: addChildBtn(state)),
                                ],
                              ),
                            ] else ...[
                              addAdultBtn(state),

                              const SizedBox(height: AppTheme.s4),
                              _SectionLabel(
                                'Children',
                                trailing: children.isEmpty
                                    ? null
                                    : '${children.length}',
                              ),
                              const SizedBox(height: AppTheme.s4),
                              for (final i in children)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: AppTheme.s4,
                                  ),
                                  child: _GuestCard(
                                    guest: _guests[i],
                                    bookingId: widget.editBooking?.id,
                                    index: i,
                                    optionalName: true,
                                    onRemove: () {
                                      setState(() => _guests.removeAt(i));
                                      _checkCapacityCrossing(state);
                                    },
                                    onChanged: () => setState(() {}),
                                  ),
                                ),
                              addChildBtn(state),
                            ],

                            if (!_editing && state.isWalkIn) ...[
                              const SizedBox(height: AppTheme.s4),
                              const Text(
                                'A walk-in is checked in as it saves, so the primary '
                                'guest needs an ID — an ID number or a photo of the '
                                'document is enough.',
                                style: TextStyle(
                                  color: AppTheme.muted,
                                  fontSize: 11,
                                ),
                              ),
                            ],

                            // Wide: payment and vehicles sit side by side, one row of the
                            // form instead of two stacked sections. Narrow: one under
                            // the other, as on a phone.
                            if (split && !state.revising && !_otaPrepaid) ...[
                              const _SectionDivider(),
                              _OwnCards(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: _sectionCard(desktop, paymentWidgets)),
                                    const SizedBox(width: AppTheme.s12),
                                    Expanded(child: _sectionCard(desktop, vehicleWidgets)),
                                  ],
                                ),
                              ),
                              // Full width, under both.
                              if (!_editing) ...[
                                const _SectionDivider(),
                                ..._formCWidgets(),
                              ],
                            ] else ...[
                              if (!state.revising && !_otaPrepaid) ...[
                                const _SectionDivider(),
                                ...paymentWidgets,
                              ],
                              if (!_editing) ...[
                                const _SectionDivider(),
                                ..._formCWidgets(),
                              ],
                              const _SectionDivider(),
                              ...vehicleWidgets,
                            ],
                          ],
                      ],
                    ),

                    if (!split) ...[
                      const SizedBox(height: AppTheme.s8),
                      actions(),
                    ],
                  ],
                ),
              );
              final centered = Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: AppTheme.formMaxWidth(context),
                  ),
                  child: list,
                ),
              );
              if (!split) return centered;

              // Wide: the form on the left (kept to a readable width, so fields
              // don't stretch across the window), and a price summary on the
              // right that stays put while the form scrolls.
              final summary = state.room != null
                  ? KeyedSubtree(
                      key: _priceKey,
                      child: _isOta
                          ? OtaSummary(ota: _ota, advance: _otaPrepaid ? 0 : sumPayments(_advance))
                          : _QuoteCard(
                              state: state,
                              advance: sumPayments(_advance.where((l) => l.value > 0).toList()),
                              submitAttempted: _submitAttempted,
                            ),
                    )
                  : const _SummaryPlaceholder();
              final wide = Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: list),
                  SizedBox(
                    width: 392,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(
                        AppTheme.s8,
                        AppTheme.s16,
                        AppTheme.s24,
                        AppTheme.s24,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const _SummaryHeading(),
                          summary,
                          const SizedBox(height: AppTheme.s12),
                          actions(),
                        ],
                      ),
                    ),
                  ),
                ],
              );
              return wide;
            },
          ),
        ),
      ),
    );
  }
}

// ── Section framing ─────────────────────────────────────────────────────────
//
// The form used to be a stack of separate cards, each with its own numbered
// heading. It is one card now, so a section only needs a small label — the
// divider between sections is what used to be the gap between cards.

/// Says which draft this is and offers the way out of it — a parked booking
/// that can't be thrown away accumulates. Shown only while [BookingState.
/// draftId] is set, the same as the web form's own "You are working on a
/// saved draft." banner.
class _DraftBanner extends StatelessWidget {
  final bool submitting;
  final VoidCallback onDelete;

  const _DraftBanner({required this.submitting, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.s12,
        vertical: AppTheme.s8,
      ),
      decoration: BoxDecoration(
        color: AppTheme.draft.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.draft.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'You are working on a saved draft.',
              style: TextStyle(color: AppTheme.heading, fontSize: 12),
            ),
          ),
          TextButton(
            onPressed: submitting ? null : onDelete,
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.danger,
              padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Delete draft', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

/// One icon per top-level step, purely decorative — a glance at the badge
/// says what kind of section this is before the eye reaches the label text.
const _kSectionIcons = <int, IconData>{
  1: Icons.calendar_month_rounded,
  2: Icons.groups_rounded,
  3: Icons.payments_rounded,
  5: Icons.public_rounded,
};

/// Each step's badge colour — Stay blue, Guests teal, Payment green,
/// Vehicles orange, Foreign guest gold — so the sections tell apart at a glance.
const _kSectionColors = <int, Color>{
  1: AppTheme.accent,
  2: AppTheme.edit,
  3: AppTheme.vacant,
  4: AppTheme.checkout,
  5: AppTheme.gold,
};

class _SectionLabel extends StatelessWidget {
  final String title;
  final String? trailing;

  /// The circled step number — 1 Stay & room, 2 Guest details, 3 Advance
  /// payment, 4 Vehicles — the same numbering the web form's own section
  /// heads carry. Absent on a subheading inside one of those sections
  /// (Adults, Children), which are not steps of their own.
  final int? number;

  /// Green instead of the usual accent tint — the same swap the web form's
  /// own "Paid in full" badge makes over its ordinary advance-amount pill.
  final bool trailingFull;

  const _SectionLabel(
    this.title, {
    this.trailing,
    this.number,
    this.trailingFull = false,
  });

  @override
  Widget build(BuildContext context) {
    final row = Row(
      children: [
        if (number != null) ...[
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _kSectionColors[number] ?? AppTheme.navbar,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              _kSectionIcons[number] ?? Icons.directions_car_rounded,
              color: Colors.white,
              size: 17,
            ),
          ),
          const SizedBox(width: AppTheme.s12),
        ],
        Expanded(
          child: Text(
            title.toUpperCase(),
            style: TextStyle(
              color: number != null ? AppTheme.heading : AppTheme.text,
              fontSize: RoomyForm.fs(context, number != null ? 14.5 : 12),
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
        ),
        if (trailing != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: (trailingFull ? AppTheme.vacant : AppTheme.accent)
                  .withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              trailing!,
              style: TextStyle(
                color: trailingFull ? AppTheme.vacant : AppTheme.accent,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
    if (number == null) return row;
    return Column(
      children: [
        row,
        const Padding(
          padding: EdgeInsets.symmetric(vertical: AppTheme.s12),
          child: Divider(height: 1, thickness: 1, color: AppTheme.border2),
        ),
      ],
    );
  }
}

/// "Balance: 12,345" beside the AI ID scan button — green while credit is
/// left, red at zero. The unit is Claude tokens, same as the top bar.
class _AiBalanceChip extends StatelessWidget {
  final int balance;
  const _AiBalanceChip({required this.balance});

  @override
  Widget build(BuildContext context) {
    final color = balance > 0 ? const Color(0xFF15803D) : AppTheme.danger;
    final text = balance.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    return Tooltip(
      message: 'Credit left for AI ID scan (Claude tokens)',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          border: Border.all(color: color.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          'Balance Credit: $text',
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

Widget _sectionCard(bool desktop, List<Widget> children) => NeuCard(
  radius: AppTheme.rLarge,
  shadow: AppTheme.elevated,
  borderColor: AppTheme.border2,
  padding: EdgeInsets.all(desktop ? AppTheme.s16 : AppTheme.s12),
  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
);

/// [children] cut at each [_SectionDivider] into evenly spaced cards.
List<Widget> _sectionCards(bool desktop, List<Widget> children) {
  final groups = <List<Widget>>[[]];
  for (final w in children) {
    w is _SectionDivider ? groups.add([]) : groups.last.add(w);
  }
  return [
    for (final (i, group) in groups.indexed) ...[
      if (i > 0) const SizedBox(height: AppTheme.s12),
      group.length == 1 && group.single is _OwnCards
          ? group.single
          : _sectionCard(desktop, group),
    ],
  ];
}

/// A section that already draws its own cards, so it is not wrapped in one.
class _OwnCards extends StatelessWidget {
  final Widget child;
  const _OwnCards({required this.child});

  @override
  Widget build(BuildContext context) => child;
}

/// Marks where [_sectionCards] starts the next card; never drawn itself.
class _SectionDivider extends StatelessWidget {
  const _SectionDivider();

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// The form's main call to action — a gradient-filled, elevated button so the
/// one thing that actually saves the booking reads as heavier than "Close" or
/// "Save draft" beside it, the way a primary action does on the web form.
class _PrimaryCta extends StatefulWidget {
  final VoidCallback? onPressed;
  final bool loading;
  final IconData icon;
  final String label;

  const _PrimaryCta({
    required this.onPressed,
    required this.loading,
    required this.icon,
    required this.label,
  });

  @override
  State<_PrimaryCta> createState() => _PrimaryCtaState();
}

class _PrimaryCtaState extends State<_PrimaryCta> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    return Opacity(
      opacity: enabled ? (_down ? 0.88 : 1) : 0.5,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTapCancel: enabled ? () => setState(() => _down = false) : null,
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [AppTheme.ctaFrom, AppTheme.cta],
            ),
            borderRadius: BorderRadius.circular(AppTheme.rMedium),
            boxShadow: enabled
                ? const [
                    BoxShadow(
                      color: Color(0x40FFC107),
                      offset: Offset(0, 6),
                      blurRadius: 16,
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: widget.loading
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.ctaInk,
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(widget.icon, size: 17, color: AppTheme.ctaInk),
                      const SizedBox(width: AppTheme.s8),
                      Flexible(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          softWrap: false,
                          style: const TextStyle(
                            color: AppTheme.ctaInk,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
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

/// The web form's own "Booking saved" card — what to do next after a fresh
/// booking, right where the desk is already looking, instead of leaving them
/// to find the stay again from the list for the receipt a guest is waiting on.
class _BookingSavedDialog extends StatefulWidget {
  final Booking booking;

  /// What the desk actually typed into the advance rows, not what the
  /// server's own round trip echoed back.
  ///
  /// A walk-in is created and then immediately checked in with an empty
  /// second request (see [BookingViewModel.submit]), and it is that second
  /// response this dialog would otherwise read from — which, for reasons
  /// that don't matter here, doesn't reliably carry the advance back for
  /// every payment method the same way. The desk just told this screen what
  /// it took and how, so there is nothing to gain from asking the server to
  /// confirm it back before deciding whether to offer the receipt: the
  /// website's own confirmation card skips that round trip the same way.
  final num advance;
  final String? advanceMethod;

  /// Asks the server to WhatsApp the guest their confirmation. Saving never
  /// does that by itself — it only happens when this is pressed. Resolves to
  /// the server's `{status, error?}`.
  final Future<Map<String, dynamic>> Function() onSendWhatsApp;
  final VoidCallback onPrintReceipt;
  final VoidCallback onDone;

  const _BookingSavedDialog({
    required this.booking,
    required this.advance,
    required this.advanceMethod,
    required this.onSendWhatsApp,
    required this.onPrintReceipt,
    required this.onDone,
  });

  @override
  State<_BookingSavedDialog> createState() => _BookingSavedDialogState();
}

class _BookingSavedDialogState extends State<_BookingSavedDialog> {
  bool _sending = false;

  /// Null until the desk has pressed the button; then what came of it.
  String? _whatsAppNote;
  bool _whatsAppSent = false;

  Future<void> _sendWhatsApp() async {
    setState(() {
      _sending = true;
      _whatsAppNote = null;
    });
    String note;
    var sent = false;
    try {
      final result = await widget.onSendWhatsApp();
      switch (result['status']) {
        case 'sent':
          sent = true;
          note = 'WhatsApp message sent to the guest.';
        case 'failed':
          note =
              'Could not send on WhatsApp: ${result['error'] ?? 'unknown error'}.';
        default:
          note =
              'WhatsApp is not set up or the guest has no number — nothing was sent.';
      }
    } catch (_) {
      note = 'Could not send the WhatsApp message. Try again.';
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _whatsAppSent = sent;
      _whatsAppNote = note;
    });
  }

  @override
  Widget build(BuildContext context) {
    final booking = widget.booking;
    final advance = widget.advance;
    final advanceMethod = widget.advanceMethod;
    final paidInFull =
        booking.totalPrice != null &&
        (booking.totalPrice! - advance).abs() < 0.01;

    return Dialog(
      backgroundColor: AppTheme.bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.rLarge),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [AppTheme.accent, Color(0xFF10499A)],
                ),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x401457AD),
                    offset: Offset(0, 6),
                    blurRadius: 16,
                  ),
                ],
              ),
              child: const Icon(
                Icons.check_rounded,
                color: Colors.white,
                size: 30,
              ),
            ),
            const SizedBox(height: AppTheme.s8),
            Text(
              'Booking saved',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: AppTheme.s4),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: booking.guestName ?? 'Guest',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppTheme.heading,
                    ),
                  ),
                  TextSpan(
                    text: booking.roomNumber != null
                        ? ' is booked into room ${booking.roomNumber}.'
                        : ' is booked.',
                  ),
                ],
                style: const TextStyle(color: AppTheme.text, fontSize: 14),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppTheme.s4),
            Text(
              advance > 0
                  ? '${paidInFull ? 'Full payment of' : 'Advance of'} '
                        '${formatPrice(advance)}'
                        '${advanceMethod != null ? ' by ${advanceMethod.toLowerCase()}' : ''} '
                        'taken — its receipt has been issued automatically.'
                  : 'No advance was taken, so there is nothing to receipt yet.',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppTheme.s12),
            if (advance > 0) ...[
              NeuButton(
                primary: true,
                expand: true,
                onPressed: widget.onPrintReceipt,
                child: const Text('Advance receipt'),
              ),
              const SizedBox(height: AppTheme.s4),
            ],
            NeuButton(
              expand: true,
              outlineColor: const Color(0xFF25D366),
              onPressed: (_sending || _whatsAppSent) ? null : _sendWhatsApp,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_sending)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xFF25D366),
                      ),
                    )
                  else
                    Icon(
                      _whatsAppSent ? Icons.check_rounded : Icons.send_rounded,
                      size: 16,
                      color: const Color(0xFF25D366),
                    ),
                  const SizedBox(width: AppTheme.s8),
                  Text(
                    _whatsAppSent ? 'WhatsApp sent' : 'Send WhatsApp message',
                  ),
                ],
              ),
            ),
            if (_whatsAppNote != null) ...[
              const SizedBox(height: AppTheme.s4),
              Text(
                _whatsAppNote!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: _whatsAppSent ? AppTheme.vacant : AppTheme.danger,
                ),
              ),
            ],
            const SizedBox(height: AppTheme.s4),
            NeuButton(
              expand: true,
              onPressed: widget.onDone,
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Dates ───────────────────────────────────────────────────────────────────

/// The check-out alone, for a stay whose arrival is already on record.
Future<DateTime?> _pickDeparture(BuildContext context, DateTime checkIn, DateTime? current, BuildContext? anchor) {
  final first = checkIn.add(const Duration(days: 1));
  return showAppDatePicker(
    context: context,
    anchor: anchor,
    firstDate: first,
    lastDate: DateUtils.dateOnly(DateTime.now()).add(const Duration(days: 365)),
    initialDate: current ?? first,
    helpText: 'Check-out',
  );
}

/// Check-in and check-out as their own boxes, side by side, sharing one calendar.
class _DatesRow extends ConsumerWidget {
  final BookingState state;
  final bool required;

  /// A third column after the two dates (the room picker on desktop).
  final Widget? trailing;

  /// Past booking only: typed time fields shown beside each date.
  final Widget? inTime;
  final Widget? outTime;

  /// The stay being edited, if any.
  final Booking? widgetBooking;

  const _DatesRow({
    this.widgetBooking,
    required this.state,
    this.required = false,
    this.trailing,
    this.inTime,
    this.outTime,
  });

  Future<void> _pick(
    BuildContext context,
    WidgetRef ref, {
    BuildContext? anchor,
  }) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    // A billed stay can only move inside the days its neighbouring invoices
    // leave it, and can't end in the future.
    final window = state.revising ? state.editWindow : null;
    // A new booking only reaches into the past on a property that records
    // past stays; otherwise today is the floor (yesterday before 06:00).
    final pastOpen = state.editBookingId != null ||
        (ref.read(authViewModelProvider).me?.lodge.canAddPastBookings ?? false);
    final firstDate = pastOpen ? today.subtract(const Duration(days: 365)) : earliestCheckIn();
    var lastDate = today.add(const Duration(days: 365));
    if (window != null) {
      final max = window.maxDate;
      lastDate = (max != null && max.isBefore(today)) ? max : today;
    }

    // A guest already in the room arrived on a day that can't change, so only
    // the departure is asked for.
    final booking = widgetBooking;
    final arrived = !state.revising &&
        booking != null &&
        (booking.rooms.firstOrNull?.status ?? booking.status) != 'BOOKED';
    if (arrived && state.checkIn != null) {
      // The arrival can't change: only the departure is asked for.
      final checkOut = await _pickDeparture(context, state.checkIn!, state.checkOut, anchor);
      if (checkOut == null) return;
      await ref.read(bookingViewModelProvider.notifier).setDates(state.checkIn!, checkOut);
    } else {
      final from = state.checkIn ?? today;
      final picked = await showAppDateRangePicker(
        context: context,
        anchor: anchor,
        stay: true,
        firstDate: firstDate,
        lastDate: lastDate,
        initialDateRange: DateTimeRange(start: from, end: state.checkOut ?? from.add(const Duration(days: 1))),
        helpText: 'Check-in, then check-out',
      );
      if (picked == null) return;

      final vm = ref.read(bookingViewModelProvider.notifier);
      final min = window?.minDate;
      await vm.setDates(picked.start, min != null && picked.end.isBefore(min) ? min : picked.end);
    }
    // Say so when the picked room is taken on the new dates.
    final problem = ref.read(bookingViewModelProvider).error;
    if (context.mounted && problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(problem), backgroundColor: AppTheme.danger),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One box for the stay: both dates, one calendar, two taps.
    final stay = _StayBox(
      label: 'Check-in – Check-out',
      required: required,
      checkIn: state.checkIn,
      checkOut: state.checkOut,
      onTap: (a) => _pick(context, ref, anchor: a),
    );
    const gap = SizedBox(width: AppTheme.s12);
    const vgap = SizedBox(height: AppTheme.s8);

    // The past-booking time boxes sit beside the stay when there is width for
    // them and under it when there is not; the room goes on its own line
    // below a wide-enough row only when it would crowd the rest.
    final times = [
      if (inTime != null) SizedBox(width: 124, child: inTime),
      if (outTime != null) SizedBox(width: 124, child: outTime),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final hasTimes = times.isNotEmpty;
        final roomOnOwnLine = hasTimes && trailing != null && w < 1000;
        final stacked = hasTimes && w < 560;
        final pair = stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  stay,
                  vgap,
                  Row(
                    children: [
                      for (final (i, t) in times.indexed) ...[
                        if (i > 0) gap,
                        Expanded(child: t),
                      ],
                    ],
                  ),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: stay),
                  for (final t in times) ...[gap, t],
                  if (trailing != null && !roomOnOwnLine) ...[
                    gap,
                    Expanded(child: trailing!),
                  ],
                ],
              );
        if (trailing != null && roomOnOwnLine) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [pair, vgap, trailing!],
          );
        }
        return pair;
      },
    );
  }
}

/// A tap-to-pick clock-time box styled like [_DateBox] beside it: same label,
/// box height and icon, so the two line up.
class _TimeBox extends StatelessWidget {
  final String label;
  final TimeOfDay time;
  final VoidCallback onTap;

  const _TimeBox({
    required this.label,
    required this.time,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTheme.fieldLabel(context),
        ),
        const SizedBox(height: AppTheme.s4),
        Semantics(
          button: true,
          label: '$label ${time.format(context)}',
          child: GestureDetector(
            onTap: onTap,
            child: NeuPressed(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s12,
                vertical: AppTheme.s4,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    color: AppTheme.accent,
                    size: RoomyForm.fs(context, 16) + 2,
                  ),
                  const SizedBox(width: AppTheme.s8),
                  Expanded(
                    child: Text(
                      time.format(context),
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: AppTheme.heading,
                        fontSize: RoomyForm.on(context) ? 15.5 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DateBox extends StatelessWidget {
  final String label;
  final DateTime? value;
  final ValueChanged<BuildContext> onTap;
  final bool required;

  const _DateBox({
    required this.label,
    required this.value,
    required this.onTap,
    this.required = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        required
            ? _RequiredLabel(label)
            : Text(label, style: AppTheme.fieldLabel(context)),
        const SizedBox(height: AppTheme.s4),
        // Builder: the field's own context, so the calendar can open under it.
        Builder(
          builder: (field) => GestureDetector(
            onTap: () => onTap(field),
            child: NeuPressed(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s12,
                vertical: AppTheme.s4,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.date_range_rounded,
                    color: AppTheme.accent,
                    size: RoomyForm.fs(context, 16) + 2,
                  ),
                  const SizedBox(width: AppTheme.s8),
                  Expanded(
                    child: Text(
                      value == null ? 'Choose' : formatDate(value),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: value == null
                            ? AppTheme.muted
                            : AppTheme.heading,
                        fontSize: RoomyForm.on(context) ? 15.5 : null,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Check-in and check-out in one box: "Tue, 16 Dec → Wed, 17 Dec · 1 night".
class _StayBox extends StatelessWidget {
  final String label;
  final DateTime? checkIn;
  final DateTime? checkOut;
  final ValueChanged<BuildContext> onTap;
  final bool required;

  const _StayBox({
    required this.label,
    required this.checkIn,
    required this.checkOut,
    required this.onTap,
    this.required = false,
  });

  @override
  Widget build(BuildContext context) {
    final i = checkIn;
    final o = checkOut;
    final nights = (i != null && o != null) ? o.difference(i).inDays : 0;
    final value = i == null
        ? null
        : o == null || nights < 1
        ? '${formatDate(i)} → Check-out'
        : '${formatDate(i)} → ${formatDate(o)} · $nights night${nights == 1 ? '' : 's'}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        required
            ? _RequiredLabel(label)
            : Text(label, style: AppTheme.fieldLabel(context)),
        const SizedBox(height: AppTheme.s4),
        // Builder: the field's own context, so the calendar can open under it.
        Builder(
          builder: (field) => GestureDetector(
            onTap: () => onTap(field),
            child: NeuPressed(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s12,
                vertical: AppTheme.s4,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.date_range_rounded,
                    color: AppTheme.accent,
                    size: RoomyForm.fs(context, 16) + 2,
                  ),
                  const SizedBox(width: AppTheme.s8),
                  Expanded(
                    child: Text(
                      value ?? 'Choose check-in and check-out',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: value == null
                            ? AppTheme.muted
                            : AppTheme.heading,
                        fontSize: RoomyForm.on(context) ? 15.5 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── What kind of stay this is ───────────────────────────────────────────────

/// Says whether this will check in now or wait, and why.
///
/// Not a choice. The dates decide it: a stay starting tonight is somebody at
/// the desk, and one starting later is a reservation. Offering a toggle would
/// let the desk pick "walk-in" for next Tuesday, which the server refuses to
/// check in — the web form spent a validation message on exactly that mistake,
/// and the way not to need the message is not to offer the mistake.
/// The Walk-in / Pre-reservation pill pair, and what whichever one is lit
/// means for this stay — the same pair the web form's own header carries,
/// and the same rule: Walk-in never shows for a check-in date later than
/// today, because a walk-in is checked in the moment it is saved.
class _BookingTypeHeader extends ConsumerWidget {
  final BookingState state;

  const _BookingTypeHeader({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(bookingViewModelProvider.notifier);
    final walkIn = state.isWalkIn;
    final futureCheckIn = state.isFutureCheckIn;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (!futureCheckIn)
              _TogglePill(
                label: 'Walk-in',
                icon: Icons.directions_walk_rounded,
                active: walkIn,
                onTap: () => vm.setBookingType('WALK_IN'),
              ),
            if (!futureCheckIn) const SizedBox(width: AppTheme.s8),
            _TogglePill(
              label: 'Pre-reservation',
              icon: Icons.event_available_rounded,
              active: !walkIn,
              onTap: () => vm.setBookingType('RESERVATION'),
            ),
          ],
        ),
      ],
    );
  }
}

class _TogglePill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool active;
  final VoidCallback onTap;

  const _TogglePill({
    required this.label,
    this.icon,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          gradient: active
              ? const LinearGradient(
                  colors: [AppTheme.accent, Color(0xFF10499A)],
                )
              : null,
          color: active ? null : AppTheme.card,
          border: Border.all(color: active ? AppTheme.accent : AppTheme.border),
          borderRadius: BorderRadius.circular(999),
          boxShadow: active
              ? const [
                  BoxShadow(
                    color: Color(0x2A1457AD),
                    offset: Offset(0, 3),
                    blurRadius: 8,
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 14,
                color: active ? Colors.white : AppTheme.muted,
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : AppTheme.text,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Rooms ───────────────────────────────────────────────────────────────────
//
// A dropdown rather than a tile per room: the tiles read fine at three or
// four rooms, but a property with a real inventory turned this section into
// most of the form's height. One row, open only while choosing, keeps the
// form the same size whether there are three rooms free or thirty.

class _RoomPicker extends ConsumerWidget {
  final BookingState state;
  final VoidCallback? onRoomsChanged;

  const _RoomPicker({required this.state, this.onRoomsChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rooms = state.rooms;
    if (rooms == null) return const SizedBox.shrink();

    return rooms.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(AppTheme.s24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => NeuNotice(
        icon: Icons.cloud_off_rounded,
        message: BookingViewModel.messageFor(e),
        action: NeuButton(
          onPressed: () =>
              ref.read(bookingViewModelProvider.notifier).loadRooms(),
          child: const Text('Try again'),
        ),
      ),
      data: (list) {
        if (list.isEmpty) {
          return const NeuNotice(
            icon: Icons.bedroom_parent_outlined,
            message:
                'Nothing is free across those nights.\n'
                'Try a different range.',
          );
        }
        final selected = list.where((r) => r.id == state.room?.id).firstOrNull;
        final desktop = AppTheme.isDesktop(context);
        // A popup menu rather than a DropdownButton: the latter always
        // opens over the field, this one opens below it, field-wide.
        return LayoutBuilder(
          builder: (context, box) => PopupMenuButton<int>(
            tooltip: '',
            position: PopupMenuPosition.under,
            offset: const Offset(0, 4),
            padding: EdgeInsets.zero,
            elevation: 4,
            color: AppTheme.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.rMedium),
            ),
            constraints: BoxConstraints(
              minWidth: box.maxWidth,
              maxWidth: box.maxWidth,
              maxHeight: 360,
            ),
            onSelected: (id) {
              final room = list.firstWhere((r) => r.id == id);
              ref
                  .read(bookingViewModelProvider.notifier)
                  .selectRoom(room)
                  .then((_) => onRoomsChanged?.call());
            },
            itemBuilder: (_) => [
              for (final room in list)
                PopupMenuItem<int>(
                  value: room.id,
                  height: 56,
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
                  child: _RoomOption(
                    roomNumber: room.roomNumber,
                    categoryName: room.categoryName,
                    price: room.categoryBasePrice,
                    selected: state.room?.id == room.id,
                  ),
                ),
            ],
            child: NeuPressed(
              padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
              radius: AppTheme.rMedium,
              focused: state.room != null,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: desktop ? 44 : 56),
                child: Row(
                  children: [
                    Expanded(
                      child: selected == null
                          ? Row(
                              children: [
                                Icon(
                                  Icons.bed_outlined,
                                  size: 18,
                                  color: AppTheme.muted,
                                ),
                                const SizedBox(width: AppTheme.s8),
                                Text(
                                  'Choose a room',
                                  style: TextStyle(
                                    color: AppTheme.muted,
                                    fontSize: RoomyForm.fs(context, 13.5),
                                  ),
                                ),
                              ],
                            )
                          : Row(
                              children: [
                                _RoomBadge(roomNumber: selected.roomNumber),
                                const SizedBox(width: AppTheme.s12),
                                Expanded(
                                  child: Text(
                                    '${selected.categoryName} · '
                                    '${formatPrice(selected.categoryBasePrice)}/night',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: AppTheme.heading,
                                      fontSize: RoomyForm.fs(context, 13.5),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.10),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: AppTheme.accent,
                        size: 18,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The small rounded room-number chip used both in the closed field and in
/// each open menu row, so the number reads as one consistent identity
/// across the two states.
class _RoomBadge extends StatelessWidget {
  final String roomNumber;

  const _RoomBadge({required this.roomNumber});

  @override
  Widget build(BuildContext context) {
    final size = AppTheme.isDesktop(context) ? 28.0 : 36.0;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppTheme.accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
      ),
      child: Text(
        roomNumber,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: AppTheme.accent,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// One row of the open room menu — a numbered badge, the category name and
/// a price pill, laid out so a long list of near-identical rooms still
/// scans quickly rather than reading as a wall of text.
class _RoomOption extends StatelessWidget {
  final String roomNumber;
  final String categoryName;
  final num price;
  final bool selected;

  const _RoomOption({
    required this.roomNumber,
    required this.categoryName,
    required this.price,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _RoomBadge(roomNumber: roomNumber),
        const SizedBox(width: AppTheme.s12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Room $roomNumber',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.heading,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                categoryName,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppTheme.muted, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppTheme.s8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.accent.withValues(alpha: 0.12)
                : AppTheme.bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: AppTheme.border),
          ),
          child: Text(
            '${formatPrice(price)}/night',
            style: TextStyle(
              color: selected ? AppTheme.accent : AppTheme.text,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (selected) ...[
          const SizedBox(width: AppTheme.s8),
          const Icon(
            Icons.check_circle_rounded,
            color: AppTheme.accent,
            size: 18,
          ),
        ],
      ],
    );
  }
}

/// A searchable, category-filtered, tick-any-number-of grid of the rooms
/// free for the shared dates — the "same dates for all rooms" path's room
/// picker, mirroring the web form's own RoomChooser: a search box (once
/// there are enough rooms for one to earn its place), category chips with a
/// free-count on each, and — grouped under a heading with a price range and
/// a "Tick all"/"Clear" shortcut — the tiles themselves. The first room
/// ticked becomes room 1 (the form's existing single-room fields); every
/// further tick is an extra room.
class _RoomChooser extends ConsumerStatefulWidget {
  final BookingState state;
  // Fires after a room is ticked/unticked, once the pick has actually taken
  // — lets the parent recheck whether the party just crossed into (or out
  // of) over-capacity now that the room set has changed.
  final VoidCallback? onRoomsChanged;

  const _RoomChooser({required this.state, this.onRoomsChanged});

  @override
  ConsumerState<_RoomChooser> createState() => _RoomChooserState();
}

class _RoomChooserState extends ConsumerState<_RoomChooser> {
  final _search = TextEditingController();
  String _category = 'All';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final rooms = state.rooms;
    if (rooms == null) return const SizedBox.shrink();
    final vm = ref.read(bookingViewModelProvider.notifier);
    final picked = MultiRoomLogic.pickedRoomIds(state);

    return rooms.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(AppTheme.s24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => NeuNotice(
        icon: Icons.cloud_off_rounded,
        message: BookingViewModel.messageFor(e),
        action: NeuButton(
          onPressed: () => vm.loadRooms(),
          child: const Text('Try again'),
        ),
      ),
      data: (list) {
        if (list.isEmpty) {
          return const NeuNotice(
            icon: Icons.bedroom_parent_outlined,
            message:
                'Nothing is free across those nights.\nTry a different range.',
          );
        }

        final query = _search.text.trim().toLowerCase();
        final matches = query.isEmpty
            ? list
            : list
                  .where(
                    (r) =>
                        r.roomNumber.toLowerCase().contains(query) ||
                        r.categoryName.toLowerCase().contains(query) ||
                        (r.floor ?? '').toLowerCase().contains(query),
                  )
                  .toList();

        // Grouped by category, a dormitory room's own category regardless —
        // the whole booking is a handful of private rooms or a handful of
        // dorm beds, rarely both, so a second "Dormitory" bucket would only
        // fragment one real choice into two.
        final groups = <String, List<Room>>{};
        for (final r in matches) {
          groups.putIfAbsent(r.categoryName, () => []).add(r);
        }
        final categories = groups.keys.toList();
        final visible = _category == 'All'
            ? categories
            : categories.where((c) => c == _category).toList();

        Future<void> toggleAll(List<Room> group, bool on) async {
          for (final r in group) {
            final isPicked = picked.contains(r.id);
            if (on != isPicked) await vm.toggleRoomChoice(r);
          }
          if (mounted) widget.onRoomsChanged?.call();
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (list.length > 8) ...[
              _RoomSearchBox(
                controller: _search,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: AppTheme.s4),
            ],
            Wrap(
              spacing: AppTheme.s8,
              runSpacing: AppTheme.s8,
              children: [
                _CategoryFilterChip(
                  label: 'All',
                  count: matches.length,
                  selected: _category == 'All',
                  onTap: () => setState(() => _category = 'All'),
                ),
                for (final c in categories)
                  _CategoryFilterChip(
                    label: c,
                    count: groups[c]!.length,
                    selected: _category == c,
                    onTap: () => setState(() => _category = c),
                  ),
              ],
            ),
            for (final c in visible) ...[
              const SizedBox(height: AppTheme.s8),
              _RoomGroup(
                title: c,
                rooms: groups[c]!,
                picked: picked,
                onToggle: (room) => vm.toggleRoomChoice(room).then((_) {
                  if (mounted) widget.onRoomsChanged?.call();
                }),
                onToggleAll: toggleAll,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _RoomSearchBox extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  const _RoomSearchBox({required this.controller, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.search_rounded, size: 17, color: AppTheme.muted),
          const SizedBox(width: AppTheme.s8),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              style: const TextStyle(color: AppTheme.heading, fontSize: 13),
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: 'Search by room number, type or floor',
                hintStyle: TextStyle(color: AppTheme.muted, fontSize: 13),
                contentPadding: EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryFilterChip extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryFilterChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          gradient: selected
              ? const LinearGradient(
                  colors: [AppTheme.accent, Color(0xFF10499A)],
                )
              : null,
          color: selected ? null : AppTheme.card,
          border: Border.all(
            color: selected ? AppTheme.accent : AppTheme.border,
          ),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          '$label $count',
          style: TextStyle(
            color: selected ? Colors.white : AppTheme.text,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// One category's rooms — a compact heading (price range, free count, and a
/// "Tick all"/"Clear" shortcut) over the tiles themselves.
class _RoomGroup extends StatelessWidget {
  final String title;
  final List<Room> rooms;
  final Set<int> picked;
  final ValueChanged<Room> onToggle;
  final void Function(List<Room> rooms, bool on) onToggleAll;

  const _RoomGroup({
    required this.title,
    required this.rooms,
    required this.picked,
    required this.onToggle,
    required this.onToggleAll,
  });

  @override
  Widget build(BuildContext context) {
    final tickedCount = rooms.where((r) => picked.contains(r.id)).length;
    final allTicked = tickedCount == rooms.length;
    final prices = rooms
        .map(
          (r) => r.isDormitory
              ? (r.dormitoryPrice ?? r.categoryBasePrice)
              : r.categoryBasePrice,
        )
        .toSet();
    final low = prices.reduce((a, b) => a < b ? a : b);
    final high = prices.reduce((a, b) => a > b ? a : b);
    final priceLabel = low == high
        ? '${formatPrice(low)}/night'
        : '${formatPrice(low)}–${formatPrice(high)}/night';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: title,
                  style: const TextStyle(
                    color: AppTheme.heading,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                  children: [
                    TextSpan(
                      text: '  ·  $priceLabel  ·  ${rooms.length} free',
                      style: const TextStyle(
                        color: AppTheme.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            GestureDetector(
              onTap: () => onToggleAll(rooms, !allTicked),
              child: Text(
                allTicked ? 'Clear' : 'Tick all ${rooms.length}',
                style: const TextStyle(
                  color: AppTheme.accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppTheme.s4),
        Wrap(
          spacing: AppTheme.s8,
          runSpacing: AppTheme.s8,
          children: [
            for (final room in rooms)
              _RoomChoiceTile(
                room: room,
                selected: picked.contains(room.id),
                onTap: () => onToggle(room),
              ),
          ],
        ),
      ],
    );
  }
}

class _RoomChoiceTile extends StatelessWidget {
  final Room room;
  final bool selected;
  final VoidCallback onTap;

  const _RoomChoiceTile({
    required this.room,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: 76,
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          gradient: selected
              ? const LinearGradient(
                  colors: [AppTheme.accent, Color(0xFF10499A)],
                )
              : null,
          color: selected ? null : AppTheme.card,
          border: Border.all(
            color: selected ? AppTheme.accent : AppTheme.border,
          ),
          borderRadius: BorderRadius.circular(AppTheme.rSmall),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              room.roomNumber,
              style: TextStyle(
                color: selected ? Colors.white : AppTheme.heading,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
            if (room.floor != null && room.floor!.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                'Floor ${room.floor}',
                style: TextStyle(
                  color: selected ? Colors.white70 : AppTheme.muted,
                  fontSize: 10,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One further room on a multi-room booking — modelled on [_GuestCard]'s
/// repeatable-card shell. In the different-dates path it carries its own
/// date pickers and its own room dropdown (scoped to rooms free over those
/// dates); in the same-dates path the room was already chosen via
/// [_RoomChooser], so only the room's own beds/extras/rate show.
/// Header shared by every room card: title, category, "n of N" and any
/// actions, ruled off from the fields below so each card reads the same.
class _RoomCardHead extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String count;
  final List<Widget> trailing;

  const _RoomCardHead({
    required this.title,
    required this.count,
    this.subtitle,
    this.trailing = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: title,
                    style: const TextStyle(
                      color: AppTheme.heading,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                    children: [
                      if (subtitle != null)
                        TextSpan(
                          text: '   $subtitle',
                          style: TextStyle(
                            color: AppTheme.muted,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // Extra actions (a status chip) sit before the count; the last
              // one takes a fixed slot so the count lines up on every card.
              if (trailing.length > 1) ...trailing.take(trailing.length - 1),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                margin: const EdgeInsets.only(left: AppTheme.s8),
                decoration: BoxDecoration(
                  color: AppTheme.card,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: AppTheme.border2),
                ),
                child: Text(
                  count,
                  style: TextStyle(
                    color: AppTheme.muted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              SizedBox(
                width: 28,
                height: 28,
                child: trailing.isEmpty ? null : Center(child: trailing.last),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s8),
          Divider(height: 1, color: AppTheme.border2),
        ],
      ),
    );
  }
}

class _ExtraRoomCard extends ConsumerWidget {
  final int index;
  final ExtraRoomDraft draft;
  final bool showDatePickers;
  final VoidCallback? onRoomsChanged;

  final bool hideExtras;

  const _ExtraRoomCard({
    required this.index,
    this.hideExtras = false,
    required this.draft,
    required this.showDatePickers,
    this.onRoomsChanged,
  });

  /// Whether this room's own check-in — its own date under separate dates,
  /// else the booking's shared one — is today. Only a room arriving right
  /// now has anything for housekeeping's status to say.
  bool _isCheckInToday(
    BuildContext context,
    WidgetRef ref,
    ExtraRoomDraft draft,
  ) {
    final checkIn = showDatePickers
        ? draft.checkIn
        : ref.watch(bookingViewModelProvider).checkIn;
    if (checkIn == null) return false;
    final now = DateTime.now();
    return checkIn.year == now.year &&
        checkIn.month == now.month &&
        checkIn.day == now.day;
  }

  Future<void> _pickDate(
    BuildContext context,
    WidgetRef ref, {
    BuildContext? anchor,
  }) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final pastOpen =
        ref.read(authViewModelProvider).me?.lodge.canAddPastBookings ?? false;
    if (draft.status != 'BOOKED' && draft.checkIn != null) {
      final checkOut = await _pickDeparture(context, draft.checkIn!, draft.checkOut, anchor);
      if (checkOut == null || !context.mounted) return;
      await ref.read(bookingViewModelProvider.notifier).setExtraRoomDates(index, draft.checkIn!, checkOut);
      return;
    }
    final from = draft.checkIn ?? today;
    final picked = await showAppDateRangePicker(
      context: context,
      anchor: anchor,
      stay: true,
      firstDate: pastOpen ? today.subtract(const Duration(days: 365)) : earliestCheckIn(),
      lastDate: today.add(const Duration(days: 365)),
      initialDateRange: DateTimeRange(start: from, end: draft.checkOut ?? from.add(const Duration(days: 1))),
      helpText: 'Check-in, then check-out',
    );
    if (picked == null || !context.mounted) return;

    await ref.read(bookingViewModelProvider.notifier).setExtraRoomDates(index, picked.start, picked.end);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(bookingViewModelProvider.notifier);
    final room = draft.room;
    // Only a room still at BOOKED may leave the party — one already checked
    // in or out is locked into the booking, the same rule the web form
    // enforces on its own extra-room cards.
    final removable = draft.status == 'BOOKED';

    return NeuCard(
      shadow: AppTheme.subtle,
      color: AppTheme.bg,
      borderColor: AppTheme.border2,
      padding: const EdgeInsets.all(AppTheme.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _RoomCardHead(
            title: room != null ? 'Room ${room.roomNumber}' : 'Room ${index + 2}',
            subtitle: room?.categoryName,
            count: '${index + 2} of ${ref.watch(bookingViewModelProvider).extraRooms.length + 1}',
            trailing: [
              if (draft.status != 'BOOKED')
                Padding(
                  padding: const EdgeInsets.only(right: AppTheme.s8),
                  child: _Chip(BookingActions.statusLabel(draft.status)),
                ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20),
                color: removable ? AppTheme.danger : AppTheme.muted,
                tooltip: 'Remove room',
                onPressed: removable ? () => vm.removeExtraRoom(index) : null,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),

          if (showDatePickers) ...[
            Builder(builder: (context) {
              final stay = _StayBox(
                label: 'Check-in – Check-out',
                checkIn: draft.checkIn,
                checkOut: draft.checkOut,
                onTap: (a) => _pickDate(context, ref, anchor: a),
              );
              if (draft.checkIn == null || draft.checkOut == null) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    stay,
                    const SizedBox(height: AppTheme.s8),
                    const Text(
                      'Choose dates to see available rooms.',
                      style: TextStyle(color: AppTheme.muted, fontSize: 12),
                    ),
                  ],
                );
              }
              // Same layout as room 1: dates and room share a row on desktop,
              // stacked (room under a label) elsewhere.
              final room = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _RequiredLabel('Available rooms'),
                  const SizedBox(height: AppTheme.s4),
                  _ExtraRoomPicker(
                    index: index,
                    draft: draft,
                    onRoomsChanged: onRoomsChanged,
                  ),
                  // Under the field, like room 1's inline status.
                  if (draft.room != null && _isCheckInToday(context, ref, draft))
                    CheckInRoomStatus(
                      inline: true,
                      rooms: [
                        CheckInRoomStatusEntry(
                          roomId: draft.room!.id,
                          roomNumber: draft.room!.roomNumber,
                        ),
                      ],
                    ),
                ],
              );
              if (AppTheme.isDesktop(context)) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 2, child: stay),
                    const SizedBox(width: AppTheme.s12),
                    Expanded(child: room),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [stay, const SizedBox(height: AppTheme.s8), room],
              );
            }),
            const SizedBox(height: AppTheme.s4),
          ],

          if (room != null) ...[
            // Commented out for now, not deleted — see _buildRoomFacts.
            // _RoomChips(room: room),
            // The status shows under the room field (above) once dates are
            // chosen; only fall back to a card when there is no date row.
            if (!showDatePickers && _isCheckInToday(context, ref, draft))
              CheckInRoomStatus(
                rooms: [
                  CheckInRoomStatusEntry(
                    roomId: room.id,
                    roomNumber: room.roomNumber,
                  ),
                ],
              ),
            if (room.isDormitory) ...[
              const SizedBox(height: AppTheme.s8),
              _ExtraRoomBedPicker(index: index, draft: draft),
            ],
            if (!room.isDormitory && room.switchableCharges.isNotEmpty) ...[
              const SizedBox(height: AppTheme.s8),
              const Text(
                'EXTRAS',
                style: TextStyle(
                  color: AppTheme.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: AppTheme.s4),
              if (!hideExtras) _ExtraRoomExtras(index: index, draft: draft, room: room),
            ],
          ],
        ],
      ),
    );
  }
}

/// The different-dates path's own room dropdown for one extra room card,
/// scoped to [ExtraRoomDraft.availableRooms] rather than the form's shared
/// [BookingState.rooms] — the same shape as [_RoomPicker], fetching against
/// this card's own dates instead.
class _ExtraRoomPicker extends ConsumerWidget {
  final int index;
  final ExtraRoomDraft draft;
  final VoidCallback? onRoomsChanged;

  const _ExtraRoomPicker({
    required this.index,
    required this.draft,
    this.onRoomsChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rooms = draft.availableRooms;
    if (rooms == null) return const SizedBox.shrink();
    final vm = ref.read(bookingViewModelProvider.notifier);

    return rooms.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(AppTheme.s12),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => NeuNotice(
        icon: Icons.cloud_off_rounded,
        message: BookingViewModel.messageFor(e),
        action: NeuButton(
          onPressed: () => vm.loadExtraRoomAvailableRooms(index),
          child: const Text('Try again'),
        ),
      ),
      data: (list) {
        if (list.isEmpty) {
          return const NeuNotice(
            icon: Icons.bedroom_parent_outlined,
            message: 'Nothing else is free across those nights.',
          );
        }
        return NeuPressed(
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
          radius: AppTheme.rMedium,
          focused: draft.room != null,
          // Same closed-field height as room 1's picker (44 desktop / 56).
          child: SizedBox(
           height: AppTheme.isDesktop(context) ? 44 : 56,
           child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: draft.room?.id,
              isExpanded: true,
              isDense: false,
              itemHeight: 56,
              menuMaxHeight: 360,
              elevation: 4,
              borderRadius: BorderRadius.circular(AppTheme.rMedium),
              dropdownColor: AppTheme.card,
              hint: Row(
                children: [
                  Icon(Icons.bed_outlined, size: 18, color: AppTheme.muted),
                  const SizedBox(width: AppTheme.s8),
                  Text(
                    'Choose a room',
                    style: TextStyle(
                      color: AppTheme.muted,
                      fontSize: RoomyForm.fs(context, 13.5),
                    ),
                  ),
                ],
              ),
              icon: Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: AppTheme.accent.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: AppTheme.accent,
                  size: 18,
                ),
              ),
              // A compact single-line summary for the closed field — the
              // same shape room 1's own picker closes to.
              selectedItemBuilder: (context) => [
                for (final room in list)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Row(
                      children: [
                        _RoomBadge(roomNumber: room.roomNumber),
                        const SizedBox(width: AppTheme.s12),
                        Expanded(
                          child: Text(
                            '${room.categoryName} · '
                            '${formatPrice(room.categoryBasePrice)}/night',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppTheme.heading,
                              fontSize: RoomyForm.fs(context, 13.5),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              items: [
                for (final room in list)
                  DropdownMenuItem<int>(
                    value: room.id,
                    child: _RoomOption(
                      roomNumber: room.roomNumber,
                      categoryName: room.categoryName,
                      price: room.categoryBasePrice,
                      selected: draft.room?.id == room.id,
                    ),
                  ),
              ],
              onChanged: (id) {
                if (id == null) return;
                final room = list.firstWhere((r) => r.id == id);
                vm
                    .selectExtraRoomRoom(index, room)
                    .then((_) => onRoomsChanged?.call());
              },
            ),
           ),
          ),
        );
      },
    );
  }
}

/// One extra room's own bed picker, for a dormitory room — the same shape as
/// [_BedPicker], reading [ExtraRoomDraft.availableBeds] instead of the
/// form's shared [BookingState.availableBeds].
class _ExtraRoomBedPicker extends ConsumerWidget {
  final int index;
  final ExtraRoomDraft draft;

  const _ExtraRoomBedPicker({required this.index, required this.draft});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final beds = draft.availableBeds;
    if (beds == null) return const SizedBox.shrink();
    final vm = ref.read(bookingViewModelProvider.notifier);

    return beds.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: AppTheme.s16),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => NeuNotice(
        icon: Icons.cloud_off_rounded,
        message: BookingViewModel.messageFor(e),
      ),
      data: (data) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _RequiredLabel(draft.bedIds.length > 1 ? 'Beds' : 'Bed'),
          const SizedBox(height: AppTheme.s4),
          Text(
            '${formatPrice(data.pricePerNight)}/bed/night — pick as many as the party needs.',
            style: const TextStyle(color: AppTheme.muted, fontSize: 12),
          ),
          const SizedBox(height: AppTheme.s4),
          Wrap(
            spacing: AppTheme.s8,
            runSpacing: AppTheme.s8,
            children: [
              for (final bed in data.beds)
                _BedChoiceChip(
                  label: bed.bedLabel,
                  sublabel: bed.isTaken ? 'Taken' : 'Free',
                  selected: draft.bedIds.contains(bed.id),
                  enabled: !bed.isTaken,
                  onTap: () => vm.toggleExtraRoomBed(index, bed.id),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One extra room's own extras list — the same shape as [_ExtrasCard],
/// reading and writing this card's own [ExtraRoomDraft.extras] instead of
/// the form's shared room-1 extras.
class _ExtraRoomExtras extends ConsumerWidget {
  final int index;
  final ExtraRoomDraft draft;
  final Room room;

  const _ExtraRoomExtras({
    required this.index,
    required this.draft,
    required this.room,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(bookingViewModelProvider.notifier);
    final charges = [
      for (final c in room.switchableCharges)
        if (!ChargeSelections.isHiddenExtra(draft.extras, c)) c,
    ];

    return _ExtrasLayout(
      children: [
        for (final c in charges)
          _ExtraRow(
            name: c.name,
            pricePerNight: c.chargePerNight,
            selected: draft.extras.containsKey(c.id),
            onToggle: (on) => vm.toggleExtraRoomExtra(index, c.id, on),
            counter: c.isCounter && draft.extras.containsKey(c.id)
                ? _Stepper(
                    value: draft.extras[c.id]!.quantity,
                    onChanged: (v) =>
                        vm.setExtraRoomExtraQuantity(index, c.id, v),
                  )
                : null,
          ),
      ],
    );
  }
}

// ── What the picked room actually offers ────────────────────────────────────
//
// Room facts as chips rather than a label/value table — this is reference
// detail being skimmed, not data being entered, matching the web form's own
// row of chips under the room dropdown.

const _kBedSizeLabel = <String, String>{
  'SINGLE': 'Single',
  'DOUBLE': 'Double',
  'QUEEN': 'Queen',
  'KING': 'King',
};

const _kBathroomTypeLabel = <String, String>{
  'ATTACHED': 'Attached bathroom',
  'COMMON': 'Common bathroom',
};

class _RoomChips extends StatelessWidget {
  final Room room;

  const _RoomChips({required this.room});

  @override
  Widget build(BuildContext context) {
    final bedLabel = room.bedSize == null
        ? null
        : '1 ${_kBedSizeLabel[room.bedSize] ?? room.bedSize}';
    final bathroomLabel = room.bathroomType == null
        ? null
        : _kBathroomTypeLabel[room.bathroomType] ?? room.bathroomType;

    return Wrap(
      spacing: AppTheme.s8,
      runSpacing: AppTheme.s8,
      children: [
        _Chip(
          room.isDormitory
              ? '${formatPrice(room.dormitoryPrice ?? room.categoryBasePrice)}/bed/night'
              : '${formatPrice(room.categoryBasePrice)}/night',
          accent: true,
          icon: Icons.sell_rounded,
        ),
        _Chip(room.categoryName, icon: Icons.category_rounded),
        if (room.isDormitory) ...[
          _Chip('Dormitory', icon: Icons.holiday_village_rounded),
          if (room.dormitoryGender != null)
            _Chip(
              dormitoryGenderLabel[room.dormitoryGender!] ??
                  room.dormitoryGender!,
            ),
          if (room.dormitoryIsAc != null)
            _Chip(
              dormitoryAcLabel[room.dormitoryIsAc!] ?? room.dormitoryIsAc!,
              icon: Icons.ac_unit_rounded,
            ),
        ] else ...[
          if (bedLabel != null) _Chip(bedLabel, icon: Icons.bed_rounded),
          if (room.maxOccupancy != null)
            _Chip('Sleeps ${room.maxOccupancy}', icon: Icons.person_rounded),
        ],
        if (bathroomLabel != null)
          _Chip(bathroomLabel, icon: Icons.bathtub_rounded),
      ],
    );
  }
}

// ── Dormitory bed picker ────────────────────────────────────────────────────

/// One or more beds — the desk's own choice for a dormitory stay, mirroring
/// the web form's own multi-select bed picker (Bookings.jsx). Fetches GET
/// /bookings/available-beds itself through [BookingViewModel.loadAvailableBeds]
/// once a dormitory room is selected.
class _BedPicker extends ConsumerWidget {
  final BookingState state;

  const _BedPicker({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final beds = state.availableBeds;
    if (beds == null) return const SizedBox.shrink();

    return beds.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: AppTheme.s16),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => NeuNotice(
        icon: Icons.cloud_off_rounded,
        message: BookingViewModel.messageFor(e),
        action: NeuButton(
          onPressed: () =>
              ref.read(bookingViewModelProvider.notifier).loadAvailableBeds(),
          child: const Text('Try again'),
        ),
      ),
      data: (data) {
        final vm = ref.read(bookingViewModelProvider.notifier);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _RequiredLabel(state.bedIds.length > 1 ? 'Beds' : 'Bed'),
            const SizedBox(height: AppTheme.s4),
            Text(
              '${formatPrice(data.pricePerNight)}/bed/night — pick as many as the party needs.',
              style: const TextStyle(color: AppTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: AppTheme.s4),
            Wrap(
              spacing: AppTheme.s8,
              runSpacing: AppTheme.s8,
              children: [
                // Buyout ("whole dormitory") is no longer offered as a new
                // choice — only the per-bed chips remain, and several can be
                // selected at once. state.buyout is kept only so reopening an
                // already-buyout booking still shows correctly (see
                // BookingViewModel).
                for (final bed in data.beds)
                  _BedChoiceChip(
                    label: bed.bedLabel,
                    sublabel: bed.isTaken ? 'Taken' : 'Free',
                    selected: state.bedIds.contains(bed.id),
                    enabled: !bed.isTaken && !state.buyout,
                    onTap: () => vm.toggleBed(bed.id),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _BedChoiceChip extends StatelessWidget {
  final String label;
  final String sublabel;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _BedChoiceChip({
    required this.label,
    required this.sublabel,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // Same vocabulary as the tape chart itself (AppTheme.vacant/reserved) —
    // a taken bed reads as the chart's own booked red, a free one as its
    // vacant green, so the desk isn't learning a second colour language
    // (mirrors the website's own booking-form__bed-option, Bookings.css).
    final fill = selected
        ? AppTheme.accent
        : !enabled
        ? AppTheme.reserved
        : AppTheme.vacant;
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        padding: AppTheme.compactPadding(
          context,
          const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          0.6,
        ),
        decoration: BoxDecoration(
          color: fill,
          border: Border.all(color: fill),
          borderRadius: BorderRadius.circular(AppTheme.rSmall),
        ),
        // Desktop: "Bed 1 · Free" on one line.
        child: Flex(
          direction: AppTheme.isDesktop(context)
              ? Axis.horizontal
              : Axis.vertical,
          crossAxisAlignment: AppTheme.isDesktop(context)
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
            if (AppTheme.isDesktop(context)) const SizedBox(width: 8),
            Text(
              sublabel,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool accent;
  final IconData? icon;

  const _Chip(this.label, {this.accent = false, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
      decoration: BoxDecoration(
        gradient: accent
            ? const LinearGradient(colors: [AppTheme.accent, Color(0xFF10499A)])
            : null,
        color: accent ? null : AppTheme.bg,
        border: accent ? null : Border.all(color: AppTheme.border),
        borderRadius: BorderRadius.circular(999),
        boxShadow: accent
            ? const [
                BoxShadow(
                  color: Color(0x221457AD),
                  offset: Offset(0, 2),
                  blurRadius: 6,
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: accent ? Colors.white : AppTheme.muted),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: accent ? Colors.white : AppTheme.text,
              fontSize: 12,
              fontWeight: accent ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Extras ──────────────────────────────────────────────────────────────────

class _ExtrasCard extends ConsumerWidget {
  final BookingState state;

  const _ExtrasCard({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.read(bookingViewModelProvider.notifier);
    final charges = [
      for (final c in state.room!.switchableCharges)
        if (!ChargeSelections.isHiddenExtra(state.extras, c)) c,
    ];

    return _ExtrasLayout(
      children: [
        for (final c in charges)
          _ExtraRow(
            name: c.name,
            pricePerNight: c.chargePerNight,
            selected: state.extras.containsKey(c.id),
            onToggle: (on) => vm.toggleExtra(c.id, on),
            counter: c.isCounter && state.extras.containsKey(c.id)
                ? _Stepper(
                    value: state.extras[c.id]!.quantity,
                    onChanged: (v) => vm.setExtraQuantity(c.id, v),
                  )
                : null,
          ),
      ],
    );
  }
}

/// Phone: one full-width row per extra. Desktop: compact tiles that wrap, so
/// seven extras take two lines instead of seven.
class _ExtrasLayout extends StatelessWidget {
  final List<Widget> children;
  const _ExtrasLayout({required this.children});

  @override
  Widget build(BuildContext context) {
    if (!AppTheme.isDesktop(context)) {
      return Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: AppTheme.s4),
            children[i],
          ],
        ],
      );
    }
    // Tiles share the row evenly: as many 200px-minimum columns as fit, each
    // stretched so the last tile ends flush with the edge.
    return LayoutBuilder(builder: (context, box) {
      const gap = AppTheme.s8;
      final cols = ((box.maxWidth + gap) / (200 + gap)).floor().clamp(1, 6);
      final w = (box.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final c in children) SizedBox(width: w, child: c)],
      );
    });
  }
}

class _ExtraRow extends StatelessWidget {
  final String name;
  final num pricePerNight;
  final bool selected;
  final ValueChanged<bool> onToggle;
  final Widget? counter;

  const _ExtraRow({
    required this.name,
    required this.pricePerNight,
    required this.selected,
    required this.onToggle,
    this.counter,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        onTap: () => onToggle(!selected),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.s8,
            vertical: AppTheme.s4,
          ),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.accent.withValues(alpha: 0.06)
                : AppTheme.card,
            borderRadius: BorderRadius.circular(AppTheme.rMedium),
            border: Border.all(
              color: selected
                  ? AppTheme.accent.withValues(alpha: 0.35)
                  : AppTheme.shadowDark,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: RoomyForm.fs(context, 13),
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '${formatPrice(pricePerNight)}/night',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppTheme.text,
                        fontSize: RoomyForm.fs(context, 12),
                      ),
                    ),
                  ],
                ),
              ),
              if (counter != null) ...[
                counter!,
                const SizedBox(width: AppTheme.s4),
              ],
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: selected ? AppTheme.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: selected ? AppTheme.accent : AppTheme.shadowDark,
                    width: 1.5,
                  ),
                ),
                child: selected
                    ? const Icon(Icons.check, size: 15, color: Colors.white)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A problem worth flagging but not stopping the desk over — Save still has
/// to work with this showing. Its own warning tint rather than [AppTheme.danger],
/// so it doesn't read as a blocking failure. Mirrors .form-banner--warning
/// in Bookings.jsx.
class _CapacityBanner extends StatelessWidget {
  final List<Room> rooms;
  final int totalCapacity;
  final int numGuests;

  const _CapacityBanner({
    super.key,
    required this.rooms,
    required this.totalCapacity,
    required this.numGuests,
  });

  @override
  Widget build(BuildContext context) {
    final message = rooms.length > 1
        ? 'These ${rooms.length} rooms accommodate up to $totalCapacity guests in all — this booking has $numGuests.'
        : 'Room ${rooms.first.roomNumber} accommodates up to ${rooms.first.maxOccupancy} guests — this booking has $numGuests.';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.s12,
        vertical: AppTheme.s8,
      ),
      decoration: BoxDecoration(
        color: AppTheme.warningWash,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 18,
            color: AppTheme.warningInk,
          ),
          const SizedBox(width: AppTheme.s8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: AppTheme.warningInk,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The head count as two steppers — "Total head count: 3 guests" over an
/// Adults and a Children stepper, neither able to drop below the number of
/// people already named below it.
class _PartyCounts extends StatelessWidget {
  final int total;
  final int adults;
  final int children;
  final int minAdults;
  final int minChildren;
  final ValueChanged<int> onAdults;
  final ValueChanged<int> onChildren;

  const _PartyCounts({
    required this.total,
    required this.adults,
    required this.children,
    required this.minAdults,
    required this.minChildren,
    required this.onAdults,
    required this.onChildren,
  });

  @override
  Widget build(BuildContext context) {
    final split =
        '$adults adult${adults == 1 ? '' : 's'}'
        '${children > 0 ? ' and $children child${children == 1 ? '' : 'ren'}' : ''}';
    Widget row(
      IconData icon,
      String label,
      int value,
      ValueChanged<int> cb,
      int min,
    ) {
      return Row(
        children: [
          Icon(icon, size: 18, color: AppTheme.accent),
          const SizedBox(width: AppTheme.s8),
          // One line always: FittedBox shrinks the label instead of letting
          // "Adults"/"Children" break across lines in a narrow window.
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  color: AppTheme.heading,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          _Stepper(
            value: value,
            onChanged: (v) {
              if (v < min) return;
              cb(v);
            },
          ),
        ],
      );
    }

    final adultsRow = row(
      Icons.person_rounded,
      'Adults',
      adults,
      onAdults,
      minAdults,
    );
    final childrenRow = row(
      Icons.child_care_rounded,
      'Children',
      children,
      onChildren,
      minChildren,
    );

    Widget header({required bool fill}) => Container(
      width: fill ? null : double.infinity,
      padding: const EdgeInsets.all(AppTheme.s12),
      decoration: BoxDecoration(
        color: AppTheme.accent.withValues(alpha: 0.06),
        border: fill
            ? null
            : const Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              gradient: AppTheme.accentGradient,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$total',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: AppTheme.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Total head count: $total guest${total == 1 ? '' : 's'}',
                  style: const TextStyle(
                    color: AppTheme.heading,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Total Guests : $total · $split',
                  style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rLarge),
        border: Border.all(color: AppTheme.border2),
        boxShadow: AppTheme.subtle,
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Wide: head count, adults and children all on one row.
          if (constraints.maxWidth >= 720) {
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 5, child: header(fill: true)),
                  const VerticalDivider(width: 1, color: AppTheme.border),
                  Expanded(
                    flex: 3,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTheme.s12,
                      ),
                      child: Align(child: adultsRow),
                    ),
                  ),
                  const VerticalDivider(width: 1, color: AppTheme.border),
                  Expanded(
                    flex: 3,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTheme.s12,
                      ),
                      child: Align(child: childrenRow),
                    ),
                  ),
                ],
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header(fill: false),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.s12,
                  vertical: AppTheme.s4,
                ),
                // Medium: the two counters side by side under the head count.
                child: constraints.maxWidth >= 520
                    ? Row(
                        children: [
                          Expanded(child: adultsRow),
                          const SizedBox(width: AppTheme.s24),
                          Expanded(child: childrenRow),
                        ],
                      )
                    : Column(
                        children: [
                          adultsRow,
                          const Divider(height: 1, color: AppTheme.border),
                          childrenRow,
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;

  const _Stepper({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.remove_circle_outline, size: 20),
          color: AppTheme.muted,
          onPressed: () => onChanged(value - 1),
        ),
        Text(
          '$value',
          style: const TextStyle(
            color: AppTheme.heading,
            fontWeight: FontWeight.w400,
          ),
        ),
        IconButton(
          icon: const Icon(Icons.add_circle_outline, size: 20),
          color: AppTheme.accent,
          onPressed: () => onChanged(value + 1),
        ),
      ],
    );
  }
}

/// The form's secondary "add" action: white with a navy outline, the same look
/// as the chart's Quotation button, so it stands out without competing with
/// Save.
class _AddButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;

  const _AddButton({required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: CustomPaint(
      foregroundPainter: const _DashedBorder(),
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: AppTheme.sidebarBrand,
          backgroundColor: const Color(0xFFEAF1FB),
          minimumSize: const Size(0, 40),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.rMedium)),
        ),
        child: Text('+ $label', maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ),
  );
}

class _DashedBorder extends CustomPainter {
  const _DashedBorder();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppTheme.sidebarBrand
      ..style = PaintingStyle.stroke;
    final outline = Path()
      ..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(0.5), const Radius.circular(AppTheme.rMedium)));
    for (final m in outline.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 7) {
        canvas.drawPath(m.extractPath(d, d + 4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder oldDelegate) => false;
}

// ── What it costs ───────────────────────────────────────────────────────────

/// Every line the desk can move is a box.
///
/// Reception negotiates a total far more often than a rate — "call it 1,500 for
/// the two nights" — so the figure typed here is for the whole stay, and it is
/// divided by the nights on the way out. A season uplift stays read-only: it is
/// a percentage of the rate above it, so it follows on its own.
class _QuoteCard extends ConsumerWidget {
  final BookingState state;
  final bool submitAttempted;

  /// Money put down on the advance rows.
  final num advance;

  const _QuoteCard({
    required this.state,
    required this.advance,
    this.submitAttempted = false,
  });

  /// Whether one quote line's own box is sitting blank right now, having
  /// actually been typed into — never one simply carrying its default,
  /// which is the normal state for most lines. Save is held shut while this
  /// is true for any line, so [_previewTotal] below is only ever a stand-in
  /// shown during that in-between moment, not a real, saveable figure.
  bool _isBlankAndTouched(QuoteLine line) {
    if (line.roomIndex != null && line.roomIndex! > 0) {
      if (line.roomIndex! > state.extraRooms.length) return false;
      final r = state.extraRooms[line.roomIndex! - 1];
      if (line.isBase) {
        return r.roomTotalTouched && r.roomTotal.trim().isEmpty;
      }
      if (line.isExtra && line.chargeId != null) {
        final e = r.extras[line.chargeId!];
        return e != null &&
            e.agreedTotalTouched &&
            e.agreedTotal.trim().isEmpty;
      }
      return false;
    }
    if (line.isBase) {
      return state.roomTotalTouched && state.roomTotal.trim().isEmpty;
    }
    if (line.isExtra && line.chargeId != null) {
      final e = state.extras[line.chargeId!];
      return e != null && e.agreedTotalTouched && e.agreedTotal.trim().isEmpty;
    }
    return false;
  }

  /// The server's own total, minus whatever every blanked-out box above is
  /// still silently contributing at its listed rate — so a box the desk is
  /// mid-way through clearing reads as "not charged yet" here rather than as
  /// a rate nobody actually agreed to. Only a display stand-in: Save stays
  /// shut until every one of those boxes is resolved, so this number is
  /// never what the server is asked to charge.
  num _previewTotal(Quote quote) {
    num deduction = 0;
    for (final line in quote.charges) {
      if (_isBlankAndTouched(line)) deduction += line.amount;
    }
    final total = quote.totalPrice - deduction;
    return total < 0 ? 0 : total;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quote = state.quote;
    final vm = ref.read(bookingViewModelProvider.notifier);
    final canPrice =
        ref.watch(authViewModelProvider).me?.user.can('rooms.manage') ?? true;
    // Several rooms can share the same calendar nights. Show the shared stay
    // window here; each room line carries its own night count.
    final stayNightCount = state.multiQuote == null
        ? quote?.nightCount
        : quote?.nights.map((night) => night.date).toSet().length;

    if (quote == null) {
      return NeuCard(
        padding: const EdgeInsets.all(AppTheme.s12),
        child: Center(
          child: state.quoting
              ? const SizedBox(
                  height: 20,
                  width: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text(
                  'Pick a room to see the price.',
                  style: TextStyle(color: AppTheme.muted),
                ),
        ),
      );
    }

    return NeuCard(
      padding: const EdgeInsets.all(AppTheme.s8),
      child: Column(
        children: [
          // Said once, in words, above the boxes — the pencil inside each one
          // marks which figures are editable, but a pencil alone reads as
          // decoration on a touchscreen that never gets a hover to reveal it.
          if (canPrice) const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Amounts in boxes can be changed — tap to edit',
              style: TextStyle(
                color: AppTheme.accent,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: AppTheme.s4),
          for (final line in quote.charges)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      line.label,
                      style: Theme.of(context).textTheme.bodyMedium,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  if (!canPrice)
                    Text(
                      formatPrice(line.amount),
                      style: Theme.of(context).textTheme.bodyMedium,
                    )
                  else if (line.roomIndex != null &&
                      line.roomIndex! > 0 &&
                      line.roomIndex! <= state.extraRooms.length &&
                      line.isBase)
                    _AmountBox(
                      value: state.extraRooms[line.roomIndex! - 1].roomTotal,
                      shown: line.amount,
                      onChanged: (v) =>
                          vm.setExtraRoomTotal(line.roomIndex! - 1, v),
                      submitAttempted: submitAttempted,
                    )
                  else if (line.roomIndex != null &&
                      line.roomIndex! > 0 &&
                      line.roomIndex! <= state.extraRooms.length &&
                      line.isExtra)
                    _AmountBox(
                      value:
                          state
                              .extraRooms[line.roomIndex! - 1]
                              .extras[line.chargeId!]
                              ?.agreedTotal ??
                          '',
                      shown: line.amount,
                      submitAttempted: submitAttempted,
                      onChanged: (v) => vm.setExtraRoomExtraTotal(
                        line.roomIndex! - 1,
                        line.chargeId!,
                        v,
                      ),
                    )
                  else if (line.roomIndex != null && line.roomIndex! > 0)
                    Text(
                      formatPrice(line.amount),
                      style: Theme.of(context).textTheme.bodyMedium,
                    )
                  else if (line.isBase)
                    _AmountBox(
                      // Held as typed, not read back off the quote: the box
                      // would otherwise reformat itself mid-number on every
                      // refetch, which happens on each keystroke.
                      value: state.roomTotal,
                      shown: line.amount,
                      onChanged: vm.setRoomTotal,
                      submitAttempted: submitAttempted,
                    )
                  else if (line.isExtra)
                    _AmountBox(
                      value: state.extras[line.chargeId!]?.agreedTotal ?? '',
                      shown: line.amount,
                      onChanged: (v) => vm.setExtraTotal(line.chargeId!, v),
                      submitAttempted: submitAttempted,
                    )
                  else
                    Text(
                      formatPrice(line.amount),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                ],
              ),
            ),
          // No discount box: the desk edits the price above directly.
          const SizedBox(height: AppTheme.s8),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.s8,
              vertical: AppTheme.s4,
            ),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AppTheme.vacant.withValues(alpha: 0.12),
                  AppTheme.vacant.withValues(alpha: 0.04),
                ],
              ),
              borderRadius: BorderRadius.circular(AppTheme.rSmall),
              border: Border.all(
                color: AppTheme.vacant.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Stay total · ${nightsLabel(stayNightCount ?? quote.nightCount)}',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: AppTheme.heading,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // Kept on screen through a re-quote, the way the website's own
                // total never blanks out mid-edit — only the figure changes
                // once the new one lands, nothing disappears in between. A
                // spinner next to it while a re-quote is in flight tells the
                // desk this figure hasn't caught up with a box they just
                // edited yet — without it, a still-settling total next to
                // already-updated boxes reads as wrong math instead of lag.
                if (state.quoting) ...[
                  const SizedBox(
                    height: 12,
                    width: 12,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: AppTheme.s8),
                ],
                Text(
                  formatPrice(_previewTotal(quote)),
                  style: const TextStyle(
                    color: AppTheme.vacant,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          for (final (label, amount, strong) in [
            ('Advance taken', advance, false),
            (
              'Balance due at checkout',
              _previewTotal(quote) > advance ? _previewTotal(quote) - advance : 0,
              true,
            ),
          ])
            Padding(
              padding: const EdgeInsets.fromLTRB(AppTheme.s8, AppTheme.s4, AppTheme.s8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: strong ? FontWeight.w700 : null,
                        color: strong ? AppTheme.heading : null,
                      ),
                    ),
                  ),
                  Text(
                    formatPrice(amount),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      // Owed → red; advance taken or nothing left → green.
                      color: strong && amount > 0
                          ? AppTheme.danger
                          : amount > 0 || strong
                              ? AppTheme.vacant
                              : AppTheme.heading,
                    ),
                  ),
                ],
              ),
            ),
          // Said at once, not on save: the figures above stop at zero, so on
          // their own they would hide that something went below it.
          for (final warning in [
            // The server caps a discount at the stay's price without saying.
            if (!state.quoting &&
                (num.tryParse(state.discount.trim()) ?? 0) > quote.totalPrice + quote.discountAmount)
              'Discount is more than the stay price of '
                  '${formatPrice(quote.totalPrice + quote.discountAmount)}.',
            if (!state.quoting && advance > _previewTotal(quote) + 0.005)
              'Advance is ${formatPrice(advance - _previewTotal(quote))} more than '
                  'the stay total. Reduce the advance.',
          ])
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: AppTheme.s4),
              padding: const EdgeInsets.all(AppTheme.s8),
              decoration: BoxDecoration(
                color: AppTheme.danger.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(AppTheme.rSmall),
                border: Border.all(color: AppTheme.danger.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 16, color: AppTheme.danger),
                  const SizedBox(width: AppTheme.s8),
                  Expanded(
                    child: Text(
                      warning,
                      style: const TextStyle(color: AppTheme.danger, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A money box on a quote line.
///
/// Shows what the server priced until somebody types, then shows what they
/// typed. Selecting on focus because the box always holds a figure already and
/// the desk is replacing it, never appending.
class _AmountBox extends StatefulWidget {
  final String value;
  final num shown;
  final ValueChanged<String> onChanged;

  /// Reddens the box, once a save was attempted, if the box itself is
  /// sitting empty right now — never on a box that simply carries the
  /// category's own default and was never touched.
  final bool submitAttempted;

  const _AmountBox({
    required this.value,
    required this.shown,
    required this.onChanged,
    this.submitAttempted = false,
  });

  @override
  State<_AmountBox> createState() => _AmountBoxState();
}

class _AmountBoxState extends State<_AmountBox> {
  late final TextEditingController _c = TextEditingController(
    text: widget.value.isEmpty ? '${widget.shown}' : widget.value,
  );

  // The website keeps a hard null for "never edited" apart from "" for
  // "edited to blank", so only the first tells it to keep following the
  // server price. This box's value is a plain String with no such null, so
  // the distinction is tracked here instead: once the desk has typed into
  // this box at all, even clearing it is a deliberate choice, and a refetch
  // moving the server's own price must not type over them.
  bool _touched = false;

  @override
  void didUpdateWidget(_AmountBox old) {
    super.didUpdateWidget(old);
    if (!_touched && widget.value.isEmpty && old.shown != widget.shown) {
      _c.text = '${widget.shown}';
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final invalid = widget.submitAttempted && _c.text.trim().isEmpty;
    final color = invalid ? AppTheme.danger : AppTheme.accent;
    return SizedBox(
      width: 96,
      child: Container(
        padding: const EdgeInsets.only(left: AppTheme.s8, right: AppTheme.s4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(AppTheme.rSmall),
          border: Border.all(
            color: color.withValues(alpha: invalid ? 0.7 : 0.35),
            width: invalid ? 1.4 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: TextField(
                controller: _c,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.right,
                onTap: () => _c.selection = TextSelection(
                  baseOffset: 0,
                  extentOffset: _c.text.length,
                ),
                onChanged: (v) {
                  _touched = true;
                  widget.onChanged(v);
                  // The red border reacts to what's in the box right now, so
                  // it has to repaint on every keystroke, not just when the
                  // parent happens to rebuild this widget.
                  setState(() {});
                },
                style: const TextStyle(color: AppTheme.heading, fontSize: 13),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(vertical: 6),
                ),
              ),
            ),
            Icon(Icons.edit_rounded, size: 13, color: color),
          ],
        ),
      ),
    );
  }
}

// ── Returning-guest suggestions ─────────────────────────────────────────────

/// "Total stays 3" / "Total revenue ₹12,400" pill under the picked guest.
class _GuestStatPill extends StatelessWidget {
  final String label;
  final String value;
  final bool filled;

  const _GuestStatPill({
    required this.label,
    required this.value,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = filled ? Colors.white : AppTheme.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: filled
            ? AppTheme.accent
            : AppTheme.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text.rich(
        TextSpan(
          style: TextStyle(
            color: fg,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
          children: [
            TextSpan(text: '$label  '),
            TextSpan(
              text: value,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

/// The dropdown itself — one row per match, each with the trail the web
/// list shows: phone, how many times they've stayed, when last, and whether
/// an ID document is already on file for them.
class _GuestSuggestions extends StatelessWidget {
  final List<GuestMatch> matches;
  final ValueChanged<GuestMatch> onPick;

  const _GuestSuggestions({required this.matches, required this.onPick});

  @override
  Widget build(BuildContext context) {
    if (matches.isEmpty) return const SizedBox.shrink();
    return NeuCard(
      padding: const EdgeInsets.symmetric(vertical: AppTheme.s4),
      shadow: AppTheme.extruded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final guest in matches)
            InkWell(
              onTap: () => onPick(guest),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.s12,
                  vertical: AppTheme.s8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      guest.name,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (guest.phone != null) guest.phone!,
                        '${guest.stayCount} ${guest.stayCount == 1 ? 'stay' : 'stays'}',
                        'revenue ${formatPrice(guest.totalBusiness)}',
                        if (guest.lastStayDate != null)
                          'last ${formatIsoDate(guest.lastStayDate)}',
                      ].join(' · '),
                      style: const TextStyle(
                        color: AppTheme.muted,
                        fontSize: 12,
                      ),
                    ),
                    if (guest.hasIdProofDocument) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${kIdProofTypes[guest.idProofType] ?? guest.idProofType ?? 'ID'} on file',
                        style: const TextStyle(
                          color: AppTheme.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── The rest of the party ───────────────────────────────────────────────────

/// Width of a guest card at which its [leading] fields plus the ID trio and
/// the delete button beside them (48) all fit on one row. More leading fields
/// (an address) need more room, so the single row starts later.
double _guestRowWide(int leading) => idProofOneLineWidth(leading) + 48;

const _kPartyTagWidth = 104.0;

/// Says which guest a row is — the web form's tag column. Beside the fields
/// when there is room to keep them on one line, above them otherwise.
class _PartyRow extends StatelessWidget {
  final Widget tag;
  final Widget child;

  /// Ends the tag line when the tag stacks above the fields (a guest's
  /// delete button) — beside the fields there is a column for it instead.
  final Widget? trailing;

  /// How many fields lead the ID trio on the row: sets when the tag may sit
  /// beside them rather than above.
  final int leading;

  const _PartyRow({
    required this.tag,
    required this.child,
    this.trailing,
    this.leading = 3,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth < _guestRowWide(leading) + _kPartyTagWidth + AppTheme.s8) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (trailing == null)
              tag
            else
              Row(children: [tag, const Spacer(), trailing!]),
            const SizedBox(height: AppTheme.s8),
            child,
          ],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Lined up with the field boxes, below the label line.
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: SizedBox(width: _kPartyTagWidth, child: tag),
          ),
          const SizedBox(width: AppTheme.s8),
          Expanded(child: child),
        ],
      );
    },
  );
}

/// "Primary", "Make primary" (tappable) or plain "Adult"/"Child".
class _PartyTag extends StatelessWidget {
  final String label;
  final bool filled;
  final VoidCallback? onTap;

  const _PartyTag(this.label, {this.filled = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = filled
        ? Colors.white
        : onTap != null
        ? AppTheme.sidebarBrand
        : AppTheme.muted;
    return Material(
      color: filled
          ? AppTheme.sidebarBrand
          : onTap != null
          ? AppTheme.sidebarBrandWash
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
        side: BorderSide(
          color: filled
              ? AppTheme.sidebarBrand
              : onTap != null
              ? AppTheme.sidebarBrandWashEdge
              : AppTheme.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 40,
          width: _kPartyTagWidth,
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onTap != null) ...[
                Icon(Icons.swap_vert_rounded, size: 14, color: color),
                const SizedBox(width: 2),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: 11.5,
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

/// The square red delete button that ends a guest's single row of fields,
/// lined up with the field boxes below the label line.
class _GuestDeleteButton extends StatelessWidget {
  final VoidCallback onPressed;

  /// Gap above, to sit level with the field boxes under their labels.
  final double top;

  const _GuestDeleteButton({required this.onPressed, this.top = 24});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: top),
    child: IconButton(
      icon: const Icon(Icons.delete_outline, size: 20),
      color: AppTheme.danger,
      tooltip: 'Remove guest',
      onPressed: onPressed,
      style: IconButton.styleFrom(
        backgroundColor: AppTheme.danger.withValues(alpha: 0.08),
        fixedSize: const Size(40, 40),
      ),
    ),
  );
}

class _GuestCard extends ConsumerStatefulWidget {
  final GuestDraft guest;
  final int index;
  final VoidCallback onRemove;
  final VoidCallback onChanged;

  /// A child's details are optional — the head count already holds them.
  final bool optionalName;

  /// Shows "Make primary" on an adult's card when set.
  final VoidCallback? onMakePrimary;

  const _GuestCard({
    this.onMakePrimary,
    super.key,
    required this.guest,
    required this.index,
    required this.onRemove,
    required this.onChanged,
    this.optionalName = false,
    this.addressColumn = false,
    this.bookingId,
  });

  /// Leaves the primary guest's address column empty on this row.
  final bool addressColumn;

  /// The stay being edited — where a co-guest's stored ID scan is read from.
  final int? bookingId;

  @override
  ConsumerState<_GuestCard> createState() => _GuestCardState();
}

class _GuestCardState extends ConsumerState<_GuestCard> {
  late final _name = TextEditingController(text: widget.guest.name);
  late final _phone = TextEditingController(text: widget.guest.phone);
  late final _number = TextEditingController(text: widget.guest.idProofNumber);
  late final _address = TextEditingController(text: widget.guest.address);

  @override
  void dispose() {
    _address.dispose();
    _name.dispose();
    _phone.dispose();
    _number.dispose();
    super.dispose();
  }

  /// A returning guest picked off the suggestions fills this row.
  void _pick(GuestMatch match) {
    setState(() {
      _name.text = widget.guest.name = match.name;
      _phone.text = widget.guest.phone = match.phone ?? '';
      _address.text = widget.guest.address = match.address ?? '';
      _number.text = widget.guest.idProofNumber = match.idProofNumber ?? '';
      // A type with no number or photo is refused on save.
      widget.guest.idProofType = _number.text.isEmpty
          ? null
          : match.idProofType;
      widget.guest.fromBookingId =
          match.hasIdProofDocument ? match.bookingId : null;
    });
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return NeuCard(
      shadow: AppTheme.subtle,
      padding: const EdgeInsets.all(AppTheme.s8),
      child: LayoutBuilder(
        builder: (context, outer) {
        final leading = widget.addressColumn ? 3 : 2;
        // Same test _PartyRow makes: the tag stacks above the fields.
        final stacked =
            outer.maxWidth <
            _guestRowWide(leading) + _kPartyTagWidth + AppTheme.s8;
        return _PartyRow(
        leading: leading,
        tag: widget.onMakePrimary != null
            ? _PartyTag('Make primary', onTap: widget.onMakePrimary)
            : _PartyTag(widget.optionalName ? 'Child' : 'Adult'),
        // Stacked: the delete button ends the tag line, top right of the card.
        trailing: stacked
            ? _GuestDeleteButton(onPressed: widget.onRemove, top: 0)
            : null,
        child: LayoutBuilder(
        builder: (context, box) {
          // Beside the tag the delete button ends the single row of fields;
          // stacked, it is up on the tag line instead.
          final wide = !stacked && box.maxWidth >= _guestRowWide(leading);
          final fields = _IdProofFields(
            leading: [
              _GuestSuggestField(
                minChars: 2,
                onPick: _pick,
                builder: (search, reopen) => NeuField(
                controller: _name,
                label: widget.optionalName ? 'Name (optional)' : 'Name',
                onTap: reopen,
                onChanged: (v) {
                  widget.guest.name = v;
                  // Retyped away from the pick: no longer that guest's ID.
                  if (widget.guest.fromBookingId != null) {
                    setState(() => widget.guest.fromBookingId = null);
                  }
                  search(v);
                },
                forceCapitalizeWords: true,
                dense: true,
                ),
              ),
              _GuestSuggestField(
                minChars: 3,
                onPick: _pick,
                builder: (search, reopen) => NeuField(
                  controller: _phone,
                  label: 'Mobile (optional)',
                  hint: '10-digit mobile',
                  keyboardType: TextInputType.phone,
                  maxLength: 10,
                  onTap: reopen,
                  onChanged: (v) {
                    widget.guest.phone = v;
                    search(v);
                  },
                  dense: true,
                ),
              ),
              if (widget.addressColumn)
                NeuField(
                  controller: _address,
                  label: 'Address',
                  maxLength: 500,
                  onChanged: (v) => widget.guest.address = v,
                  dense: true,
                ),
            ],
            type: widget.guest.idProofType,
            number: _number,
            onType: (t) {
              setState(() => widget.guest.idProofType = t);
              widget.onChanged();
            },
            // Straight onto the draft as it is typed. This used to be a
            // listener registered inside build(), which re-registered on every
            // rebuild and was never removed.
            onNumber: (v) => widget.guest.idProofNumber = v,
            file: widget.guest.idProofFile,
            onFile: (f) {
              setState(() => widget.guest.idProofFile = f);
              widget.onChanged();
            },
            onViewStored: widget.guest.fromBookingId != null
                ? () => openBookingIdProof(
                    context,
                    ref,
                    widget.guest.fromBookingId!,
                    title: 'ID proof · ${widget.guest.name}',
                  )
                : (widget.bookingId != null &&
                    widget.guest.id != null &&
                    widget.guest.hasDocument)
                ? () => openBookingIdProof(
                    context,
                    ref,
                    widget.bookingId!,
                    guestId: widget.guest.id,
                    title: 'ID proof · ${widget.guest.name}',
                  )
                : null,
          );
          if (!wide) return fields;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: fields),
              const SizedBox(width: AppTheme.s8),
              // Lined up with the field boxes, below the label line.
              _GuestDeleteButton(onPressed: widget.onRemove),
            ],
          );
        },
        ),
        );
        },
      ),
    );
  }
}

/// A field with the returning-guest list under it, for the extra guest rows.
class _GuestSuggestField extends ConsumerStatefulWidget {
  final int minChars;
  final ValueChanged<GuestMatch> onPick;
  final Widget Function(ValueChanged<String> search, VoidCallback reopen)
  builder;

  const _GuestSuggestField({
    required this.minChars,
    required this.onPick,
    required this.builder,
  });

  @override
  ConsumerState<_GuestSuggestField> createState() => _GuestSuggestFieldState();
}

class _GuestSuggestFieldState extends ConsumerState<_GuestSuggestField> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  Timer? _debounce;
  List<GuestMatch> _matches = [];
  int _token = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _search(String value) {
    _debounce?.cancel();
    final term = value.trim();
    final token = ++_token;
    if (term.length < widget.minChars) {
      _matches = [];
      _portal.hide();
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      final matches = await ref
          .read(bookingViewModelProvider.notifier)
          .searchGuests(term);
      if (!mounted || token != _token) return;
      setState(() => _matches = matches);
      matches.isEmpty ? _portal.hide() : _portal.show();
    });
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (_) => Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _portal.hide,
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: Alignment.bottomLeft,
              followerAnchor: Alignment.topLeft,
              offset: const Offset(0, AppTheme.s4),
              child: Align(
                alignment: Alignment.topLeft,
                child: Material(
                  color: Colors.transparent,
                  child: SizedBox(
                    width: _link.leaderSize?.width ?? 280,
                    child: _GuestSuggestions(
                      matches: _matches,
                      onPick: (match) {
                        _portal.hide();
                        _matches = [];
                        widget.onPick(match);
                      },
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        child: widget.builder(_search, () {
          if (_matches.isNotEmpty) _portal.show();
        }),
      ),
    );
  }
}

// ── Vehicles, on an edit only ────────────────────────────────────────────────

class _VehicleList extends StatelessWidget {
  final List<VehicleDraft> vehicles;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemove;
  final VoidCallback onChanged;

  const _VehicleList({
    required this.vehicles,
    required this.onAdd,
    required this.onRemove,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < vehicles.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s4),
            child: _VehicleCard(
              vehicle: vehicles[i],
              onRemove: () => onRemove(i),
              onChanged: onChanged,
            ),
          ),
        _AddButton(
          label: 'Add vehicle',
          onPressed: onAdd,
        ),
      ],
    );
  }
}

class _VehicleCard extends StatefulWidget {
  final VehicleDraft vehicle;
  final VoidCallback onRemove;
  final VoidCallback onChanged;

  const _VehicleCard({
    required this.vehicle,
    required this.onRemove,
    required this.onChanged,
  });

  @override
  State<_VehicleCard> createState() => _VehicleCardState();
}

class _VehicleCardState extends State<_VehicleCard> {
  late final _number = TextEditingController(text: widget.vehicle.number);

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final number = NeuField(
      controller: _number,
      label: 'Number',
      onChanged: (v) => widget.vehicle.number = v,
      dense: true,
    );
    final type = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Type',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: AppTheme.heading,
            fontWeight: FontWeight.w700,
            fontSize: RoomyForm.on(context) ? 13.5 : null,
          ),
        ),
        SizedBox(height: RoomyForm.on(context) ? 6 : AppTheme.s4),
        _typeDropdown(),
      ],
    );
    final delete = IconButton(
      icon: const Icon(Icons.delete_outline, size: 20),
      color: AppTheme.danger,
      tooltip: 'Remove vehicle',
      onPressed: widget.onRemove,
      style: IconButton.styleFrom(
        backgroundColor: AppTheme.danger.withValues(alpha: 0.08),
        fixedSize: const Size(40, 40),
      ),
    );
    // Desktop: number and type on one line (type's box is the field's height,
    // so aligning to the bottom lines it up under the label).
    return NeuCard(
      shadow: AppTheme.subtle,
      padding: const EdgeInsets.all(AppTheme.s8),
      child: AppTheme.isDesktop(context)
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: number),
                const SizedBox(width: AppTheme.s12),
                Expanded(child: type),
                const SizedBox(width: AppTheme.s8),
                delete,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                number,
                const SizedBox(height: AppTheme.s4),
                type,
                const SizedBox(height: AppTheme.s4),
                Align(alignment: Alignment.centerRight, child: delete),
              ],
            ),
    );
  }

  Widget _typeDropdown() {
    return SizedBox(
      height: RoomyForm.height(context, 40),
      child: NeuPressed(
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String?>(
            value: widget.vehicle.type,
            isExpanded: true,
            isDense: true,
            dropdownColor: AppTheme.bg,
            style: TextStyle(
              color: AppTheme.heading,
              fontSize: RoomyForm.fs(context, 14),
            ),
            hint: Text(
              'Type',
              style: TextStyle(
                color: AppTheme.muted,
                fontSize: RoomyForm.fs(context, 14),
              ),
            ),
            items: [
              for (final e in kVehicleTypes.entries)
                DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
            ],
            onChanged: (t) {
              setState(() => widget.vehicle.type = t);
              widget.onChanged();
            },
          ),
        ),
      ),
    );
  }
}

// ── The advance ─────────────────────────────────────────────────────────────

/// One row per way the money came in.
///
/// One row is the ordinary case and is all the desk ever sees until it needs
/// more. "+ Add another payment" is what turns a deposit into a split — part
/// cash, part UPI is the normal shape of one, and recording a single method
/// files the other half under a method it never used.
class _AdvanceCard extends StatelessWidget {
  final List<PaymentDraft> lines;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemove;
  final VoidCallback onChanged;
  final VoidCallback? onAmountEdited;
  final String? errorText;

  final bool canAdd;

  const _AdvanceCard({
    this.canAdd = true,
    required this.lines,
    required this.onAdd,
    required this.onRemove,
    required this.onChanged,
    this.onAmountEdited,
    this.errorText,
  });

  @override
  Widget build(BuildContext context) {
    return NeuCard(
      padding: const EdgeInsets.all(AppTheme.s8),
      child: Column(
        children: [
          for (var i = 0; i < lines.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s4),
              child: PaymentRow(
                key: ValueKey('advance-$i'),
                inline: true,
                onAmountEdited: i == 0 ? onAmountEdited : null,
                showLabels: i == 0,
                line: lines[i],
                // Nothing to remove down to on a single payment, so the bin is
                // dead there rather than gone — the row would jump sideways.
                onRemove: lines.length == 1 ? null : () => onRemove(i),
                onChanged: onChanged,
              ),
            ),
          if (errorText != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s4),
              child: Text(
                errorText!,
                style: const TextStyle(color: AppTheme.danger, fontSize: 12),
              ),
            ),
          if (canAdd && lines.length < 5)
            _AddButton(
              label: 'Add another payment',
              onPressed: onAdd,
            ),
        ],
      ),
    );
  }
}

/// The right-hand summary's title, in the same voice as the form's own section
/// heads.
class _SummaryHeading extends StatelessWidget {
  const _SummaryHeading();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(left: 2, bottom: AppTheme.s8),
      child: Row(
        children: [
          Icon(Icons.receipt_long_rounded, size: 18, color: AppTheme.navbar),
          SizedBox(width: AppTheme.s8),
          Text(
            'PRICE SUMMARY',
            style: TextStyle(
              color: AppTheme.navbar,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}

/// Stands in for the price card until a room is chosen, so the form does not
/// shift sideways the moment one is picked.
class _SummaryPlaceholder extends StatelessWidget {
  const _SummaryPlaceholder();

  @override
  Widget build(BuildContext context) {
    return NeuCard(
      padding: const EdgeInsets.all(AppTheme.s16),
      shadow: AppTheme.subtle,
      child: const Text(
        'Choose dates and a room, and the price appears here as you fill in the booking.',
        style: TextStyle(color: AppTheme.muted, fontSize: 13, height: 1.4),
      ),
    );
  }
}
