import 'dart:typed_data';

import 'package:watermark_engine/watermark_engine.dart';

import '../../domain/editing/watermark_style.dart';
import '../../infrastructure/storage/watermark_repository.dart';
import '../../infrastructure/templates/watermark_bundle_import.dart';
import '../../infrastructure/templates/watermark_package_builder.dart';
import '../../platform/native_gateway.dart';
import '../../infrastructure/templates/watermark_bundle_writer.dart';
import '../../protocol/watermark_package.dart';

export '../../protocol/template_archive_codec.dart'
    show DecodedStyle, StyleArchiveCodec, WatermarkExportBudget;

/// Imports and exports validated packages without owning an editor or canvas.
class TemplateTransfer {
  const TemplateTransfer({
    required this.native,
    required this.repository,
    required this.catalog,
    required this.remembered,
    required this.preview,
    required this.inform,
    required this.persist,
  });
  final NativeGateway native;
  final WatermarkRepository? Function() repository;
  final List<Map<String, dynamic>> Function() catalog;
  final Future<EditDocument?> Function(String id, EditDocument original)
  remembered;
  final Future<Uint8List> Function(EditDocument document) preview;
  final void Function(String message) inform;
  final Future<void> Function() persist;

  WatermarkRepository _requireStorage() =>
      repository() ?? (throw StateError('存储不可用'));

  Future<SharedPackage> _sharedPackage(
    WatermarkRepository repo,
    StylePreset style,
  ) async {
    // Export the saved design on the package definition, never the active photo.
    final document =
        await remembered(
          style.document.packageId.isEmpty
              ? style.id
              : style.document.packageId,
          style.document,
        ) ??
        style.document;
    final savedStyle = StylePreset(
      style.id,
      style.title,
      style.image,
      document,
      factory: style.factory,
      category: style.category,
      categoryTitle: style.categoryTitle,
    );
    final package =
        await WatermarkPackageBuilder(repo, catalog(), native: native).build(
          savedStyle,
          forSharing: true,
          renderedPreview: document.staruwPreserved
              ? null
              : await preview(document),
        );
    final bytes = document.staruwPreserved
        ? await repo.originalStaruwArchive(document.packageId)
        : WatermarkPackageCodec.encode(package.config, package.files);
    return sharedPackage(
      bytes,
      staruw: package.document.isStaruw,
      preserved: document.staruwPreserved,
    );
  }

  Future<void> exportStyle(StylePreset style) => exportStyles([style]);

  Future<void> exportStyles(List<StylePreset> styles) async {
    final repo = _requireStorage();
    if (styles.isEmpty ||
        styles.length > 100 ||
        styles.map((style) => style.id).toSet().length != styles.length) {
      throw const FormatException('一次可导出 1–100 款水印');
    }
    final result = await WatermarkBundleWriter(
      repo.base,
      native,
    ).write(styles, (style) => _sharedPackage(repo, style));
    if (result.saved) {
      inform(
        styles.length > 1
            ? '已导出 ${styles.length} 款水印'
            : result.preserved
            ? '原始水印包已保存'
            : '完整水印 ZIP 已保存，包含配置与全部字体/图片资源',
      );
    }
  }

  Future<WatermarkImportResult?> importFromPicker({
    void Function(WatermarkImportProgress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    _requireStorage();
    final path = await native.request(NativeOperation.pickZip);
    if (path == null) return null;
    return importPickedFile(
      path,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }

  Future<WatermarkImportResult> importPickedFile(
    String path, {
    void Function(WatermarkImportProgress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    try {
      final result = await WatermarkBundleImporter(
        _requireStorage(),
        native: native,
      ).importPath(path, onProgress: onProgress, isCancelled: isCancelled);
      await persist();
      inform(
        '${result.cancelled ? '已停止，' : ''}已导入 ${result.installed} 款，跳过 ${result.skipped} 款，冲突 ${result.conflicts} 款，失败 ${result.failed} 款',
      );
      return result;
    } finally {
      // Native owns an explicit set of picker copies. Dart never guesses
      // ownership from a path/name and never deletes a caller's original.
      await native.request(NativeOperation.releasePickedZip, {'path': path});
    }
  }
}
