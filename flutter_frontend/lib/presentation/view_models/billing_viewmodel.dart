import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/credit.dart';
import '../../domain/models/draft.dart';
import '../../domain/models/event_booking.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/lodge_service.dart' show ServiceUsage;
import '../../domain/usecase/billing_usecase.dart';
// A pure formatter over intl, no widgets — the message it builds is read by
// both this class and the screen, so it is formatted once, here.
import '../../widgets/format.dart';
import 'booking_viewmodel.dart' show BookingViewModel;

/// The billing screen: the queue of unbilled stays, the bills already issued,
/// and the one bill being cut right now.
class BillingState {
  final AsyncValue<List<BillableStay>> queue;

  /// Functions that are over (or marked complete) and have no bill yet —
  /// the events stream's own queue, mirrors [queue] for stays. Feeds the
  /// Event billing screen's "Ready to bill" tab.
  final AsyncValue<List<EventBooking>> eventQueue;
  final AsyncValue<List<FoodTab>> foodQueue;
  final AsyncValue<List<ServiceUsage>> serviceQueue;
  final AsyncValue<List<Invoice>> invoices;

  /// Every advance receipt on file for the lodge — merged alongside
  /// [invoices] into the Bills list, the same way the web's own
  /// `asDocument()` restates a receipt onto the invoice shape (Billing.jsx).
  final AsyncValue<List<AdvanceReceipt>> advanceReceipts;

  // ── The bill being cut ───────────────────────────────────────────────────
  final BillableStay? target;
  final BillPreview? preview;

  /// Set instead of [target]/[preview] when a table, room, or takeaway is
  /// being billed rather than a stay. Only one of the two pairs is ever
  /// non-null — the payment rows, [issuing] and [error] below are shared by
  /// whichever is in flight, since the desk only ever has one bill open.
  final FoodTab? foodTarget;
  final FoodBillPreview? foodPreview;

  /// Set instead of the two pairs above when a function is being settled —
  /// the event detail screen's "Settle & bill". Same rule: only one of the
  /// three targets is ever non-null.
  final EventBooking? eventTarget;
  final EventBillPreview? eventPreview;

  /// Set instead of the other targets when the desk is billing one or more
  /// completed services (laundry, pool, gaming ...) on their own document —
  /// the Services tab's "Bill selected".
  final List<ServiceUsage>? serviceTarget;
  final ServiceBillPreview? servicePreview;
  final bool previewing;
  final String? error;

  /// Whether the overstay charge reception agreed lands on this bill. Starts as
  /// yes — it was already agreed with the guest — and the person writing the
  /// bill is the one who can still take it back off.
  final bool includeLateCheckout;

  /// Free-text extras the desk added to this stay bill: {label, amount}. Sent
  /// with the preview and the issue; the server taxes them as part of the room.
  final List<Map<String, dynamic>> extraCharges;

  /// How the balance is being tendered. One row is the ordinary case.
  final List<PaymentDraft> payment;

  /// Part or all of the balance left to be paid later; see CreditSection.
  /// Edited in place by that widget, replaced with a fresh draft whenever a
  /// bill is opened.
  final CreditDraft? credit;

  /// Whether the desk has actually edited a payment row — chosen a method,
  /// typed an amount, added or removed a row. Until then the single row
  /// keeps tracking the balance due as it moves (a discount typed after the
  /// row was seeded must still land in it), the same way the web screen's
  /// own row stays derived from the balance until the desk touches it.
  final bool paymentTouched;

  final bool issuing;

  /// A discount the desk gives on a CYCLE stay, in rupees, as typed. Kept as
  /// the typed string; the server caps the amount and solves the document.
  /// Empty means nothing off — the bill prices every night that was booked.
  final String discountInput;

  /// The reason printed beside the discount on the bill.
  final String discountReason;

  /// Set when this bill is also the guest's checkout (see [BillSettle]).
  final BillSettle? settle;

  /// The stay a settlement last went through for, and how ('ROOM' or
  /// 'FINAL'). Not cleared by [BillingViewModel.close]: the screen that opened
  /// the bill reads it after the bill page has closed, to learn whether the
  /// guest actually left. Reset by the next [BillingViewModel.open].
  final int? lastSettledBookingId;
  final String? lastSettleMode;

