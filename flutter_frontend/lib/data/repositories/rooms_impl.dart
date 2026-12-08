import 'package:dio/dio.dart';

import '../../domain/models/category.dart';
import '../../domain/models/checkout_policy.dart';
import '../../domain/models/quote.dart';
import '../../domain/models/room.dart';
import '../../domain/models/saved_quotation.dart';
import '../../domain/models/season.dart';
import '../../domain/models/switchable_charge_listing.dart';
import '../../domain/repository/rooms_repo.dart';
import '../api/api_service.dart';

class RoomsImpl implements RoomsRepository {
  final ApiService api;

  RoomsImpl(this.api);

  @override
  Future<List<RoomListing>> rooms() => api.rooms();

  @override
  Future<List<int>> createRoom(FormData form) => api.createRoom(form);

  @override
  Future<void> updateRoom(int id, FormData form) => api.updateRoom(id, form);

  @override
  Future<void> setRoomActive(int id, bool isActive) => api.setRoomActive(id, isActive);

  @override
  Future<void> deleteRoom(int id) => api.deleteRoom(id);

  @override
  Future<void> deleteRoomImage(int roomId, int imageId) => api.deleteRoomImage(roomId, imageId);

  @override
  Future<List<DormitoryBed>> listBeds(int roomId) => api.listBeds(roomId);

  @override
  Future<DormitoryBed> createBed(int roomId, String bedLabel) => api.createBed(roomId, bedLabel);

  @override
  Future<void> updateBed(int roomId, int bedId, {String? bedLabel, bool? isActive}) =>
      api.updateBed(roomId, bedId, bedLabel: bedLabel, isActive: isActive);

  @override
  Future<void> deleteBed(int roomId, int bedId) => api.deleteBed(roomId, bedId);

  @override
  Future<List<DormitoryBed>> setBedCount(int roomId, int count) => api.setBedCount(roomId, count);

  @override
  Future<List<RoomCategory>> categories() => api.categories();

  @override
  Future<void> createCategory({required String name, required num basePrice, int? tapeOrder}) =>
      api.createCategory(name: name, basePrice: basePrice, tapeOrder: tapeOrder);

  @override
  Future<void> updateCategory(int id, {required String name, required num basePrice, int? tapeOrder}) =>
      api.updateCategory(id, name: name, basePrice: basePrice, tapeOrder: tapeOrder);

  @override
  Future<void> setCategoryActive(int id, bool isActive) => api.setCategoryActive(id, isActive);

  @override
  Future<void> deleteCategory(int id) => api.deleteCategory(id);

  @override
  Future<List<SwitchableChargeListing>> switchableCharges() => api.switchableCharges();

  @override
  Future<void> createSwitchableCharge({required String name, required num chargePerNight, required bool isCounter, int? hiddenWhenChargeId}) =>
      api.createSwitchableCharge(name: name, chargePerNight: chargePerNight, isCounter: isCounter, hiddenWhenChargeId: hiddenWhenChargeId);

  @override
  Future<void> updateSwitchableCharge(int id, {required String name, required num chargePerNight, required bool isCounter, int? hiddenWhenChargeId}) =>
      api.updateSwitchableCharge(id, name: name, chargePerNight: chargePerNight, isCounter: isCounter, hiddenWhenChargeId: hiddenWhenChargeId);

  @override
  Future<void> setSwitchableChargeActive(int id, bool isActive) =>
      api.setSwitchableChargeActive(id, isActive);

  @override
  Future<void> deleteSwitchableCharge(int id) => api.deleteSwitchableCharge(id);

  @override
  Future<List<Season>> seasons() => api.seasons();

  @override
  Future<void> createSeason({
    required String name,
    required String startDate,
    required String endDate,
    required num adjustmentPercent,
  }) => api.createSeason(
    name: name,
    startDate: startDate,
    endDate: endDate,
    adjustmentPercent: adjustmentPercent,
  );

  @override
  Future<void> updateSeason(
    int id, {
    required String name,
    required String startDate,
    required String endDate,
    required num adjustmentPercent,
  }) => api.updateSeason(
    id,
    name: name,
    startDate: startDate,
    endDate: endDate,
    adjustmentPercent: adjustmentPercent,
  );

  @override
  Future<void> deleteSeason(int id) => api.deleteSeason(id);

  @override
  Future<PriceSimulation> simulatePrice({
    required int roomId,
    required String date,
    required String toDate,
    String? chargeIds,
  }) => api.simulatePrice(roomId: roomId, date: date, toDate: toDate, chargeIds: chargeIds);

  @override
  Future<SavedQuotation> saveQuotation({String? guestName, String? guestPhone, required List<Map<String, dynamic>> rooms}) =>
      api.saveQuotation(guestName: guestName, guestPhone: guestPhone, rooms: rooms);

  @override
  Future<List<SavedQuotation>> savedQuotations({String? state, String? q}) => api.savedQuotations(state: state, q: q);

  @override
  Future<SavedQuotation> savedQuotation(int id) => api.savedQuotation(id);

  @override
  Future<void> deleteSavedQuotation(int id) => api.deleteSavedQuotation(id);

  @override
  Future<void> markQuotationBooked(int id, int bookingId) => api.markQuotationBooked(id, bookingId);

  @override
  Future<CheckoutPolicy> checkoutPolicy() => api.checkoutPolicy();

  @override
  Future<CheckoutPolicy> updateCheckoutPolicy({
    required String checkOutTime,
    String? checkInTime,
    String? earlyArrivalFrom,
    bool sendEarlyArrivalFrom = false,
    required int lateGraceMinutes,
    required num lateHalfDayPercent,
    required int lateFullDayAfterMinutes,
    required num lateFullDayPercent,
  }) => api.updateCheckoutPolicy(
    checkOutTime: checkOutTime,
    checkInTime: checkInTime,
    earlyArrivalFrom: earlyArrivalFrom,
    sendEarlyArrivalFrom: sendEarlyArrivalFrom,
    lateGraceMinutes: lateGraceMinutes,
    lateHalfDayPercent: lateHalfDayPercent,
    lateFullDayAfterMinutes: lateFullDayAfterMinutes,
    lateFullDayPercent: lateFullDayPercent,
  );
}
