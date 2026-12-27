import 'package:crypto/crypto.dart';
import 'package:watermark_engine/watermark_engine.dart';

import '../../domain/editing/watermark_style.dart';
import '../../infrastructure/editor/editor_resources.dart';
import '../../protocol/staruw/contract.dart';
import '../../protocol/watermark_package.dart';

/// Resolves a target template against the current photo without mutating
/// history. A null result means that a newer edit superseded this request.
final class StyleSelection {
  const StyleSelection(this.assets);
  final EditorResources assets;

  Future<EditDocument?> select({
    required StylePreset style,
    required EditDocument base,
    required EditDocument? remembered,
    required bool Function() stale,
    required Future<void> Function() onFontImported,
  }) async {
    if (stale()) return null;
    if (style.document.isStaruw) {
      final checked = WatermarkPackageCodec.fromFiles(
        await assets.watermarkRepository.files(style.document.packageId),
      );
      staruwNeed(
        !checked.document.staruwPreserved,
        'E_CAPABILITY',
        '此水印只能保留原件',
      );
      staruwNeed(
        checked.document.staruwReport['payloadDigest'] ==
            style.document.staruwReport['payloadDigest'],
        'E_HASH',
        '模板资源发生变化，请重新导入',
      );

      if (stale()) return null;
      return (remembered ?? style.document).copyWith(staruwPhotoValues: {});
    }
    if (remembered != null) {
      return remembered.copyWith(
        modelOverride: base.modelOverride,
        parametersOverride: base.parametersOverride,
        xiaomiOptions: {
          ...remembered.xiaomiOptions,
          if (base.xiaomiOptions['exifOverrides'] is Map)
            'exifOverrides': base.xiaomiOptions['exifOverrides'],
        },
      );
    }
    var selected = base.font;
    final previousPath =
        (base.resourceBindings['fonts'] as Map? ?? {})[selected.id];
    if (!selected.automatic &&
        base.packageId.isNotEmpty &&
        previousPath is String) {
      if (assets.directory == null) throw const FormatException('导入字库存储不可用');
      final resources = await assets.loadPackage(base.packageId);
      if (stale()) return null;
      final bytes = await assets.packageFont(base.packageId, previousPath);
      if (stale()) return null;
      if (sha256.convert(bytes).toString() !=
          resources.fontHashes[previousPath]) {
        throw const FormatException('包内字体指纹不匹配');
      }

      final row = await assets.importFont(bytes, previousPath.split('/').last);
      if (stale()) return null;
      selected = FontRef(
        source: 'imported',
        id: row['id'] as String,
        fingerprint: row['fingerprint'] as String,
        weight: selected.weight,
        style: selected.style,
        axes: selected.axes,
      );
      final alias = resources.fonts[previousPath];
      if (alias != null) {
        assets.rememberFont(selected, alias);
      }

      await onFontImported();
      if (stale()) return null;
    }
    final bindings = Map<String, dynamic>.from(style.document.resourceBindings);
    if (!selected.automatic) {
      bindings['fonts'] =
          Map<String, dynamic>.from(bindings['fonts'] as Map? ?? {})
            ..remove(base.font.id)
            ..remove(selected.id);
    }

    return style.document.copyWith(
      enabled: true,
      font: selected,
      modelId: base.modelId,
      modelOverride: base.modelOverride,
      xiaomiOptions: {
        ...style.document.xiaomiOptions,
        if (base.xiaomiOptions['exifOverrides'] is Map)
          'exifOverrides': base.xiaomiOptions['exifOverrides'],
      },
      resourceBindings: bindings,
    );
  }
}
