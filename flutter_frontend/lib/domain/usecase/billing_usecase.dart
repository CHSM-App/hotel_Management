import 'dart:typed_data';

import '../models/event_booking.dart';
import '../models/invoice.dart';
import '../models/lodge_service.dart' show ServiceUsage;
import '../repository/billing_repo.dart';

class BillingUsecase {
  final BillingRepository repository;

  BillingUsecase(this.repository);

  /// Stays that have checked out and have no bill yet.
  Future<List<BillableStay>> queue() => repository.queue();

  /// Functions that are over (or marked complete) and have no bill yet.
  Future<List<EventBooking>> queueEvents() => repository.queueEvents();

  /// What the bill will say.
  Future<BillPreview> preview(
    int bookingId, {
    bool includeLateCheckout = true,
    num discountAmount = 0,
    String? discountReason,
    BillSettle? settle,
    List<Map<String, dynamic>> extraCharges = const [],
  }) => repository.preview(
    bookingId,
    includeLateCheckout: includeLateCheckout,
    discountAmount: discountAmount,
    discountReason: discountReason,
    settle: settle,
    extraCharges: extraCharges,
  );

  /// Cut the bill.
  Future<Invoice> issue(int bookingId, Map<String, dynamic> body) =>
      repository.issue(bookingId, body);

  /// Check the guest out and cut the bill, together.
  Future<SettleResult> settle(
    int bookingId,
    Map<String, dynamic> body, {
    int? roomId,
  }) => repository.settle(bookingId, body, roomId: roomId);

  /// Tables, rooms, and takeaways holding delivered food nobody has paid for.
  Future<List<FoodTab>> foodTabs() => repository.foodTabs();

  /// What a food bill will say.
  Future<FoodBillPreview> previewFoodBill(
    String tab, {
    num discountAmount = 0,
    List<Map<String, dynamic>> extraCharges = const [],
  }) => repository.previewFoodBill(tab, discountAmount: discountAmount, extraCharges: extraCharges);

  /// Close one food tab.
  Future<Invoice> issueFoodInvoice(String tab, Map<String, dynamic> body) =>
      repository.issueFoodInvoice(tab, body);

  /// Everyone checked in right now — the destination list for adding a
  /// table/takeaway tab to a room bill.
  Future<List<InHouseGuest>> inHouseGuests() => repository.inHouseGuests();

  /// Moves a table or takeaway tab's delivered, unbilled food onto a stay's
  /// bill.
  Future<void> addFoodTabToRoom(String tab, int bookingId, {num discountAmount = 0}) =>
      repository.addFoodTabToRoom(tab, bookingId, discountAmount: discountAmount);

  /// Bills already issued.
  Future<List<Invoice>> invoices() => repository.invoices();

  Future<List<Invoice>> streamInvoices(String stream) => repository.streamInvoices(stream);

  /// Cancel one that should not have been issued.
  Future<Invoice> voidInvoice(int id, String reason) =>
      repository.voidInvoice(id, reason);

  /// Send an already-built bill PDF to the guest on WhatsApp.
  Future<WhatsAppShareResult> shareInvoiceWhatsApp(
    int invoiceId,
    Uint8List pdfBytes,
    String filename, {
    String? phone,
  }) => repository.shareInvoiceWhatsApp(invoiceId, pdfBytes, filename, phone: phone);

  /// Send an already-built receipt PDF to the guest on WhatsApp.
  Future<WhatsAppShareResult> shareAdvanceReceiptWhatsApp(
    int receiptId,
    Uint8List pdfBytes,
    String filename,
  ) => repository.shareAdvanceReceiptWhatsApp(receiptId, pdfBytes, filename);

  /// Every advance receipt written against this stay.
  Future<List<AdvanceReceipt>> advanceReceipts(int bookingId) =>
      repository.advanceReceipts(bookingId);

  /// Write one.
  Future<AdvanceReceipt> issueAdvanceReceipt(
    int bookingId,
    Map<String, dynamic> body,
  ) => repository.issueAdvanceReceipt(bookingId, body);

  /// Cancel one that should not have been issued.
  Future<AdvanceReceipt> voidAdvanceReceipt(int id, String reason) =>
      repository.voidAdvanceReceipt(id, reason);

  /// One bill, fetched by its own id.
  Future<Invoice> invoice(int id) => repository.invoice(id);

  /// What a function's bill will say.
  Future<EventBillPreview> previewEventBill(
    int eventId, {
    num discountAmount = 0,
    String? discountReason,
    List<Map<String, dynamic>> extraCharges = const [],
  }) => repository.previewEventBill(
    eventId,
    discountAmount: discountAmount,
    discountReason: discountReason,
    extraCharges: extraCharges,
  );

  /// Cut the bill for a function.
  Future<Invoice> issueEventInvoice(int eventId, Map<String, dynamic> body) =>
      repository.issueEventInvoice(eventId, body);

  /// Where the next bill and the next advance receipt continue from.
  Future<Map<String, BillSeries>> billingSeries() => repository.billingSeries();

  /// Sets where one series continues from.
  Future<BillSeries> updateBillingSeries(String series, int nextNumber) =>
      repository.updateBillingSeries(series, nextNumber);

  /// Every advance receipt on file for the lodge, for the Bills list.
  Future<List<AdvanceReceipt>> allAdvanceReceipts() =>
      repository.allAdvanceReceipts();

  /// Completed, unbilled services (laundry, pool, gaming ...) waiting on
  /// their own document or on a guest's room bill.
  Future<List<ServiceUsage>> billableServiceUsages() =>
      repository.billableServiceUsages();

  /// What a standalone service bill will say.
  Future<ServiceBillPreview> previewServiceBill(List<int> usageIds) =>
      repository.previewServiceBill(usageIds);

  /// Bill the selected uses on their own document.
  Future<Invoice> issueServiceInvoice(
    List<int> usageIds,
    Map<String, dynamic> body,
  ) => repository.issueServiceInvoice(usageIds, body);

  /// Charges the selected, completed services to a guest's room bill.
  Future<void> addServicesToRoom(List<int> usageIds, int bookingId) =>
      repository.addServicesToRoom(usageIds, bookingId);
}
