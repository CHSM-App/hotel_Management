import '../models/credit.dart';

/// Credit accounts and the payments received against bills put on credit.
abstract class CreditRepository {
  Future<List<CreditParty>> parties({String? q, bool includeInactive = false});

  Future<CreditPartyDetail> party(int id);

  Future<CreditPartyDetail> receivePayment(int partyId, Map<String, dynamic> body, {String? idempotencyKey});

  Future<CreditPartyDetail> voidReceipt(int receiptId, String reason);

  Future<CreditAging> aging();

  Future<CreditMonth> month();

  Future<CreditRegister> register(String from, String to, {String? source});
}
