import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image_picker/image_picker.dart' show XFile;

import '../../domain/models/asset.dart';
import '../../domain/models/bar.dart';
import '../../domain/models/booking_edit.dart';
import '../../domain/models/booking.dart';
import '../../domain/models/category.dart';
import '../../domain/models/checkout_policy.dart';
import '../../domain/models/saved_quotation.dart';
import '../../domain/models/credit.dart';
import '../../domain/models/customer.dart';
import '../../domain/models/draft.dart';
import '../../domain/models/enquiry.dart';
import '../../domain/models/event_booking.dart';
import '../../domain/models/accounts.dart';
import '../../domain/models/payroll.dart';
import '../../domain/models/channel_manager.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/food_order.dart';
import '../../domain/models/guest_match.dart';
import '../../domain/models/housekeeping.dart';
import '../../domain/models/income.dart';
import '../../domain/models/inventory.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/invoice_window.dart';
import '../../domain/models/json.dart';
import '../../domain/models/overstay.dart';
import '../../domain/models/laundry.dart';
import '../../domain/models/lodge_service.dart';
import '../../domain/models/me.dart';
import '../../domain/models/menu.dart';
import '../../domain/models/quote.dart';
import '../../domain/models/report.dart';
import '../../domain/models/room.dart';
import '../../domain/models/scanned_guest.dart';
import '../../domain/models/season.dart';
import '../../domain/models/session.dart';
import '../../domain/models/staff.dart';
import '../../domain/models/staff_alert.dart';
import '../../domain/models/switchable_charge_listing.dart';
import '../../domain/models/tape_chart.dart';

/// Every endpoint the app talks to, in one place.
///
/// Same server as the web front desk, so paths mirror backend/src/app.js
/// exactly. Where the two clients call the same route they must send the same
/// shape — a rule already earned once: POST /bookings runs through the ID-proof
/// upload middleware, so its body has to be a form even when no document is
/// attached, and a JSON body there is simply rejected.
///
/// Hand-written rather than Retrofit-generated; see the note in pubspec.yaml.
/// The shape is the same either way — one class, one method per endpoint, and
/// nothing above data/ knows Dio exists.
class ApiService {
  final Dio _dio;

  ApiService(this._dio);

  // ===== AUTH =====

  /// Staff sign-in. OWNER, RECEPTION and KITCHEN come through this door;
  /// SUPERADMIN has a separate one this app does not offer.
  Future<Session> login(Credentials credentials) async {
    final res = await _dio.post(
      '/auth/login',
      data: credentials.toJson(),
      // Asks the server to keep this device signed in. Not from a browser.
      options: kIsWeb ? null : Options(headers: {'X-Client': 'app'}),
    );
    return Session.fromJson(_map(res.data));
  }

  /// Ends this device's stay-signed-in session on the server.
  Future<void> logout(String refreshToken) async {
    await _dio.post('/auth/logout', data: {'refreshToken': refreshToken});
  }

  /// No OTP — resets the password for whoever's phone or email is given, the
  /// same door the web login's "Forgot password?" link uses.
  Future<void> forgotPassword({
    required String identifier,
    required String newPassword,
  }) async {
    await _dio.post(
      '/auth/forgot-password',
      data: {'identifier': identifier, 'newPassword': newPassword},
    );
  }

  // ===== SESSION =====

  /// Who is signed in, and what this property is.
  /// A request the app may send again if its reply is lost carries a key, so
  /// the server can tell a repeat from a new request (see the server's
  /// middleware/idempotency.js). The same key goes with the copy saved for
  /// replay, so the two are recognised as one.
  Options? _keyed(String? key) =>
      key == null ? null : Options(headers: {'Idempotency-Key': key});

  /// Everything a device needs to keep running with no network: rooms and
  /// rates, seasons, GST slabs, the check-out policy and the room chart. Read
  /// by anyone who can take a booking.
  Future<Map<String, dynamic>> syncBootstrap() async {
    final res = await _dio.get('/sync/bootstrap');
    return _map(res.data);
  }

  Future<Me> me() async {
    final res = await _dio.get('/me');
    return Me.fromJson(_map(res.data));
  }

  /// Step 1 of changing a password: the server checks [currentPassword] and
  /// texts a 6-digit code to the account's phone over WhatsApp. Answers with
  /// the masked phone and when the code expires, for the confirmation step.
  Future<Map<String, dynamic>> sendPasswordOtp(String currentPassword) async {
    final res = await _dio.post(
      '/me/password/otp',
      data: {'currentPassword': currentPassword},
    );
    return _map(res.data);
  }

