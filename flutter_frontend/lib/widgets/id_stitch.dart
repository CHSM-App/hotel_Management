import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// The server's ID upload limit.
const _maxBytes = 5 * 1024 * 1024;
const _maxWidth = 1600;
const _gap = 12;

/// Front + back of an ID card -> one tall JPEG, so the single ID-document slot
/// keeps both sides. One photo in comes back untouched. The file gets a real
/// `.jpg` name because uploads infer the mime type from the extension.
Future<XFile?> stitchIdSides(List<XFile> photos) async {
  final list = photos.take(2).toList();
  if (list.isEmpty) return null;
  if (list.length == 1) return list.first;
  final bytes = [for (final p in list) await p.readAsBytes()];
  final jpg = await compute(stitchBytes, bytes);
  if (jpg == null) return list.first; // undecodable — keep the front as is
  final dir = await getTemporaryDirectory();
  final file = File(
    '${dir.path}/id-${DateTime.now().microsecondsSinceEpoch}.jpg',
  );
  await file.writeAsBytes(jpg);
  return XFile(
    file.path,
    name: file.uri.pathSegments.last,
    mimeType: 'image/jpeg',
  );
}

/// Pure so it can run in an isolate and be unit-tested: stacks the images at a
/// common width (<= 1600px) and encodes a JPEG under the upload limit.
@visibleForTesting
Uint8List? stitchBytes(List<Uint8List> inputs) {
  final decoded = <img.Image>[];
  for (final b in inputs) {
    // bakeOrientation: phone photos carry rotation in EXIF.
    try {
      final d = img.decodeImage(b);
      if (d == null) return null;
      decoded.add(img.bakeOrientation(d));
    } catch (_) {
      return null; // corrupt data makes some decoders throw rather than return null
    }
  }
  final width = decoded
      .map((d) => d.width)
      .reduce((a, b) => a > b ? a : b)
      .clamp(1, _maxWidth);
  final resized = [
    for (final d in decoded)
      d.width == width
          ? d
          : img.copyResize(
              d,
              width: width,
              interpolation: img.Interpolation.average,
            ),
  ];
  final height =
      resized.fold<int>(0, (s, d) => s + d.height) +
      _gap * (resized.length - 1);
  final canvas = img.Image(width: width, height: height);
  img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
  var y = 0;
  for (final d in resized) {
    img.compositeImage(canvas, d, dstY: y);
    y += d.height + _gap;
  }
  var out = img.encodeJpg(canvas, quality: 88);
  for (var q = 70; out.length > _maxBytes && q >= 30; q -= 20) {
    out = img.encodeJpg(canvas, quality: q);
  }
  return out;
}
