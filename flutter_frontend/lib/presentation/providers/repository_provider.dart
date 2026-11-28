import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_provider.dart';
import '../../core/network/token_provider.dart';
import '../../core/offline/offline_desk.dart';
import '../../core/offline/offline_store.dart';
import '../../data/repositories/assets_impl.dart';
import '../../data/repositories/auth_impl.dart';
import '../../data/repositories/booking_impl.dart';
import '../../data/repositories/billing_impl.dart';
import '../../data/repositories/credit_impl.dart';
import '../../data/repositories/customers_impl.dart';
import '../../data/repositories/enquiries_impl.dart';
import '../../data/repositories/events_impl.dart';
import '../../data/repositories/expenses_impl.dart';
import '../../data/repositories/food_setup_impl.dart';
import '../../data/repositories/housekeeping_impl.dart';
import '../../data/repositories/income_impl.dart';
import '../../data/repositories/bar_impl.dart';
import '../../data/repositories/laundry_impl.dart';
import '../../data/repositories/lodge_services_impl.dart';
import '../../data/repositories/orders_impl.dart';
import '../../data/repositories/reports_impl.dart';
import '../../data/repositories/rooms_impl.dart';
import '../../data/repositories/staff_impl.dart';
import '../../domain/repository/assets_repo.dart';
import '../../domain/repository/auth_repo.dart';
import '../../domain/repository/booking_repo.dart';
import '../../domain/repository/billing_repo.dart';
import '../../domain/repository/credit_repo.dart';
import '../../domain/repository/customers_repo.dart';
import '../../domain/repository/enquiries_repo.dart';
import '../../domain/repository/events_repo.dart';
import '../../domain/repository/expenses_repo.dart';
import '../../domain/repository/food_setup_repo.dart';
import '../../domain/repository/housekeeping_repo.dart';
import '../../domain/repository/income_repo.dart';
import '../../domain/repository/bar_repo.dart';
import '../../domain/repository/laundry_repo.dart';
import '../../domain/repository/lodge_services_repo.dart';
import '../../domain/repository/orders_repo.dart';
import '../../domain/repository/reports_repo.dart';
import '../../domain/repository/rooms_repo.dart';
import '../../domain/repository/staff_repo.dart';

/// api → repository.
///
/// The one place the concrete data/ layer is bound to a domain contract.
/// Nothing above domain/ imports data/, which is what keeps the dependency
/// direction the blueprint insists on.
///
/// Every repository shares one ApiService rather than building its own, which
/// the blueprint lists as a defect in the project it came from (§14.10).
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthImpl(ref.watch(apiServiceProvider)),
);

/// What the device can do with no network (see OfflineDesk). Scoped to the
/// lodge in the session, the same key the HTTP cache uses.
final offlineDeskProvider = Provider<OfflineDesk>(
  (ref) => OfflineDesk(OfflineStore(() => '${ref.read(tokenProvider).lodgeId ?? 0}')),
);

final bookingRepositoryProvider = Provider<BookingRepository>(
  (ref) => BookingImpl(ref.watch(apiServiceProvider), ref.watch(offlineDeskProvider)),
);

final billingRepositoryProvider = Provider<BillingRepository>(
  (ref) => BillingImpl(ref.watch(apiServiceProvider), ref.watch(offlineDeskProvider)),
);

final ordersRepositoryProvider = Provider<OrdersRepository>(
  (ref) => OrdersImpl(ref.watch(apiServiceProvider)),
);

final roomsRepositoryProvider = Provider<RoomsRepository>(
  (ref) => RoomsImpl(ref.watch(apiServiceProvider)),
);

final reportsRepositoryProvider = Provider<ReportsRepository>(
  (ref) => ReportsImpl(ref.watch(apiServiceProvider)),
);

final foodSetupRepositoryProvider = Provider<FoodSetupRepository>(
  (ref) => FoodSetupImpl(ref.watch(apiServiceProvider)),
);

final eventsRepositoryProvider = Provider<EventsRepository>(
  (ref) => EventsImpl(ref.watch(apiServiceProvider)),
);

final assetsRepositoryProvider = Provider<AssetsRepository>(
  (ref) => AssetsImpl(ref.watch(apiServiceProvider)),
);

final expensesRepositoryProvider = Provider<ExpensesRepository>(
  (ref) => ExpensesImpl(ref.watch(apiServiceProvider)),
);

final incomeRepositoryProvider = Provider<IncomeRepository>(
  (ref) => IncomeImpl(ref.watch(apiServiceProvider)),
);

final staffRepositoryProvider = Provider<StaffRepository>(
  (ref) => StaffImpl(ref.watch(apiServiceProvider)),
);

final enquiriesRepositoryProvider = Provider<EnquiriesRepository>(
  (ref) => EnquiriesImpl(ref.watch(apiServiceProvider)),
);

final creditRepositoryProvider = Provider<CreditRepository>(
  (ref) => CreditImpl(ref.watch(apiServiceProvider)),
);

final customersRepositoryProvider = Provider<CustomersRepository>(
  (ref) => CustomersImpl(ref.watch(apiServiceProvider)),
);

final laundryRepositoryProvider = Provider<LaundryRepository>(
  (ref) => LaundryImpl(ref.watch(apiServiceProvider)),
);

final housekeepingRepositoryProvider = Provider<HousekeepingRepository>(
  (ref) => HousekeepingImpl(ref.watch(apiServiceProvider)),
);

final lodgeServicesRepositoryProvider = Provider<LodgeServicesRepository>(
  (ref) => LodgeServicesImpl(ref.watch(apiServiceProvider)),
);

final barRepositoryProvider = Provider<BarRepository>(
  (ref) => BarImpl(ref.watch(apiServiceProvider)),
);