  const BillingState({
    this.queue = const AsyncValue.loading(),
    this.eventQueue = const AsyncValue.loading(),
    this.foodQueue = const AsyncValue.loading(),
    this.serviceQueue = const AsyncValue.loading(),
    this.invoices = const AsyncValue.loading(),
    this.advanceReceipts = const AsyncValue.loading(),
    this.target,
    this.preview,
    this.foodTarget,
    this.foodPreview,
    this.eventTarget,
    this.eventPreview,
    this.serviceTarget,
    this.servicePreview,
    this.previewing = false,
    this.error,
    this.includeLateCheckout = true,
    this.extraCharges = const [],
    this.payment = const [],
    this.credit,
    this.paymentTouched = false,
    this.issuing = false,
    this.discountInput = '',
    this.discountReason = '',
    this.settle,
    this.lastSettledBookingId,
    this.lastSettleMode,
  });

  BillingState copyWith({
    AsyncValue<List<BillableStay>>? queue,
    AsyncValue<List<EventBooking>>? eventQueue,
    AsyncValue<List<FoodTab>>? foodQueue,
    AsyncValue<List<ServiceUsage>>? serviceQueue,
    AsyncValue<List<Invoice>>? invoices,
    AsyncValue<List<AdvanceReceipt>>? advanceReceipts,
    BillableStay? target,
    bool clearTarget = false,
    BillPreview? preview,
    bool clearPreview = false,
    FoodTab? foodTarget,
    bool clearFoodTarget = false,
    FoodBillPreview? foodPreview,
    bool clearFoodPreview = false,
    EventBooking? eventTarget,
    bool clearEventTarget = false,
    EventBillPreview? eventPreview,
    bool clearEventPreview = false,
    List<ServiceUsage>? serviceTarget,
    bool clearServiceTarget = false,
    ServiceBillPreview? servicePreview,
    bool clearServicePreview = false,
    bool? previewing,
    String? error,
    bool clearError = false,
    bool? includeLateCheckout,
    List<Map<String, dynamic>>? extraCharges,
    List<PaymentDraft>? payment,
    CreditDraft? credit,
    bool? paymentTouched,
    bool? issuing,
    String? discountInput,
    String? discountReason,
    BillSettle? settle,
    bool clearSettle = false,
    int? lastSettledBookingId,
    String? lastSettleMode,
    bool clearLastSettled = false,
  }) => BillingState(
    queue: queue ?? this.queue,
    eventQueue: eventQueue ?? this.eventQueue,
    foodQueue: foodQueue ?? this.foodQueue,
    serviceQueue: serviceQueue ?? this.serviceQueue,
    invoices: invoices ?? this.invoices,
    advanceReceipts: advanceReceipts ?? this.advanceReceipts,
    target: clearTarget ? null : (target ?? this.target),
    preview: clearPreview ? null : (preview ?? this.preview),
    foodTarget: clearFoodTarget ? null : (foodTarget ?? this.foodTarget),
    foodPreview: clearFoodPreview ? null : (foodPreview ?? this.foodPreview),
    eventTarget: clearEventTarget ? null : (eventTarget ?? this.eventTarget),
    eventPreview: clearEventPreview ? null : (eventPreview ?? this.eventPreview),
    serviceTarget: clearServiceTarget ? null : (serviceTarget ?? this.serviceTarget),
    servicePreview: clearServicePreview ? null : (servicePreview ?? this.servicePreview),
    previewing: previewing ?? this.previewing,
    error: clearError ? null : (error ?? this.error),
    includeLateCheckout: includeLateCheckout ?? this.includeLateCheckout,
    extraCharges: extraCharges ?? this.extraCharges,
    payment: payment ?? this.payment,
    credit: credit ?? this.credit,
    paymentTouched: paymentTouched ?? this.paymentTouched,
    issuing: issuing ?? this.issuing,
    discountInput: discountInput ?? this.discountInput,
    discountReason: discountReason ?? this.discountReason,
    settle: clearSettle ? null : (settle ?? this.settle),
    lastSettledBookingId: clearLastSettled
        ? null
        : (lastSettledBookingId ?? this.lastSettledBookingId),
    lastSettleMode: clearLastSettled
        ? null
        : (lastSettleMode ?? this.lastSettleMode),
  );

  /// Any stay can be discounted, except one room leaving on its own — the
  /// server ignores a discount there; it belongs on the final bill.
  bool get canDiscount => preview?.settleMode != 'ROOM';

  /// The typed discount, as money. Never sent as a percentage — the server
  /// re-derives that, so the two can't disagree on the document.
  num get cycleDiscount => num.tryParse(discountInput) ?? 0;

