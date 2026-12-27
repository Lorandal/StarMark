import 'dart:typed_data';
import 'contract.dart';

({int width, int height}) staruwImageSize(
  Uint8List bytes,
  String mime,
  String path,
) {
  final d = ByteData.sublistView(bytes);
  int w = 0, h = 0;
  bool prefix(List<int> p) =>
      bytes.length >= p.length &&
      List.generate(p.length, (i) => i).every((i) => bytes[i] == p[i]);
  if (mime == 'image/png' &&
      bytes.length >= 33 &&
      prefix([137, 80, 78, 71, 13, 10, 26, 10]) &&
      String.fromCharCodes(bytes.sublist(12, 16)) == 'IHDR') {
    w = d.getUint32(16);
    h = d.getUint32(20);
  } else if (mime == 'image/jpeg' && prefix([255, 216])) {
    var at = 2;
    while (at + 4 <= bytes.length) {
      if (bytes[at++] != 255) break;
      while (at < bytes.length && bytes[at] == 255) {
        at++;
      }
      if (at >= bytes.length) break;
      final marker = bytes[at++];
      if (marker == 0xda || marker == 0xd9) break;
      if (marker == 1 || marker >= 0xd0 && marker <= 0xd7) continue;
      if (at + 2 > bytes.length) break;
      final size = d.getUint16(at);
      if (size < 2 || at + size > bytes.length) break;
      if ([
            0xc0,
            0xc1,
            0xc2,
            0xc3,
            0xc5,
            0xc6,
            0xc7,
            0xc9,
            0xca,
            0xcb,
            0xcd,
            0xce,
            0xcf,
          ].contains(marker) &&
          size >= 8) {
        h = d.getUint16(at + 3);
        w = d.getUint16(at + 5);
        break;
      }
      at += size;
    }
  } else if (mime == 'image/webp' &&
      bytes.length >= 30 &&
      String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
      String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
    final kind = String.fromCharCodes(bytes.sublist(12, 16));
    if (kind == 'VP8X') {
      w = 1 + bytes[24] + (bytes[25] << 8) + (bytes[26] << 16);
      h = 1 + bytes[27] + (bytes[28] << 8) + (bytes[29] << 16);
    }
    if (kind == 'VP8 ' &&
        bytes[23] == 0x9d &&
        bytes[24] == 1 &&
        bytes[25] == 0x2a) {
      w = d.getUint16(26, Endian.little) & 0x3fff;
      h = d.getUint16(28, Endian.little) & 0x3fff;
    }
    if (kind == 'VP8L' && bytes[20] == 0x2f) {
      final bits = d.getUint32(21, Endian.little);
      w = (bits & 0x3fff) + 1;
      h = ((bits >> 14) & 0x3fff) + 1;
    }
  }
  staruwNeed(w > 0 && h > 0, 'E_RESOURCE', '图片头与声明格式不匹配', path);
  return (width: w, height: h);
}