  /// Step 2: the current password again, the new one, and the code just
  /// texted. All three travel together so a stolen code alone is useless.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
    required String otp,
  }) async {
    await _dio.patch(
      '/me/password',
      data: {
        'currentPassword': currentPassword,
        'newPassword': newPassword,
        'otp': otp,
      },
    );
  }

  /// What an owner may edit about their own property. Answers with the whole
  /// `/me` payload; only the lodge half of it has changed.
  Future<Me> updateMyLodge(Map<String, dynamic> body) async {
    final res = await _dio.patch('/me/lodge', data: body);
    return Me.fromJson(_map(res.data));
  }

  /// Per-property switches (owner-only): which WhatsApp messages go out by
  /// themselves (`waAuto*` = true) and which the desk sends by hand.
  Future<Map<String, dynamic>> mySettings() async {
    final res = await _dio.get('/me/settings');
    return _map(res.data);
  }

  Future<Map<String, dynamic>> updateMySettings(Map<String, bool> body) async {
    final res = await _dio.patch('/me/settings', data: body);
    return _map(res.data);
  }

  /// Upload or replace the property's logo — [form] carries one file under
  /// the field name 'logo', the shape `logoUpload` middleware expects.
  Future<Me> updateMyLodgeLogo(FormData form) async {
    final res = await _dio.put('/me/lodge/logo', data: form);
    return Me.fromJson(_map(res.data));
  }

  /// Upload or replace the public page's hero image — field name 'heroImage'.
  Future<Me> updateMyLodgeHeroImage(FormData form) async {
    final res = await _dio.put('/me/lodge/hero-image', data: form);
    return Me.fromJson(_map(res.data));
  }

  Future<Me> removeMyLodgeHeroImage() async {
    final res = await _dio.delete('/me/lodge/hero-image');
    return Me.fromJson(_map(res.data));
  }

  Future<Me> removeMyLodgeLogo() async {
    final res = await _dio.delete('/me/lodge/logo');
    return Me.fromJson(_map(res.data));
  }

  // ===== BOOKINGS =====

  /// Rooms free across the whole range. The server excludes anything already
  /// booked over those nights — availability is never decided on the phone.
  Future<AvailableRooms> availableRooms({
    required String checkInDate,
    required String? checkOutDate,
  }) async {
    final res = await _dio.get(
      '/bookings/available-rooms',
      queryParameters: {
        'checkInDate': checkInDate,
        if (checkOutDate != null) 'checkOutDate': checkOutDate,
      },
    );
    return AvailableRooms.fromJson(_map(res.data));
  }

  /// What a stay costs. Re-fetched on every change to the room, the dates, the
  /// extras or the agreed rate, because any of them can move the total in ways
  /// the client cannot work out for itself.
  Future<Quote> priceQuote({
    required int roomId,
    required String checkInDate,
    required String? checkOutDate,
    String? chargeIds,
    num? basePriceOverride,
    num? discountAmount,
    List<int>? bedIds,
  }) async {
    final res = await _dio.get(
      '/bookings/price-quote',
      queryParameters: {
        'roomId': roomId,
        'checkInDate': checkInDate,
        if (checkOutDate != null) 'checkOutDate': checkOutDate,
        if (chargeIds != null && chargeIds.isNotEmpty) 'chargeIds': chargeIds,
        if (basePriceOverride != null) 'basePriceOverride': basePriceOverride,
        if (discountAmount != null) 'discountAmount': discountAmount,
        if (bedIds != null && bedIds.isNotEmpty) 'bedIds': bedIds.join(','),
      },
    );
    return Quote.fromJson(_map(res.data));
  }

  /// The multi-room variant of [priceQuote] — one call pricing every room on
  /// the booking at once, [rooms] JSON-encoded the way the server's `rooms[]`
  /// schema expects (see MultiRoomLogic.roomsPayload).
  Future<MultiRoomQuote> multiRoomPriceQuote({
    required List<Map<String, dynamic>> rooms,
    required String checkInDate,
    required String? checkOutDate,
    num? discountAmount,
  }) async {
    final res = await _dio.get(
      '/bookings/price-quote',
      queryParameters: {
        'rooms': jsonEncode(rooms),
        'checkInDate': checkInDate,
        if (checkOutDate != null) 'checkOutDate': checkOutDate,
        if (discountAmount != null) 'discountAmount': discountAmount,
      },
    );
    return MultiRoomQuote.fromJson(_map(res.data));
  }

  /// The price simulator's own fetch: a line-by-line breakdown for a room
  /// and a stay with no booking attached — see pricing.routes.js's /simulate.
  Future<PriceSimulation> simulatePrice({
    required int roomId,
    required String date,
    required String toDate,
    String? chargeIds,
  }) async {
    final res = await _dio.get(
      '/pricing/simulate',
      queryParameters: {
        'roomId': roomId,
        'date': date,
        'toDate': toDate,
        if (chargeIds != null && chargeIds.isNotEmpty) 'chargeIds': chargeIds,
      },
    );
    return PriceSimulation.fromJson(_map(res.data));
  }

  // ── Saved quotations (/quotations) ───────────────────────────────────────

  /// Keeps a quotation. Sends only the choices (room, nights, extras) — the
  /// server prices them again, so what is stored is the rate card's answer.
  Future<SavedQuotation> saveQuotation({
    String? guestName,
    String? guestPhone,
    required List<Map<String, dynamic>> rooms,
  }) async {
    final res = await _dio.post(
      '/quotations',
      data: {
        if (guestName != null && guestName.trim().isNotEmpty) 'guestName': guestName.trim(),
        if (guestPhone != null && guestPhone.isNotEmpty) 'guestPhone': guestPhone,
        'rooms': rooms,
      },
    );
    return SavedQuotation.fromJson(_map(res.data));
  }

  /// Keeps an event / food / bar quotation. [body] carries `kind` and only the
  /// choices; the server prices them.
  Future<SavedQuotation> saveKindQuotation(Map<String, dynamic> body) async =>
      SavedQuotation.fromJson(_map((await _dio.post('/quotations', data: body)).data));

  /// Uploads the PDF the desk just built and returns the link a guest can open
  /// without logging in (valid 30 days; sharing again replaces it).
  Future<String> shareQuotationLink(int id, Uint8List pdfBytes, String filename) async {
    final form = FormData.fromMap({'quotation': MultipartFile.fromBytes(pdfBytes, filename: filename, contentType: DioMediaType('application', 'pdf'))});
    final res = await _dio.post('/quotations/$id/share', data: form);
    return _map(res.data)['link']?.toString() ?? '';
  }

  /// Sends the quotation to the guest from the server (the approved WhatsApp
  /// template), with a link to the uploaded PDF. Returns the number it went to.
  /// A 503 means the template is not set up for this property.
  Future<String> sendQuotationWhatsApp(int id, Uint8List pdfBytes, String filename, {String? phone}) async {
    final form = FormData.fromMap({
      'quotation': MultipartFile.fromBytes(pdfBytes, filename: filename, contentType: DioMediaType('application', 'pdf')),
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
    });
    final res = await _dio.post('/quotations/$id/share/whatsapp', data: form);
    return _map(res.data)['phone']?.toString() ?? '';
  }

  Future<List<SavedQuotation>> savedQuotations({String? state, String? q, String? kind}) async {
    final res = await _dio.get(
      '/quotations',
      queryParameters: {
        if (kind != null) 'kind': kind,
        if (state != null) 'state': state,
        if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      },
    );
    return ((_map(res.data)['quotations'] as List?) ?? const [])
        .map((e) => SavedQuotation.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<SavedQuotation> savedQuotation(int id) async =>
      SavedQuotation.fromJson(_map((await _dio.get('/quotations/$id')).data));

  Future<void> deleteSavedQuotation(int id) async {
    await _dio.delete('/quotations/$id');
  }

  /// A zero [bookingId] means "not known" and is left out.
  Future<void> markQuotationBooked(int id, int bookingId, {bool room = true}) async {
    await _dio.patch('/quotations/$id', data: {
      'status': 'BOOKED',
      if (bookingId > 0) room ? 'bookingId' : 'refId': bookingId,
    });
  }

  /// The bed picker's own fetch, for a dormitory room and a chosen stay —
  /// which beds are free, and whether the whole room can still be bought out.
  Future<AvailableBeds> availableBeds({
    required int roomId,
    required String checkInDate,
    required String? checkOutDate,
  }) async {
    final res = await _dio.get(
      '/bookings/available-beds',
      queryParameters: {
        'roomId': roomId,
        'checkInDate': checkInDate,
        if (checkOutDate != null) 'checkOutDate': checkOutDate,
      },
    );
    return AvailableBeds.fromJson(_map(res.data));
  }

  /// The register, over a date range.
  ///
  /// A date range and nothing else — the controller reads fromDate and toDate
  /// and no other filter, so the status this used to send was accepted by Dio,
  /// ignored by the server, and made every chip show the same list. Status is a
  /// question about rows already in hand, and is answered in the view model.
  Future<List<Booking>> bookings({
    String? fromDate,
    String? toDate,
  }) async {
    final res = await _dio.get(
      '/bookings',
      queryParameters: {
        if (fromDate != null) 'fromDate': fromDate,
        if (toDate != null) 'toDate': toDate,
      },
    );
    final body = _map(res.data);
    return (body['bookings'] as List? ?? [])
        .map((e) => Booking.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<BookingEdit>> bookingEdits(int id) async {
    final res = await _dio.get('/bookings/$id/edits');
    return [
      for (final e in (_map(res.data)['edits'] as List? ?? []))
        BookingEdit.fromJson(e as Map<String, dynamic>),
    ];
  }

  Future<Booking> booking(int id) async {
    final res = await _dio.get('/bookings/$id');
    return Booking.fromJson(_map(res.data)['booking'] as Map<String, dynamic>);
  }

  /// Today's arrivals, due soon or already overdue — feeds the staff alerts
  /// bell's "Arrivals today" section.
  Future<List<CheckAlert>> checkinAlerts() async {
    final res = await _dio.get('/bookings/checkin-alerts');
    final body = _map(res.data);
    return (body['alerts'] as List? ?? [])
        .map((e) => CheckAlert.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Rooms whose check-out is due soon or already overdue — the bell's
  /// "Check-outs" section.
  Future<List<CheckAlert>> checkoutAlerts() async {
    final res = await _dio.get('/bookings/checkout-alerts');
    final body = _map(res.data);
    return (body['alerts'] as List? ?? [])
        .map((e) => CheckAlert.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Rooms where a guest overstays into the next guest's booking.
  Future<List<OverstayConflict>> overstayConflicts() async {
    final res = await _dio.get('/bookings/overstay-conflicts');
    final body = _map(res.data);
    return (body['conflicts'] as List? ?? [])
        .map((e) => OverstayConflict.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Guests this property has had before, matched on a partly-typed name —
  /// the same lookup the web booking form's own typeahead runs.
  Future<List<GuestMatch>> searchGuests(String query) async {
    final res = await _dio.get(
      '/bookings/guest-search',
      queryParameters: {'q': query},
    );
    final body = _map(res.data);
    return (body['guests'] as List? ?? [])
        .map((e) => GuestMatch.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// The tape chart's own fetch: every active room plus every stay, draft and
  /// cancellation touching [startDate, endDate) in one call, rather than the
  /// setup screen's room list and the register's own fetch composed together.
  Future<TapeChartData> tapeChart({
    required String startDate,
    required String endDate,
  }) async {
    final res = await _dio.get(
      '/bookings/tape-chart',
      queryParameters: {'startDate': startDate, 'endDate': endDate},
    );
    return TapeChartData.fromJson(_map(res.data));
  }

  /// AI reads ID card photos (many at once) and answers who is on them.
  /// Slow on purpose-built timeouts: ten cards is one long call.
  Future<List<ScannedGuest>> scanIds(List<XFile> photos) async {
    final form = FormData();
    for (final p in photos) {
      form.files.add(
        MapEntry(
          'images',
          MultipartFile.fromBytes(await p.readAsBytes(), filename: p.name),
        ),
      );
    }
    final res = await _dio.post(
      '/bookings/scan-id',
      data: form,
      options: Options(
        sendTimeout: const Duration(seconds: 120),
        receiveTimeout: const Duration(seconds: 120),
      ),
    );
    return (_map(res.data)['guests'] as List? ?? [])
        .map((e) => ScannedGuest.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Form C particulars of a stay's foreign guests.
  Future<List<Map<String, dynamic>>> formC(int bookingId) async {
    final res = await _dio.get('/formc/bookings/$bookingId');
    return (_map(res.data)['guests'] as List? ?? []).cast<Map<String, dynamic>>();
  }

  /// Replaces them with [guests] (an empty list clears them).
  Future<List<Map<String, dynamic>>> saveFormC(int bookingId, List<Map<String, dynamic>> guests) async {
    final res = await _dio.put('/formc/bookings/$bookingId', data: {'guests': guests});
    return (_map(res.data)['guests'] as List? ?? []).cast<Map<String, dynamic>>();
  }

  /// Take a booking. Multipart, for the reason in the class comment.
  Future<Booking> createBooking(FormData form, {String? idempotencyKey}) async {
    final res = await _dio.post('/bookings', data: form, options: _keyed(idempotencyKey));
    final body = _map(res.data);
    // The controller answers with the created row directly on this route,
    // rather than the {booking} envelope the read endpoints use.
    final booking = body['booking'];
    return Booking.fromJson(
      (booking is Map<String, dynamic> ? booking : body),
    );
  }

  Future<Booking> checkIn(int id, FormData form, {String? idempotencyKey}) async {
    final res = await _dio.patch('/bookings/$id/check-in', data: form, options: _keyed(idempotencyKey));
    return Booking.fromJson(_map(res.data)['booking'] as Map<String, dynamic>);
  }

  /// Rooms free for an edit — the same shape [availableRooms] answers, but
  /// asked against this booking's own occupancy excluded, so the room it is
  /// already in reads as free rather than conflicting with itself.
  Future<AvailableRooms> availableRoomsForBooking(
    int bookingId, {
    required String? checkOutDate,
    String? checkInDate,
  }) async {
    final res = await _dio.get(
      '/bookings/$bookingId/available-rooms',
      queryParameters: {
        if (checkOutDate != null) 'checkOutDate': checkOutDate,
        if (checkInDate != null && checkInDate.isNotEmpty)
          'checkInDate': checkInDate,
      },
    );
    return AvailableRooms.fromJson(_map(res.data));
  }

  /// Correct a booking already on file — any of its fields, independently.
  /// Multipart for the same reason [createBooking] is: an ID proof scan can
  /// ride along with it.
  Future<Booking> updateBooking(int id, FormData form) async {
    final res = await _dio.patch('/bookings/$id', data: form);
    return Booking.fromJson(_map(res.data)['booking'] as Map<String, dynamic>);
  }

  /// [updateBooking] that also reports the invoice restatement (extra
  /// collected / refund due) when the stay was billed.
  Future<BookingRevision> reviseBooking(int id, FormData form) async {
    final res = await _dio.patch('/bookings/$id', data: form);
    return BookingRevision.fromJson(_map(res.data));
  }

  /// Dates a billed stay may move within; null if it has no issued invoice.
  Future<InvoiceEditWindow?> invoiceEditWindow(int id) async {
    final res = await _dio.get('/bookings/$id/edit-window');
    return InvoiceEditWindow.fromResponse(_map(res.data));
  }

  Future<PastWindow> pastWindow(String billingSide) async {
    final res = await _dio.get(
      '/bookings/past-window',
      queryParameters: {'billingSide': billingSide},
    );
    return PastWindow.fromResponse(_map(res.data));
  }

  /// Record a stay that already happened — saved checked out and billed.
  Future<int> createPastBooking(FormData form) async {
    final res = await _dio.post('/bookings/past', data: form);
    return asInt(_map(res.data)['id']);
  }

  /// Whether the guest has stayed past the booked nights. Asked before every
  /// checkout — a guest who left on time answers overstayNights 0 and the desk
  /// is never detained.
  Future<Overstay> overstay(int id) async {
    final res = await _dio.get('/bookings/$id/overstay');
    return Overstay.fromJson(
      _map(res.data)['overstay'] as Map<String, dynamic>,
    );
  }

  /// "Yes, bill the extra nights": moves this overstaying room's check-out to
  /// today (re-priced server-side) so the nights land on the bill.
  Future<void> extendOverstay(int id, int roomId, String checkOutDate) async {
    await _dio.patch(
      '/bookings/$id/rooms/$roomId/extend-overstay',
      data: {'checkOutDate': checkOutDate},
    );
  }

  Future<Booking> checkOut(int id, Map<String, dynamic> body) async {
    final res = await _dio.patch('/bookings/$id/check-out', data: body);
    return Booking.fromJson(_map(res.data)['booking'] as Map<String, dynamic>);
  }

  /// One room of a multi-room stay, on its own — it has its own dates, so each
  /// is asked about separately.
  Future<Overstay> roomOverstay(int id, int roomId) async {
    final res = await _dio.get('/bookings/$id/rooms/$roomId/overstay');
    return Overstay.fromJson(
      _map(res.data)['overstay'] as Map<String, dynamic>,
    );
  }

  Future<Booking> checkOutRoom(
    int id,
    int roomId,
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.patch(
      '/bookings/$id/rooms/$roomId/check-out',
      data: body,
    );
    return Booking.fromJson(_map(res.data)['booking'] as Map<String, dynamic>);
  }

  /// The primary guest's uploaded ID proof — an image or a PDF, whichever
  /// they handed over at check-in. Raw bytes plus the content type the
  /// server sent, so the viewer can tell a photo from a scanned PDF.
  Future<Response<List<int>>> idProof(int bookingId) => _dio.get<List<int>>(
    '/bookings/$bookingId/id-proof',
    options: Options(responseType: ResponseType.bytes),
  );

  Future<Response<List<int>>> guestIdProof(int bookingId, int guestId) =>
      _dio.get<List<int>>(
        '/bookings/$bookingId/guests/$guestId/id-proof',
        options: Options(responseType: ResponseType.bytes),
      );

  /// Call off a reservation nobody came for.
  ///
  /// The UPDATE behind it matches `status = 'BOOKED'` — a stay that has
  /// already been checked in cannot be cancelled, only checked out. The
  /// server answers 409 in that case rather than silently doing nothing.
  /// [body] settles whatever advance was on file: a refund back to the
  /// guest, or — on a stay that held none — a charge taken on the spot.
  Future<Booking> cancelBooking(int id, [Map<String, dynamic>? body]) async {
    final res = await _dio.patch('/bookings/$id/cancel', data: body);
    return Booking.fromJson(_map(res.data)['booking'] as Map<String, dynamic>);
  }

  /// Send the guest their booking confirmation on WhatsApp. Answers with the
  /// server's outcome: `status` is 'sent', 'failed' (with `error`) or
  /// 'skipped' (not configured, no number).
  Future<Map<String, dynamic>> sendBookingWhatsApp(int id) async {
    final res = await _dio.post('/bookings/$id/send-whatsapp');
    return Map<String, dynamic>.from(_map(res.data)['whatsapp'] as Map);
  }

  // ===== BOOKING DRAFTS =====

  /// Every parked booking on this property — the same list the web drafts
  /// panel draws from.
  Future<List<BookingDraft>> drafts() async {
    final res = await _dio.get('/bookings/drafts');
    final body = _map(res.data);
    return (body['drafts'] as List? ?? [])
        .map((e) => BookingDraft.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<BookingDraft> draft(int id) async {
    final res = await _dio.get('/bookings/drafts/$id');
    return BookingDraft.fromJson(
      _map(res.data)['draft'] as Map<String, dynamic>,
    );
  }

  Future<BookingDraft> createDraft(Map<String, dynamic> form) async {
    final res = await _dio.post('/bookings/drafts', data: {'form': form});
    return BookingDraft.fromJson(
      _map(res.data)['draft'] as Map<String, dynamic>,
    );
  }

  Future<BookingDraft> updateDraft(int id, Map<String, dynamic> form) async {
    final res = await _dio.put('/bookings/drafts/$id', data: {'form': form});
    return BookingDraft.fromJson(
      _map(res.data)['draft'] as Map<String, dynamic>,
    );
  }

  Future<void> deleteDraft(int id) async {
    await _dio.delete('/bookings/drafts/$id');
  }

  // ===== BILLING =====

  /// Stays that have checked out and have no bill yet.
  Future<List<BillableStay>> billingQueue() async {
    final res = await _dio.get('/billing/queue');
    return (_map(res.data)['bookings'] as List? ?? [])
        .map((e) => BillableStay.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Functions that are over (or marked complete) and have no bill yet.
  Future<List<EventBooking>> eventBillingQueue() async {
    final res = await _dio.get('/billing/event-queue');
    return (_map(res.data)['events'] as List? ?? [])
        .map((e) => EventBooking.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// What the bill will say. Re-fetched when the overstay decision changes,
  /// because adding that charge can move a night into a different GST band and
  /// change the rounding — the totals are never adjusted on the phone.
  Future<BillPreview> previewBill(
    int bookingId, {
    bool includeLateCheckout = true,
    num discountAmount = 0,
    String? discountReason,
    BillSettle? settle,
    List<Map<String, dynamic>> extraCharges = const [],
  }) async {
    final res = await _dio.get(
      '/billing/bookings/$bookingId/preview',
      queryParameters: {
        'includeLateCheckout': includeLateCheckout,
        if (extraCharges.isNotEmpty) 'extraCharges': jsonEncode(extraCharges),
        // Priced as if the guest left now: the bill that is also their checkout.
        if (settle != null) ...{
          'settle': 1,
          if (settle.roomId != null) 'roomId': settle.roomId,
        },
        if (discountAmount > 0) ...{
          'discountAmount': discountAmount,
          'discountReason': (discountReason ?? '').trim(),
        },
      },
    );
    return BillPreview.fromJson(_map(res.data));
  }

  /// Cut the bill. This burns a serial and cannot be undone — only voided.
  Future<Invoice> issueInvoice(
    int bookingId,
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.post(
      '/billing/bookings/$bookingId/invoice',
      data: body,
    );
    final map = _map(res.data);
    final invoice = map['invoice'];
    return Invoice.fromJson(
      invoice is Map<String, dynamic> ? invoice : map,
    );
  }

  /// Check the guest out and bill them in one step.
  ///
  /// The server refuses the standalone check-out (409 "Check-out now happens
  /// with the bill"), so this is the only way a stay ends: the booking leaves
  /// CHECKED_IN only if this whole request succeeds. With [roomId] and other
  /// rooms staying, only that room pays and leaves — no invoice yet, `mode` is
  /// 'ROOM'. Otherwise the final invoice is written, `mode` is 'FINAL'.
  Future<SettleResult> settleCheckout(
    int bookingId,
    Map<String, dynamic> body, {
    int? roomId,
    String? idempotencyKey,
  }) async {
    final res = await _dio.post(
      roomId == null
          ? '/billing/bookings/$bookingId/settle-checkout'
          : '/billing/bookings/$bookingId/rooms/$roomId/settle-checkout',
      data: body,
      options: _keyed(idempotencyKey),
    );
    final map = _map(res.data);
    final invoice = map['invoice'];
    return SettleResult(
      mode: map['mode']?.toString() ?? 'FINAL',
      invoice: invoice is Map<String, dynamic> ? Invoice.fromJson(invoice) : null,
    );
  }

  /// Tables, rooms, and takeaways holding delivered food nobody has paid for.
  /// Free-text extras billed here before, most-used first, each with the price it
  /// was last billed at: one-tap suggestions in the extra-charges editor.
  Future<List<Map<String, dynamic>>> extraChargeSuggestions({bool bar = false}) async {
    final res = await _dio.get(bar ? '/bar/extra-charge-suggestions' : '/billing/extra-charge-suggestions');
    return [
      for (final s in (_map(res.data)['suggestions'] as List? ?? const []))
        {'label': (s as Map)['label'].toString(), 'amount': (s['amount'] as num)},
    ];
  }

  Future<List<FoodTab>> foodTabs() async {
    final res = await _dio.get('/billing/food-tabs');
    return (_map(res.data)['tabs'] as List? ?? [])
        .map((e) => FoodTab.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// What a food bill will say. `tab` is the opaque id the queue row itself
  /// carries — "table-3", "room-12", "counter-88" — passed straight through.
  Future<FoodBillPreview> previewFoodBill(
    String tab, {
    num discountAmount = 0,
    List<Map<String, dynamic>> extraCharges = const [],
  }) async {
    final res = await _dio.get(
      '/billing/food-tabs/${Uri.encodeComponent(tab)}/preview',
      queryParameters: {
        if (discountAmount > 0) 'discountAmount': discountAmount,
        if (extraCharges.isNotEmpty) 'extraCharges': jsonEncode(extraCharges),
      },
    );
    return FoodBillPreview.fromJson(_map(res.data));
  }

  /// Everyone checked in right now — the destination list AddToRoomDialog
  /// offers when a table or takeaway order is moved onto a room bill.
  Future<List<InHouseGuest>> inHouseGuests() async {
    final res = await _dio.get('/billing/food-tabs/in-house-guests');
    return (_map(res.data)['guests'] as List? ?? [])
        .map((e) => InHouseGuest.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Moves a table or takeaway tab's delivered, unbilled food onto
  /// [bookingId]'s stay bill — same as OrdersPanel.jsx's own
  /// `AddToRoomDialog.confirmAdd`.
  Future<void> addFoodTabToRoom(String tab, int bookingId, {num discountAmount = 0}) async {
    await _dio.post(
      '/billing/food-tabs/${Uri.encodeComponent(tab)}/add-to-room',
      data: {'bookingId': bookingId, if (discountAmount > 0) 'discountAmount': discountAmount},
    );
  }

  /// Close one tab — sweeps every delivered order on it into one document.
  Future<Invoice> issueFoodInvoice(
    String tab,
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.post('/billing/food-tabs/${Uri.encodeComponent(tab)}/invoice', data: body);
    final map = _map(res.data);
    final invoice = map['invoice'];
    return Invoice.fromJson(
      invoice is Map<String, dynamic> ? invoice : map,
    );
  }

  /// What a standalone service bill will say, for the selected completed
  /// usages — mirrors Billing.jsx's own `/billing/services/preview?ids=`.
  Future<ServiceBillPreview> previewServiceBill(List<int> usageIds) async {
    final res = await _dio.get(
      '/billing/services/preview',
      queryParameters: {'ids': usageIds.join(',')},
    );
    return ServiceBillPreview.fromJson(_map(res.data));
  }

  /// Bill the selected completed service usages on their own document.
  Future<Invoice> issueServiceInvoice(
    List<int> usageIds,
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.post(
      '/billing/services/invoice',
      data: {...body, 'usageIds': usageIds},
    );
    final map = _map(res.data);
    final invoice = map['invoice'];
    return Invoice.fromJson(
      invoice is Map<String, dynamic> ? invoice : map,
    );
  }

  /// Charges the selected, completed services to [bookingId]'s room bill
  /// instead of billing them on their own.
  Future<void> addServicesToRoom(List<int> usageIds, int bookingId) async {
    await _dio.post(
      '/billing/services/add-to-room',
      data: {'usageIds': usageIds, 'bookingId': bookingId},
    );
  }

  /// Bills already issued.
  /// [stream] narrows to 'services' or 'laundry' bills, filtered by the server.
  Future<List<Invoice>> invoices({String? from, String? to, String? stream}) async {
    // With both dates the server returns every bill of those days; without
    // them, only the latest 200.
    final res = await _dio.get(
      '/billing/invoices',
      queryParameters: {
        if (from != null && to != null) 'from': from,
        if (from != null && to != null) 'to': to,
        if (stream != null) 'stream': stream,
      },
    );
    return (_map(res.data)['invoices'] as List? ?? [])
        .map((e) => Invoice.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Where the next bill and the next advance receipt continue from — same
  /// GET /billing/series BillNumberingPanel.jsx reads, returning `{ final,
  /// advance }`.
  Future<Map<String, BillSeries>> billingSeries() async {
    final map = _map((await _dio.get('/billing/series')).data);
    return {
      for (final key in ['final', 'food', 'service', 'laundry', 'advance'])
        if (map[key] != null)
          key: BillSeries.fromJson(map[key] as Map<String, dynamic>),
    };
  }

  /// Sets where [series] ('FINAL' or 'ADVANCE') continues from.
  Future<BillSeries> updateBillingSeries(String series, int nextNumber) async {
    final res = await _dio.patch(
      '/billing/series/$series',
      data: {'nextNumber': nextNumber},
    );
    return BillSeries.fromJson(_map(res.data));
  }

  Future<Invoice> invoice(int id) async {
    final res = await _dio.get('/billing/invoices/$id');
    final map = _map(res.data);
    final invoice = map['invoice'];
    return Invoice.fromJson(
      invoice is Map<String, dynamic> ? invoice : map,
    );
  }

  /// Cancel a bill that should not have been issued. The document stays on
  /// file marked void — a serial is never reused and a row is never deleted.
  Future<Invoice> voidInvoice(int id, String reason) async {
    final res = await _dio.post(
      '/billing/invoices/$id/void',
      data: {'reason': reason},
    );
    final map = _map(res.data);
    final invoice = map['invoice'];
    return Invoice.fromJson(
      invoice is Map<String, dynamic> ? invoice : map,
    );
  }

  /// Send the already-built bill PDF to the guest on WhatsApp. The server
  /// stores it behind a link and texts that link through an approved
  /// template — nothing here opens the device's own WhatsApp or asks for an
  /// attachment. [phone] overrides the number on file for this one send;
  /// left null, the server falls back to the guest's own number.
  Future<WhatsAppShareResult> shareInvoiceWhatsApp(
    int invoiceId,
    Uint8List pdfBytes,
    String filename, {
    String? phone,
  }) async {
    final form = FormData.fromMap({
      'bill': MultipartFile.fromBytes(pdfBytes, filename: filename),
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
    });
    final res = await _dio.post(
      '/billing/invoices/$invoiceId/share/whatsapp',
      data: form,
    );
    return WhatsAppShareResult.fromJson(_map(res.data));
  }

  /// [shareInvoiceWhatsApp] for an advance receipt. The server sends it to the
  /// number on file.
  Future<WhatsAppShareResult> shareAdvanceReceiptWhatsApp(
    int receiptId,
    Uint8List pdfBytes,
    String filename,
  ) async {
    final res = await _dio.post(
      '/billing/advance-receipts/$receiptId/share/whatsapp',
      data: FormData.fromMap({
        'receipt': MultipartFile.fromBytes(pdfBytes, filename: filename),
      }),
    );
    return WhatsAppShareResult.fromJson(_map(res.data));
  }

  /// Every advance receipt written against this stay, newest first.
  Future<List<AdvanceReceipt>> advanceReceipts(int bookingId) async {
    final res = await _dio.get('/billing/bookings/$bookingId/advance-receipts');
    return (_map(res.data)['receipts'] as List? ?? [])
        .map((e) => AdvanceReceipt.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Every advance receipt on file for the lodge, not scoped to one booking —
  /// what the Bills list merges in alongside invoices (mirrors the web's own
  /// `apiGet('/billing/advance-receipts')` in Billing.jsx).
  Future<List<AdvanceReceipt>> allAdvanceReceipts() async {
    final res = await _dio.get('/billing/advance-receipts');
    return (_map(res.data)['receipts'] as List? ?? [])
        .map((e) => AdvanceReceipt.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Write one — money handed over now, while the stay is still reserved or
  /// in house. Burns a serial the same way an invoice does.
  Future<AdvanceReceipt> issueAdvanceReceipt(
    int bookingId,
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.post(
      '/billing/bookings/$bookingId/advance-receipt',
      data: body,
    );
    final map = _map(res.data);
    final receipt = map['receipt'];
    return AdvanceReceipt.fromJson(
      receipt is Map<String, dynamic> ? receipt : map,
    );
  }

  /// Cancel a receipt that should not have been issued. Stays on file marked
  /// void — a serial is never reused and a row is never deleted.
  Future<AdvanceReceipt> voidAdvanceReceipt(int id, String reason) async {
    final res = await _dio.post(
      '/billing/advance-receipts/$id/void',
      data: {'reason': reason},
    );
    final map = _map(res.data);
    final receipt = map['receipt'];
    return AdvanceReceipt.fromJson(
      receipt is Map<String, dynamic> ? receipt : map,
    );
  }

  // ===== FOOD ORDERS =====

  /// Everything still in play, whatever day it was placed.
  ///
  /// Deliberately not date-filtered: an order placed at 11:45pm and
  /// delivered at 12:05am must not vanish off the kitchen screen when the
  /// IST date rolls over mid-service. This is the endpoint the queue polls.
  Future<List<FoodOrder>> orderQueue() async {
    final res = await _dio.get('/orders/queue');
    return _orders(res.data);
  }

  /// One IST day of orders, or (via [from]/[to]) a wider period — a captain's
  /// "My orders" looks back a month rather than just today. Optionally
  /// narrowed to a status.
  Future<List<FoodOrder>> orders({
    String? date,
    String? from,
    String? to,
    String? status,
  }) async {
    final res = await _dio.get(
      '/orders',
      queryParameters: {
        if (date != null) 'date': date,
        if (from != null) 'from': from,
        if (to != null) 'to': to,
        if (status != null) 'status': status,
      },
    );
    return _orders(res.data);
  }

  /// Move an order on. The status must be one the order itself offered in
  /// nextStatuses — the server recomputes that and refuses anything else.
  Future<FoodOrder> setOrderStatus(
    int id,
    String status, {
    String? cancelReason,
  }) async {
    final res = await _dio.patch(
      '/orders/$id/status',
      data: {
        'status': status,
        if (cancelReason != null && cancelReason.isNotEmpty)
          'cancelReason': cancelReason,
      },
    );
    return FoodOrder.fromJson(_map(res.data)['order'] as Map<String, dynamic>);
  }

  /// Replace an unbilled order's items wholesale — the captain correcting
  /// what was rung in, same as the web's "Edit order".
  Future<FoodOrder> editOrder(
    int id,
    List<Map<String, dynamic>> items,
    String note,
  ) async {
    final res = await _dio.patch(
      '/orders/$id/items',
      data: {'items': items, if (note.isNotEmpty) 'note': note},
    );
    return FoodOrder.fromJson(_map(res.data)['order'] as Map<String, dynamic>);
  }

  /// Tick one dish off a ticket, or take the tick back.
  ///
  /// Answers with the whole order so the screen redraws from what the server
  /// says rather than guessing what the tick did to the rest of the ticket.
  Future<FoodOrder> setItemReady(int id, int itemId, bool ready) async {
    final res = await _dio.patch(
      '/orders/$id/items/$itemId/ready',
      data: {'ready': ready},
    );
    return FoodOrder.fromJson(_map(res.data)['order'] as Map<String, dynamic>);
  }

  /// The captain carrying one ready dish out to the guest. Once every dish
  /// on a READY order is delivered this way, the server flips the whole
  /// order to DELIVERED on its own.
  Future<FoodOrder> setItemDelivered(int id, int itemId) async {
    final res = await _dio.patch('/orders/$id/items/$itemId/delivered');
    return FoodOrder.fromJson(_map(res.data)['order'] as Map<String, dynamic>);
  }

  /// The captain marking a fully delivered order done and the guest ready
  /// to pay — it then shows up in Billing's "Food to bill".
  Future<FoodOrder> markReadyToBill(int id) async {
    final res = await _dio.post('/orders/$id/ready-to-bill');
    return FoodOrder.fromJson(_map(res.data)['order'] as Map<String, dynamic>);
  }

  /// An order reception typed in. Skips PENDING — staff entered it, so
  /// there is nothing for the kitchen to accept.
  Future<FoodOrder> createCounterOrder(Map<String, dynamic> body) async {
    final res = await _dio.post('/orders', data: body);
    final map = _map(res.data);
    final order = map['order'];
    return FoodOrder.fromJson(
      order is Map<String, dynamic> ? order : map,
    );
  }

  /// A guest who mistypes their room's food PIN five times locks it out of
  /// ordering for fifteen minutes. Reception clears it from here rather than
  /// waiting out the timer.
  Future<void> clearFoodPinLockout(String roomNumber) async {
    await _dio.delete('/orders/pin-lockouts/${Uri.encodeComponent(roomNumber)}');
  }

  /// Who is checked into a room right now, resolved server-side against the
  /// live booking — same lookup the web does before letting staff charge a
  /// counter order to a room.
  Future<RoomOccupancy> roomOccupancy(int roomId) async {
    final res = await _dio.get('/orders/room-occupancy/$roomId');
    return RoomOccupancy.fromJson(_map(res.data)['occupancy'] as Map<String, dynamic>);
  }

  // ===== MENU (read-only, for taking an order) =====

  /// The menu, in sections. Readable with orders.manage as well as
  /// food.manage, so the kitchen can see what it is cooking.
  Future<List<MenuSection>> menu() async {
    final res = await _dio.get('/menu');
    return (_map(res.data)['sections'] as List? ?? [])
        .map((e) => MenuSection.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// The dining tables an order can be attached to.
  Future<List<DiningTable>> tables() async {
    final res = await _dio.get('/tables');
    return (_map(res.data)['tables'] as List? ?? [])
        .map((e) => DiningTable.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // ===== MENU MANAGEMENT (food.manage) =====

  Future<int> createMenuCategory({
    required String name,
    required int sortOrder,
  }) async {
    final res = await _dio.post(
      '/menu/categories',
      data: {'name': name, 'sortOrder': sortOrder},
    );
    return asInt(_map(res.data)['id']);
  }

  Future<void> updateMenuCategory(
    int id, {
    required String name,
    required int sortOrder,
  }) async {
    await _dio.patch(
      '/menu/categories/$id',
      data: {'name': name, 'sortOrder': sortOrder},
    );
  }

  Future<void> setMenuCategoryActive(int id, bool isActive) async {
    await _dio.patch('/menu/categories/$id/status', data: {'isActive': isActive});
  }

  /// The kitchen's "the fish ran out" switch, thrown over a whole section —
  /// see setCategoryItemsAvailable on the server.
  Future<void> setMenuCategoryAvailability(int id, bool isAvailable) async {
    await _dio.patch(
      '/menu/categories/$id/availability',
      data: {'isAvailable': isAvailable},
    );
  }

  Future<void> deleteMenuCategory(int id) async {
    await _dio.delete('/menu/categories/$id');
  }

  /// Add a dish. Multipart, for the photo — see createMenuItemSchema on the
  /// server for the field names this form must carry.
  Future<int> createMenuItem(FormData form) async {
    final res = await _dio.post('/menu/items', data: form);
    return asInt(_map(res.data)['id']);
  }

  Future<void> updateMenuItem(int id, FormData form) async {
    await _dio.patch('/menu/items/$id', data: form);
  }

  Future<void> setMenuItemAvailability(int id, bool isAvailable) async {
    await _dio.patch(
      '/menu/items/$id/availability',
      data: {'isAvailable': isAvailable},
    );
  }

  Future<void> setMenuItemActive(int id, bool isActive) async {
    await _dio.patch('/menu/items/$id/status', data: {'isActive': isActive});
  }

  /// POST /menu/items/:id/stock — add what came in, or set the counted total.
  Future<void> adjustMenuStock(int itemId, Map<String, dynamic> body) async {
    await _dio.post('/menu/items/$itemId/stock', data: body);
  }

  /// [portionLabel] narrows to one size ('' = a dish with no sizes); null is
  /// every size of the item.
  Future<List<MenuStockMovement>> menuStockMovements(int itemId, {String? portionLabel}) async {
    final res = await _dio.get('/menu/stock/movements', queryParameters: {'itemId': itemId, 'portionLabel': ?portionLabel});
    return (_map(res.data)['movements'] as List? ?? const [])
        .map((e) => MenuStockMovement.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> deleteMenuItem(int id) async {
    await _dio.delete('/menu/items/$id');
  }

  /// A dish's whole size list, replaced wholesale — an empty list is the way
  /// back to a single-price dish. See setItemPortions on the server.
  Future<void> setItemPortions(int itemId, List<Map<String, dynamic>> portions) async {
    await _dio.put('/menu/items/$itemId/portions', data: {'portions': portions});
  }

  /// One spreadsheet's worth of dishes in a single call — a section or item
  /// that already exists by name is updated, not duplicated, so re-uploading
  /// after fixing a typo is safe. Mirrors MenuExcelImport.jsx's own POST.
  Future<MenuImportResult> importMenu(List<Map<String, dynamic>> rows) async {
    final res = await _dio.post('/menu/import', data: {'rows': rows});
    return MenuImportResult.fromJson(_map(res.data));
  }

  Future<FoodSettings> foodSettings() async {
    final res = await _dio.get('/menu/settings');
    return FoodSettings.fromJson(_map(res.data)['settings'] as Map<String, dynamic>);
  }

  Future<FoodSettings> updateFoodSettings(FoodSettings settings) async {
    final res = await _dio.patch('/menu/settings', data: settings.toJson());
    return FoodSettings.fromJson(_map(res.data)['settings'] as Map<String, dynamic>);
  }

  // ===== INVENTORY (food.manage) =====

  Future<List<RawMaterial>> materials({bool includeInactive = true}) async {
    final res = await _dio.get(
      '/inventory/materials',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['materials'] as List? ?? [])
        .map((e) => RawMaterial.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<int> createMaterial({
    required String name,
    required String unit,
    required String category,
    num quantity = 0,
    num lowStockThreshold = 0,
  }) async {
    final res = await _dio.post(
      '/inventory/materials',
      data: {
        'name': name,
        'unit': unit,
        'category': category,
        'quantity': quantity,
        'lowStockThreshold': lowStockThreshold,
      },
    );
    return asInt(_map(res.data)['id']);
  }

  /// The unit can't be changed once anything has been counted in it — see
  /// updateMaterialSchema's own comment on the server — so it isn't sent here.
  Future<RawMaterial> updateMaterial(
    int id, {
    required String name,
    required String category,
    num lowStockThreshold = 0,
  }) async {
    final res = await _dio.patch(
      '/inventory/materials/$id',
      data: {'name': name, 'category': category, 'lowStockThreshold': lowStockThreshold},
    );
    return RawMaterial.fromJson(_map(res.data)['material'] as Map<String, dynamic>);
  }

  Future<RawMaterial> setMaterialActive(int id, bool isActive) async {
    final res = await _dio.patch(
      '/inventory/materials/$id/status',
      data: {'isActive': isActive},
    );
    return RawMaterial.fromJson(_map(res.data)['material'] as Map<String, dynamic>);
  }

  Future<void> deleteMaterial(int id) async {
    await _dio.delete('/inventory/materials/$id');
  }

  /// Stock arriving (ADD) or a shelf count that disagrees with the book
  /// (SET) — see adjustStockSchema on the server for the two modes.
  Future<RawMaterial> adjustStock(
    int id, {
    required String mode,
    required num quantity,
    String note = '',
  }) async {
    final res = await _dio.post(
      '/inventory/materials/$id/adjust',
      data: {'mode': mode, 'quantity': quantity, 'note': note},
    );
    return RawMaterial.fromJson(_map(res.data)['material'] as Map<String, dynamic>);
  }

  Future<List<StockMovement>> movements({int? materialId, int limit = 100}) async {
    final res = await _dio.get(
      '/inventory/movements',
      queryParameters: {
        if (materialId != null) 'materialId': materialId,
        'limit': limit,
      },
    );
    return (_map(res.data)['movements'] as List? ?? [])
        .map((e) => StockMovement.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Which dishes have a recipe and which don't — the Recipes tab's own list,
  /// distinct from [menu] which is the guest-facing sections-and-dishes shape.
  Future<List<RecipeDishSummary>> recipeSummaries() async {
    final res = await _dio.get('/inventory/recipes');
    return (_map(res.data)['dishes'] as List? ?? [])
        .map((e) => RecipeDishSummary.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ItemRecipe> itemRecipe(int itemId) async {
    final res = await _dio.get('/inventory/recipes/$itemId');
    return ItemRecipe.fromJson(_map(res.data)['recipe'] as Map<String, dynamic>);
  }

  /// A dish's whole ingredient list, replaced wholesale — same
  /// replace-don't-diff rule as [setItemPortions].
  Future<ItemRecipe> setItemRecipe(int itemId, List<Map<String, dynamic>> lines) async {
    final res = await _dio.put('/inventory/recipes/$itemId', data: {'lines': lines});
    return ItemRecipe.fromJson(_map(res.data)['recipe'] as Map<String, dynamic>);
  }

  // ===== TABLES MANAGEMENT (food.manage) =====

  /// Every table, active or not — [tables] above only ever needs to offer an
  /// order the active ones, so this is the setup screen's own fuller list.
  Future<List<DiningTable>> allTables({String area = 'RESTAURANT'}) async {
    final res = await _dio.get('/tables', queryParameters: {'area': area});
    return (_map(res.data)['tables'] as List? ?? [])
        .map((e) => DiningTable.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> createTable({required String label, int? seats, String area = 'RESTAURANT'}) async {
    await _dio.post('/tables', queryParameters: {'area': area}, data: {'label': label, 'seats': seats});
  }

  Future<void> bulkCreateTables({
    required String prefix,
    required int rangeStart,
    required int rangeEnd,
    int? seats,
    String area = 'RESTAURANT',
  }) async {
    await _dio.post(
      '/tables/bulk',
      queryParameters: {'area': area},
      data: {
        'prefix': prefix,
        'rangeStart': rangeStart,
        'rangeEnd': rangeEnd,
        'seats': seats,
      },
    );
  }

  Future<void> updateTable(int id, {required String label, int? seats}) async {
    await _dio.patch('/tables/$id', data: {'label': label, 'seats': seats});
  }

  Future<void> setTableActive(int id, bool isActive) async {
    await _dio.patch('/tables/$id/status', data: {'isActive': isActive});
  }

  /// Issues a fresh QR token, killing every printed copy of the old code.
  Future<void> regenerateTableQr(int id) async {
    await _dio.post('/tables/$id/regenerate-qr');
  }

  Future<void> deleteTable(int id) async {
    await _dio.delete('/tables/$id');
  }

  List<FoodOrder> _orders(dynamic data) =>
      (_map(data)['orders'] as List? ?? [])
          .map((e) => FoodOrder.fromJson(e as Map<String, dynamic>))
          .toList();

  // ===== ROOMS & RATES (rooms.manage) =====

  /// Every room on the setup screen — status, photos and all, not just what is
  /// free for a chosen stay.
  Future<List<RoomListing>> rooms() async {
    final res = await _dio.get('/rooms');
    return (_map(res.data)['rooms'] as List? ?? [])
        .map((e) => RoomListing.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Add one room, or a bulk range. Multipart because photos ride along on a
  /// single-room add. Returns the created room's id(s) — a single-room
  /// (non-bulk) create is always exactly one, which is what a freshly
  /// created dormitory needs to know to ask for its own bed count next.
  Future<List<int>> createRoom(FormData form) async {
    final res = await _dio.post('/rooms', data: form);
    return (_map(res.data)['roomIds'] as List? ?? []).map((e) => asInt(e)).toList();
  }

  Future<void> updateRoom(int id, FormData form) async {
    await _dio.patch('/rooms/$id', data: form);
  }

  Future<void> setRoomActive(int id, bool isActive) async {
    await _dio.patch('/rooms/$id/status', data: {'isActive': isActive});
  }

  Future<void> deleteRoom(int id) async {
    await _dio.delete('/rooms/$id');
  }

  Future<void> deleteRoomImage(int roomId, int imageId) async {
    await _dio.delete('/rooms/$roomId/images/$imageId');
  }

  // ===== DORMITORY BEDS =====

  Future<List<DormitoryBed>> listBeds(int roomId) async {
    final res = await _dio.get('/rooms/$roomId/beds');
    return (_map(res.data)['beds'] as List? ?? [])
        .map((e) => DormitoryBed.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<DormitoryBed> createBed(int roomId, String bedLabel) async {
    final res = await _dio.post(
      '/rooms/$roomId/beds',
      data: {'bedLabel': bedLabel},
    );
    return DormitoryBed.fromJson(_map(res.data)['bed'] as Map<String, dynamic>);
  }

  Future<void> updateBed(
    int roomId,
    int bedId, {
    String? bedLabel,
    bool? isActive,
  }) async {
    await _dio.patch(
      '/rooms/$roomId/beds/$bedId',
      data: {
        if (bedLabel != null) 'bedLabel': bedLabel,
        if (isActive != null) 'isActive': isActive,
      },
    );
  }

  Future<void> deleteBed(int roomId, int bedId) async {
    await _dio.delete('/rooms/$roomId/beds/$bedId');
  }

  /// The desk's own single control for a dormitory's headcount — the server
  /// reconciles the bed list to [count], auto-labelling "Bed 1".."Bed N" and
  /// refusing to shrink past a bed that still has a booking on it.
  Future<List<DormitoryBed>> setBedCount(int roomId, int count) async {
    final res = await _dio.put(
      '/rooms/$roomId/beds/count',
      data: {'count': count},
    );
    return (_map(res.data)['beds'] as List? ?? [])
        .map((e) => DormitoryBed.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // ===== CATEGORIES (rate plans) =====

  Future<List<RoomCategory>> categories() async {
    final res = await _dio.get('/categories');
    return (_map(res.data)['categories'] as List? ?? [])
        .map((e) => RoomCategory.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> createCategory({required String name, required num basePrice, int? tapeOrder}) async {
    await _dio.post('/categories', data: {'name': name, 'basePrice': basePrice, 'tapeOrder': tapeOrder});
  }

  Future<void> updateCategory(
    int id, {
    required String name,
    required num basePrice,
    int? tapeOrder,
  }) async {
    await _dio.patch('/categories/$id', data: {'name': name, 'basePrice': basePrice, 'tapeOrder': tapeOrder});
  }

  Future<void> setCategoryActive(int id, bool isActive) async {
    await _dio.patch('/categories/$id/status', data: {'isActive': isActive});
  }

  Future<void> deleteCategory(int id) async {
    await _dio.delete('/categories/$id');
  }

  // ===== SWITCHABLE CHARGES (booking extras) =====

  Future<List<SwitchableChargeListing>> switchableCharges() async {
    final res = await _dio.get('/switchable-charges');
    return (_map(res.data)['switchableCharges'] as List? ?? [])
        .map((e) => SwitchableChargeListing.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> createSwitchableCharge({
    required String name,
    required num chargePerNight,
    required bool isCounter,
    int? hiddenWhenChargeId,
  }) async {
    await _dio.post(
      '/switchable-charges',
      data: {
        'name': name,
        'chargePerNight': chargePerNight,
        'isCounter': isCounter,
        'hiddenWhenChargeId': hiddenWhenChargeId,
      },
    );
  }

  Future<void> updateSwitchableCharge(
    int id, {
    required String name,
    required num chargePerNight,
    required bool isCounter,
    int? hiddenWhenChargeId,
  }) async {
    await _dio.patch(
      '/switchable-charges/$id',
      // null is "Never hide" and clears the rule.
      data: {
        'name': name,
        'chargePerNight': chargePerNight,
        'isCounter': isCounter,
        'hiddenWhenChargeId': hiddenWhenChargeId,
      },
    );
  }

  Future<void> setSwitchableChargeActive(int id, bool isActive) async {
    await _dio.patch('/switchable-charges/$id/status', data: {'isActive': isActive});
  }

  Future<void> deleteSwitchableCharge(int id) async {
    await _dio.delete('/switchable-charges/$id');
  }

  // ===== SEASONS =====

  Future<List<Season>> seasons() async {
    final res = await _dio.get('/seasons');
    return (_map(res.data)['seasons'] as List? ?? [])
        .map((e) => Season.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> createSeason({
    required String name,
    required String startDate,
    required String endDate,
    required num adjustmentPercent,
  }) async {
    await _dio.post(
      '/seasons',
      data: {
        'name': name,
        'startDate': startDate,
        'endDate': endDate,
        'adjustmentPercent': adjustmentPercent,
      },
    );
  }

  Future<void> updateSeason(
    int id, {
    required String name,
    required String startDate,
    required String endDate,
    required num adjustmentPercent,
  }) async {
    await _dio.patch(
      '/seasons/$id',
      data: {
        'name': name,
        'startDate': startDate,
        'endDate': endDate,
        'adjustmentPercent': adjustmentPercent,
      },
    );
  }

  Future<void> deleteSeason(int id) async {
    await _dio.delete('/seasons/$id');
  }

  // ===== CHECKOUT POLICY =====

  Future<CheckoutPolicy> checkoutPolicy() async {
    final res = await _dio.get('/rooms/checkout-policy');
    return CheckoutPolicy.fromJson(_map(res.data)['policy'] as Map<String, dynamic>);
  }

  Future<CheckoutPolicy> updateCheckoutPolicy({
    required String checkOutTime,
    String? checkInTime,
    String? earlyArrivalFrom,
    bool sendEarlyArrivalFrom = false,
    required int lateGraceMinutes,
  }) async {
    final res = await _dio.patch(
      '/rooms/checkout-policy',
      data: {
        'checkOutTime': checkOutTime,
        if (checkInTime != null) 'checkInTime': checkInTime,
        // HYBRID only: null clears it ("any time before check-in").
        if (sendEarlyArrivalFrom) 'earlyArrivalFrom': earlyArrivalFrom,
        'lateGraceMinutes': lateGraceMinutes,
      },
    );
    return CheckoutPolicy.fromJson(_map(res.data)['policy'] as Map<String, dynamic>);
  }

  // ===== REPORTS (reports.view) =====

  /// The booking register over a date range — the same figures the web
  /// dashboard's Reports > Bookings tab shows and the Excel/PDF export uses.
  Future<BookingsReport> bookingsReport({
    required String fromDate,
    required String toDate,
  }) async {
    final res = await _dio.get(
      '/reports/bookings',
      queryParameters: {'fromDate': fromDate, 'toDate': toDate},
    );
    return BookingsReport.fromJson(_map(res.data));
  }

  /// Day-by-day occupancy over a date range.
  Future<OccupancyReport> occupancyReport({
    required String fromDate,
    required String toDate,
  }) async {
    final res = await _dio.get(
      '/reports/occupancy',
      queryParameters: {'fromDate': fromDate, 'toDate': toDate},
    );
    return OccupancyReport.fromJson(_map(res.data));
  }

  /// RevPAR, average length of stay, cancellation rate, and occupancy by
  /// room category — the Rooms tab's own figures beyond the booking
  /// register.
  Future<RoomsAnalytics> roomsAnalytics({
    required String fromDate,
    required String toDate,
  }) async {
    final res = await _dio.get(
      '/reports/rooms-analytics',
      queryParameters: {'fromDate': fromDate, 'toDate': toDate},
    );
    return RoomsAnalytics.fromJson(_map(res.data));
  }

  /// The GST filing summary — invoice-wise totals grouped by document type.
  Future<GstSummaryReport> gstSummary({
    required String fromDate,
    required String toDate,
  }) async {
    final res = await _dio.get(
      '/reports/gst-summary',
      queryParameters: {'fromDate': fromDate, 'toDate': toDate},
    );
    return GstSummaryReport.fromJson(_map(res.data));
  }

  /// Functions & events over a date range — the same figures the web
  /// dashboard's Reports > Events & functions tab shows.
  Future<EventsReport> eventsReport({
    required String fromDate,
    required String toDate,
  }) async {
    final res = await _dio.get(
      '/reports/events',
      queryParameters: {'fromDate': fromDate, 'toDate': toDate},
    );
    return EventsReport.fromJson(_map(res.data));
  }

  /// The cross-stream analytics payload behind Reports > Overview's trend
  /// and mix charts — also where the Events & functions and Food orders tabs
  /// get their own venue-utilisation and top-selling-items sections, fetched
  /// once and shared rather than requested a second time per tab.
  Future<AnalyticsOverview> analyticsOverview({
    required String fromDate,
    required String toDate,
    String compareMode = 'previous_period',
  }) async {
    final res = await _dio.get(
      '/reports/analytics-overview',
      queryParameters: {'fromDate': fromDate, 'toDate': toDate, 'compareMode': compareMode},
    );
    return AnalyticsOverview.fromJson(_map(res.data));
  }

  /// Food orders over a date range — Reports > Food orders tab.
  Future<FoodOrdersReport> foodOrdersReport({
    required String fromDate,
    required String toDate,
  }) async {
    final res = await _dio.get(
      '/reports/food-orders',
      queryParameters: {'fromDate': fromDate, 'toDate': toDate},
    );
    return FoodOrdersReport.fromJson(_map(res.data));
  }

  /// Other services (pool, gaming, guest laundry ...) over a date range —
  /// Reports > Other services tab.
  Future<ServicesReport> servicesReport({
    required String fromDate,
    required String toDate,
  }) async {
    final res = await _dio.get(
      '/reports/services',
      queryParameters: {'fromDate': fromDate, 'toDate': toDate},
    );
    return ServicesReport.fromJson(_map(res.data));
  }

  /// Hotel linen through the wash, and guest laundry orders, over a date
  /// range — Reports > Laundry tab.
  Future<LaundryReport> laundryReport({
    required String fromDate,
    required String toDate,
  }) async {
    final res = await _dio.get(
      '/reports/laundry',
      queryParameters: {'fromDate': fromDate, 'toDate': toDate},
    );
    return LaundryReport.fromJson(_map(res.data));
  }

  /// One period's Profit & Loss statement — Reports > Profit & Loss tab.
  Future<ProfitLossReport> profitLoss({
    required String fromDate,
    required String toDate,
  }) async {
    final res = await _dio.get(
      '/reports/profit-loss',
      queryParameters: {'fromDate': fromDate, 'toDate': toDate},
    );
    return ProfitLossReport.fromJson(_map(res.data));
  }

  /// The Screener-style multi-year P&L table, by financial year or by month.
  Future<ProfitLossHistory> profitLossHistory({String granularity = 'year'}) async {
    final res = await _dio.get(
      '/reports/profit-loss-history',
      queryParameters: {'granularity': granularity},
    );
    return ProfitLossHistory.fromJson(_map(res.data));
  }

  // ===== EVENTS & FUNCTIONS (events.manage) =====

  /// Halls and lawns that can be hired — the Setup tab's Venues card.
  Future<List<EventVenue>> eventVenues({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/events/venues',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['venues'] as List? ?? [])
        .map((e) => EventVenue.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Multipart so any newly picked photos can ride along under the `images`
  /// field, the same way [createRoom] does.
  Future<void> createEventVenue(FormData form) async {
    await _dio.post('/events/venues', data: form);
  }

  /// Multipart when a field (or a photo) is actually being edited — the
  /// route runs through the same multer middleware a photo upload would.
  /// The activate/deactivate toggle takes the JSON door instead via
  /// [setEventVenueActive]: multer only reads a multipart body, so a
  /// boolean sent as a form field would arrive as the string "true"/"false"
  /// and fail the server's `z.boolean()` check. See venueImageUpload.js's
  /// own comment on this.
  Future<void> updateEventVenue(int id, FormData form) async {
    await _dio.patch('/events/venues/$id', data: form);
  }

  Future<void> setEventVenueActive(int id, bool isActive) async {
    await _dio.patch('/events/venues/$id', data: {'isActive': isActive});
  }

  Future<void> deleteEventVenueImage(int venueId, int imageId) async {
    await _dio.delete('/events/venues/$venueId/images/$imageId');
  }

  /// Extras quoted on top of venue and plates — DJ, decor, mandap.
  Future<List<EventAddon>> eventAddons({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/events/addons',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['addons'] as List? ?? [])
        .map((e) => EventAddon.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> createEventAddon({
    required String name,
    required num defaultAmount,
    bool isPerUnit = false,
  }) async {
    await _dio.post(
      '/events/addons',
      data: {
        'name': name,
        'defaultAmount': defaultAmount,
        'isPerUnit': isPerUnit,
      },
    );
  }

  Future<void> updateEventAddon(
    int id, {
    String? name,
    num? defaultAmount,
    bool? isPerUnit,
    bool? isActive,
  }) async {
    await _dio.patch(
      '/events/addons/$id',
      data: {
        if (name != null) 'name': name,
        if (defaultAmount != null) 'defaultAmount': defaultAmount,
        if (isPerUnit != null) 'isPerUnit': isPerUnit,
        if (isActive != null) 'isActive': isActive,
      },
    );
  }

  /// Whether a venue is free over a window, and what it clashes with if not
  /// — an enquiry is still allowed onto a taken slot, so the desk decides.
  Future<EventAvailability> eventAvailability({
    required int venueId,
    required String startAt,
    required String endAt,
    int? excludeId,
  }) async {
    final res = await _dio.get(
      '/events/availability',
      queryParameters: {
        'venueId': venueId,
        'startAt': startAt,
        'endAt': endAt,
        if (excludeId != null) 'excludeId': excludeId,
      },
    );
    return EventAvailability.fromJson(_map(res.data));
  }

  /// The live price as a function form is filled in — re-fetched on every
  /// change to venue, pax, rate or add-ons, the same as [priceQuote].
  Future<EventQuoteResult> eventQuote(Map<String, dynamic> body) async {
    final res = await _dio.post('/events/quote', data: body);
    return EventQuoteResult.fromJson(_map(res.data));
  }

  /// The diary/list's own fetch, over a date range and optionally narrowed
  /// to a status or venue.
  Future<List<EventBooking>> events({
    String? fromDate,
    String? toDate,
    String? status,
    int? venueId,
    bool includeClosed = false,
  }) async {
    final res = await _dio.get(
      '/events',
      queryParameters: {
        if (fromDate != null) 'fromDate': fromDate,
        if (toDate != null) 'toDate': toDate,
        if (status != null) 'status': status,
        if (venueId != null) 'venueId': venueId,
        'includeClosed': includeClosed,
      },
    );
    return (_map(res.data)['events'] as List? ?? [])
        .map((e) => EventBooking.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<EventBooking> event(int id) async {
    final res = await _dio.get('/events/$id');
    return EventBooking.fromJson(_map(res.data)['event'] as Map<String, dynamic>);
  }

  /// Write down a function enquiry, hold or confirmation. The advance, if
  /// any, is receipted server-side in the same request — see
  /// createEventHandler on the server.
  Future<EventBooking> createEvent(Map<String, dynamic> body) async {
    final res = await _dio.post('/events', data: body);
    return EventBooking.fromJson(_map(res.data)['event'] as Map<String, dynamic>);
  }

  Future<EventBooking> updateEvent(int id, Map<String, dynamic> body) async {
    final res = await _dio.patch('/events/$id', data: body);
    return EventBooking.fromJson(_map(res.data)['event'] as Map<String, dynamic>);
  }

  /// Something asked for on the day — more chairs, a second mic — noted so
  /// it reaches the bill. A price can be typed now or left for later.
  Future<EventBooking> addEventExtra(
    int id, {
    required String label,
    int quantity = 1,
    num? agreedAmount,
  }) async {
    final res = await _dio.post(
      '/events/$id/extras',
      data: {
        'label': label,
        'quantity': quantity,
        if (agreedAmount != null) 'agreedAmount': agreedAmount,
      },
    );
    return EventBooking.fromJson(_map(res.data)['event'] as Map<String, dynamic>);
  }

  Future<EventBooking> priceEventExtra(int id, int lineId, num agreedAmount) async {
    final res = await _dio.patch(
      '/events/$id/extras/$lineId',
      data: {'agreedAmount': agreedAmount},
    );
    return EventBooking.fromJson(_map(res.data)['event'] as Map<String, dynamic>);
  }

  Future<EventBooking> removeEventExtra(int id, int lineId) async {
    final res = await _dio.delete('/events/$id/extras/$lineId');
    return EventBooking.fromJson(_map(res.data)['event'] as Map<String, dynamic>);
  }

  Future<EventBooking> confirmEvent(int id) async {
    final res = await _dio.patch('/events/$id/confirm');
    return EventBooking.fromJson(_map(res.data)['event'] as Map<String, dynamic>);
  }

  Future<EventBooking> completeEvent(int id) async {
    final res = await _dio.patch('/events/$id/complete');
    return EventBooking.fromJson(_map(res.data)['event'] as Map<String, dynamic>);
  }

  Future<EventBooking> cancelEvent(
    int id, {
    required String reason,
    num? refundAmount,
    String? refundPaymentMethod,
  }) async {
    final res = await _dio.patch(
      '/events/$id/cancel',
      data: {
        'reason': reason,
        if (refundAmount != null) 'refundAmount': refundAmount,
        if (refundAmount != null && refundAmount > 0 && refundPaymentMethod != null)
          'refundPaymentMethod': refundPaymentMethod,
      },
    );
    return EventBooking.fromJson(_map(res.data)['event'] as Map<String, dynamic>);
  }

  /// Every advance receipt written against this function, newest first —
  /// same shape [advanceReceipts] answers for a room stay.
  Future<List<AdvanceReceipt>> eventAdvanceReceipts(int eventId) async {
    final res = await _dio.get('/billing/events/$eventId/advance-receipts');
    return (_map(res.data)['receipts'] as List? ?? [])
        .map((e) => AdvanceReceipt.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Money taken with an existing function — the detail screen's "Take
  /// advance" action, same door AdvanceReceiptModal.jsx uses.
  Future<AdvanceReceipt> issueEventAdvanceReceipt(
    int eventId,
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.post(
      '/billing/events/$eventId/advance-receipt',
      data: body,
    );
    final map = _map(res.data);
    final receipt = map['receipt'];
    return AdvanceReceipt.fromJson(
      receipt is Map<String, dynamic> ? receipt : map,
    );
  }

  /// What a function's bill will say — the detail screen's "Settle & bill".
  Future<EventBillPreview> previewEventBill(
    int eventId, {
    num discountAmount = 0,
    String? discountReason,
    List<Map<String, dynamic>> extraCharges = const [],
  }) async {
    final res = await _dio.get(
      '/billing/events/$eventId/preview',
      queryParameters: {
        if (extraCharges.isNotEmpty) 'extraCharges': jsonEncode(extraCharges),
        if (discountAmount > 0) ...{
          'discountAmount': discountAmount,
          'discountReason': (discountReason ?? '').trim(),
        },
      },
    );
    return EventBillPreview.fromJson(_map(res.data));
  }

  /// Cut the bill for a function — moves it CONFIRMED → SETTLED server-side.
  Future<Invoice> issueEventInvoice(
    int eventId,
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.post('/billing/events/$eventId/invoice', data: body);
    final map = _map(res.data);
    final invoice = map['invoice'];
    return Invoice.fromJson(invoice is Map<String, dynamic> ? invoice : map);
  }

  // ===== ASSETS (assets.manage) =====

  Future<List<AssetCategory>> assetCategories() async {
    final res = await _dio.get('/assets/categories');
    return (_map(res.data)['categories'] as List? ?? [])
        .map((e) => AssetCategory.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<AssetCategory> createAssetCategory(String name) async {
    final res = await _dio.post('/assets/categories', data: {'name': name});
    return AssetCategory.fromJson(_map(res.data)['category'] as Map<String, dynamic>);
  }

  Future<AssetCategory> updateAssetCategoryDepreciation(int id, Map<String, dynamic> body) async {
    final res = await _dio.patch('/assets/categories/$id/depreciation', data: body);
    return AssetCategory.fromJson(_map(res.data)['category'] as Map<String, dynamic>);
  }

  /// dbo.vendors is a directory shared with Expenses — this and
  /// [expenseVendors] hit the same rows through each module's own route so
  /// neither repository has to reach across into the other's.
  Future<List<Vendor>> assetVendors({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/assets/vendors',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['vendors'] as List? ?? [])
        .map((e) => Vendor.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> createAssetVendor(Map<String, dynamic> body) async {
    await _dio.post('/assets/vendors', data: body);
  }

  Future<void> deleteAssetVendor(int id) async {
    await _dio.delete('/assets/vendors/$id');
  }

  Future<void> updateAssetVendor(int id, Map<String, dynamic> body) async {
    await _dio.patch('/assets/vendors/$id', data: body);
  }

  Future<List<Asset>> assets({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/assets',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['assets'] as List? ?? [])
        .map((e) => Asset.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Asset> asset(int id) async {
    final res = await _dio.get('/assets/$id');
    return Asset.fromJson(_map(res.data)['asset'] as Map<String, dynamic>);
  }

  /// Resolves a scanned sticker to its asset.
  Future<Asset> assetByQr(String token) async {
    final res = await _dio.get('/assets/qr/$token');
    return Asset.fromJson(_map(res.data)['asset'] as Map<String, dynamic>);
  }

  /// Register one unit. Multipart for the bill photo, the same way
  /// [createRoom] carries room photos.
  Future<Asset> createAsset(FormData form) async {
    final res = await _dio.post('/assets', data: form);
    return Asset.fromJson(_map(res.data)['asset'] as Map<String, dynamic>);
  }

  /// One purchase landing as several units — see bulkAssetSchema on the
  /// server. `units` travels as a JSON-encoded string field inside the same
  /// multipart body the bill photo rides on.
  Future<List<Asset>> createAssetsBulk(FormData form) async {
    final res = await _dio.post('/assets/bulk', data: form);
    return (_map(res.data)['assets'] as List? ?? [])
        .map((e) => Asset.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Asset> updateAsset(int id, FormData form) async {
    final res = await _dio.patch('/assets/$id', data: form);
    return Asset.fromJson(_map(res.data)['asset'] as Map<String, dynamic>);
  }

  /// [deadStock] carries the dead stock register fields (deadDate,
  /// deadReason, disposalNote, recoveryCost, disposedBy) — required by the
  /// server when [status] is RETIRED, ignored otherwise.
  Future<Asset> setAssetStatus(int id, String status, {Map<String, dynamic>? deadStock}) async {
    final res = await _dio.patch('/assets/$id/status', data: {'status': status, ...?deadStock});
    return Asset.fromJson(_map(res.data)['asset'] as Map<String, dynamic>);
  }

  /// Soft-delete — the server flips is_active rather than dropping the row.
  Future<void> deleteAsset(int id) async {
    await _dio.delete('/assets/$id');
  }

  /// The bill photo, behind the same authenticated-bytes door
  /// [idProof]/[guestIdProof] use — this route needs the auth header, so it
  /// cannot be hit as a bare `Image.network` url.
  Future<Response<List<int>>> assetBill(int id) => _dio.get<List<int>>(
    '/assets/$id/bill',
    options: Options(responseType: ResponseType.bytes),
  );

  Future<List<CoveragePeriod>> assetCoverage(int assetId) async {
    final res = await _dio.get('/assets/$assetId/coverage');
    return (_map(res.data)['periods'] as List? ?? [])
        .map((e) => CoveragePeriod.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<CoveragePeriod> addAssetCoverage(int assetId, Map<String, dynamic> body) async {
    final res = await _dio.post('/assets/$assetId/coverage', data: body);
    return CoveragePeriod.fromJson(_map(res.data)['period'] as Map<String, dynamic>);
  }

  Future<CoveragePeriod> updateAssetCoverage(int assetId, int periodId, Map<String, dynamic> body) async {
    final res = await _dio.patch('/assets/$assetId/coverage/$periodId', data: body);
    return CoveragePeriod.fromJson(_map(res.data)['period'] as Map<String, dynamic>);
  }

  Future<void> deleteAssetCoverage(int assetId, int periodId) async {
    await _dio.delete('/assets/$assetId/coverage/$periodId');
  }

  Future<List<WorkOrder>> workOrders({int? assetId, String? status}) async {
    final res = await _dio.get(
      '/assets/work-orders',
      queryParameters: {
        if (assetId != null) 'assetId': assetId,
        if (status != null) 'status': status,
      },
    );
    return (_map(res.data)['workOrders'] as List? ?? [])
        .map((e) => WorkOrder.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<WorkOrder> createWorkOrder(Map<String, dynamic> body) async {
    final res = await _dio.post('/assets/work-orders', data: body);
    return WorkOrder.fromJson(_map(res.data)['workOrder'] as Map<String, dynamic>);
  }

  /// One visit covering every asset in a category — "service all the ACs".
  Future<List<WorkOrder>> createWorkOrdersBulk(Map<String, dynamic> body) async {
    final res = await _dio.post('/assets/work-orders/bulk', data: body);
    return (_map(res.data)['workOrders'] as List? ?? [])
        .map((e) => WorkOrder.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<WorkOrder> updateWorkOrder(int id, Map<String, dynamic> body) async {
    final res = await _dio.patch('/assets/work-orders/$id', data: body);
    return WorkOrder.fromJson(_map(res.data)['workOrder'] as Map<String, dynamic>);
  }

  // ===== EXPENSES (expenses.manage) =====

  Future<List<ExpenseCategory>> expenseCategories({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/expenses/categories',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['categories'] as List? ?? [])
        .map((e) => ExpenseCategory.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Answers with the created row — resolveCategoryId (the create-on-first-use
  /// flow the expense/recurring forms both run, mirroring resolveCategoryId
  /// in ExpensesPanel.jsx) needs the new id straight back, not a reload.
  Future<ExpenseCategory> createExpenseCategory(String name) async {
    final res = await _dio.post('/expenses/categories', data: {'name': name});
    return ExpenseCategory.fromJson(_map(res.data)['category'] as Map<String, dynamic>);
  }

  Future<void> updateExpenseCategory(
    int id, {
    String? name,
    bool? isActive,
    bool? isInterest,
    bool? isTax,
  }) async {
    await _dio.patch(
      '/expenses/categories/$id',
      data: {
        if (name != null) 'name': name,
        if (isActive != null) 'isActive': isActive,
        if (isInterest != null) 'isInterest': isInterest,
        if (isTax != null) 'isTax': isTax,
      },
    );
  }

  /// How many existing expenses would be reclassified by tagging this
  /// category as Interest/Income Tax — mirrors the confirm step in
  /// toggleCategoryFlag in ExpensesPanel.jsx.
  Future<CategoryTagImpact> expenseCategoryTagImpact(int id) async {
    final res = await _dio.get('/expenses/categories/$id/tag-impact');
    return CategoryTagImpact.fromJson(_map(res.data)['impact'] as Map<String, dynamic>);
  }

  /// Same dbo.vendors directory [assetVendors] reads, through the Expenses
  /// module's own route.
  Future<List<Vendor>> expenseVendors({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/expenses/vendors',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['vendors'] as List? ?? [])
        .map((e) => Vendor.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Answers with the created row — same reason [createExpenseCategory]
  /// does: resolveVendorId needs the new id straight back.
  Future<Vendor> createExpenseVendor(Map<String, dynamic> body) async {
    final res = await _dio.post('/expenses/vendors', data: body);
    return Vendor.fromJson(_map(res.data)['vendor'] as Map<String, dynamic>);
  }

  Future<void> deleteExpenseVendor(int id) async {
    await _dio.delete('/expenses/vendors/$id');
  }

  Future<void> updateExpenseVendor(int id, Map<String, dynamic> body) async {
    await _dio.patch('/expenses/vendors/$id', data: body);
  }

  // ── Accounts ledgers (read-only views + manual vouchers) ──────────────────

  Future<LedgerResponse> accountsLedger(String kind, Map<String, dynamic> params) async {
    final res = await _dio.get('/accounts/$kind', queryParameters: params);
    return LedgerResponse.fromJson(_map(res.data));
  }

  /// What is behind one ledger row.
  Future<EntryDetail> accountEntry(String type, int id) async {
    final res = await _dio.get('/accounts/entry', queryParameters: {'type': type, 'id': id});
    return EntryDetail.fromJson(_map(res.data));
  }

  Future<AccountVoucher> createAccountVoucher(Map<String, dynamic> body) async {
    final res = await _dio.post('/accounts/vouchers', data: body);
    return AccountVoucher.fromJson(_map(res.data)['voucher'] as Map<String, dynamic>);
  }

  Future<AccountVoucher> accountVoucher(int id) async {
    final res = await _dio.get('/accounts/vouchers/$id');
    return AccountVoucher.fromJson(_map(res.data)['voucher'] as Map<String, dynamic>);
  }

  Future<AccountVoucher> updateAccountVoucher(int id, Map<String, dynamic> body) async {
    final res = await _dio.patch('/accounts/vouchers/$id', data: body);
    return AccountVoucher.fromJson(_map(res.data)['voucher'] as Map<String, dynamic>);
  }

  Future<void> cancelAccountVoucher(int id, String reason) async {
    await _dio.post('/accounts/vouchers/$id/cancel', data: {'reason': reason});
  }

  // ── Staff salaries ────────────────────────────────────────────────────────

  /// Money received later against a sale left on credit.
  Future<void> receiveAccountVoucher(int id, Map<String, dynamic> body) async {
    await _dio.post('/accounts/vouchers/$id/receive', data: body);
  }

  Future<AccountDues> accountDues() async => AccountDues.fromJson(_map((await _dio.get('/accounts/dues')).data));

  /// A refund paid to, or money collected from, a guest after their bill.
  Future<void> recordGuestPayment(Map<String, dynamic> body) async {
    await _dio.post('/accounts/guest-payments', data: body);
  }

  Future<void> recordOtaPayouts(Map<String, dynamic> body) async {
    await _dio.post('/accounts/ota-payouts', data: body);
  }

  Future<void> undoOtaPayout(int bookingId) async {
    await _dio.delete('/accounts/ota-payouts/$bookingId');
  }

  Future<String?> booksLock() async => _map((await _dio.get('/accounts/lock')).data)['lockedUntil']?.toString();

  Future<void> setBooksLock(String? until) async {
    await _dio.put('/accounts/lock', data: {'lockedUntil': until});
  }

  /// Closes an advance without a salary cut: repaid in money, or written off.
  Future<void> settlePayrollAdvance(int id, Map<String, dynamic> body) async {
    await _dio.post('/accounts/payroll/advances/$id/settle', data: body);
  }

  Future<void> voidBarBill(int id, String reason) async {
    await _dio.post('/bar/bills/$id/void', data: {'reason': reason});
  }

  /// Drops a saved salary month that was never paid.
  Future<void> discardPayrollEntry(int entryId) async {
    await _dio.delete('/accounts/payroll/entries/$entryId');
  }

  Future<EmployeesResponse> payrollEmployees() async =>
      EmployeesResponse.fromJson(_map((await _dio.get('/accounts/payroll/employees')).data));

  Future<void> createPayrollEmployee(Map<String, dynamic> body) async {
    await _dio.post('/accounts/payroll/employees', data: body);
  }

  Future<void> updatePayrollEmployee(int id, Map<String, dynamic> body) async {
    await _dio.patch('/accounts/payroll/employees/$id', data: body);
  }

  Future<SalarySheet> payrollSheet(String month) async => SalarySheet.fromJson(
    _map((await _dio.get('/accounts/payroll/sheet', queryParameters: {'month': month})).data),
  );

  /// Saves one employee's figures for the month; returns the entry id.
  Future<int> savePayrollEntry(int employeeId, String month, Map<String, dynamic> body) async {
    final res = await _dio.put('/accounts/payroll/sheet/$employeeId', queryParameters: {'month': month}, data: body);
    return asInt(_map(res.data)['entryId']);
  }

  Future<void> payPayrollEntry(int entryId, Map<String, dynamic> body) async {
    await _dio.post('/accounts/payroll/entries/$entryId/pay', data: body);
  }

  Future<AdvancesResponse> payrollAdvances() async =>
      AdvancesResponse.fromJson(_map((await _dio.get('/accounts/payroll/advances')).data));

  Future<void> givePayrollAdvance(Map<String, dynamic> body) async {
    await _dio.post('/accounts/payroll/advances', data: body);
  }

  Future<List<Expense>> expenses({
    int? categoryId,
    int? vendorId,
    int? assetId,
    int? recurringTemplateId,
    String? from,
    String? to,
  }) async {
    final res = await _dio.get(
      '/expenses',
      queryParameters: {
        if (categoryId != null) 'categoryId': categoryId,
        if (vendorId != null) 'vendorId': vendorId,
        if (assetId != null) 'assetId': assetId,
        if (recurringTemplateId != null) 'recurringTemplateId': recurringTemplateId,
        if (from != null) 'from': from,
        if (to != null) 'to': to,
      },
    );
    return (_map(res.data)['expenses'] as List? ?? [])
        .map((e) => Expense.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Expense> expense(int id) async {
    final res = await _dio.get('/expenses/$id');
    return Expense.fromJson(_map(res.data)['expense'] as Map<String, dynamic>);
  }

  /// Log a spend. Multipart for the receipt photo, same as [createAsset].
  Future<Expense> createExpense(FormData form) async {
    final res = await _dio.post('/expenses', data: form);
    return Expense.fromJson(_map(res.data)['expense'] as Map<String, dynamic>);
  }

  Future<Expense> updateExpense(int id, FormData form) async {
    final res = await _dio.patch('/expenses/$id', data: form);
    return Expense.fromJson(_map(res.data)['expense'] as Map<String, dynamic>);
  }

  Future<void> deleteExpense(int id) async {
    await _dio.delete('/expenses/$id');
  }

  /// Payments logged against one expense — mirrors listPayments in
  /// expenses.service.js. A bill can be settled in more than one payment, so
  /// this is a running list, not a single field on the expense.
  Future<List<ExpensePayment>> expensePayments(int expenseId) async {
    final res = await _dio.get('/expenses/$expenseId/payments');
    return (_map(res.data)['payments'] as List? ?? [])
        .map((e) => ExpensePayment.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Logs a new payment against the expense; answers with the expense's own
  /// updated amountPaid/paymentStatus, same as addPaymentHandler.
  Future<Expense> addExpensePayment(int expenseId, Map<String, dynamic> body) async {
    final res = await _dio.post('/expenses/$expenseId/payments', data: body);
    return Expense.fromJson(_map(res.data)['expense'] as Map<String, dynamic>);
  }

  Future<Expense> deleteExpensePayment(int expenseId, int paymentId) async {
    final res = await _dio.delete('/expenses/$expenseId/payments/$paymentId');
    return Expense.fromJson(_map(res.data)['expense'] as Map<String, dynamic>);
  }

  /// The receipt photo, behind the same authenticated-bytes door
  /// [assetBill] uses.
  Future<Response<List<int>>> expenseBill(int id) => _dio.get<List<int>>(
    '/expenses/$id/bill',
    options: Options(responseType: ResponseType.bytes),
  );

  Future<ExpenseSummary> expenseSummary({int? year}) async {
    final res = await _dio.get(
      '/expenses/summary',
      queryParameters: {if (year != null) 'year': year},
    );
    return ExpenseSummary.fromJson(_map(res.data)['summary'] as Map<String, dynamic>);
  }

  Future<List<RecurringTemplate>> recurringTemplates({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/expenses/recurring',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['templates'] as List? ?? [])
        .map((e) => RecurringTemplate.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<RecurringTemplate> createRecurringTemplate(Map<String, dynamic> body) async {
    final res = await _dio.post('/expenses/recurring', data: body);
    return RecurringTemplate.fromJson(_map(res.data)['template'] as Map<String, dynamic>);
  }

  Future<RecurringTemplate> updateRecurringTemplate(int id, Map<String, dynamic> body) async {
    final res = await _dio.patch('/expenses/recurring/$id', data: body);
    return RecurringTemplate.fromJson(_map(res.data)['template'] as Map<String, dynamic>);
  }

  /// "Log this month" — one occurrence of a recurring template, entered by
  /// hand with its own amount/vendor/payment (same shape as [createExpense]),
  /// linked back via recurringTemplateId. Advances the template's
  /// nextDueDate server-side.
  Future<Expense> logRecurringOccurrence(int templateId, FormData form) async {
    final res = await _dio.post('/expenses/recurring/$templateId/log', data: form);
    return Expense.fromJson(_map(res.data)['expense'] as Map<String, dynamic>);
  }

  // ===== OTHER INCOME (income.manage) =====
  //
  // Full CRUD, mirroring the EXPENSES section above exactly — payer is the
  // same shared dbo.vendors directory [expenseVendors] reads, through the
  // Income module's own route with type 'income'.

  Future<List<IncomeCategory>> incomeCategories({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/income/categories',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['categories'] as List? ?? [])
        .map((e) => IncomeCategory.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Answers with the created row — resolveCategoryId (the create-on-first-use
  /// flow the income/recurring forms both run, mirroring resolveCategoryId in
  /// IncomePanel.jsx) needs the new id straight back, not a reload.
  Future<IncomeCategory> createIncomeCategory(String name) async {
    final res = await _dio.post('/income/categories', data: {'name': name});
    return IncomeCategory.fromJson(_map(res.data)['category'] as Map<String, dynamic>);
  }

  Future<void> updateIncomeCategory(int id, {String? name, bool? isActive}) async {
    await _dio.patch(
      '/income/categories/$id',
      data: {
        if (name != null) 'name': name,
        if (isActive != null) 'isActive': isActive,
      },
    );
  }

  /// Same dbo.vendors directory [expenseVendors] reads, through the Income
  /// module's own route.
  Future<List<Vendor>> incomePayers({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/income/payers',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['payers'] as List? ?? [])
        .map((e) => Vendor.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Answers with the created row — same reason [createIncomeCategory] does:
  /// resolvePayerId needs the new id straight back.
  Future<Vendor> createIncomePayer(Map<String, dynamic> body) async {
    final res = await _dio.post('/income/payers', data: body);
    return Vendor.fromJson(_map(res.data)['payer'] as Map<String, dynamic>);
  }

  Future<void> updateIncomePayer(int id, Map<String, dynamic> body) async {
    await _dio.patch('/income/payers/$id', data: body);
  }

  Future<List<IncomeEntry>> income({
    int? categoryId,
    int? payerId,
    int? recurringTemplateId,
    String? from,
    String? to,
  }) async {
    final res = await _dio.get(
      '/income',
      queryParameters: {
        if (categoryId != null) 'categoryId': categoryId,
        if (payerId != null) 'payerId': payerId,
        if (recurringTemplateId != null) 'recurringTemplateId': recurringTemplateId,
        if (from != null) 'from': from,
        if (to != null) 'to': to,
      },
    );
    return (_map(res.data)['income'] as List? ?? [])
        .map((e) => IncomeEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<IncomeEntry> incomeEntry(int id) async {
    final res = await _dio.get('/income/$id');
    return IncomeEntry.fromJson(_map(res.data)['income'] as Map<String, dynamic>);
  }

  /// Log a receipt of other income. Multipart for the receipt photo, same as
  /// [createExpense].
  Future<IncomeEntry> createIncomeEntry(FormData form) async {
    final res = await _dio.post('/income', data: form);
    return IncomeEntry.fromJson(_map(res.data)['income'] as Map<String, dynamic>);
  }

  Future<IncomeEntry> updateIncomeEntry(int id, FormData form) async {
    final res = await _dio.patch('/income/$id', data: form);
    return IncomeEntry.fromJson(_map(res.data)['income'] as Map<String, dynamic>);
  }

  Future<void> deleteIncomeEntry(int id) async {
    await _dio.delete('/income/$id');
  }

  /// Receipts logged against one income entry — mirrors listPayments in
  /// expenses.service.js. An entry can be settled in more than one receipt,
  /// so this is a running list, not a single field on the entry.
  Future<List<IncomeReceipt>> incomeReceipts(int incomeId) async {
    final res = await _dio.get('/income/$incomeId/receipts');
    return (_map(res.data)['receipts'] as List? ?? [])
        .map((e) => IncomeReceipt.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Logs a new receipt against the income entry; answers with the entry's
  /// own updated amountReceived/paymentStatus, same as [addExpensePayment].
  Future<IncomeEntry> addIncomeReceipt(int incomeId, Map<String, dynamic> body) async {
    final res = await _dio.post('/income/$incomeId/receipts', data: body);
    return IncomeEntry.fromJson(_map(res.data)['income'] as Map<String, dynamic>);
  }

  Future<IncomeEntry> deleteIncomeReceipt(int incomeId, int receiptId) async {
    final res = await _dio.delete('/income/$incomeId/receipts/$receiptId');
    return IncomeEntry.fromJson(_map(res.data)['income'] as Map<String, dynamic>);
  }

  /// The receipt/proof document, behind the same authenticated-bytes door
  /// [expenseBill] uses.
  Future<Response<List<int>>> incomeReceiptFile(int id) => _dio.get<List<int>>(
    '/income/$id/receipt',
    options: Options(responseType: ResponseType.bytes),
  );

  Future<IncomeSummary> incomeSummary({int? year}) async {
    final res = await _dio.get(
      '/income/summary',
      queryParameters: {if (year != null) 'year': year},
    );
    return IncomeSummary.fromJson(_map(res.data)['summary'] as Map<String, dynamic>);
  }

  Future<List<IncomeRecurringTemplate>> incomeRecurringTemplates({bool includeInactive = false}) async {
    final res = await _dio.get(
      '/income/recurring',
      queryParameters: {'includeInactive': includeInactive},
    );
    return (_map(res.data)['templates'] as List? ?? [])
        .map((e) => IncomeRecurringTemplate.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<IncomeRecurringTemplate> createIncomeRecurringTemplate(Map<String, dynamic> body) async {
    final res = await _dio.post('/income/recurring', data: body);
    return IncomeRecurringTemplate.fromJson(_map(res.data)['template'] as Map<String, dynamic>);
  }

  Future<IncomeRecurringTemplate> updateIncomeRecurringTemplate(int id, Map<String, dynamic> body) async {
    final res = await _dio.patch('/income/recurring/$id', data: body);
    return IncomeRecurringTemplate.fromJson(_map(res.data)['template'] as Map<String, dynamic>);
  }

  /// "Log this month" — one occurrence of a recurring template, entered by
  /// hand with its own amount/payer/payment (same shape as [createIncomeEntry]),
  /// linked back via recurringTemplateId. Advances the template's
  /// nextDueDate server-side.
  Future<IncomeEntry> logIncomeRecurringOccurrence(int templateId, FormData form) async {
    final res = await _dio.post('/income/recurring/$templateId/log', data: form);
    return IncomeEntry.fromJson(_map(res.data)['income'] as Map<String, dynamic>);
  }

  // ===== STAFF & ROLES (staff.manage) =====

  Future<List<StaffMember>> staff() async {
    final res = await _dio.get('/staff');
    return (_map(res.data)['staff'] as List? ?? [])
        .map((e) => StaffMember.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Answers with the new login's id — the caller reloads the list itself
  /// rather than trusting a partial echo back.
  Future<int> createStaff(Map<String, dynamic> body) async {
    final res = await _dio.post('/staff', data: body);
    return asInt(_map(res.data)['id']);
  }

  Future<StaffMember?> updateStaff(int id, Map<String, dynamic> body) async {
    final res = await _dio.patch('/staff/$id', data: body);
    final staff = _map(res.data)['staff'];
    return staff is Map<String, dynamic> ? StaffMember.fromJson(staff) : null;
  }

  Future<void> resetStaffPassword(int id, String tempPassword) async {
    await _dio.patch(
      '/staff/$id/password',
      data: {'tempPassword': tempPassword},
    );
  }

  /// The effective role list for this lodge plus the permission catalog it
  /// was built against, in one call — see roles.controller.js's own reason.
  Future<RolesCatalog> roles() async {
    final res = await _dio.get('/roles');
    final map = _map(res.data);
    return RolesCatalog(
      roles: (map['roles'] as List? ?? [])
          .map((e) => LodgeRole.fromJson(e as Map<String, dynamic>))
          .toList(),
      permissions: (map['permissions'] as List? ?? [])
          .map((e) => PermissionInfo.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  /// Answers with the new role's key, slugged server-side from its name.
  Future<String> createRole(Map<String, dynamic> body) async {
    final res = await _dio.post('/roles', data: body);
    return _map(res.data)['roleKey']?.toString() ?? '';
  }

  Future<LodgeRole> updateRole(
    String roleKey,
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.patch('/roles/$roleKey', data: body);
    return LodgeRole.fromJson(_map(res.data)['role'] as Map<String, dynamic>);
  }

  /// Drops a built-in role's lodge-specific override, back to the shipped
  /// default. Refused for anything that isn't a built-in — see
  /// resetRole on the server.
  Future<LodgeRole> resetRole(String roleKey) async {
    final res = await _dio.patch('/roles/$roleKey/reset');
    return LodgeRole.fromJson(_map(res.data)['role'] as Map<String, dynamic>);
  }

  Future<void> deleteRole(String roleKey) async {
    await _dio.delete('/roles/$roleKey');
  }

  // ===== ENQUIRIES (enquiries.manage) =====

  /// Everything guests have sent from the public page in the last 30 days,
  /// newest first.
  Future<List<Enquiry>> enquiries() async {
    final res = await _dio.get('/enquiries');
    return (_map(res.data)['enquiries'] as List? ?? [])
        .map((e) => Enquiry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// The NEW ones only, newest first and capped — what the alert bell polls.
  Future<List<EnquiryAlertItem>> newEnquiries() async {
    final res = await _dio.get('/enquiries/summary');
    return (_map(res.data)['items'] as List? ?? [])
        .map((e) => EnquiryAlertItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Enquiry> updateEnquiryStatus(int id, String status) async {
    final res = await _dio.patch('/enquiries/$id', data: {'status': status});
    return Enquiry.fromJson(_map(res.data)['enquiry'] as Map<String, dynamic>);
  }

  /// id -> name lookups for an enquiry's room type, venue and extras.
  Future<EnquiryCatalogue> enquiryCatalogue() async {
    final res = await _dio.get('/enquiries/catalogue');
    return EnquiryCatalogue.fromJson(_map(res.data));
  }

  // ===== CUSTOMERS (customers.manage) =====

  Future<CustomersResult> customers() async {
    final res = await _dio.get('/customers');
    final map = _map(res.data);
    return CustomersResult(
      customers: (map['customers'] as List? ?? [])
          .map((e) => Customer.fromJson(e as Map<String, dynamic>))
          .toList(),
      stats: CustomersStats.fromJson(
        (map['stats'] as Map<String, dynamic>?) ?? const {},
      ),
    );
  }

  Future<CustomerDetail> customer(int id) async {
    final res = await _dio.get('/customers/$id');
    return CustomerDetail.fromJson(
      _map(res.data)['customer'] as Map<String, dynamic>,
    );
  }

  /// Answers with the new customer's id — the caller reloads the list itself
  /// rather than trusting a partial echo back.
  Future<int> createCustomer(Map<String, dynamic> body) async {
    final res = await _dio.post('/customers', data: body);
    return asInt(_map(res.data)['id']);
  }

  Future<Customer?> updateCustomer(int id, Map<String, dynamic> body) async {
    final res = await _dio.patch('/customers/$id', data: body);
    final customer = _map(res.data)['customer'];
    return customer is Map<String, dynamic> ? Customer.fromJson(customer) : null;
  }

  /// Registered ahead of /customers/:id on the backend so "feedback" is never
  /// read as a customer id.
  Future<CustomerFeedbackResult> customerFeedback() async {
    final res = await _dio.get('/customers/feedback');
    return CustomerFeedbackResult.fromJson(_map(res.data));
  }

  // ===== OTHER SERVICES (rooms.manage / bookings.manage / billing.manage) =====

  Future<List<LodgeService>> lodgeServices({bool includeInactive = false}) async {
    final res = await _dio.get('/lodge-services', queryParameters: {'includeInactive': includeInactive});
    return (_map(res.data)['services'] as List? ?? [])
        .map((e) => LodgeService.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Plain JSON for a status-only change (toggleActive); multipart FormData
  /// when the form carries a photo — see serviceImageUpload on the server.
  Future<LodgeService> createLodgeService(dynamic body) async {
    final res = await _dio.post('/lodge-services', data: body);
    return LodgeService.fromJson(_map(res.data)['service'] as Map<String, dynamic>);
  }

  Future<LodgeService> updateLodgeService(int id, dynamic body) async {
    final res = await _dio.patch('/lodge-services/$id', data: body);
    return LodgeService.fromJson(_map(res.data)['service'] as Map<String, dynamic>);
  }

  Future<List<ServiceUsage>> serviceUsages({String status = 'all'}) async {
    final res = await _dio.get('/lodge-services/usages', queryParameters: {'status': status});
    return (_map(res.data)['usages'] as List? ?? [])
        .map((e) => ServiceUsage.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ServiceUsage> startServiceUsage(Map<String, dynamic> body) async {
    final res = await _dio.post('/lodge-services/usages', data: body);
    return ServiceUsage.fromJson(_map(res.data)['usage'] as Map<String, dynamic>);
  }

  Future<ServiceUsage> updateServiceUsage(int id, Map<String, dynamic> body) async {
    final res = await _dio.patch('/lodge-services/usages/$id', data: body);
    return ServiceUsage.fromJson(_map(res.data)['usage'] as Map<String, dynamic>);
  }

  Future<ServiceUsage> completeServiceUsage(int id) async {
    final res = await _dio.post('/lodge-services/usages/$id/complete');
    return ServiceUsage.fromJson(_map(res.data)['usage'] as Map<String, dynamic>);
  }

  Future<ServiceUsage> cancelServiceUsage(int id) async {
    final res = await _dio.post('/lodge-services/usages/$id/cancel');
    return ServiceUsage.fromJson(_map(res.data)['usage'] as Map<String, dynamic>);
  }

  // ===== HOUSEKEEPING (housekeeping.manage) =====

  Future<List<HousekeepingRoom>> housekeepingRooms() async {
    final res = await _dio.get('/housekeeping/rooms');
    return (_map(res.data)['rooms'] as List? ?? [])
        .map((e) => HousekeepingRoom.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> startCleaning(int roomId) async {
    await _dio.post('/housekeeping/rooms/$roomId/start');
  }

  Future<void> releaseRoom(int roomId) async {
    await _dio.post('/housekeeping/rooms/$roomId/release');
  }

  Future<void> finishCleaning(int roomId, Map<String, dynamic> body) async {
    await _dio.post('/housekeeping/rooms/$roomId/done', data: body);
  }

  Future<void> markRoomDirty(int roomId) async {
    await _dio.post('/housekeeping/rooms/$roomId/dirty');
  }

  Future<void> setRoomOutOfOrder(int roomId, Map<String, dynamic> body) async {
    await _dio.post('/housekeeping/rooms/$roomId/out-of-order', data: body);
  }

  Future<List<HousekeepingIssue>> housekeepingIssues({String scope = 'all'}) async {
    final res = await _dio.get('/housekeeping/issues', queryParameters: {'scope': scope});
    return (_map(res.data)['issues'] as List? ?? [])
        .map((e) => HousekeepingIssue.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<OpenIssueSummary> openIssueSummary() async {
    final res = await _dio.get('/housekeeping/issues/count');
    return OpenIssueSummary.fromJson(_map(res.data));
  }

  Future<void> closeHousekeepingIssue(int logId, Map<String, dynamic> body) async {
    await _dio.post('/housekeeping/issues/$logId/close', data: body);
  }

  // Event venues — the same board, same shape, a hall or lawn instead of a
  // room. Empty list wherever Events is off.
  Future<List<HousekeepingRoom>> housekeepingVenues() async {
    final res = await _dio.get('/housekeeping/venues');
    return (_map(res.data)['venues'] as List? ?? [])
        .map((e) => HousekeepingRoom.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> startVenueCleaning(int venueId) async {
    await _dio.post('/housekeeping/venues/$venueId/start');
  }

  Future<void> releaseVenue(int venueId) async {
    await _dio.post('/housekeeping/venues/$venueId/release');
  }

  Future<void> finishVenueCleaning(int venueId, Map<String, dynamic> body) async {
    await _dio.post('/housekeeping/venues/$venueId/done', data: body);
  }

  Future<void> markVenueDirty(int venueId) async {
    await _dio.post('/housekeeping/venues/$venueId/dirty');
  }

  Future<void> setVenueOutOfOrder(int venueId, Map<String, dynamic> body) async {
    await _dio.post('/housekeeping/venues/$venueId/out-of-order', data: body);
  }

  // ===== LAUNDRY (laundry.manage) =====

  Future<LinenBoard> linenBoard() async {
    final res = await _dio.get('/housekeeping/linen');
    return LinenBoard.fromJson(_map(res.data));
  }

  Future<void> createLinenItem(Map<String, dynamic> body) async {
    await _dio.post('/housekeeping/linen/items', data: body);
  }

  Future<void> updateLinenItem(int id, Map<String, dynamic> body) async {
    await _dio.patch('/housekeeping/linen/items/$id', data: body);
  }

  Future<void> receiveLinenHandovers(List<int> movementIds) async {
    await _dio.post('/housekeeping/linen/handovers/receive', data: {'movementIds': movementIds});
  }

  Future<void> sendToLaundry(Map<String, dynamic> body) async {
    await _dio.post('/housekeeping/linen/send', data: body);
  }

  Future<void> receiveFromLaundry(Map<String, dynamic> body) async {
    await _dio.post('/housekeeping/linen/receive', data: body);
  }

  Future<void> recordLinenLoss(Map<String, dynamic> body) async {
    await _dio.post('/housekeeping/linen/loss', data: body);
  }

  Future<List<RecentGarment>> recentGarments() async {
    final res = await _dio.get('/housekeeping/laundry/garments');
    return (_map(res.data)['garments'] as List? ?? [])
        .map((e) => RecentGarment.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<LaundryGuestStay>> laundryInHouseGuests() async {
    final res = await _dio.get('/housekeeping/laundry/in-house');
    return (_map(res.data)['guests'] as List? ?? [])
        .map((e) => LaundryGuestStay.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<LaundryOrder>> laundryOrders({String scope = 'all'}) async {
    final res = await _dio.get('/housekeeping/laundry/orders', queryParameters: {'scope': scope});
    return (_map(res.data)['orders'] as List? ?? [])
        .map((e) => LaundryOrder.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<LaundryOrder> createLaundryOrder(Map<String, dynamic> body) async {
    final res = await _dio.post('/housekeeping/laundry/orders', data: body);
    return LaundryOrder.fromJson(_map(res.data)['order'] as Map<String, dynamic>);
  }

  Future<LaundryOrder> setLaundryStatus(int id, Map<String, dynamic> body) async {
    final res = await _dio.post('/housekeeping/laundry/orders/$id/status', data: body);
    return LaundryOrder.fromJson(_map(res.data)['order'] as Map<String, dynamic>);
  }

  // ===== BAR (bar.take / bar.bill / bar.manage / bar.report) =====

  Future<BarMenu> barMenu() async => BarMenu.fromJson(_map((await _dio.get('/bar/menu')).data));

  Future<BarSettings> updateBarSettings(Map<String, dynamic> body) async =>
      BarSettings.fromJson(_map((await _dio.patch('/bar/settings', data: body)).data));

  Future<void> saveBarCategory(int? id, Map<String, dynamic> body) async {
    if (id == null) {
      await _dio.post('/bar/categories', data: body);
    } else {
      await _dio.patch('/bar/categories/$id', data: body);
    }
  }

  Future<void> deleteBarCategory(int id) async {
    await _dio.delete('/bar/categories/$id');
  }

  Future<void> createBarProduct(Map<String, dynamic> body) async {
    await _dio.post('/bar/products', data: body);
  }

  Future<void> updateBarProduct(int id, Map<String, dynamic> body) async {
    await _dio.patch('/bar/products/$id', data: body);
  }

  Future<void> addBarSize(int productId, Map<String, dynamic> body) async {
    await _dio.post('/bar/products/$productId/sizes', data: body);
  }

  Future<void> updateBarSize(int sizeId, Map<String, dynamic> body) async {
    await _dio.patch('/bar/sizes/$sizeId', data: body);
  }

  Future<void> adjustBarStock(int productId, Map<String, dynamic> body) async {
    await _dio.post('/bar/stock/$productId/adjust', data: body);
  }

  Future<List<BarMovement>> barMovements(int productId) async {
    final res = await _dio.get('/bar/stock/$productId/movements');
    return (_map(res.data)['movements'] as List? ?? [])
        .map((e) => BarMovement.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<List<BarOrder>> barOrders() async {
    final res = await _dio.get('/bar/orders');
    return _barOrders(res.data);
  }

  Future<List<BarOrder>> barHistory(String from, String to) async {
    final res = await _dio.get('/bar/orders/history', queryParameters: {'from': from, 'to': to});
    return _barOrders(res.data);
  }

  List<BarOrder> _barOrders(dynamic data) => (_map(data)['orders'] as List? ?? [])
      .map((e) => BarOrder.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();

  Future<BarTargets> barTargets() async => BarTargets.fromJson(_map((await _dio.get('/bar/targets')).data));

  /// The restaurant menu, for dishes added to a bar order.
  Future<List<MenuSection>> barFoodMenu() async {
    final res = await _dio.get('/bar/food-menu');
    return (_map(res.data)['sections'] as List? ?? [])
        .map((e) => MenuSection.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Returns the new order's id.
  Future<int> createBarOrder(Map<String, dynamic> body) async =>
      asInt(_map((await _dio.post('/bar/orders', data: body)).data)['id']);

  Future<void> addBarOrderItems(int id, Map<String, dynamic> body) async {
    await _dio.post('/bar/orders/$id/items', data: body);
  }

  Future<void> setBarItemQty(int id, int itemId, int quantity) async {
    await _dio.patch('/bar/orders/$id/items/$itemId', data: {'quantity': quantity});
  }

  Future<void> cancelBarItem(int id, int itemId) async {
    await _dio.post('/bar/orders/$id/items/$itemId/cancel');
  }

  Future<void> cancelBarOrder(int id) async {
    await _dio.post('/bar/orders/$id/cancel');
  }

  Future<void> deliverBarOrder(int id) async {
    await _dio.post('/bar/orders/$id/deliver');
  }

  Future<void> deliverBarItem(int id, int itemId) async {
    await _dio.post('/bar/orders/$id/items/$itemId/deliver');
  }

  Future<void> deliverBarFoodItem(int foodOrderId, int itemId) async {
    await _dio.post('/bar/food-orders/$foodOrderId/items/$itemId/deliver');
  }

  /// Move an open bar table order to another customer (or rename them).
  Future<void> barSetCustomer(int id, String? tag) async {
    await _dio.patch('/bar/orders/$id/customer', data: {'customerTag': tag});
  }

  Future<void> barAddToRoom(int id, int bookingId, int roomId, {num discountAmount = 0}) async {
    await _dio.post('/bar/orders/$id/add-to-room', data: {
      'bookingId': bookingId,
      'roomId': roomId,
      if (discountAmount > 0) 'discountAmount': discountAmount,
    });
  }

  Future<List<BarTab>> barTabs() async {
    final res = await _dio.get('/bar/tabs');
    return (_map(res.data)['tabs'] as List? ?? [])
        .map((e) => BarTab.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<BarBill> issueBarBill(Map<String, dynamic> body) async =>
      BarBill.fromJson(_map((await _dio.post('/bar/bills', data: body)).data));

  Future<BarBill> barBill(int id) async => BarBill.fromJson(_map((await _dio.get('/bar/bills/$id')).data));

  Future<List<BarBillRow>> barBills(String from, String to) async {
    final res = await _dio.get('/bar/bills', queryParameters: {'from': from, 'to': to});
    return (_map(res.data)['bills'] as List? ?? [])
        .map((e) => BarBillRow.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<BarSales> barSalesReport(String from, String to) async =>
      BarSales.fromJson(_map((await _dio.get('/bar/reports/sales', queryParameters: {'from': from, 'to': to})).data));

  Future<List<BarStockRow>> barStockReport(String from, String to) async {
    final res = await _dio.get('/bar/reports/stock', queryParameters: {'from': from, 'to': to});
    return (_map(res.data)['products'] as List? ?? [])
        .map((e) => BarStockRow.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  // ── Credit accounts ──────────────────────────────────────────────────────

  /// Accounts matching [q] (name, phone, GSTIN), each with what it owes.
  Future<List<CreditParty>> creditParties({String? q, bool includeInactive = false}) async {
    final res = await _dio.get('/credit/parties', queryParameters: {
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      if (includeInactive) 'includeInactive': 'true',
    });
    return (_map(res.data)['parties'] as List? ?? [])
        .map((e) => CreditParty.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<CreditPartyDetail> creditParty(int id) async =>
      CreditPartyDetail.fromJson(_map(_map((await _dio.get('/credit/parties/$id')).data)['party']));

  /// Money received later against an account's bills; the server applies it
  /// to the oldest bills first.
  Future<CreditPartyDetail> createCreditReceipt(int partyId, Map<String, dynamic> body, {String? idempotencyKey}) async {
    final res = await _dio.post('/credit/parties/$partyId/receipts', data: body, options: _keyed(idempotencyKey));
    return CreditPartyDetail.fromJson(_map(_map(res.data)['party']));
  }

  Future<CreditPartyDetail> voidCreditReceipt(int receiptId, String reason) async {
    final res = await _dio.post('/credit/receipts/$receiptId/void', data: {'reason': reason});
    return CreditPartyDetail.fromJson(_map(_map(res.data)['party']));
  }

  Future<CreditAging> creditAging() async => CreditAging.fromJson(_map((await _dio.get('/credit/reports/outstanding')).data));

  Future<CreditRegister> creditRegister(String from, String to, {String? source}) async => CreditRegister.fromJson(
    _map((await _dio.get('/credit/reports/register', queryParameters: {'from': from, 'to': to, if (source != null && source.isNotEmpty) 'source': source})).data),
  );

  Future<CreditMonth> creditMonth() async => CreditMonth.fromJson(_map((await _dio.get('/credit/reports/summary')).data));

  // ── Online bookings (Aiosell): the owner's setup and what needs the desk ──

  Future<ChannelState> channelState() async => ChannelState.fromJson(_map((await _dio.get('/channel')).data));

  Future<ChannelAttentionCount> channelAttentionCount() async =>
      ChannelAttentionCount.fromJson(_map((await _dio.get('/channel/attention-count')).data));

  Future<ChannelState> setChannelEnabled(bool enabled) async =>
      ChannelState.fromJson(_map((await _dio.put('/channel/connection', data: {'isEnabled': enabled})).data));

  Future<ChannelState> saveChannelRoomMaps(List<ChannelRoomMap> maps) async => ChannelState.fromJson(
    _map((await _dio.put('/channel/room-maps', data: {'maps': [for (final m in maps) m.toJson()]})).data),
  );

  /// Room types and rate plans as Aiosell has them, to fill the map from.
  Future<List<ChannelRoomMap>> channelPropertyRooms() async {
    final rooms = _map((await _dio.get('/channel/property-details')).data)['rooms'] as List? ?? const [];
    return [
      for (final r in rooms)
        ChannelRoomMap(
          roomCode: (r as Map)['roomCode']?.toString() ?? '',
          rateplanCodes: ((r['rateplanCodes'] as List?) ?? const []).join(', '),
        ),
    ];
  }

  /// Tries an online booking again with what the platform sent. Returns whether it was placed.
  Future<bool> retryChannelEvent(int id) async =>
      _map((await _dio.post('/channel/events/$id/retry')).data)['placed'] == true;

  Future<void> resolveChannelEvent(int id) async {
    await _dio.post('/channel/events/$id/resolve');
  }

  Future<void> retryChannelPush() async {
    await _dio.post('/channel/retry-push');
  }

  /// Asks Aiosell for bookings we may have missed. Returns { checked, added, cancelled, failed }.
  Future<Map<String, dynamic>> reconcileChannel() async =>
      Map<String, dynamic>.from(_map((await _dio.post('/channel/reconcile')).data)['counts'] as Map);

  /// Dio hands back `dynamic`; every one of these routes answers with an
  /// object. Narrowed in one place so no call site has to cast.
  Map<String, dynamic> _map(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    throw StateError('Expected an object from the server, got ${data.runtimeType}');
  }
}
