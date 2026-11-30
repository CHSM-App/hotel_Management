// What each report says that is worth acting on. Plain calculations over the
// data already loaded: nothing here guesses at what the data cannot show (no
// dish "profit" without ingredient costs, no "unsold" dishes the sales list
// never mentions).
import '../../domain/models/report.dart';
import '../../widgets/format.dart';
import 'report_widgets.dart' show ReportInsight;

ReportInsight _warn(String title, String body) => ReportInsight(tone: 'warn', title: title, body: body);
ReportInsight _good(String title, String body) => ReportInsight(tone: 'good', title: title, body: body);
ReportInsight _info(String title, String body) => ReportInsight(tone: 'info', title: title, body: body);

String _s(num n, String word) => '$n $word${n == 1 ? '' : 's'}';

/// Whole percent of [part] in [whole]; 0 when there is no whole.
int percentOf(num part, num whole) => whole == 0 ? 0 : (part / whole * 100).round();

/// Totals per name, largest first.
List<MapEntry<String, num>> totalsBy<T>(Iterable<T> items, String Function(T) name, num Function(T) value) {
  final map = <String, num>{};
  for (final item in items) {
    map[name(item)] = (map[name(item)] ?? 0) + value(item);
  }
  return map.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
}

/// This period against the one of the same length just before it, and the
/// category that grew the most. [rows] is the whole history.
({num current, num prior, String? topRise, num topRiseBy}) comparePeriods(
  Iterable<({String date, String category, num amount})> rows,
  String from,
  String to,
) {
  DateTime day(String iso) => DateTime.parse('${iso}T00:00:00Z');
  String iso(DateTime d) => d.toIso8601String().substring(0, 10);
  final length = day(to).difference(day(from)).inDays + 1;
  final priorTo = iso(day(from).subtract(const Duration(days: 1)));
  final priorFrom = iso(day(from).subtract(Duration(days: length)));
  num current = 0, prior = 0;
  final change = <String, num>{};
  for (final r in rows) {
    final date = r.date.length >= 10 ? r.date.substring(0, 10) : r.date;
    if (date.compareTo(from) >= 0 && date.compareTo(to) <= 0) {
      current += r.amount;
      change[r.category] = (change[r.category] ?? 0) + r.amount;
    } else if (date.compareTo(priorFrom) >= 0 && date.compareTo(priorTo) <= 0) {
      prior += r.amount;
      change[r.category] = (change[r.category] ?? 0) - r.amount;
    }
  }
  final rises = change.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
  return (
    current: current,
    prior: prior,
    topRise: rises.isEmpty ? null : rises.first.key,
    topRiseBy: rises.isEmpty ? 0 : rises.first.value,
  );
}

/// For expenses (a rise is a warning) and other income (a rise is good).
List<ReportInsight> trendInsights(
  ({num current, num prior, String? topRise, num topRiseBy}) c, {
  required bool spending,
}) {
  final noun = spending ? 'Spending' : 'Other income';
  final list = <ReportInsight>[];
  if (c.prior > 0 && c.current != c.prior) {
    final up = c.current > c.prior;
    final title = '$noun ${up ? 'up' : 'down'} ${percentOf((c.current - c.prior).abs(), c.prior)}% on the period before';
    final body = '${formatPrice(c.current)} against ${formatPrice(c.prior)} in the same number of days just before.';
    list.add(up == spending ? _warn(title, body) : _good(title, body));
  }
  if (c.topRise != null && c.prior > 0) {
    final title = '${c.topRise} grew the most';
    final body = '${formatPrice(c.topRiseBy)} more than in the period before.';
    list.add(spending ? _warn(title, body) : _good(title, body));
  }
  return list;
}

