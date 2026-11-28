import '../models/credit.dart';
import '../repository/credit_repo.dart';

class CreditUsecase {
  final CreditRepository repository;

  CreditUsecase(this.repository);

  Future<List<CreditParty>> parties({String? q, bool includeInactive = false}) =>
      repository.parties(q: q, includeInactive: includeInactive);

  Future<CreditPartyDetail> party(int id) => repository.party(id);

  Future<CreditPartyDetail> receivePayment(int partyId, Map<String, dynamic> body, {String? idempotencyKey}) =>
      repository.receivePayment(partyId, body, idempotencyKey: idempotencyKey);

  Future<CreditPartyDetail> voidReceipt(int receiptId, String reason) => repository.voidReceipt(receiptId, reason);

  Future<CreditAging> aging() => repository.aging();

  Future<CreditMonth> month() => repository.month();

  Future<CreditRegister> register(String from, String to, {String? source}) => repository.register(from, to, source: source);
}
