import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../view_models/assets_viewmodel.dart';
import '../view_models/auth_viewmodel.dart';
import '../view_models/booking_viewmodel.dart';
import '../view_models/billing_viewmodel.dart';
import '../view_models/credit_viewmodel.dart';
import '../view_models/customers_viewmodel.dart';
import '../view_models/enquiries_viewmodel.dart';
import '../view_models/events_viewmodel.dart';
import '../view_models/expenses_viewmodel.dart';
import '../view_models/food_settings_viewmodel.dart';
import '../view_models/housekeeping_viewmodel.dart';
import '../view_models/income_viewmodel.dart';
import '../view_models/inventory_viewmodel.dart';
import '../view_models/bar_setup_viewmodel.dart';
import '../view_models/bar_viewmodel.dart';
import '../view_models/laundry_viewmodel.dart';
import '../view_models/lodge_services_viewmodel.dart';
import '../view_models/menu_viewmodel.dart';
import '../view_models/orders_viewmodel.dart';
import '../view_models/reports_viewmodel.dart';
import '../view_models/rooms_viewmodel.dart';
import '../view_models/staff_alerts_viewmodel.dart';
import '../view_models/staff_viewmodel.dart';
import '../../domain/models/invoice.dart' show Invoice;
import '../../domain/models/printer_config.dart';
import '../view_models/printer_viewmodel.dart';
import '../view_models/tables_viewmodel.dart';
import 'usecase_provider.dart';

/// usecase → viewModel.
///
/// The only providers screens import. A screen that reaches past these into a
/// repository or an api service has broken the layering.
final authViewModelProvider =
    StateNotifierProvider<AuthViewModel, AuthState>(
      (ref) => AuthViewModel(ref.watch(authUsecaseProvider), ref),
    );

final bookingViewModelProvider =
    StateNotifierProvider<BookingViewModel, BookingState>(
      (ref) => BookingViewModel(
        ref.watch(bookingUsecaseProvider),
        // Changing a price takes Rooms & rates access.
        pricesLocked: () => ref.read(authViewModelProvider).me?.user.can('rooms.manage') == false,
      ),
    );

/// The receipt printer this device prints to (per device, not per lodge).
final printerViewModelProvider =
    StateNotifierProvider<PrinterViewModel, PrinterConfig>(
      (ref) => PrinterViewModel(),
    );

/// Bills of one stream ('services' or 'laundry'). It refetches whenever the
/// billing lists reload, which is what a void or a new bill does.
final streamInvoicesProvider = FutureProvider.autoDispose.family<List<Invoice>, String>((ref, stream) {
  ref.watch(billingViewModelProvider.select((s) => s.invoices));
  return ref.watch(billingUsecaseProvider).streamInvoices(stream);
});

final billingViewModelProvider =
    StateNotifierProvider<BillingViewModel, BillingState>(
      (ref) => BillingViewModel(ref.watch(billingUsecaseProvider)),
    );

/// The kitchen queue.
///
/// autoDispose because it owns a polling timer: left alive after the desk
/// moves to another section it would keep asking the server for tickets
/// nobody is looking at, on a device that is usually on mobile data.
final ordersViewModelProvider =
    StateNotifierProvider.autoDispose<OrdersViewModel, OrdersState>(
      (ref) => OrdersViewModel(ref.watch(ordersUsecaseProvider)),
    );

final roomsViewModelProvider =
    StateNotifierProvider<RoomsViewModel, RoomsState>(
      (ref) => RoomsViewModel(ref.watch(roomsUsecaseProvider)),
    );

/// autoDispose: an owner who leaves Reports should not keep this screen's
/// reports warm in memory for a section they may not reopen this session.
/// Depends on the Expenses/Assets/Income usecases too — the Reports >
/// Expenses/Assets/Other Income tabs reuse those modules' own fetches rather
/// than duplicating them behind a report-specific endpoint.
final reportsViewModelProvider =
    StateNotifierProvider.autoDispose<ReportsViewModel, ReportsState>(
      (ref) => ReportsViewModel(
        ref.watch(reportsUsecaseProvider),
        ref.watch(expensesUsecaseProvider),
        ref.watch(assetsUsecaseProvider),
        ref.watch(incomeUsecaseProvider),
        ref.watch(billingUsecaseProvider),
      ),
    );

/// Menu & QR codes. Four view models sharing one usecase, split the way the
/// web splits it into panels rather than one notifier growing four unrelated
/// shapes of state. All autoDispose: this whole section is behind "More" and
/// gated on servesFood, so a login that never opens it should never carry
/// four extra data sets in memory for the life of the app.
final menuViewModelProvider =
    StateNotifierProvider.autoDispose<MenuViewModel, MenuState>(
      (ref) => MenuViewModel(ref.watch(foodSetupUsecaseProvider)),
    );

final inventoryViewModelProvider =
    StateNotifierProvider.autoDispose<InventoryViewModel, InventoryState>(
      (ref) => InventoryViewModel(ref.watch(foodSetupUsecaseProvider)),
    );

/// Keyed by area: 'RESTAURANT' or 'BAR'.
final tablesViewModelProvider =
    StateNotifierProvider.autoDispose.family<TablesViewModel, TablesState, String>(
      (ref, area) => TablesViewModel(ref.watch(foodSetupUsecaseProvider), area),
    );

