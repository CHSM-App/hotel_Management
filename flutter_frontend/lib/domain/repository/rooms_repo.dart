import 'package:dio/dio.dart';

import '../models/category.dart';
import '../models/checkout_policy.dart';
import '../models/quote.dart';
import '../models/room.dart';
import '../models/saved_quotation.dart';
import '../models/season.dart';
import '../models/switchable_charge_listing.dart';

/// Rooms & rates — the setup screen, not the booking-time room picker
/// ([BookingRepository.availableRooms] covers that one).
abstract class RoomsRepository {
  // Rooms
  Future<List<RoomListing>> rooms();
  Future<List<int>> createRoom(FormData form);
  Future<void> updateRoom(int id, FormData form);
  Future<void> setRoomActive(int id, bool isActive);
  Future<void> deleteRoom(int id);
  Future<void> deleteRoomImage(int roomId, int imageId);

  // Dormitory beds
  Future<List<DormitoryBed>> listBeds(int roomId);
  Future<DormitoryBed> createBed(int roomId, String bedLabel);
  Future<void> updateBed(int roomId, int bedId, {String? bedLabel, bool? isActive});
  Future<void> deleteBed(int roomId, int bedId);
  Future<List<DormitoryBed>> setBedCount(int roomId, int count);

  // Categories
  Future<List<RoomCategory>> categories();
  Future<void> createCategory({required String name, required num basePrice, int? tapeOrder});
  Future<void> updateCategory(int id, {required String name, required num basePrice, int? tapeOrder});
  Future<void> setCategoryActive(int id, bool isActive);
  Future<void> deleteCategory(int id);

  // Switchable charges (booking extras)
  Future<List<SwitchableChargeListing>> switchableCharges();
  Future<void> createSwitchableCharge({required String name, required num chargePerNight, required bool isCounter, int? hiddenWhenChargeId});
  Future<void> updateSwitchableCharge(int id, {required String name, required num chargePerNight, required bool isCounter, int? hiddenWhenChargeId});
  Future<void> setSwitchableChargeActive(int id, bool isActive);
  Future<void> deleteSwitchableCharge(int id);

  // Seasons
  Future<List<Season>> seasons();
  Future<void> createSeason({
    required String name,
    required String startDate,
    required String endDate,
    required num adjustmentPercent,
  });
  Future<void> updateSeason(
    int id, {
    required String name,
    required String startDate,
    required String endDate,
    required num adjustmentPercent,
  });
  Future<void> deleteSeason(int id);

  // Price simulator
  Future<PriceSimulation> simulatePrice({
    required int roomId,
    required String date,
    required String toDate,
    String? chargeIds,
  });

  // Saved quotations
  Future<SavedQuotation> saveQuotation({String? guestName, String? guestPhone, required List<Map<String, dynamic>> rooms});
  Future<List<SavedQuotation>> savedQuotations({String? state, String? q});
  Future<SavedQuotation> savedQuotation(int id);
  Future<void> deleteSavedQuotation(int id);
  Future<void> markQuotationBooked(int id, int bookingId);

  // Checkout policy
  Future<CheckoutPolicy> checkoutPolicy();
  Future<CheckoutPolicy> updateCheckoutPolicy({
    required String checkOutTime,
    String? checkInTime,
    String? earlyArrivalFrom,
    bool sendEarlyArrivalFrom = false,
    required int lateGraceMinutes,
    required num lateHalfDayPercent,
    required int lateFullDayAfterMinutes,
    required num lateFullDayPercent,
  });
}