List<ReportInsight> bookingInsights(BookingsReport report, OccupancyReport? occupancy) {
  final s = report.summary;
  final list = <ReportInsight>[];
  if (s.unbilledCount > 0) {
    list.add(_warn('${_s(s.unbilledCount, 'stay')} not billed yet',
        'Booked value ${formatPrice(s.unbilledValue)}. Bill the stays that have ended.'));
  }
  if (s.stayBalanceDue > 0) {
    list.add(_warn('${formatPrice(s.stayBalanceDue)} still due on these stays', 'Collect it, or record it as credit.'));
  }
  if (s.stayCreditOutstanding > 0) {
    list.add(_info('${formatPrice(s.stayCreditOutstanding)} of room credit is unpaid', 'Follow up under Credit accounts.'));
  }
  final cancelled = s.statusCount('CANCELLED');
  if (cancelled > 0) {
    final share = percentOf(cancelled, s.totalBookings);
    final body = '${_s(cancelled, 'cancellation')} out of ${_s(s.totalBookings, 'booking')}.';
    list.add(share >= 20 ? _warn('$share% of bookings were cancelled', body) : _info('$share% of bookings were cancelled', body));
  }
  final days = occupancy?.days ?? const <OccupancyDay>[];
  if (days.length > 1 && (occupancy?.totalRooms ?? 0) > 0) {
    final sorted = [...days]..sort((a, b) => a.occupancyPercent.compareTo(b.occupancyPercent));
    if (sorted.first.occupancyPercent != sorted.last.occupancyPercent) {
      list.add(_info('Fullest day ${formatIsoDate(sorted.last.date)}, quietest ${formatIsoDate(sorted.first.date)}',
          '${sorted.last.occupancyPercent}% against ${sorted.first.occupancyPercent}% occupancy.'));
    }
  }
  return list;
}

/// Room money billed by category, from the stays listed.
List<MapEntry<String, num>> billedByCategory(BookingsReport report) => totalsBy(
  report.bookings.where((b) => b.status != 'CANCELLED' && b.billedAmount != null),
  (ReportBooking b) => b.categoryName ?? 'Other',
  (ReportBooking b) => b.billedAmount ?? 0,
);

/// Functions that count as business: not drafts, not cancelled.
Iterable<ReportEventRow> liveEvents(EventsReport report) =>
    report.events.where((e) => e.status != 'DRAFT' && e.status != 'CANCELLED');

List<ReportInsight> eventInsights(EventsReport report) {
  final list = <ReportInsight>[];
  final unbilled = liveEvents(report).where((e) => e.invoiceNumber == null).toList();
  if (unbilled.isNotEmpty) {
    list.add(_warn('${_s(unbilled.length, 'function')} not billed yet',
        'Worth ${formatPrice(unbilled.fold<num>(0, (t, e) => t + e.totalAmount))}.'));
  }
  if (report.summary.totals.balanceDue > 0) {
    list.add(_warn('${formatPrice(report.summary.totals.balanceDue)} still to be paid on functions',
        'Includes unpaid credit and the balance on unbilled functions.'));
  }
  final drafts = report.events.where((e) => e.status == 'DRAFT').length;
  if (drafts > 0) list.add(_info('${_s(drafts, 'draft')} waiting to be confirmed', 'Drafts are not counted in any total.'));
  if (report.summary.cancelled.count > 0) {
    list.add(_info('${_s(report.summary.cancelled.count, 'function')} cancelled', 'Check the reasons in the details.'));
  }
  return list;
}

/// Best and weakest sellers by quantity, among the items that sold.
({List<FoodItemSale> top, List<FoodItemSale> bottom}) sellers(List<FoodItemSale> items, [int count = 5]) {
  final sorted = [...items]..sort((a, b) => b.quantity != a.quantity ? b.quantity.compareTo(a.quantity) : b.amount.compareTo(a.amount));
  final top = sorted.take(count).toList();
  // With only a handful of items the two lists would just repeat each other.
  final bottom = sorted.length < count * 2 ? <FoodItemSale>[] : sorted.reversed.take(count).toList();
  return (top: top, bottom: bottom);
}

