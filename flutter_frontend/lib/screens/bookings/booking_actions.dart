import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/booking.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/overstay.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../billing/issue_bill_screen.dart';
import '../theme.dart';
import 'cancel_booking_sheet.dart';
import 'check_in_sheet.dart';
import 'overstay_dialog.dart';

/// Check in, check out, or cancel a stay — the three moves the register and
/// the tape chart both offer on a booking, kept in one place so a dialog's
/// wording exists exactly once.
///
/// Takes an id and the few display fields a dialog needs rather than a
/// [Booking] itself, because the tape chart's own rows are the lean
/// GET /bookings/tape-chart shape — no advance, no balance — and asking it to
/// carry fields it was never sent would mean faking them. Where a real figure
/// is required (check-in's balance due) this asks the server for the full
/// booking first, the same way every other money figure in this app is
/// trusted from the server rather than worked out from a summary row.
class BookingActions {
  final BuildContext context;
  final WidgetRef ref;

  const BookingActions(this.context, this.ref);

  static Color statusColor(String? status) {
    switch (status) {
      case 'CHECKED_IN':
        return AppTheme.checkedIn;
      case 'CHECKED_OUT':
        return AppTheme.stayed;
      case 'CANCELLED':
        return AppTheme.muted;
      default:
        return AppTheme.reserved;
    }
  }

  static String statusLabel(String? status) {
    switch (status) {
      case 'CHECKED_IN':
        return 'Checked in';
      case 'CHECKED_OUT':
        return 'Checked out';
      case 'CANCELLED':
        return 'Cancelled';
      default:
        // Matches the web's STAY_STATUS_CHIP_LABEL: not arrived yet = reserved.
        return 'Reserved';
    }
  }

