/// Bills left to pay later. Mirrors the web's creditShared.js: credit is not a
/// payment method — what was collected plus what goes on credit must make up
/// the bill, and the credit is tracked against a customer.
library;

num _n(dynamic v) => v is num ? v : num.tryParse('${v ?? 0}') ?? 0;
double _round2(num v) => (v * 100).round() / 100;

class CreditParty {
  final int id;
  final String name;
  final String? phone;
  final bool isActive;
  final num outstanding;
  final num overdue;

  const CreditParty({
    required this.id,
    required this.name,
    this.phone,
    this.isActive = true,
    this.outstanding = 0,
    this.overdue = 0,
  });

  factory CreditParty.fromJson(Map<String, dynamic> j) => CreditParty(
    id: (j['id'] as num).toInt(),
    name: (j['name'] as String?) ?? '',
    phone: j['phone'] as String?,
    isActive: j['isActive'] != false,
    outstanding: _n(j['outstanding']),
    overdue: _n(j['overdue']),
  );
}

class CreditEntry {
  final int id;
  final String sourceType;
  final String billNumber;
  final num amount;
  final num paidAmount;
  final num balance;
  final String? dueDate;
  final String status;
  final String? createdAt;

  const CreditEntry({
    required this.id,
    required this.sourceType,
    required this.billNumber,
    required this.amount,
    required this.paidAmount,
    required this.balance,
    this.dueDate,
    required this.status,
    this.createdAt,
  });

  bool get overdue => balance > 0 && dueDate != null && DateTime.tryParse(dueDate!)?.isBefore(DateTime.now()) == true;

  factory CreditEntry.fromJson(Map<String, dynamic> j) => CreditEntry(
    id: (j['id'] as num).toInt(),
    sourceType: (j['sourceType'] as String?) ?? '',
    billNumber: '${j['billNumber'] ?? ''}',
    amount: _n(j['amount']),
    paidAmount: _n(j['paidAmount']),
    balance: _n(j['balance']),
    dueDate: j['dueDate'] as String?,
    status: (j['status'] as String?) ?? 'OPEN',
    createdAt: j['createdAt'] as String?,
  );
}

class CreditReceipt {
  final int id;
  final String receiptNumber;
  final num amount;
  final String method;
  final String? reference;
  final String? receivedAt;
  final String status;
  final String? voidReason;

  const CreditReceipt({
    required this.id,
    required this.receiptNumber,
    required this.amount,
    required this.method,
    this.reference,
    this.receivedAt,
    required this.status,
    this.voidReason,
  });

  bool get isVoid => status == 'VOID';

  factory CreditReceipt.fromJson(Map<String, dynamic> j) => CreditReceipt(
    id: (j['id'] as num).toInt(),
    receiptNumber: '${j['receiptNumber'] ?? ''}',
    amount: _n(j['amount']),
    method: (j['method'] as String?) ?? '',
    reference: j['reference'] as String?,
    receivedAt: j['receivedAt'] as String?,
    status: (j['status'] as String?) ?? 'ACTIVE',
    voidReason: j['voidReason'] as String?,
  );
}

class CreditPartyDetail {
  final CreditParty party;
  final List<CreditEntry> entries;
  final List<CreditReceipt> receipts;

  const CreditPartyDetail({required this.party, required this.entries, required this.receipts});

  factory CreditPartyDetail.fromJson(Map<String, dynamic> j) => CreditPartyDetail(
    party: CreditParty.fromJson(j),
    entries: [for (final e in (j['entries'] as List? ?? [])) CreditEntry.fromJson(Map<String, dynamic>.from(e as Map))],
    receipts: [for (final e in (j['receipts'] as List? ?? [])) CreditReceipt.fromJson(Map<String, dynamic>.from(e as Map))],
  );
}

/// Ageing of what is owed, overall (see GET /credit/reports/outstanding).
class CreditAging {
  final Map<String, num> totals;
  const CreditAging(this.totals);

  num get total => totals['total'] ?? 0;

  factory CreditAging.fromJson(Map<String, dynamic> j) => CreditAging({
    for (final e in Map<String, dynamic>.from((j['totals'] as Map?) ?? {}).entries) e.key: _n(e.value),
  });
}

class CreditMonth {
  final num given;
  final num recovered;
  const CreditMonth({this.given = 0, this.recovered = 0});

  factory CreditMonth.fromJson(Map<String, dynamic> j) => CreditMonth(given: _n(j['creditGiven']), recovered: _n(j['recovered']));
}

/// What the desk has typed into "Put on credit" on a billing screen.
class CreditDraft {
  bool on;
  String amount;

  /// true = an account found by search, false = details typed in for a new one.
  bool pick;
  CreditParty? party;
  String name;
  String phone;
  String creditDays;
  String dueDate; // yyyy-MM-dd or empty

  CreditDraft({
    this.on = false,
    this.amount = '',
    this.pick = true,
    this.party,
    this.name = '',
    this.phone = '',
    this.creditDays = '',
    this.dueDate = '',
  });

  /// What is actually going on credit: never more than is due, nothing when off.
  double amountOf(num due) {
    if (!on) return 0;
    final n = num.tryParse(amount.trim()) ?? 0;
    if (n <= 0) return 0;
    return _round2(n > due ? (due < 0 ? 0 : due) : n);
  }

  String get partyName => pick ? (party?.name ?? '') : name.trim();

