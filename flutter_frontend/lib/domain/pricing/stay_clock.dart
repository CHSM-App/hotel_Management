/// Night counting for the offline desk. There is no late-checkout fee any more,
/// so nothing here prices a deadline — only how many nights a stay was booked
/// for, the same arithmetic as the server's `lateCheckout.nightsBetween`.
int nightsBetween(String checkIn, String checkOut) {
  DateTime p(String s) => DateTime.utc(int.parse(s.substring(0, 4)), int.parse(s.substring(5, 7)), int.parse(s.substring(8, 10)));
  final days = ((p(checkOut).millisecondsSinceEpoch - p(checkIn).millisecondsSinceEpoch) / 86400000).round();
  return days < 1 ? 1 : days;
}
