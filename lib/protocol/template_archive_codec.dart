import 'dart:typed_data';
import 'package:watermark_engine/watermark_engine.dart';
import 'watermark_package.dart';

const watermarkBundleZipLimit = 1024 * 1024 * 1024;
const watermarkBundleOuterLimit = 1024 * 1024 * 1024;
const watermarkBundleTotalLimit = 2 * 1024 * 1024 * 1024;

class DecodedStyle {
  final String title;
  final EditDocument document;
  const DecodedStyle(this.title, this.document);
}

/// Legacy API retained for existing callers and older template.json packages.
class StyleArchiveCodec {
  static Uint8List encode(
    String title,
    EditDocument document,
    Map<String, List<int>> resources,
  ) => WatermarkPackageCodec.encode(
    WatermarkPackageCodec.customConfig(title, document),
    resources,
  );
  static DecodedStyle decode(List<int> bytes) {
    final package = WatermarkPackageCodec.decode(bytes);
    return DecodedStyle(package.title, package.document);
  }
}

/// Matches both input budgets of WatermarkBundleImporter. Child ZIP payloads
/// are already validated by the package builder (or original-package reader).
class WatermarkExportBudget {
  int _compressed = 0, _expanded = 0;
  void add({required int compressedBytes, required int expandedBytes}) {
    if (compressedBytes < 0 ||
        expandedBytes < 0 ||
        compressedBytes > watermarkZipLimit ||
        _compressed + compressedBytes > watermarkBundleZipLimit - 1024 * 1024) {
      throw const FormatException('水印集合超过 1 GiB，请分批导出');
    }
    if (_expanded + expandedBytes > watermarkBundleTotalLimit) {
      throw const FormatException('水印集合解压后超过 2 GiB，请分批导出');
    }
    _compressed += compressedBytes;
    _expanded += expandedBytes;
  }
}
