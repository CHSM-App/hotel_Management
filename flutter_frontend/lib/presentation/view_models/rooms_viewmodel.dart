library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/category.dart';
import '../../domain/models/saved_quotation.dart';
import '../../domain/models/checkout_policy.dart';
import '../../domain/models/quote.dart';
import '../../domain/models/room.dart';
import '../../domain/models/season.dart';
import '../../domain/models/switchable_charge_listing.dart';
import '../../domain/usecase/rooms_usecase.dart';
import '../../core/network/api_error_message.dart';

/// Rooms & rates: the same four sections the web dashboard's "Rooms & rates"
/// page carries — rooms, categories, booking extras and seasons — loaded
/// together because the room form needs categories and charges before it can
/// offer either.
class RoomsState {
  final bool isLoading;
  final String? error;

  /// The backend's name for the field [error] is about (e.g. "roomNumber"
  /// for "Room number already in use."), from [apiErrorField] — lets the
  /// form scroll to and highlight the exact field instead of leaving the
  /// desk to spot it themselves. Null when the error isn't about one field.
  final String? errorField;
  final List<RoomListing> rooms;
  final List<RoomCategory> categories;
  final List<SwitchableChargeListing> switchableCharges;
  final List<Season> seasons;
  final CheckoutPolicy? checkoutPolicy;
  final bool submitting;

  const RoomsState({
    this.isLoading = false,
    this.error,
    this.errorField,
    this.rooms = const [],
    this.categories = const [],
    this.switchableCharges = const [],
    this.seasons = const [],
    this.checkoutPolicy,
    this.submitting = false,
  });

  RoomsState copyWith({
    bool? isLoading,
    String? error,
    String? errorField,
    bool clearError = false,
    List<RoomListing>? rooms,
    List<RoomCategory>? categories,
    List<SwitchableChargeListing>? switchableCharges,
    List<Season>? seasons,
    CheckoutPolicy? checkoutPolicy,
    bool? submitting,
  }) => RoomsState(
    isLoading: isLoading ?? this.isLoading,
    error: clearError ? null : (error ?? this.error),
    errorField: clearError ? null : (errorField ?? this.errorField),
    rooms: rooms ?? this.rooms,
    categories: categories ?? this.categories,
    switchableCharges: switchableCharges ?? this.switchableCharges,
    seasons: seasons ?? this.seasons,
    checkoutPolicy: checkoutPolicy ?? this.checkoutPolicy,
    submitting: submitting ?? this.submitting,
  );
}

class RoomsViewModel extends StateNotifier<RoomsState> {
  final RoomsUsecase usecase;

  RoomsViewModel(this.usecase) : super(const RoomsState());

