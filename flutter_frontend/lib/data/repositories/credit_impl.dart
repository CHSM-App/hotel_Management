import '../../domain/models/credit.dart';
import '../../domain/repository/credit_repo.dart';
import '../api/api_service.dart';

class CreditImpl implements CreditRepository {
  final ApiService api;

  CreditImpl(this.api);

  @override
  Future<List<CreditParty>> parties({String? q, bool includeInactive = false}) =>
      api.creditParties(q: q, includeInactive: includeInactive);

  @override
  Future<CreditPartyDetail> party(int id) => api.creditParty(id);

  @override
  Future<CreditPartyDetail> receivePayment(int partyId, Map<String, dynamic> body, {String? idempotencyKey}) =>
      api.createCreditReceipt(partyId, body, idempotencyKey: idempotencyKey);

  @override
  Future<CreditPartyDetail> voidReceipt(int receiptId, String reason) => api.voidCreditReceipt(receiptId, reason);

  @override
  Future<CreditAging> aging() => api.creditAging();

  @override
  Future<CreditMonth> month() => api.creditMonth();

  @override
  Future<CreditRegister> register(String from, String to, {String? source}) => api.creditRegister(from, to, source: source);
}