  /// What the guest owes on the bill as it currently stands — whichever kind
  /// of bill is open.
  num get balanceDue => foodTarget != null
      ? (foodPreview?.balanceDue ?? 0)
      : eventTarget != null
      ? (eventPreview?.balanceDue ?? 0)
      : serviceTarget != null
      ? (servicePreview?.balanceDue ?? 0)
      : (preview?.balanceDue ?? 0);

  /// A stay paid in full up front, or (for a table) nothing at all still
  /// owed. The bill still has to be issued — it is the tax document — but
  /// there is no money changing hands at the desk, so nothing about a
  /// payment is asked for: no rows, no method.
  bool get nothingDue => (balanceDue * 100).round() <= 0;

  /// Paid in full up front: a discount would push the bill under the advance
  /// and leave a negative balance, so it is not offered. Stays visible once a
  /// discount is typed so it can still be cleared.
  bool get hideDiscount =>
      (preview?.advancePaid ?? 0) > 0 && nothingDue && cycleDiscount == 0;

  /// What goes on credit, and so what the payment rows must add up to. With
  /// no credit the rows target the whole balance exactly as before.
  num get creditAmount => credit?.amountOf(balanceDue < 0 ? 0 : balanceDue) ?? 0;

  /// The balance still to be collected now, after credit.
  num get payDue => ((balanceDue - creditAmount) * 100).round() / 100;

  /// All of the balance is on credit (or nothing was due): no payment rows.
  bool get nothingToPay => (payDue * 100).round() <= 0;

  /// What the balance would be to collect for [balance] given the current credit —
  /// used to seed the single untouched payment row from a fresh preview.
  num payDueFor(num balance) =>
      ((balance - (credit?.amountOf(balance < 0 ? 0 : balance) ?? 0)) * 100).round() / 100;

  /// The wording of the primary button, from what the bill will actually do:
  /// nothing to collect, all of it on credit, part collected and part credit,
  /// or a plain collection. [checkout] is a guest leaving on this bill; [base]
  /// is the plain word for a bill with no stay behind it.
  String actionLabel({bool checkout = false, String base = 'Issue bill'}) {
    if (nothingDue) return checkout ? 'Check out' : base;
    if (creditAmount > 0 && nothingToPay) {
      return checkout ? 'Add to credit & check out' : 'Add to credit & issue bill';
    }
    if (creditAmount > 0) {
      return checkout ? 'Collect, credit & check out' : 'Collect & add to credit';
    }
    return checkout ? 'Collect & check out' : base;
  }

  /// The `credit` object for the request, or null when nothing is on credit.
  Map<String, dynamic>? get creditJson => credit?.toJson(balanceDue < 0 ? 0 : balanceDue);

  /// The rows that actually carry money — none when it is all on credit, so a
  /// stale row typed before credit was chosen is never posted.
  List<PaymentDraft> get payingRows =>
      nothingToPay ? <PaymentDraft>[] : payment.where((p) => p.value > 0).toList();

  /// What the rows add up to.
  num get collected => sumPayments(payingRows);

  /// Whether the money entered matches what is owed.
  ///
  /// Compared in paise rather than as floats: 600 + 900.10 is
  /// 1500.0999999999999 in binary floating point, and a settlement refused for
  /// a rounding artefact is worse than one that adds up.
  bool get settles => (collected * 100).round() == (payDue * 100).round();

  /// The message to show, or null when the bill may be issued.
  ///
  /// The balance due is fixed — it is what the stay (or the table) costs, and
  /// nothing typed into the payment rows moves it. A bill cannot be cut until
  /// the money recorded equals it.
  String? get settlementProblem {
    if (preview == null &&
        foodPreview == null &&
        eventPreview == null &&
        servicePreview == null) {
      return null;
    }
    if (eventPreview?.hasUnpricedExtras == true) {
      return 'Price the extras noted on the day before this bill can be issued.';
    }
    // Nothing to reconcile against when the advance already covers the bill
    // — there is no payment to enter, so there is nothing to be wrong.
    if (nothingDue) return null;
    final creditProblem = credit?.error(balanceDue < 0 ? 0 : balanceDue);
    if (creditProblem != null) return creditProblem;
    if (nothingToPay) return null;
    final rows = payment.where((p) => p.value > 0).toList();
    if (rows.isNotEmpty) {
      // Worded the way the web screen's own rows are — one row missing its
      // method reads as the whole payment being unset, and a split missing
      // one reads as the part of it that still needs an answer.
      if (rows.any((p) => p.method == null)) {
        return rows.length == 1
            ? 'Choose how the guest paid to issue this bill.'
            : 'Choose how each part was paid to issue this bill.';
      }
      final problem = paymentLinesError(rows);
      if (problem != null) return problem;
    }
    if (settles) return null;
    final short = ((payDue - collected) * 100).round() / 100;
    // Through the money formatter, not interpolated. A num that happens to be
    // a double renders as "500.0", and "₹500.0 of the balance is still
    // unaccounted for" is not a sentence anyone should be shown.
    return short > 0
        ? '${formatPrice(short)} of the balance is still unaccounted for.'
        : 'That is ${formatPrice(-short)} more than ${creditAmount > 0 ? 'is due now' : 'the balance due'}.';
  }
}

