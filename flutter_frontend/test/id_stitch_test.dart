import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:checkin_karo/widgets/id_stitch.dart';

void main() {
  test('front and back become one JPEG stacked at a common width', () {
    final front = img.encodeJpg(img.Image(width: 800, height: 500));
    final back = img.encodeJpg(img.Image(width: 2000, height: 1200));
    final out = stitchBytes([front, back])!;
    final result = img.decodeJpg(out)!;
    expect(result.width, 1600); // widest, capped at 1600
    // front scaled 800 -> 1600 (height 1000), back 2000 -> 1600 (960), + gap
    expect(result.height, 1000 + 960 + 12);
    expect(out.length, lessThan(5 * 1024 * 1024));
  });

  test('an undecodable image gives null so the caller keeps the front', () {
    expect(
      stitchBytes([
        img.encodeJpg(img.Image(width: 10, height: 10)),
        Uint8List.fromList([1, 2, 3, 4]),
      ]),
      isNull,
    );
  });
}
