import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// The largest photo that is stored as it is. A photo is kept as base64 (a
/// third longer) on its Firestore document, which holds at most 1 MiB with
/// everything else in it.
const int kMaxPhotoBytes = 500 * 1024;

/// [bytes] small enough to store. The image picker already scales photos
/// down, but it cannot compress a PNG (a screenshot, say) and only limits
/// the width, so what is still too large is saved again here as a JPEG.
/// Returned unchanged if it is small enough or not a readable image.
Future<Uint8List> shrinkPhoto(Uint8List bytes) async =>
    bytes.length <= kMaxPhotoBytes ? bytes : compute(_toSmallJpeg, bytes);

Uint8List _toSmallJpeg(Uint8List bytes) {
  img.Image? photo;
  try {
    photo = img.decodeImage(bytes);
  } catch (_) {
    // Not an image this package reads.
  }
  if (photo == null) return bytes;
  photo = img.bakeOrientation(photo);
  if (photo.hasAlpha) {
    // JPEG has no transparency: show it on white, not black.
    final white = img.Image(width: photo.width, height: photo.height)
      ..clear(img.ColorRgb8(255, 255, 255));
    photo = img.compositeImage(white, photo);
  }
  for (var side = 1280; ; side = side * 3 ~/ 4) {
    final longest = photo.width > photo.height ? photo.width : photo.height;
    final scaled = longest <= side
        ? photo
        : img.copyResize(photo,
            width: photo.width >= photo.height ? side : null,
            height: photo.width >= photo.height ? null : side,
            interpolation: img.Interpolation.average);
    final jpeg = img.encodeJpg(scaled, quality: 75);
    if (jpeg.length <= kMaxPhotoBytes || side < 400) return jpeg;
  }
}