class BillingViewModel extends StateNotifier<BillingState> {
  final BillingUsecase usecase;

  BillingViewModel(this.usecase) : super(const BillingState());

  /// Load the queue, the open food tabs, and the bills already issued.
  Future<void> load() async {
    state = state.copyWith(clearError: true);
    try {
      final rows = await usecase.queue();
      state = state.copyWith(queue: AsyncValue.data(rows));
    } catch (e, st) {
      state = state.copyWith(queue: AsyncValue.error(e, st));
    }
    try {
      final rows = await usecase.queueEvents();
      state = state.copyWith(eventQueue: AsyncValue.data(rows));
    } catch (e, st) {
      state = state.copyWith(eventQueue: AsyncValue.error(e, st));
    }
    try {
      final rows = await usecase.foodTabs();
      state = state.copyWith(foodQueue: AsyncValue.data(rows));
    } catch (e, st) {
      state = state.copyWith(foodQueue: AsyncValue.error(e, st));
    }
    await loadServices();
    try {
      final rows = await usecase.invoices();
      state = state.copyWith(invoices: AsyncValue.data(rows));
    } catch (e, st) {
      state = state.copyWith(invoices: AsyncValue.error(e, st));
    }
    try {
      final rows = await usecase.allAdvanceReceipts();
      state = state.copyWith(advanceReceipts: AsyncValue.data(rows));
    } catch (e, st) {
      state = state.copyWith(advanceReceipts: AsyncValue.error(e, st));
    }
  }

  /// Open a stay for billing. Pass [settle] when the guest is still checked
  /// in: the bill is then also their checkout, and they leave only if it is
  /// paid in full and issued.
  Future<void> open(BillableStay stay, {BillSettle? settle}) async {
    state = state.copyWith(
      target: stay,
      settle: settle,
      clearSettle: settle == null,
      clearLastSettled: true,
      clearPreview: true,
      clearError: true,
      includeLateCheckout: true,
      extraCharges: const [],
      // Pre-filled with the balance due, so an ordinary bill is one dropdown
      // and nothing else. The desk collects exactly what is owed on almost
      // every bill.
      payment: [PaymentDraft()],
      credit: CreditDraft(),
      paymentTouched: false,
      discountInput: '',
      discountReason: '',
    );
    await refreshPreview();
  }

  void close() => state = state.copyWith(
    clearTarget: true,
    clearSettle: true,
    clearPreview: true,
    clearError: true,
    extraCharges: const [],
    payment: const [],
    paymentTouched: false,
    discountInput: '',
    discountReason: '',
  );

  /// Open a table, room, or takeaway for billing — the food side of the
  /// queue. No overstay; the desk can take a discount off it.
  Future<void> openFood(FoodTab tab) async {
    state = state.copyWith(
      foodTarget: tab,
      extraCharges: const [],
      discountInput: '',
      discountReason: '',
      clearFoodPreview: true,
      clearError: true,
      payment: [PaymentDraft()],
      credit: CreditDraft(),
      paymentTouched: false,
    );
    await refreshFoodPreview();
  }

  void closeFood() => state = state.copyWith(
    extraCharges: const [],
    clearFoodTarget: true,
    clearFoodPreview: true,
    discountInput: '',
    discountReason: '',
    clearError: true,
    payment: const [],
    paymentTouched: false,
  );

  Future<void> refreshFoodPreview() async {
    final tab = state.foodTarget;
    if (tab == null) return;

    state = state.copyWith(previewing: true, clearError: true);
    try {
      final preview = await usecase.previewFoodBill(
        tab.tab,
        discountAmount: state.cycleDiscount,
        extraCharges: state.extraCharges,
      );
      final rows = state.payment.isEmpty
          ? <PaymentDraft>[PaymentDraft()]
          : state.payment;
      if (rows.length == 1 && !state.paymentTouched) {
        rows.first.amount = state.payDueFor(preview.balanceDue) > 0
            ? '${state.payDueFor(preview.balanceDue)}'
            : '';
      }
      state = state.copyWith(
        previewing: false,
        foodPreview: preview,
        payment: List.of(rows),
      );
    } catch (e) {
      state = state.copyWith(
        previewing: false,
        error: BookingViewModel.messageFor(e),
      );
    }
  }