final foodSettingsViewModelProvider =
    StateNotifierProvider.autoDispose<FoodSettingsViewModel, FoodSettingsState>(
      (ref) => FoodSettingsViewModel(ref.watch(foodSetupUsecaseProvider)),
    );

/// Events & functions. Behind "More" and gated on hasEvents, like Menu &
/// QR codes — autoDispose so a login that never opens it never keeps this
/// section's state warm.
final eventsViewModelProvider =
    StateNotifierProvider.autoDispose<EventsViewModel, EventsState>(
      (ref) => EventsViewModel(ref.watch(eventsUsecaseProvider)),
    );

/// Asset inventory. Behind "More" like Events — autoDispose so a login that
/// never opens it never keeps this section's state warm.
final assetsViewModelProvider =
    StateNotifierProvider.autoDispose<AssetsViewModel, AssetsState>(
      (ref) => AssetsViewModel(ref.watch(assetsUsecaseProvider)),
    );

/// Expense tracking. Same treatment as Assets.
final expensesViewModelProvider =
    StateNotifierProvider.autoDispose<ExpensesViewModel, ExpensesState>(
      (ref) => ExpensesViewModel(ref.watch(expensesUsecaseProvider)),
    );

/// Other income tracking. Same treatment as Expenses.
final incomeViewModelProvider =
    StateNotifierProvider.autoDispose<IncomeViewModel, IncomeState>(
      (ref) => IncomeViewModel(ref.watch(incomeUsecaseProvider)),
    );

/// Staff & roles. Behind Setup like the web's own group — autoDispose so a
/// login that never opens it never keeps the staff list and role catalog
/// warm for the life of the app.
final staffViewModelProvider =
    StateNotifierProvider.autoDispose<StaffViewModel, StaffState>(
      (ref) => StaffViewModel(ref.watch(staffUsecaseProvider)),
    );

/// Enquiries inbox. Behind its own section — autoDispose so a login that never
/// opens it never keeps the list warm. The alert bell polls through
/// [staffAlertsViewModelProvider], not this.
final enquiriesViewModelProvider =
    StateNotifierProvider.autoDispose<EnquiriesViewModel, EnquiriesState>(
      (ref) => EnquiriesViewModel(ref.watch(enquiriesUsecaseProvider)),
    );

/// Credit accounts, their statements and payments received. autoDispose: only
/// alive while the Credit screen (or a billing screen's account search) is open.
final creditViewModelProvider =
    StateNotifierProvider.autoDispose<CreditViewModel, CreditState>(
      (ref) => CreditViewModel(ref.watch(creditUsecaseProvider)),
    );

/// Customers list + profile. Behind its own section — autoDispose so a login
/// that never opens it never keeps the customer list warm for the life of
/// the app.
final customersViewModelProvider =
    StateNotifierProvider.autoDispose<CustomersViewModel, CustomersState>(
      (ref) => CustomersViewModel(ref.watch(customersUsecaseProvider)),
    );

/// Laundry — hotel linen and guest laundry. Behind "More" like Assets/Events
/// — autoDispose so a login that never opens it never keeps the board and
/// orders warm for the life of the app.
final laundryViewModelProvider =
    StateNotifierProvider.autoDispose<LaundryViewModel, LaundryState>(
      (ref) => LaundryViewModel(ref.watch(laundryUsecaseProvider)),
    );

/// Housekeeping — the room board and its issues log. Same treatment as
/// Laundry: autoDispose so a login that never opens it never keeps the
/// board warm for the life of the app.
final housekeepingViewModelProvider =
    StateNotifierProvider.autoDispose<HousekeepingViewModel, HousekeepingState>(
      (ref) => HousekeepingViewModel(ref.watch(housekeepingUsecaseProvider)),
    );

/// Other services. Same treatment as Laundry/Housekeeping — autoDispose so a
/// login that never opens it never keeps the catalogue and usage log warm.
final lodgeServicesViewModelProvider =
    StateNotifierProvider.autoDispose<LodgeServicesViewModel, LodgeServicesState>(
      (ref) => LodgeServicesViewModel(ref.watch(lodgeServicesUsecaseProvider)),
    );

/// The staff alerts bell — kept warm the same way housekeepingViewModelProvider
/// is: DashboardShell watches it continuously for the life of the signed-in
/// session, so autoDispose never actually tears it down while signed in.
final staffAlertsViewModelProvider =
    StateNotifierProvider.autoDispose<StaffAlertsViewModel, StaffAlertsState>(
      (ref) => StaffAlertsViewModel(
        ref.watch(bookingUsecaseProvider),
        ref.watch(assetsUsecaseProvider),
        ref.watch(ordersUsecaseProvider),
        ref.watch(housekeepingUsecaseProvider),
        ref.watch(enquiriesUsecaseProvider),
      ),
    );

/// Bar orders and billing. autoDispose: a login without a bar never builds it.
final barViewModelProvider = StateNotifierProvider.autoDispose<BarViewModel, BarState>(
  (ref) => BarViewModel(ref.watch(barUsecaseProvider)),
);

/// Bar menu, stock and settings.
final barSetupViewModelProvider =
    StateNotifierProvider.autoDispose<BarSetupViewModel, BarSetupState>(
      (ref) => BarSetupViewModel(ref.watch(barUsecaseProvider)),
    );
