library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error_message.dart';
import '../../domain/models/credit.dart';
import '../../domain/usecase/credit_usecase.dart';

/// Credit accounts: the list with ageing, one account's statement, and
/// receiving payment. Mirrors CreditPage.jsx.
class CreditState {
  final bool isLoading;
  final String? error;
  final List<CreditParty> parties;
  final CreditAging? aging;
  final CreditMonth? month;
  final CreditPartyDetail? selected;
  final bool submitting;
  final CreditRegister? register;
  final bool registerLoading;

  const CreditState({
    this.isLoading = false,
    this.error,
    this.parties = const [],
    this.aging,
    this.month,
    this.selected,
    this.submitting = false,
    this.register,
    this.registerLoading = false,
  });

  CreditState copyWith({
    bool? isLoading,
    String? error,
    bool clearError = false,
    List<CreditParty>? parties,
    CreditAging? aging,
    CreditMonth? month,
    CreditPartyDetail? selected,
    bool clearSelected = false,
    bool? submitting,
    CreditRegister? register,
    bool? registerLoading,
  }) => CreditState(
    isLoading: isLoading ?? this.isLoading,
    error: clearError ? null : (error ?? this.error),
    parties: parties ?? this.parties,
    aging: aging ?? this.aging,
    month: month ?? this.month,
    selected: clearSelected ? null : (selected ?? this.selected),
    submitting: submitting ?? this.submitting,
    register: register ?? this.register,
    registerLoading: registerLoading ?? this.registerLoading,
  );
}

class CreditViewModel extends StateNotifier<CreditState> {
  final CreditUsecase usecase;

  CreditViewModel(this.usecase) : super(const CreditState());

  Future<void> load() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final parties = await usecase.parties(includeInactive: true);
      final aging = await usecase.aging();
      final month = await usecase.month();
      state = state.copyWith(isLoading: false, parties: parties, aging: aging, month: month);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: apiErrorMessage(e));
    }
  }

  /// The register for a period (and optionally one kind of bill).
  Future<void> loadRegister(String from, String to, {String? source}) async {
    state = state.copyWith(registerLoading: true, clearError: true);
    try {
      state = state.copyWith(registerLoading: false, register: await usecase.register(from, to, source: source));
    } catch (e) {
      state = state.copyWith(registerLoading: false, error: apiErrorMessage(e));
    }
  }

  /// Type-ahead for the billing screens' "Put on credit"; stateless so a
  /// keystroke never rebuilds the whole bill.
  Future<List<CreditParty>> search(String q) async {
    try {
      return await usecase.parties(q: q);
    } catch (_) {
      return const [];
    }
  }

  Future<void> open(int id) async {
    state = state.copyWith(isLoading: true, clearError: true, clearSelected: true);
    try {
      state = state.copyWith(isLoading: false, selected: await usecase.party(id));
    } catch (e) {
      state = state.copyWith(isLoading: false, error: apiErrorMessage(e));
    }
  }

  void close() => state = state.copyWith(clearSelected: true);

  /// Records money received; true when it went through.
  Future<bool> receive(int partyId, {required double amount, required String method, String? reference, String? notes}) async {
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final detail = await usecase.receivePayment(partyId, {
        'amount': amount,
        'method': method,
        if (reference != null && reference.trim().isNotEmpty) 'reference': reference.trim(),
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      });
      state = state.copyWith(submitting: false, selected: detail);
      return true;
    } catch (e) {
      state = state.copyWith(submitting: false, error: apiErrorMessage(e));
      return false;
    }
  }

  Future<bool> voidReceipt(int receiptId, String reason) async {
    state = state.copyWith(submitting: true, clearError: true);
    try {
      state = state.copyWith(submitting: false, selected: await usecase.voidReceipt(receiptId, reason));
      return true;
    } catch (e) {
      state = state.copyWith(submitting: false, error: apiErrorMessage(e));
      return false;
    }
  }
}