  /// Re-price. Only the overstay decision and the discount move this — adding
  /// the overstay charge can push a night into a different GST band and
  /// change the rounding, and a discount changes what the tax is charged on,
  /// so the whole document is re-derived rather than adjusted here.
  Future<void> refreshPreview() async {
    final stay = state.target;
    if (stay == null) return;

    state = state.copyWith(previewing: true, clearError: true);
    try {
      final preview = await usecase.preview(
        stay.id,
        includeLateCheckout: state.includeLateCheckout,
        discountAmount: state.cycleDiscount,
        discountReason: state.discountReason,
        settle: state.settle,
        extraCharges: state.extraCharges,
      );
      final rows = state.payment.isEmpty
          ? <PaymentDraft>[PaymentDraft()]
          : state.payment;
      // Keep the single untouched row tracking the balance due. Only while
      // the desk has not actually edited a row — a discount typed after the
      // row was first seeded must still move it, the same way the web
      // screen's own row stays derived from the balance until touched.
      if (rows.length == 1 && !state.paymentTouched) {
        rows.first.amount = state.payDueFor(preview.balanceDue) > 0
            ? '${state.payDueFor(preview.balanceDue)}'
            : '';
      }
      state = state.copyWith(
        previewing: false,
        preview: preview,
        payment: List.of(rows),
      );
    } catch (e) {
      state = state.copyWith(
        previewing: false,
        error: BookingViewModel.messageFor(e),
      );
    }
  }

  /// Replace the free-text extras ("Extra 1 hour", 500) and re-price: they
  /// are taxed as part of the room, so the server re-derives the document.
  Future<void> setExtraCharges(List<Map<String, dynamic>> charges) async {
    state = state.copyWith(
      extraCharges: charges,
      paymentTouched: state.payment.length > 1 && state.paymentTouched,
    );
    await _refreshOpenPreview();
  }

  Future<void> setLateCheckout(bool include) async {
    state = state.copyWith(
      includeLateCheckout: include,
      paymentTouched: state.payment.length > 1 && state.paymentTouched,
    );
    await refreshPreview();
  }

  /// Whichever bill is open right now — a stay's or a function's. Only one
  /// of [BillingState.target]/[BillingState.eventTarget] is ever non-null at
  /// a time, so the discount typed into either screen re-prices the one
  /// that's actually open.
  Future<void> _refreshOpenPreview() => state.eventTarget != null
      ? refreshEventPreview()
      : state.foodTarget != null
      ? refreshFoodPreview()
      : refreshPreview();

  /// Set the discount amount and re-price. Clearing it also clears the
  /// reason — an empty amount is charging in full, and a reason with no
  /// discount behind it would print beside nothing.
  Future<void> setDiscount(String amount) async {
    state = state.copyWith(
      discountInput: amount,
      discountReason: amount.trim().isEmpty ? '' : state.discountReason,
      // A changed total re-syncs a single payment row (multi-row stays as typed).
      paymentTouched: state.payment.length > 1 && state.paymentTouched,
    );
    await _refreshOpenPreview();
  }

  Future<void> setDiscountReason(String reason) async {
    state = state.copyWith(discountReason: reason);
    await _refreshOpenPreview();
  }

  void addPaymentRow() => state = state.copyWith(
    payment: [...state.payment, PaymentDraft()],
    paymentTouched: true,
  );

  void removePaymentRow(int index) {
    final next = List.of(state.payment)..removeAt(index);
    state = state.copyWith(payment: next, paymentTouched: true);
  }

  /// The credit widget edited its draft in place: a single payment row follows
  /// the new target, and listeners are told. A split is left for the desk — the
  /// message under it says what is off.
  void creditChanged() {
    final rows = List.of(state.payment);
    if (rows.length == 1) {
      final due = state.payDue;
      rows.first.amount = due > 0 ? '$due' : '';
    }
    state = state.copyWith(payment: rows);
  }

  /// Nudge listeners after a row is edited in place — a method chosen, an
  /// amount typed. Marks the row as the desk's own from here on, so a
  /// discount added afterwards no longer overwrites what was typed.
  void touch() => state = state.copyWith(
    payment: List.of(state.payment),
    paymentTouched: true,
  );

