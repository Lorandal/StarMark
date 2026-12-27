import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../../domain/editing/builtin_emblems.dart';

export '../../domain/editing/builtin_emblems.dart';

Future<Uint8List> builtinEmblemBytes(String id) async {
  final item = builtinEmblems.where((row) => row['id'] == id).firstOrNull;
  if (item == null) throw const FormatException('未知内置图标');
  final data = await rootBundle.load('assets/marks/leica/$id.svg');
  final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  if ('${sha256.convert(bytes)}.svg' != item['asset']) {
    throw const FormatException('内置图标校验失败');
  }
  return bytes;
}
