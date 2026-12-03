import 'package:flutter_test/flutter_test.dart';
import 'package:checkin_karo/domain/models/booking.dart';
import 'package:checkin_karo/domain/models/invoice.dart';
import 'package:checkin_karo/screens/accounts/online_sales_page.dart';

void main() {
  test('online bookings checking in within the range, with their issued bills', () {
    Booking b(int id, String source, String checkIn) =>
        Booking.fromJson({'id': id, 'source': source, 'checkInDate': checkIn, 'totalPrice': 1000});
    Invoice bill(int bookingId, String status, num total) =>
        Invoice.fromJson({'id': 1, 'bookingId': bookingId, 'status': status, 'totalAmount': total});

    final rows = onlineSales(
      [b(1, 'OTA', '2026-12-05'), b(2, 'DIRECT', '2026-12-05'), b(3, 'OTA', '2026-11-30'), b(4, 'OTA', '2026-12-31')],
      [bill(1, 'ISSUED', 1180), bill(1, 'ISSUED', 200), bill(1, 'VOID', 999)],
      '2026-12-01',
      '2026-12-31',
    );

    expect(rows.map((r) => r.booking.id), [4, 1]);
    expect(rows.last.value, 1380);
    expect(rows.first.value, 1000);
    expect(rows.first.sales, 0);
  });
}