  /// Cut the bill.
  ///
  /// Returns the invoice on success, null on failure with the error set.
  /// Guarded against a second tap: this burns a serial and there is no undo,
  /// only a void.
  Future<Invoice?> issue() async {
    final stay = state.target;
    final preview = state.preview;
    if (stay == null || preview == null || state.issuing) return null;

    final problem = state.settlementProblem;
    if (problem != null) {
      state = state.copyWith(error: problem);
      return null;
    }

    state = state.copyWith(issuing: true, clearError: true);
    try {
      final rows = state.payingRows;
      final settle = state.settle;
      final body = <String, dynamic>{
        'billingSide': preview.billingSide,
        // What the server itself worked out, read back off the preview rather
        // than recomputed — the two must not be able to disagree.
        'discountAmount': preview.amounts?.discountAmount ?? 0,
        if (state.cycleDiscount > 0 && state.discountReason.trim().isNotEmpty)
          'discountReason': state.discountReason.trim(),
        'includeLateCheckout': state.includeLateCheckout,
        if (state.extraCharges.isNotEmpty) 'extraCharges': state.extraCharges,
        'collectedAmount': state.collected,
        if (state.creditJson != null) 'credit': state.creditJson,
        if (rows.isNotEmpty) ...{
          'paymentMethod': rows.first.method,
          if (needsPaymentReference(rows.first.method) &&
              rows.first.reference.trim().isNotEmpty)
            'paymentReference': rows.first.reference.trim(),
          // Only on a real split; one row is what the server already
          // synthesises from the method above.
          if (rows.length > 1)
            'paymentLines': rows.map((r) => r.toJson()).toList(),
        },
        // What the screen showed, so the server can refuse a bill that moved
        // (an order added from the kitchen meanwhile) instead of settling it
        // for the wrong amount.
        if (settle != null) 'expectedDue': state.balanceDue > 0 ? state.balanceDue : 0,
        if (settle?.roomCheckOutTimes != null)
          'roomCheckOutTimes': settle!.roomCheckOutTimes,
      };

      if (settle != null) {
        final result = await usecase.settle(stay.id, body, roomId: settle.roomId);
        state = state.copyWith(
          issuing: false,
          lastSettledBookingId: stay.id,
          lastSettleMode: result.mode,
        );
        // One room left and the stay carries on: paid and gone, no document
        // yet — the bill comes when the last room leaves.
        return result.invoice;
      }

      final invoice = await usecase.issue(stay.id, body);
      state = state.copyWith(issuing: false);
      // Deliberately not reloading here.
      //
      // The screen that opened this one refreshes both lists as soon as it is
      // returned to, so doing it here as well was the same two calls twice —
      // and because it was awaited, the bill page sat on screen for the length
      // of them before closing. The desk had already finished with it.
      return invoice;
    } catch (e) {
      state = state.copyWith(
        issuing: false,
        error: BookingViewModel.messageFor(e),
      );
      return null;
    }
  }

  /// Close a food tab — sweeps every delivered order on it into one bill.
  ///
  /// Returns the invoice on success, null on failure with the error set.
  /// Guarded against a second tap: this burns a serial and there is no undo,
  /// only a void.
  Future<Invoice?> issueFood() async {
    final tab = state.foodTarget;
    final preview = state.foodPreview;
    if (tab == null || preview == null || state.issuing) return null;

    final problem = state.settlementProblem;
    if (problem != null) {
      state = state.copyWith(error: problem);
      return null;
    }

    state = state.copyWith(issuing: true, clearError: true);
    try {
      final rows = state.payingRows;
      final invoice = await usecase.issueFoodInvoice(tab.tab, {
        'billingSide': preview.billingSide,
        'discountAmount': preview.amounts?.discountAmount ?? 0,
        if (state.extraCharges.isNotEmpty) 'extraCharges': state.extraCharges,
        'collectedAmount': state.collected,
        if (state.creditJson != null) 'credit': state.creditJson,
        if (rows.isNotEmpty) ...{
          'paymentMethod': rows.first.method,
          if (needsPaymentReference(rows.first.method) &&
              rows.first.reference.trim().isNotEmpty)
            'paymentReference': rows.first.reference.trim(),
          if (rows.length > 1)
            'paymentLines': rows.map((r) => r.toJson()).toList(),
        },
      });
      state = state.copyWith(issuing: false);
      // Deliberately not reloading here — see issue() above for why.
      return invoice;
    } catch (e) {
      state = state.copyWith(
        issuing: false,
        error: BookingViewModel.messageFor(e),
      );
      return null;
    }
  }

