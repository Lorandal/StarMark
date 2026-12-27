import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import '../../domain/editing/watermark_style.dart';
import '../../platform/native_gateway.dart';
import '../../protocol/template_archive_codec.dart';

typedef SharedPackage = ({
  Uint8List bytes,
  int expandedBytes,
  bool staruw,
  bool preserved,
});

SharedPackage sharedPackage(
  Uint8List bytes, {
  required bool staruw,
  required bool preserved,
}) {
  // Read the actual produced archive's sizes without inflating its resources.
  final directory = ZipDirectory()..read(InputMemoryStream(bytes));
  return (
    bytes: bytes,
    expandedBytes: directory.fileHeaders.fold<int>(
      0,
      (sum, file) => sum + file.uncompressedSize,
    ),
    staruw: staruw,
    preserved: preserved,
  );
}

/// Stages at most one package at a time and owns the temporary output until
/// the host finishes saving it or cancels the document picker.
final class WatermarkBundleWriter {
  const WatermarkBundleWriter(this.base, this.native);
  final Directory base;
  final NativeGateway native;

  Future<({bool saved, bool preserved})> write(
    List<StylePreset> styles,
    Future<SharedPackage> Function(StylePreset) prepare,
  ) async {
    final multiple = styles.length > 1;
    final file = File(
      '${base.path}/watermark-${multiple ? 'bundle-' : ''}${DateTime.now().microsecondsSinceEpoch}.zip',
    );
    try {
      var staruw = false, preserved = false;
      if (!multiple) {
        final shared = await prepare(styles.single);
        staruw = shared.staruw;
        preserved = shared.preserved;
        await file.writeAsBytes(shared.bytes, flush: true);
      } else {
        // ZIP children are already compressed. Write one child at a time without
        // holding every model/font/image package or recompressing them together.
        final output = OutputFileStream(file.path);
        final zip = ZipEncoder()..startEncode(output);
        final entries = <Map<String, dynamic>>[];
        final budget = WatermarkExportBudget();
        try {
          for (var index = 0; index < styles.length; index++) {
            final shared = await prepare(styles[index]);
            budget.add(
              compressedBytes: shared.bytes.length,
              expandedBytes: shared.expandedBytes,
            );
            final path =
                'watermark-${(index + 1).toString().padLeft(3, '0')}${shared.staruw ? '.staruw' : ''}.zip';
            entries.add({
              'path': path,
              'title': styles[index].title,
              'size': shared.bytes.length,
              'sha256': sha256.convert(shared.bytes).toString(),
            });
            zip.add(
              ArchiveFile(path, shared.bytes.length, shared.bytes)
                ..compression = CompressionType.none,
            );
            await Future<void>.delayed(Duration.zero);
          }
          final manifest = utf8.encode(
            jsonEncode({
              'format': 'com.realize.starmark.watermark-bundle',
              'bundleVersion': '1.0.0',
              'packages': entries,
            }),
          );
          zip.add(ArchiveFile('bundle.json', manifest.length, manifest));
          zip.endEncode();
        } finally {
          await output.close();
        }
      }
      final uri = await native.request(NativeOperation.saveZip, {
        'path': file.path,
        'suggestedName': staruw
            ? file.uri.pathSegments.last.replaceFirst('.zip', '.staruw.zip')
            : file.uri.pathSegments.last,
      });
      return (saved: uri != null, preserved: preserved);
    } finally {
      if (await file.exists()) await file.delete();
    }
  }
}