  String _digits(String s) {
    final d = s.replaceAll(RegExp(r'\D'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  /// The first thing wrong, or null — the same rules the server applies.
  String? error(num due) {
    if (!on) return null;
    final n = num.tryParse(amount.trim()) ?? 0;
    if (n <= 0) return 'Enter the amount to put on credit.';
    if (n > due + 0.005) return 'Credit can’t be more than the amount due.';
    if (pick) return party == null ? 'Choose who the credit is for, or add a new customer.' : null;
    if (name.trim().isEmpty) return 'Enter the customer’s name.';
    if (!RegExp(r'^\d{10}$').hasMatch(_digits(phone))) return 'Enter a 10-digit phone number.';
    return null;
  }

  /// The `credit` object the billing endpoints accept, or null when nothing is on credit.
  Map<String, dynamic>? toJson(num due) {
    final amt = amountOf(due);
    if (amt <= 0) return null;
    final out = <String, dynamic>{'amount': amt, if (dueDate.isNotEmpty) 'dueDate': dueDate};
    if (pick) {
      out['partyId'] = party!.id;
    } else {
      final p = <String, dynamic>{
        'name': name.trim(),
        'phone': _digits(phone),
        'defaultCreditDays': int.tryParse(creditDays.trim()) ?? 0,
      };
      out['party'] = p;
    }
    return out;
  }
}

/// One customer's line in the credit register.
class CreditRegisterParty {
  final int partyId;
  final String party;
  final num given;
  final num paid;
  final num outstanding;

  const CreditRegisterParty({required this.partyId, required this.party, this.given = 0, this.paid = 0, this.outstanding = 0});

  factory CreditRegisterParty.fromJson(Map<String, dynamic> j) => CreditRegisterParty(
    partyId: (j['partyId'] as num).toInt(),
    party: (j['party'] as String?) ?? '',
    given: _n(j['given']),
    paid: _n(j['paid']),
    outstanding: _n(j['outstanding']),
  );
}

/// One bill put on credit, as the register lists it.
class CreditRegisterEntry {
  final int id;
  final String party;
  final String sourceType;
  final String billNumber;
  final String? billDate;
  final String? dueDate;
  final num amount;
  final num paidAmount;
  final num outstanding;

  /// current | d1_30 | d31_60 | d61_90 | d90plus — null once settled.
  final String? age;

  const CreditRegisterEntry({
    required this.id,
    required this.party,
    required this.sourceType,
    required this.billNumber,
    this.billDate,
    this.dueDate,
    this.amount = 0,
    this.paidAmount = 0,
    this.outstanding = 0,
    this.age,
  });

  factory CreditRegisterEntry.fromJson(Map<String, dynamic> j) => CreditRegisterEntry(
    id: (j['id'] as num).toInt(),
    party: (j['party'] as String?) ?? '',
    sourceType: (j['sourceType'] as String?) ?? '',
    billNumber: '${j['billNumber'] ?? ''}',
    billDate: j['billDate'] as String?,
    dueDate: j['dueDate'] as String?,
    amount: _n(j['amount']),
    paidAmount: _n(j['paidAmount']),
    outstanding: _n(j['outstanding']),
    age: j['age'] as String?,
  );
}

class CreditRegisterReceipt {
  final int id;
  final String party;
  final String receiptNumber;
  final num amount;
  final String method;
  final String? reference;
  final String? receivedAt;

  const CreditRegisterReceipt({
    required this.id,
    required this.party,
    required this.receiptNumber,
    this.amount = 0,
    required this.method,
    this.reference,
    this.receivedAt,
  });

  factory CreditRegisterReceipt.fromJson(Map<String, dynamic> j) => CreditRegisterReceipt(
    id: (j['id'] as num).toInt(),
    party: (j['party'] as String?) ?? '',
    receiptNumber: '${j['receiptNumber'] ?? ''}',
    amount: _n(j['amount']),
    method: (j['method'] as String?) ?? '',
    reference: j['reference'] as String?,
    receivedAt: j['receivedAt'] as String?,
  );
}

/// GET /credit/reports/register — bills put on credit in a period, what has been paid against them, and the
/// payments received in the period.
class CreditRegister {
  final num creditGiven;
  final num paidSoFar;
  final num outstanding;
  final num receivedInPeriod;
  final Map<String, num> receivedByMethod;
  final List<CreditRegisterParty> byParty;
  final List<CreditRegisterEntry> entries;
  final List<CreditRegisterReceipt> receipts;

  const CreditRegister({
    this.creditGiven = 0,
    this.paidSoFar = 0,
    this.outstanding = 0,
    this.receivedInPeriod = 0,
    this.receivedByMethod = const {},
    this.byParty = const [],
    this.entries = const [],
    this.receipts = const [],
  });

  factory CreditRegister.fromJson(Map<String, dynamic> j) {
    final s = Map<String, dynamic>.from((j['summary'] as Map?) ?? {});
    List<T> list<T>(String key, T Function(Map<String, dynamic>) f) =>
        [for (final e in (j[key] as List? ?? [])) f(Map<String, dynamic>.from(e as Map))];
    return CreditRegister(
      creditGiven: _n(s['creditGiven']),
      paidSoFar: _n(s['paidSoFar']),
      outstanding: _n(s['outstanding']),
      receivedInPeriod: _n(s['receivedInPeriod']),
      receivedByMethod: {for (final e in Map<String, dynamic>.from((s['receivedByMethod'] as Map?) ?? {}).entries) e.key: _n(e.value)},
      byParty: list('byParty', CreditRegisterParty.fromJson),
      entries: list('entries', CreditRegisterEntry.fromJson),
      receipts: list('receipts', CreditRegisterReceipt.fromJson),
    );
  }
}
