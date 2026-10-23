// Reads an image's pixel size and media type straight from its file
// header (JPEG, PNG, WebP, GIF), without decoding the whole image. Used
// to send the right media_type to the Claude Vision API and to turn the
// pixel coordinates it returns into fractions of the photo.

import 'dart:typed_data';

class ImageHeader {
  final int width;
  final int height;
  final String mediaType;
  const ImageHeader(this.width, this.height, this.mediaType);
}

ImageHeader? readImageHeader(Uint8List b) {
  if (b.length < 24) return null;
  int be16(int i) => (b[i] << 8) | b[i + 1];
  int le16(int i) => b[i] | (b[i + 1] << 8);
  int be32(int i) => (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];

  // PNG: 89 50 4E 47 ... IHDR width/height at 16/20.
  if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
    return ImageHeader(be32(16), be32(20), 'image/png');
  }
  // GIF
  if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
    return ImageHeader(le16(6), le16(8), 'image/gif');
  }
  // WebP: RIFF....WEBP
  if (b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 &&
      b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50 && b.length >= 30) {
    final chunk = String.fromCharCodes(b.sublist(12, 16));
    if (chunk == 'VP8 ') {
      return ImageHeader(le16(26) & 0x3FFF, le16(28) & 0x3FFF, 'image/webp');
    }
    if (chunk == 'VP8L') {
      final v = b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24);
      return ImageHeader((v & 0x3FFF) + 1, ((v >> 14) & 0x3FFF) + 1, 'image/webp');
    }
    if (chunk == 'VP8X') {
      final w = (b[24] | (b[25] << 8) | (b[26] << 16)) + 1;
      final h = (b[27] | (b[28] << 8) | (b[29] << 16)) + 1;
      return ImageHeader(w, h, 'image/webp');
    }
    return null;
  }
  // JPEG: walk the segments to the first SOFn marker.
  if (b[0] == 0xFF && b[1] == 0xD8) {
    var i = 2;
    while (i + 9 < b.length) {
      if (b[i] != 0xFF) {
        i++;
        continue;
      }
      final marker = b[i + 1];
      if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        i += 2;
        continue;
      }
      final len = be16(i + 2);
      final isSof = marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC;
      if (isSof) return ImageHeader(be16(i + 7), be16(i + 5), 'image/jpeg');
      i += 2 + len;
    }
    return null;
  }
  return null;
}