  Future<void> loadAll() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final results = await Future.wait([
        usecase.rooms(),
        usecase.categories(),
        usecase.switchableCharges(),
        usecase.seasons(),
      ]);
      final policy = await usecase.checkoutPolicy();
      state = state.copyWith(
        isLoading: false,
        rooms: results[0] as List<RoomListing>,
        categories: results[1] as List<RoomCategory>,
        switchableCharges: results[2] as List<SwitchableChargeListing>,
        seasons: results[3] as List<Season>,
        checkoutPolicy: policy,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: messageFor(e), errorField: apiErrorField(e));
    }
  }

  // ── Price simulator ──────────────────────────────────────────────────────
  //
  // Not reflected on [state]: PriceSimulatorPanel owns its own room/date/
  // extras selection and loading flag, the same way PriceSimulatorPanel.jsx
  // keeps that as local state rather than lifting it into the shared store.

  Future<PriceSimulation> simulatePrice({
    required int roomId,
    required String date,
    required String toDate,
    String? chargeIds,
  }) => usecase.simulatePrice(roomId: roomId, date: date, toDate: toDate, chargeIds: chargeIds);

  // ── Saved quotations ─────────────────────────────────────────────────────
  //
  // Like the simulator, not on [state]: the Saved tab owns its own list and
  // filter, so a quotation saved or deleted never rebuilds the rooms screens.
  // Failures throw; the caller shows [messageFor] of whatever came back.

  Future<SavedQuotation> saveQuotation({String? guestName, String? guestPhone, required List<Map<String, dynamic>> rooms}) =>
      usecase.saveQuotation(guestName: guestName, guestPhone: guestPhone, rooms: rooms);
  Future<List<SavedQuotation>> savedQuotations({String? state, String? q}) => usecase.savedQuotations(state: state, q: q);
  Future<SavedQuotation> savedQuotation(int id) => usecase.savedQuotation(id);
  Future<void> deleteSavedQuotation(int id) => usecase.deleteSavedQuotation(id);
  Future<void> markQuotationBooked(int id, int bookingId) => usecase.markQuotationBooked(id, bookingId);

  // ── Rooms ─────────────────────────────────────────────────────────────────

  /// Saves a room (create or, with [roomId], update). `createdRoomId` is
  /// only ever set on a successful single-room create — a fresh dormitory's
  /// cue that it now has an id to ask for its own bed count against (see
  /// AddRoomPage). Null there on an update (the caller already has the id)
  /// or a bulk create (which can't be a dormitory — see rooms.schema.js).
  Future<({bool ok, int? createdRoomId})> saveRoom(FormData form, {int? roomId}) async {
    if (state.submitting) return (ok: false, createdRoomId: null);
    state = state.copyWith(submitting: true, clearError: true);
    try {
      int? createdRoomId;
      if (roomId != null) {
        await usecase.updateRoom(roomId, form);
      } else {
        final roomIds = await usecase.createRoom(form);
        if (roomIds.length == 1) createdRoomId = roomIds.first;
      }
      state = state.copyWith(submitting: false);
      await loadAll();
      return (ok: true, createdRoomId: createdRoomId);
    } catch (e) {
      state = state.copyWith(submitting: false, error: messageFor(e), errorField: apiErrorField(e));
      return (ok: false, createdRoomId: null);
    }
  }

  Future<bool> setRoomActive(int id, bool isActive) async {
    try {
      await usecase.setRoomActive(id, isActive);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  Future<bool> deleteRoom(int id) async {
    try {
      await usecase.deleteRoom(id);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  Future<bool> deleteRoomImage(int roomId, int imageId) async {
    try {
      await usecase.deleteRoomImage(roomId, imageId);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  /// Reconciles a dormitory's beds to [count] — the server relabels and
  /// refuses to shrink past a booked bed. Reported through [error] rather
  /// than thrown, same as every other action here, so the bed editor can show
  /// it inline without its own try/catch.
  Future<bool> setBedCount(int roomId, int count) async {
    try {
      await usecase.setBedCount(roomId, count);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  // ── Categories ────────────────────────────────────────────────────────────

  Future<bool> saveCategory({int? id, required String name, required num basePrice, int? tapeOrder}) async {
    if (state.submitting) return false;
    state = state.copyWith(submitting: true, clearError: true);
    try {
      if (id != null) {
        await usecase.updateCategory(id, name: name, basePrice: basePrice, tapeOrder: tapeOrder);
      } else {
        await usecase.createCategory(name: name, basePrice: basePrice, tapeOrder: tapeOrder);
      }
      state = state.copyWith(submitting: false);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(submitting: false, error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  Future<bool> setCategoryActive(int id, bool isActive) async {
    try {
      await usecase.setCategoryActive(id, isActive);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  Future<bool> deleteCategory(int id) async {
    try {
      await usecase.deleteCategory(id);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  // ── Booking extras ───────────────────────────────────────────────────────

  Future<bool> saveSwitchableCharge({
    int? id,
    required String name,
    required num chargePerNight,
    required bool isCounter,
    int? hiddenWhenChargeId,
  }) async {
    if (state.submitting) return false;
    state = state.copyWith(submitting: true, clearError: true);
    try {
      if (id != null) {
        await usecase.updateSwitchableCharge(id, name: name, chargePerNight: chargePerNight, isCounter: isCounter, hiddenWhenChargeId: hiddenWhenChargeId);
      } else {
        await usecase.createSwitchableCharge(name: name, chargePerNight: chargePerNight, isCounter: isCounter, hiddenWhenChargeId: hiddenWhenChargeId);
      }
      state = state.copyWith(submitting: false);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(submitting: false, error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  Future<bool> setSwitchableChargeActive(int id, bool isActive) async {
    try {
      await usecase.setSwitchableChargeActive(id, isActive);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  Future<bool> deleteSwitchableCharge(int id) async {
    try {
      await usecase.deleteSwitchableCharge(id);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  // ── Seasons ───────────────────────────────────────────────────────────────

  Future<bool> saveSeason({
    int? id,
    required String name,
    required String startDate,
    required String endDate,
    required num adjustmentPercent,
  }) async {
    if (state.submitting) return false;
    state = state.copyWith(submitting: true, clearError: true);
    try {
      if (id != null) {
        await usecase.updateSeason(
          id,
          name: name,
          startDate: startDate,
          endDate: endDate,
          adjustmentPercent: adjustmentPercent,
        );
      } else {
        await usecase.createSeason(
          name: name,
          startDate: startDate,
          endDate: endDate,
          adjustmentPercent: adjustmentPercent,
        );
      }
      state = state.copyWith(submitting: false);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(submitting: false, error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  Future<bool> deleteSeason(int id) async {
    try {
      await usecase.deleteSeason(id);
      await loadAll();
      return true;
    } catch (e) {
      state = state.copyWith(error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  // ── Checkout policy ───────────────────────────────────────────────────────

  Future<bool> saveCheckoutPolicy({
    required String checkOutTime,
    String? checkInTime,
    String? earlyArrivalFrom,
    bool sendEarlyArrivalFrom = false,
    required int lateGraceMinutes,
    required num lateHalfDayPercent,
    required int lateFullDayAfterMinutes,
    required num lateFullDayPercent,
  }) async {
    if (state.submitting) return false;
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final policy = await usecase.updateCheckoutPolicy(
        checkOutTime: checkOutTime,
        checkInTime: checkInTime,
        earlyArrivalFrom: earlyArrivalFrom,
        sendEarlyArrivalFrom: sendEarlyArrivalFrom,
        lateGraceMinutes: lateGraceMinutes,
        lateHalfDayPercent: lateHalfDayPercent,
        lateFullDayAfterMinutes: lateFullDayAfterMinutes,
        lateFullDayPercent: lateFullDayPercent,
      );
      state = state.copyWith(submitting: false, checkoutPolicy: policy);
      return true;
    } catch (e) {
      state = state.copyWith(submitting: false, error: messageFor(e), errorField: apiErrorField(e));
      return false;
    }
  }

  /// The server's own words where it sent any.
  static String messageFor(Object e) => apiErrorMessage(e);
}