  /// Open a function for billing — the event detail screen's "Settle & bill".
  Future<void> openEvent(EventBooking event) async {
    state = state.copyWith(
      eventTarget: event,
      extraCharges: const [],
      clearEventPreview: true,
      clearError: true,
      payment: [PaymentDraft()],
      credit: CreditDraft(),
      paymentTouched: false,
    );
    await refreshEventPreview();
  }

  void closeEvent() => state = state.copyWith(
    extraCharges: const [],
    clearEventTarget: true,
    clearEventPreview: true,
    clearError: true,
    payment: const [],
    paymentTouched: false,
  );

  Future<void> refreshEventPreview() async {
    final event = state.eventTarget;
    if (event == null) return;

    state = state.copyWith(previewing: true, clearError: true);
    try {
      final preview = await usecase.previewEventBill(
        event.id,
        discountAmount: state.cycleDiscount,
        discountReason: state.discountReason,
        extraCharges: state.extraCharges,
      );
      final rows = state.payment.isEmpty
          ? <PaymentDraft>[PaymentDraft()]
          : state.payment;
      if (rows.length == 1 && !state.paymentTouched) {
        rows.first.amount = state.payDueFor(preview.balanceDue) > 0
            ? '${state.payDueFor(preview.balanceDue)}'
            : '';
      }
      state = state.copyWith(
        previewing: false,
        eventPreview: preview,
        payment: List.of(rows),
      );
    } catch (e) {
      state = state.copyWith(
        previewing: false,
        error: BookingViewModel.messageFor(e),
      );
    }
  }

  /// Cut the bill for a function — moves it CONFIRMED → SETTLED server-side.
  ///
  /// Returns the invoice on success, null on failure with the error set.
  Future<Invoice?> issueEvent() async {
    final event = state.eventTarget;
    final preview = state.eventPreview;
    if (event == null || preview == null || state.issuing) return null;

    final problem = state.settlementProblem;
    if (problem != null) {
      state = state.copyWith(error: problem);
      return null;
    }

    state = state.copyWith(issuing: true, clearError: true);
    try {
      final rows = state.payingRows;
      final invoice = await usecase.issueEventInvoice(event.id, {
        'billingSide': preview.billingSide,
        'discountAmount': preview.amounts?.discountAmount ?? 0,
        if (state.extraCharges.isNotEmpty) 'extraCharges': state.extraCharges,
        if (state.cycleDiscount > 0 && state.discountReason.trim().isNotEmpty)
          'discountReason': state.discountReason.trim(),
        'collectedAmount': state.collected,
        if (state.creditJson != null) 'credit': state.creditJson,
        if (rows.isNotEmpty) ...{
          'paymentMethod': rows.first.method,
          if (needsPaymentReference(rows.first.method) &&
              rows.first.reference.trim().isNotEmpty)
            'paymentReference': rows.first.reference.trim(),
          if (rows.length > 1)
            'paymentLines': rows.map((r) => r.toJson()).toList(),
        },
      });
      state = state.copyWith(issuing: false);
      return invoice;
    } catch (e) {
      state = state.copyWith(
        issuing: false,
        error: BookingViewModel.messageFor(e),
      );
      return null;
    }
  }

  /// Completed, unbilled services (laundry, pool, gaming ...) — the
  /// Services tab's own queue.
  Future<void> loadServices() async {
    try {
      final rows = await usecase.billableServiceUsages();
      state = state.copyWith(serviceQueue: AsyncValue.data(rows));
    } catch (e, st) {
      state = state.copyWith(serviceQueue: AsyncValue.error(e, st));
    }
  }

  /// Open the selected completed services for billing on their own
  /// document — the Services tab's "Bill selected".
  Future<void> openServiceBill(List<ServiceUsage> usages) async {
    state = state.copyWith(
      serviceTarget: usages,
      clearServicePreview: true,
      clearError: true,
      payment: [PaymentDraft()],
      credit: CreditDraft(),
      paymentTouched: false,
    );
    await refreshServicePreview();
  }

  void closeServiceBill() => state = state.copyWith(
    clearServiceTarget: true,
    clearServicePreview: true,
    clearError: true,
    payment: const [],
    paymentTouched: false,
  );

