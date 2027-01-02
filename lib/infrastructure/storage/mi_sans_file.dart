import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../resources/resource_downloader.dart' show miSansBytes, miSansSha256;

const miSansRelativePath = 'resources/StarFont/MiSansVF.ttf';

/// The same verified file supplies Flutter and portable watermark packages.
/// Absent, incomplete and unreadable downloads all leave the editor usable.
Future<Uint8List?> readMiSans(Directory appDir) async {
  final path = '${appDir.path}/$miSansRelativePath';
  try {
    if (await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.file ||
        await File(path).length() != miSansBytes) {
      return null;
    }
    // Hashing the 20 MB face on the UI isolate interrupts photo previews.
    return await Isolate.run(() {
      final bytes = File(path).readAsBytesSync();
      return bytes.length == miSansBytes &&
              sha256.convert(bytes).toString() == miSansSha256
          ? bytes
          : null;
    });
  } on FileSystemException {
    return null;
  }
}
