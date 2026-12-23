// Checks whether a captured photo is good enough to inspect. A photo that is
// too dark or too blurred / blank gives the AI nothing useful to work with, so
// the AI Safety Inspector asks the user to retake it instead of analysing it.

import 'dart:typed_data';
import 'dart:ui' as ui;

/// Returns a short reason the photo is unfit for inspection (too dark, or too
/// blurred / blank), or null if it is good enough to analyse. A small version
/// of the image is decoded and two simple measures are computed: average
/// brightness, and average edge detail (a proxy for focus / content).
Future<String?> poorImageReason(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 128);
    final frame = await codec.getNextFrame();
    final img = frame.image;
    final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    final w = img.width, h = img.height;
    img.dispose();
    if (data == null || w < 2 || h < 2) return null;
    final px = data.buffer.asUint8List();

    double gray(int x, int y) {
      final i = (y * w + x) * 4;
      return 0.299 * px[i] + 0.587 * px[i + 1] + 0.114 * px[i + 2];
    }

    double sum = 0, grad = 0;
    var gcount = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final g = gray(x, y);
        sum += g;
        if (x > 0) {
          grad += (g - gray(x - 1, y)).abs();
          gcount++;
        }
        if (y > 0) {
          grad += (g - gray(x, y - 1)).abs();
          gcount++;
        }
      }
    }
    final brightness = sum / (w * h); // 0 (black) .. 255 (white)
    final sharpness = gcount == 0 ? 0.0 : grad / gcount; // higher = more detail

    if (brightness < 22) {
      return 'The photo is too dark to analyse. Please retake it in better '
          'lighting.';
    }
    if (sharpness < 3.0) {
      return 'The photo is too blurred or has too little detail to analyse. '
          'Please hold the camera steady and retake it.';
    }
    return null;
  } catch (_) {
    // If the image can't be assessed, don't block the user; let analysis run.
    return null;
  }
}
