import 'json.dart';

/// Someone on payroll. [userId] is set when they also log in.
class Employee {
  final int id;
  final int? userId;
  final String name;
  final String designation;
  final String phone;
  final num monthlySalary;
  final String? joiningDate;
  final bool isActive;

  const Employee({
    required this.id,
    this.userId,
    required this.name,
    this.designation = '',
    this.phone = '',
    this.monthlySalary = 0,
    this.joiningDate,
    this.isActive = true,
  });

  factory Employee.fromJson(Map<String, dynamic> json) => Employee(
    id: asInt(json['id']),
    userId: asIntOrNull(json['userId']),
    name: asStringOrNull(json['name']) ?? '',
    designation: asStringOrNull(json['designation']) ?? '',
    phone: asStringOrNull(json['phone']) ?? '',
    monthlySalary: asNum(json['monthlySalary']),
    joiningDate: asStringOrNull(json['joiningDate']),
    isActive: json['isActive'] != false,
  );
}

/// A login that is not on payroll yet.
class LoginSuggestion {
  final int userId;
  final String name;
  final String phone;
  final String role;

  const LoginSuggestion({required this.userId, required this.name, this.phone = '', this.role = ''});

  factory LoginSuggestion.fromJson(Map<String, dynamic> json) => LoginSuggestion(
    userId: asInt(json['userId']),
    name: asStringOrNull(json['name']) ?? '',
    phone: asStringOrNull(json['phone']) ?? '',
    role: asStringOrNull(json['role']) ?? '',
  );
}

class EmployeesResponse {
  final List<Employee> employees;
  final List<LoginSuggestion> suggestions;

  const EmployeesResponse({required this.employees, required this.suggestions});

  factory EmployeesResponse.fromJson(Map<String, dynamic> json) => EmployeesResponse(
    employees: (json['employees'] as List? ?? []).map((e) => Employee.fromJson(e as Map<String, dynamic>)).toList(),
    suggestions: (json['suggestions'] as List? ?? [])
        .map((e) => LoginSuggestion.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

/// One employee's line on a month's salary sheet.
class SalaryRow {
  final int employeeId;
  final String name;
  final String designation;
  final int? entryId; // null until the month's figures are saved
  final num baseSalary;
  final num bonus;
  final num deductions;
  final num advanceRecovered;
  final num net;
  final num paid;
  final num remaining;
  final num advanceOutstanding;
  final String status; // NOT_SET | UNPAID | PART_PAID | PAID
  final int? expenseId; // the expense the salary was booked as
  final String notes;
  final int? proratedDays; // set when the base is a part month's pay
  final int daysInMonth;

  const SalaryRow({
    required this.employeeId,
    required this.name,
    this.designation = '',
    this.entryId,
    this.baseSalary = 0,
    this.bonus = 0,
    this.deductions = 0,
    this.advanceRecovered = 0,
    this.net = 0,
    this.paid = 0,
    this.remaining = 0,
    this.advanceOutstanding = 0,
    this.status = 'NOT_SET',
    this.expenseId,
    this.notes = '',
    this.proratedDays,
    this.daysInMonth = 0,
  });

  /// Once it is in Expenses the figures are locked; deleting that expense
  /// unlocks them.
  bool get locked => expenseId != null;

  factory SalaryRow.fromJson(Map<String, dynamic> json) => SalaryRow(
    employeeId: asInt(json['employeeId']),
    name: asStringOrNull(json['name']) ?? '',
    designation: asStringOrNull(json['designation']) ?? '',
    entryId: asIntOrNull(json['entryId']),
    baseSalary: asNum(json['baseSalary']),
    bonus: asNum(json['bonus']),
    deductions: asNum(json['deductions']),
    advanceRecovered: asNum(json['advanceRecovered']),
    net: asNum(json['net']),
    paid: asNum(json['paid']),
    remaining: asNum(json['remaining']),
    advanceOutstanding: asNum(json['advanceOutstanding']),
    status: asStringOrNull(json['status']) ?? 'NOT_SET',
    expenseId: asIntOrNull(json['expenseId']),
    notes: asStringOrNull(json['notes']) ?? '',
    proratedDays: asIntOrNull(json['proratedDays']),
    daysInMonth: asInt(json['daysInMonth']),
  );
}

class SalarySheet {
  final String month;
  final List<SalaryRow> rows;
  final num payable;
  final num paid;
  final num pending;

  const SalarySheet({required this.month, required this.rows, this.payable = 0, this.paid = 0, this.pending = 0});

  factory SalarySheet.fromJson(Map<String, dynamic> json) {
    final t = json['totals'] as Map<String, dynamic>? ?? const {};
    return SalarySheet(
      month: asStringOrNull(json['month']) ?? '',
      rows: (json['rows'] as List? ?? []).map((e) => SalaryRow.fromJson(e as Map<String, dynamic>)).toList(),
      payable: asNum(t['payable']),
      paid: asNum(t['paid']),
      pending: asNum(t['pending']),
    );
  }
}

class SalaryAdvance {
  final int id;
  final int employeeId;
  final String employee;
  final String date;
  final num amount;
  final String reason;
  final int? expenseId;
  final num settledAmount; // closed without a salary cut
  final String? settledKind; // REPAID | WRITE_OFF

  const SalaryAdvance({
    this.settledAmount = 0,
    this.settledKind,
    required this.id,
    required this.employeeId,
    required this.employee,
    required this.date,
    this.amount = 0,
    this.reason = '',
    this.expenseId,
  });

  factory SalaryAdvance.fromJson(Map<String, dynamic> json) => SalaryAdvance(
    settledAmount: asNum(json['settledAmount']),
    settledKind: asStringOrNull(json['settledKind']),
    id: asInt(json['id']),
    employeeId: asInt(json['employeeId']),
    employee: asStringOrNull(json['employee']) ?? '',
    date: asStringOrNull(json['date']) ?? '',
    amount: asNum(json['amount']),
    reason: asStringOrNull(json['reason']) ?? '',
    expenseId: asIntOrNull(json['expenseId']),
  );
}

class AdvanceSummary {
  final int employeeId;
  final String employee;
  final num given;
  final num recovered;
  final num outstanding;

  const AdvanceSummary({
    required this.employeeId,
    required this.employee,
    this.given = 0,
    this.recovered = 0,
    this.outstanding = 0,
  });

  factory AdvanceSummary.fromJson(Map<String, dynamic> json) => AdvanceSummary(
    employeeId: asInt(json['employeeId']),
    employee: asStringOrNull(json['employee']) ?? '',
    given: asNum(json['given']),
    recovered: asNum(json['recovered']),
    outstanding: asNum(json['outstanding']),
  );
}

class AdvancesResponse {
  final List<SalaryAdvance> advances;
  final List<AdvanceSummary> summary;

  const AdvancesResponse({required this.advances, required this.summary});

  factory AdvancesResponse.fromJson(Map<String, dynamic> json) => AdvancesResponse(
    advances: (json['advances'] as List? ?? []).map((e) => SalaryAdvance.fromJson(e as Map<String, dynamic>)).toList(),
    summary: (json['summary'] as List? ?? []).map((e) => AdvanceSummary.fromJson(e as Map<String, dynamic>)).toList(),
  );
}
