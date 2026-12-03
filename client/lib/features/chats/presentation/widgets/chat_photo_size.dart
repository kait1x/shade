import 'dart:typed_data';

/// Reads the dimensions from common chat-image headers without decoding pixels.
double? chatPhotoRatio(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  double? ratio(int width, int height) =>
      width > 0 && height > 0 ? width / height : null;
  bool matches(int offset, String tag) =>
      offset + tag.length <= bytes.length &&
      bytes
          .skip(offset)
          .take(tag.length)
          .indexed
          .every((entry) => entry.$2 == tag.codeUnitAt(entry.$1));
  if (bytes.length >= 24 &&
      bytes[0] == 137 &&
      matches(1, 'PNG') &&
      matches(12, 'IHDR')) {
    return ratio(data.getUint32(16), data.getUint32(20));
  }
  if (bytes.length >= 10 && matches(0, 'GIF8')) {
    return ratio(
        data.getUint16(6, Endian.little), data.getUint16(8, Endian.little));
  }
  if (bytes.length >= 30 && matches(0, 'RIFF') && matches(8, 'WEBP')) {
    int u24(int offset) =>
        data.getUint16(offset, Endian.little) + (bytes[offset + 2] << 16);
    if (matches(12, 'VP8X')) return ratio(1 + u24(24), 1 + u24(27));
    if (matches(12, 'VP8L') && bytes[20] == 0x2f) {
      final packed = data.getUint32(21, Endian.little);
      return ratio(1 + (packed & 0x3fff), 1 + ((packed >> 14) & 0x3fff));
    }
    if (matches(12, 'VP8 ') &&
        bytes[23] == 0x9d &&
        bytes[24] == 1 &&
        bytes[25] == 0x2a) {
      return ratio(data.getUint16(26, Endian.little) & 0x3fff,
          data.getUint16(28, Endian.little) & 0x3fff);
    }
  }
  if (bytes.length < 4 || data.getUint16(0) != 0xffd8) return null;
  var offset = 2;
  while (offset + 3 < bytes.length && bytes[offset] == 0xff) {
    final marker = bytes[offset + 1];
    if (marker == 0xff) {
      offset++;
      continue;
    }
    if (marker == 0xda || marker == 0xd9) break;
    final length = data.getUint16(offset + 2);
    if (length < 2) break;
    final isFrame = marker >= 0xc0 &&
        marker <= 0xcf &&
        marker != 0xc4 &&
        marker != 0xc8 &&
        marker != 0xcc;
    if (isFrame && length >= 7 && offset + 8 < bytes.length) {
      return ratio(data.getUint16(offset + 7), data.getUint16(offset + 5));
    }
    offset += 2 + length;
  }
  return null;
}
