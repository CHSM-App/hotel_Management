import 'package:dio/dio.dart';

import '../models/category.dart';
import '../models/checkout_policy.dart';
import '../models/quote.dart';
import '../models/room.dart';
import '../models/saved_quotation.dart';
import '../models/season.dart';
import '../models/switchable_charge_listing.dart';
import '../repository/rooms_repo.dart';

class RoomsUsecase {
  final RoomsRepository repository;

  RoomsUsecase(this.repository);

  Future<List<RoomListing>> rooms() => repository.rooms();
  Future<List<int>> createRoom(FormData form) => repository.createRoom(form);
  Future<void> updateRoom(int id, FormData form) => repository.updateRoom(id, form);
  Future<void> setRoomActive(int id, bool isActive) => repository.setRoomActive(id, isActive);
  Future<void> deleteRoom(int id) => repository.deleteRoom(id);
  Future<void> deleteRoomImage(int roomId, int imageId) =>
      repository.deleteRoomImage(roomId, imageId);

  Future<List<DormitoryBed>> listBeds(int roomId) => repository.listBeds(roomId);
  Future<DormitoryBed> createBed(int roomId, String bedLabel) =>
      repository.createBed(roomId, bedLabel);
  Future<void> updateBed(int roomId, int bedId, {String? bedLabel, bool? isActive}) =>
      repository.updateBed(roomId, bedId, bedLabel: bedLabel, isActive: isActive);
  Future<void> deleteBed(int roomId, int bedId) => repository.deleteBed(roomId, bedId);
  Future<List<DormitoryBed>> setBedCount(int roomId, int count) =>
      repository.setBedCount(roomId, count);

  Future<List<RoomCategory>> categories() => repository.categories();
  Future<void> createCategory({required String name, required num basePrice, int? tapeOrder}) =>
      repository.createCategory(name: name, basePrice: basePrice, tapeOrder: tapeOrder);
  Future<void> updateCategory(int id, {required String name, required num basePrice, int? tapeOrder}) =>
      repository.updateCategory(id, name: name, basePrice: basePrice, tapeOrder: tapeOrder);
  Future<void> setCategoryActive(int id, bool isActive) =>
      repository.setCategoryActive(id, isActive);
  Future<void> deleteCategory(int id) => repository.deleteCategory(id);

  Future<List<SwitchableChargeListing>> switchableCharges() => repository.switchableCharges();
  Future<void> createSwitchableCharge({required String name, required num chargePerNight, required bool isCounter, int? hiddenWhenChargeId}) =>
      repository.createSwitchableCharge(name: name, chargePerNight: chargePerNight, isCounter: isCounter, hiddenWhenChargeId: hiddenWhenChargeId);
  Future<void> updateSwitchableCharge(int id, {required String name, required num chargePerNight, required bool isCounter, int? hiddenWhenChargeId}) =>
      repository.updateSwitchableCharge(id, name: name, chargePerNight: chargePerNight, isCounter: isCounter, hiddenWhenChargeId: hiddenWhenChargeId);
  Future<void> setSwitchableChargeActive(int id, bool isActive) =>
      repository.setSwitchableChargeActive(id, isActive);
  Future<void> deleteSwitchableCharge(int id) => repository.deleteSwitchableCharge(id);

  Future<List<Season>> seasons() => repository.seasons();
  Future<void> createSeason({
    required String name,
    required String startDate,
    required String endDate,
    required num adjustmentPercent,
  }) => repository.createSeason(
    name: name,
    startDate: startDate,
    endDate: endDate,
    adjustmentPercent: adjustmentPercent,
  );
  Future<void> updateSeason(
    int id, {
    required String name,
    required String startDate,
    required String endDate,
    required num adjustmentPercent,
  }) => repository.updateSeason(
    id,
    name: name,
    startDate: startDate,
    endDate: endDate,
    adjustmentPercent: adjustmentPercent,
  );
  Future<void> deleteSeason(int id) => repository.deleteSeason(id);

  Future<PriceSimulation> simulatePrice({
    required int roomId,
    required String date,
    required String toDate,
    String? chargeIds,
  }) => repository.simulatePrice(roomId: roomId, date: date, toDate: toDate, chargeIds: chargeIds);

  Future<SavedQuotation> saveQuotation({String? guestName, String? guestPhone, required List<Map<String, dynamic>> rooms}) =>
      repository.saveQuotation(guestName: guestName, guestPhone: guestPhone, rooms: rooms);
  Future<List<SavedQuotation>> savedQuotations({String? state, String? q}) => repository.savedQuotations(state: state, q: q);
  Future<SavedQuotation> savedQuotation(int id) => repository.savedQuotation(id);
  Future<void> deleteSavedQuotation(int id) => repository.deleteSavedQuotation(id);
  Future<void> markQuotationBooked(int id, int bookingId) => repository.markQuotationBooked(id, bookingId);

  Future<CheckoutPolicy> checkoutPolicy() => repository.checkoutPolicy();
  Future<CheckoutPolicy> updateCheckoutPolicy({
    required String checkOutTime,
    String? checkInTime,
    String? earlyArrivalFrom,
    bool sendEarlyArrivalFrom = false,
    required int lateGraceMinutes,
    required num lateHalfDayPercent,
    required int lateFullDayAfterMinutes,
    required num lateFullDayPercent,
  }) => repository.updateCheckoutPolicy(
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
