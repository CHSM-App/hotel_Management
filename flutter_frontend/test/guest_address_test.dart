import 'package:checkin_karo/domain/models/draft.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a draft keeps the guest address where the web form reads it', () {
    final json = DraftForm(guestAddress: ' Beach Road ').toJson();
    expect((json['adults'] as List).first['address'], 'Beach Road');
    expect(DraftForm.fromJson(json).guestAddress, 'Beach Road');
  });

  test('a co-guest row never posts an address', () {
    expect(GuestDraft(name: 'A', address: 'Beach Road').toJson().containsKey('address'), isFalse);
  });
}
