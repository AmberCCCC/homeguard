// A photo too large for its Firestore document made the AI Safety Inspector
// fail after the analysis: "imageBase64 is longer than 1048487 bytes".
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/services/photo_shrink.dart';
import 'package:image/image.dart' as img;

/// Noise, the hardest picture to compress.
img.Image _noise(int w, int h) {
  final r = Random(1), i = img.Image(width: w, height: h);
  for (final p in i) {
    p.setRgb(r.nextInt(256), r.nextInt(256), r.nextInt(256));
  }
  return i;
}

void main() {
  for (final (w, h) in [(1024, 768), (1024, 2200)]) {
    test('a $w x $h PNG becomes a JPEG that fits in a Firestore document', () async {
      final png = img.encodePng(_noise(w, h));
      expect(base64Encode(png).length, greaterThan(1048487));
      final small = await shrinkPhoto(png);
      expect(base64Encode(small).length, lessThan(1048487 * 0.7));
      final out = img.decodeJpg(small)!;
      expect(out.width / out.height, closeTo(w / h, 0.02));
    });
  }

  test('a photo that is small enough, or not an image, is left alone', () async {
    final jpeg = img.encodeJpg(_noise(200, 150));
    expect(await shrinkPhoto(jpeg), same(jpeg));
    final other = Uint8List(kMaxPhotoBytes + 1);
    expect(await shrinkPhoto(other), other);
  });
}