List<ReportInsight> foodInsights(FoodOrdersReport report, List<OrdersByHour> hours) {
  final s = report.summary;
  final list = <ReportInsight>[];
  if (s.unbilledDeliveredValue > 0) {
    list.add(_warn('${formatPrice(s.unbilledDeliveredValue)} delivered but not billed', 'Bill these orders.'));
  }
  if (s.cancelledCount > 0) {
    final share = percentOf(s.cancelledCount, s.totalOrders);
    final body = '${_s(s.cancelledCount, 'order')} of ${s.totalOrders}. Check the reasons in the export.';
    list.add(share >= 10 ? _warn('$share% of orders were cancelled', body) : _info('$share% of orders were cancelled', body));
  }
  final busiest = [...hours]..sort((a, b) => b.orderCount.compareTo(a.orderCount));
  if (busiest.isNotEmpty && busiest.first.orderCount > 0) {
    final h = busiest.first.hour;
    list.add(_info('Busiest hour: ${h.toString().padLeft(2, '0')}:00 to ${((h + 1) % 24).toString().padLeft(2, '0')}:00',
        '${_s(busiest.first.orderCount, 'order')} placed in that hour. Plan kitchen staff around it.'));
  }
  return list;
}

List<ReportInsight> serviceInsights(ServicesReport report) {
  final list = <ReportInsight>[];
  if (report.totals.unbilledValue > 0) {
    list.add(_warn('${formatPrice(report.totals.unbilledValue)} completed but not billed', 'Bill these uses.'));
  }
  final total = report.byService.fold<num>(0, (t, r) => t + r.value);
  if (report.byService.isNotEmpty && total > 0) {
    final best = [...report.byService]..sort((a, b) => b.value.compareTo(a.value));
    list.add(_info('${best.first.serviceName} earns the most',
        '${percentOf(best.first.value, total)}% of service value, ${_s(best.first.uses, 'use')}.'));
  }
  return list;
}

List<ReportInsight> laundryInsights(LaundryReport report) {
  final list = <ReportInsight>[];
  final linen = report.linen.totals;
  if (linen.lost + linen.damaged > 0) {
    list.add(_warn('${_s(linen.lost + linen.damaged, 'linen piece')} lost or damaged',
        '${linen.lost} lost, ${linen.damaged} damaged in this period.'));
  }
  for (final w in report.linen.byWasher.where((w) => w.notBack > 0)) {
    list.add(_warn('${_s(w.notBack, 'piece')} not back from ${w.washedBy.isEmpty ? 'an unnamed washer' : w.washedBy}',
        'Follow up before the next batch.'));
  }
  if (report.guest.totals.open > 0) {
    list.add(_info('${_s(report.guest.totals.open, 'guest order')} still open',
        'Worth ${formatPrice(report.guest.totals.openValue)}.'));
  }
  if (report.guest.totals.handedOver > 0 && report.guest.totals.profit < 0) {
    list.add(_warn('Guest laundry is losing money', 'Washing costs exceed what guests were charged.'));
  }
  return list;
}

List<ReportInsight> profitInsights(ProfitLossReport r) {
  final list = <ReportInsight>[];
  if (r.sales <= 0 && r.expenses.totalExpenses <= 0) return list;
  if (r.netProfit < 0) {
    list.add(_warn('A loss of ${formatPrice(r.netProfit.abs())} in this period',
        'Sales ${formatPrice(r.sales)}, expenses ${formatPrice(r.expenses.totalExpenses)}.'));
  } else if (r.sales > 0) {
    list.add(_good('${percentOf(r.netProfit, r.sales)}% net margin',
        '${formatPrice(r.netProfit)} net profit on ${formatPrice(r.sales)} of sales.'));
  }
  if (r.expenses.byCategory.isNotEmpty && r.expenses.totalExpenses > 0) {
    final biggest = [...r.expenses.byCategory]..sort((a, b) => b.amount.compareTo(a.amount));
    list.add(_info('${biggest.first.categoryName} is the biggest cost',
        '${formatPrice(biggest.first.amount)}, ${percentOf(biggest.first.amount, r.expenses.totalExpenses)}% of expenses.'));
  }
  if (r.depreciation.skipped.isNotEmpty) {
    list.add(_warn('${_s(r.depreciation.skipped.length, 'asset')} left out of depreciation',
        'Profit is overstated until their cost, date and rate are filled in.'));
  }
  return list;
}
