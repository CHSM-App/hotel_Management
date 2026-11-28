import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_provider.dart';
import '../../domain/models/payroll.dart';

/// Staff salaries are read-only views of the server, refreshed with
/// `ref.invalidate` after anything is saved or paid.
final payrollSheetProvider = FutureProvider.autoDispose.family<SalarySheet, String>(
  (ref, month) => ref.watch(apiServiceProvider).payrollSheet(month),
);

final payrollEmployeesProvider = FutureProvider.autoDispose<EmployeesResponse>(
  (ref) => ref.watch(apiServiceProvider).payrollEmployees(),
);

final payrollAdvancesProvider = FutureProvider.autoDispose<AdvancesResponse>(
  (ref) => ref.watch(apiServiceProvider).payrollAdvances(),
);