  Future<void> refreshServicePreview() async {
    final usages = state.serviceTarget;
    if (usages == null) return;

    state = state.copyWith(previewing: true, clearError: true);
    try {
      final preview = await usecase.previewServiceBill(
        usages.map((u) => u.id).toList(),
      );
      final rows = state.payment.isEmpty
          ? <PaymentDraft>[PaymentDraft()]
          : state.payment;
      if (rows.length == 1 && !state.paymentTouched) {
        rows.first.amount = state.payDueFor(preview.balanceDue) > 0
            ? '${state.payDueFor(preview.balanceDue)}'
            : '';
      }
      state = state.copyWith(
        previewing: false,
        servicePreview: preview,
        payment: List.of(rows),
      );
    } catch (e) {
      state = state.copyWith(
        previewing: false,
        error: BookingViewModel.messageFor(e),
      );
    }
  }

  /// Bill the selected services on their own document.
  ///
  /// Returns the invoice on success, null on failure with the error set.
  /// Guarded against a second tap: this burns a serial and there is no undo,
  /// only a void.
  Future<Invoice?> issueServiceBill() async {
    final usages = state.serviceTarget;
    final preview = state.servicePreview;
    if (usages == null || preview == null || state.issuing) return null;

    final problem = state.settlementProblem;
    if (problem != null) {
      state = state.copyWith(error: problem);
      return null;
    }

    state = state.copyWith(issuing: true, clearError: true);
    try {
      final rows = state.payingRows;
      final invoice = await usecase.issueServiceInvoice(
        usages.map((u) => u.id).toList(),
        {
          'billingSide': preview.billingSide,
          'discountAmount': preview.amounts?.discountAmount ?? 0,
          'collectedAmount': state.collected,
        if (state.creditJson != null) 'credit': state.creditJson,
          if (rows.isNotEmpty) ...{
            'paymentMethod': rows.first.method,
            if (needsPaymentReference(rows.first.method) &&
                rows.first.reference.trim().isNotEmpty)
              'paymentReference': rows.first.reference.trim(),
            if (rows.length > 1)
              'paymentLines': rows.map((r) => r.toJson()).toList(),
          },
        },
      );
      state = state.copyWith(issuing: false);
      // Deliberately not reloading here — see issue() above for why.
      return invoice;
    } catch (e) {
      state = state.copyWith(
        issuing: false,
        error: BookingViewModel.messageFor(e),
      );
      return null;
    }
  }

  /// Charges the selected, completed services to [bookingId]'s room bill
  /// instead of billing them on their own — the Services tab's "Add to
  /// room bill".
  Future<bool> addServicesToRoom(
    List<int> usageIds,
    int bookingId,
  ) async {
    try {
      await usecase.addServicesToRoom(usageIds, bookingId);
      await loadServices();
      return true;
    } catch (e) {
      state = state.copyWith(error: BookingViewModel.messageFor(e));
      return false;
    }
  }

  /// One bill, fetched by its own id — "View bill" from a function that
  /// only carries the invoice's id/number on it.
  Future<Invoice?> fetchInvoice(int id) async {
    try {
      return await usecase.invoice(id);
    } catch (e) {
      state = state.copyWith(error: BookingViewModel.messageFor(e));
      return null;
    }
  }

  /// Cancel an advance receipt that should not have been issued.
  Future<AdvanceReceipt?> voidAdvanceReceipt(int id, String reason) async {
    try {
      return await usecase.voidAdvanceReceipt(id, reason);
    } catch (e) {
      state = state.copyWith(error: BookingViewModel.messageFor(e));
      return null;
    }
  }

  /// Cancel a bill that should not have been issued.
  Future<bool> voidInvoice(int id, String reason) async {
    try {
      await usecase.voidInvoice(id, reason);
      await load();
      return true;
    } catch (e) {
      state = state.copyWith(error: BookingViewModel.messageFor(e));
      return false;
    }
  }

  /// Send an already-built bill PDF to the guest on WhatsApp — see
  /// billShare.service.js on the server for what actually happens: the file
  /// is stored behind a link, and an approved template carries that link to
  /// the guest's number. Left to throw rather than folded into [state]: this
  /// runs from a bill already on screen (freshly issued, or reopened from the
  /// list), not from the queue this class otherwise tracks, so the caller
  /// shows its own result rather than one more screen reacting to `error`.
  Future<WhatsAppShareResult> shareInvoiceWhatsApp(
    int invoiceId,
    Uint8List pdfBytes,
    String filename,
  ) => usecase.shareInvoiceWhatsApp(invoiceId, pdfBytes, filename);
}