  /// Whether the reserved date has arrived — the server opens check-in from
  /// that date onward and answers 409 before it.
  static bool checkInOpen(String? checkInDate) {
    if (checkInDate == null) return false;
    final start = DateTime.tryParse(checkInDate);
    if (start == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return !DateTime(start.year, start.month, start.day).isAfter(today);
  }

  /// Check a reservation in at the door. Fetches the booking in full first —
  /// the sheet shows what is left to collect, and only the server's own
  /// figures for the total and the advance already on file can be trusted.
  Future<bool> checkIn(int bookingId, {String? guestName}) async {
    final vm = ref.read(bookingViewModelProvider.notifier);
    final full = await vm.loadBooking(bookingId);
    if (!context.mounted) return false;
    if (full == null) {
      _say(ref.read(bookingViewModelProvider).error ?? 'Could not open this stay.');
      return false;
    }

    final result = await showCheckInSheet(context, full);
    if (result == null || !context.mounted) return false;

    final done = await vm.checkInReservation(
      bookingId,
      idProofType: result.idProofType,
      idProofNumber: result.idProofNumber,
      idProofFile: result.idProofFile,
      guestAddress: result.guestAddress,
      advanceLines: result.advanceLines,
      guests: result.guests,
      vehicles: result.vehicles,
    );
    if (!context.mounted) return false;
    if (done == null) {
      _say(ref.read(bookingViewModelProvider).error ?? 'Could not check in.');
      return false;
    }
    _say('${guestName ?? 'The guest'} is checked in.');
    return true;
  }

  /// Call off a reservation, once reception has settled whatever advance is
  /// on file. Fetches the booking in full first, the same reason [checkIn]
  /// does — the settlement sheet has to state a real advance and a real
  /// stay total, and only the server's own figures for those can be trusted.
  Future<bool> cancel(int bookingId) async {
    final vm = ref.read(bookingViewModelProvider.notifier);
    final full = await vm.loadBooking(bookingId);
    if (!context.mounted) return false;
    if (full == null) {
      _say(ref.read(bookingViewModelProvider).error ?? 'Could not open this stay.');
      return false;
    }

    final settlement = await showCancelBookingSheet(context, full);
    if (settlement == null || !context.mounted) return false;

    final done = await vm.cancelBooking(
      bookingId,
      reason: settlement.reason,
      refundAmount: settlement.refundAmount,
      refundMethod: settlement.refundMethod,
      cancellationCharge: settlement.cancellationCharge,
      chargeMethod: settlement.chargeMethod,
    );
    if (!context.mounted) return false;
    if (done == null) {
      _say(ref.read(bookingViewModelProvider).error ?? 'Could not cancel.');
      return false;
    }
    _say('Booking cancelled.');
    return true;
  }

  /// Checking out: ask whether the guest stayed past the booked nights (the
  /// overstay prompt), then open the bill.
  ///
  /// On success this hands off to Billing directly, the way the web page's
  /// own `onBillStay` does: the stay panel closes — there is nothing left on
  /// it to look at, the stay is over — and the bill for it opens in its
  /// place, already loaded, rather than leaving the desk to find it again in
  /// the billing queue.
  Future<bool> checkOut(int bookingId, {required Booking booking}) async {
    final vm = ref.read(bookingViewModelProvider.notifier);

    final overstay = await vm.askOverstay(bookingId);
    if (!context.mounted) return false;
    if (overstay == null) {
      _say(ref.read(bookingViewModelProvider).error ?? 'Could not check out.');
      return false;
    }
    final late = await _resolveOverstay(overstay, bookingId, null);
    if (late == null || !context.mounted) return false;

    // The guest is still checked in. The server no longer lets a stay end on
    // its own (a stay could read "checked out" with nothing collected), so the
    // bill opens as a settlement: they leave only when it is paid and issued.
    final navigator = Navigator.of(context);
    await ref.read(billingViewModelProvider.notifier).open(
      _stayFor(booking),
      settle: BillSettle(roomCheckOutTimes: late.times),
    );
    await navigator.push(MaterialPageRoute(builder: (_) => const IssueBillScreen()));
    if (!context.mounted) return false;

    // Backed out of the bill: nothing was settled, the guest is still here and
    // this stay panel is still the right place to be.
    if (ref.read(billingViewModelProvider).lastSettledBookingId != bookingId) {
      return false;
    }
    // The stay is over — nothing left on this panel to look at.
    navigator.pop();
    return false;
  }

  /// What the bill screen needs to know about a stay it is about to open.
  BillableStay _stayFor(Booking booking) => BillableStay(
    id: booking.id,
    guestName: booking.guestName,
    guestPhone: booking.guestPhone,
    roomNumber: booking.roomNumber,
    categoryName: booking.categoryName,
    checkInDate: booking.checkInDate,
    checkOutDate: booking.checkOutDate,
    totalPrice: booking.totalPrice,
    advanceAmount: booking.advanceAmount,
  );

  /// Checking one room of a multi-room stay out on its own — the same steps
  /// as [checkOut], scoped to a single room: each keeps its own dates.
  ///
  /// While other rooms are still checked in, the stay carries on: this
  /// returns true so the caller reloads the same detail screen showing the
  /// rooms as they now stand. Once this was the last room, it behaves like
  /// [checkOut] — off to Billing, same as the whole-stay move.
  Future<bool> checkOutRoom(
    int bookingId,
    int roomId, {
    required Booking booking,
  }) async {
    final vm = ref.read(bookingViewModelProvider.notifier);

    final overstay = await vm.askRoomOverstay(bookingId, roomId);
    if (!context.mounted) return false;
    if (overstay == null) {
      _say(ref.read(bookingViewModelProvider).error ?? 'Could not check out this room.');
      return false;
    }
    final late = await _resolveOverstay(overstay, bookingId, roomId);
    if (late == null || !context.mounted) return false;

    // Same settlement as the whole stay, scoped to this one room: it pays for
    // its own nights and leaves; the bill itself comes with the last room.
    final navigator = Navigator.of(context);
    await ref.read(billingViewModelProvider.notifier).open(
      _stayFor(booking),
      settle: BillSettle(roomId: roomId, roomCheckOutTimes: late.times),
    );
    await navigator.push(MaterialPageRoute(builder: (_) => const IssueBillScreen()));
    if (!context.mounted) return false;

    final billing = ref.read(billingViewModelProvider);
    if (billing.lastSettledBookingId != bookingId) return false;
    // Other rooms are still staying: reload this same panel to show them.
    if (billing.lastSettleMode == 'ROOM') return true;
    // That was the last room, and the bill has been issued.
    navigator.pop();
    return false;
  }

  /// A guest who stayed past the booked nights: ask when they actually left and
  /// whether to bill the extra nights. Yes moves the room's check-out to that
  /// date on the server; No leaves the stay as booked. Null = backed out (or the
  /// server refused, e.g. the room is booked); otherwise carry on to the bill,
  /// with the departures to record when the guest left before today.
  Future<({Map<String, String>? times})?> _resolveOverstay(
    Overstay late,
    int bookingId,
    int? roomId,
  ) async {
    if (late.overstayNights <= 0) return (times: null);
    final booked = DateTime.tryParse(late.checkOutDate ?? '');
    final today = DateTime.tryParse(late.today ?? '');
    if (booked == null || today == null) {
      _say('Could not check out.');
      return null;
    }
    final answer = await showDialog<OverstayAnswer>(
      context: context,
      barrierDismissible: false,
      builder: (_) => OverstayDialog(late: late, booked: booked, today: today),
    );
    if (answer == null || !context.mounted) return null;
    final rid = roomId ?? late.roomId;
    if (answer.addNights) {
      final vm = ref.read(bookingViewModelProvider.notifier);
      if (rid == null || !await vm.extendOverstay(bookingId, rid, answer.leftOn)) {
        if (context.mounted) _say(ref.read(bookingViewModelProvider).error ?? 'Could not add the extra nights.');
        return null;
      }
    }
    final leftAt = answer.leftAt;
    return (times: rid == null || leftAt == null ? null : {'$rid': leftAt});
  }

  void _say(String message) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), backgroundColor: AppTheme.heading),
  );
}
