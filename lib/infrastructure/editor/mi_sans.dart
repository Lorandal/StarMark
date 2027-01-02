import 'dart:io';

import 'package:flutter/services.dart';

import '../../protocol/font_metrics.dart';
import '../resources/resource_downloader.dart' show miSansSha256;
import '../storage/mi_sans_file.dart';

// Flutter registers fonts for the lifetime of the engine. A removed download
// must still switch new render plans to Android's current system face.
Future<void>? _registration;
int _revision = 0;
double? _capHeight;
bool _systemMiSans = false;

String get miSansFamily => _capHeight == null ? 'sans-serif' : 'MiSans';
// The Xiaomi variable face's flat capital height is 740 / 1000 em.
double? get miSansCapHeight => _systemMiSans ? .740 : _capHeight;

Map<String, String> get miSansPreviewFields => _capHeight == null
    ? const {'asset': '', 'kind': 'system', 'path': ''}
    : const {
        'asset': '',
        'kind': 'resource',
        'path': miSansRelativePath,
        'fingerprint': miSansSha256,
      };

/// Local only. The download policy, including system MiSans detection, is
/// handled before this call. Never read or redistribute a system font file.
Future<void> refreshMiSans(
  Directory appDir, {
  bool systemMiSans = false,
}) async {
  final revision = ++_revision;
  final bytes = systemMiSans ? null : await readMiSans(appDir);
  if (revision != _revision) return;
  _systemMiSans = systemMiSans;
  final cap = bytes == null ? null : fontCapHeight(bytes);
  if (bytes == null || cap == null) {
    _capHeight = null;
    return;
  }
  try {
    _registration ??= (FontLoader(
      'MiSans',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    await _registration;
    if (revision == _revision) _capHeight = cap;
  } on Exception {
    _registration = null;
    if (revision == _revision) _capHeight = null;
  }
}
