import 'dart:convert';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:vector_graphics/vector_graphics.dart' as vg;

import '../../protocol/font_metrics.dart';
import '../../protocol/staruw/contract.dart';
import '../../protocol/watermark_package.dart';
import '../../rendering/model_lockup.dart';
import '../../rendering/region_replacements.dart';
import '../../rendering/staruw_renderer.dart';
import '../../rendering/watermark_motion.dart';
import '../../rendering/xiaomi_renderer.dart';
import '../storage/region_assets.dart';

/// Decodes one immutable package. The caller owns the result on success.
/// Any partially decoded images and pictures are reclaimed on error.
final class PackageDecoder {
  const PackageDecoder(this._fontFamilies, this._fontCapHeights);
  final Map<String, String> _fontFamilies;
  final Map<String, double> _fontCapHeights;

  Future<PackageResources> decode(Map<String, Uint8List> files) async {
    final packageConfig = jsonDecode(utf8.decode(files['config.json']!)) as Map;
    final registeredMedia = <String, String>{};
    if (packageConfig['format'] == staruwFormat) {
      final checked = WatermarkPackageCodec.fromFiles(files);
      staruwNeed(
        !checked.document.staruwPreserved,
        'E_CAPABILITY',
        '未支持的水印不加载渲染资源',
      );
      for (final row in (packageConfig['staruw']['resources'] as Map).values) {
        registeredMedia[row['path'] as String] = row['mediaType'] as String;
      }
    }
    final extensionDocument =
        (packageConfig['starmark'] ?? packageConfig['document']) as Map? ?? {};
    final regionBindings =
        (extensionDocument['resourceBindings'] as Map? ?? {})['regions']
            as Map? ??
        {};
    final regionPaths = regionBindings.values.toSet();
    final motionOnly = XiaomiRenderPlan.unusedMotionAtlases(packageConfig);
    final originalConfig = jsonEncode(
      Map.of(packageConfig)
        ..remove('starmark')
        ..remove('document'),
    );
    for (final entry in regionBindings.entries) {
      await RegionAssets.verify(entry.key.toString(), files[entry.value]!);
    }
    final resources = PackageResources()
      ..motionAssets = MotionAssets.parse(packageConfig, files);
    var pixels = 0;
    try {
      for (final entry in files.entries) {
        final mediaType = registeredMedia[entry.key];
        if (packageConfig['format'] == staruwFormat &&
            entry.key.startsWith('source/') &&
            mediaType == null) {
          continue;
        }
        final extension = switch (mediaType) {
          'image/svg+xml' => 'svg',
          'image/png' => 'png',
          'image/jpeg' => 'jpeg',
          'image/webp' => 'webp',
          'font/ttf' => 'ttf',
          'font/otf' => 'otf',
          _ => entry.key.split('.').last.toLowerCase(),
        };
        if (['ttf', 'otf'].contains(extension)) {
          final hash = sha256.convert(entry.value).toString();
          final alias = 'WatermarkFont_$hash';
          if (!_fontFamilies.containsKey('bytes:$hash')) {
            await (FontLoader(
              alias,
            )..addFont(Future.value(ByteData.sublistView(entry.value)))).load();
            _fontFamilies['bytes:$hash'] = alias;
          }
          resources.fonts[entry.key] = alias;
          final cap = fontCapHeight(entry.value);
          if (cap != null) _fontCapHeights[alias] = cap;
          resources.fontHashes[entry.key] = hash;
        } else if (['png', 'webp', 'jpg', 'jpeg'].contains(extension)) {
          if (motionOnly.contains(entry.key) &&
              !regionPaths.contains(entry.key)) {
            continue;
          }
          // Library previews are native UI thumbnails, not editor artwork.
          // Preserve packages that explicitly use the preview as a render input.
          if (entry.key == 'preview.webp' &&
              !originalConfig.contains(entry.key) &&
              !regionPaths.contains(entry.key)) {
            continue;
          }
          if (regionPaths.contains(entry.key) &&
              !originalConfig.contains(entry.key)) {
            continue;
          }
          final buffer = await ui.ImmutableBuffer.fromUint8List(entry.value);
          ui.ImageDescriptor? descriptor;
          ui.Codec? codec;
          try {
            descriptor = await ui.ImageDescriptor.encoded(buffer);
            pixels += descriptor.width * descriptor.height;
            if (descriptor.width > 8192 ||
                descriptor.height > 8192 ||
                pixels > 64000000) {
              throw const FormatException('水印图片像素预算超限');
            }
            codec = await descriptor.instantiateCodec();
            final decoded = (await codec.getNextFrame()).image;
            resources.images[entry.key] = decoded;
            if (RegExp(
              r'^(xiaomi|redmi|poco)(?:_|\.)',
              caseSensitive: false,
            ).hasMatch(entry.key.split('/').last)) {
              resources.imageContentBounds[entry.key] =
                  (await ModelLockupAssets.measureBitmapInk(decoded)).bounds;
            }
          } finally {
            codec?.dispose();
            descriptor?.dispose();
            buffer.dispose();
          }
        } else if (extension == 'svg' && originalConfig.contains(entry.key)) {
          resources.vectors[entry.key] = RegionArtwork.vector(
            await vg.vg.loadPicture(
              SvgStringLoader(
                ModelLockupAssets.inlineFills(utf8.decode(entry.value)),
              ),
              null,
            ),
          );
        } else if (entry.key == 'i18n.json') {
          final data = jsonDecode(utf8.decode(entry.value)) as Map;
          for (final row in data.entries) {
            final v = row.value;
            if (v is Map) {
              resources.localizations[row.key.toString()] =
                  (v['zh-rCN'] ?? v['zh-CN'] ?? v['default'] ?? '').toString();
            }
          }
        }
      }
      final config = packageConfig;
      final state = (config['starmark'] ?? config['document']) as Map? ?? {};
      final bindings = state['resourceBindings'] as Map? ?? {};
      final marks = config['format'] == staruwFormat
          ? {
              for (final row in (config['staruw']['resources'] as Map).values)
                if ((row['path'] as String).startsWith('assets/marks/') &&
                    ModelLockupAssets.resourceKeys.contains(
                      (row['path'] as String).substring(13),
                    ))
                  (row['path'] as String).substring(13): row['path'],
            }
          : bindings['modelMarks'] as Map? ?? {};
      if (marks.isNotEmpty) {
        final overrides = <String, Uint8List>{};
        for (final entry in marks.entries) {
          final key = entry.key.toString();
          final path = entry.value.toString();
          if (ModelLockupAssets.retiredKeys.contains(key)) continue;
          if (!ModelLockupAssets.resourceKeys.contains(key) ||
              !safeWatermarkPath(path) ||
              files[path] == null) {
            throw const FormatException('无效机型组合资源');
          }
          overrides[key] = files[path]!;
        }
        resources.marks = await ModelLockupAssets.load(
          overrides: overrides,
          loadMaterials: false,
        );
      }
      if (packageConfig['format'] == staruwFormat) {
        resources.scene = await StaruwRenderResources.load(
          packageConfig,
          files,
          resources.images,
          resources.fonts,
        );
      }
      return resources;
    } catch (_) {
      resources.dispose();
      rethrow;
    }
  }
}

class PackageResources {
  MotionAssets? motionAssets;
  StaruwRenderResources? scene;
  ModelLockupAssets? marks;
  final Map<String, ui.Image> images = {};
  final Map<String, RegionArtwork> vectors = {};
  final Map<String, Rect> imageContentBounds = {};
  final Map<String, ui.Offset> modelInkCenters = {};
  final Map<String, String> fonts = {}, fontHashes = {}, localizations = {};
  void dispose() {
    scene?.dispose();
    marks?.dispose();
    for (final image in images.values) {
      image.dispose();
    }
    images.clear();
    for (final vector in vectors.values) {
      vector.dispose();
    }
    vectors.clear();
  }
}
