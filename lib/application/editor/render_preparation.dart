import 'dart:convert';
import 'dart:ui' as ui;

import 'package:watermark_engine/watermark_engine.dart';

import '../../domain/editing/photo_asset.dart';
import '../../domain/xiaomi/layout.dart';
import '../../domain/xiaomi/xiaomi_capabilities.dart';
import '../../infrastructure/catalog/factory_watermarks.dart';
import '../../infrastructure/editor/editor_resources.dart';
import '../../infrastructure/editor/mi_sans.dart';
import '../../infrastructure/editor/package_decoder.dart';
import '../../protocol/staruw/contract.dart' show staruwEqual;
import '../../protocol/staruw/staruw_native_adapter.dart';
import '../../rendering/model_lockup.dart';
import '../../rendering/xiaomi_renderer.dart';

typedef FontResolver =
    Future<String> Function(
      FontRef ref, {
      String packageId,
      Map<String, dynamic> bindings,
    });

/// Shared render inputs and metadata binding for preview, validation and export.
final class RenderPreparation {
  RenderPreparation(this.assets, {FontResolver? resolveFont})
    : resolveFont = resolveFont ?? assets.resolveFont;
  final FontResolver resolveFont;
  final EditorResources assets;

  final Map<String, Future<Map<String, String>>> _lunarDateJobs = {};
  final Map<String, Map<String, String>> _lunarDates = {};

  XiaomiRenderPlan makeNativePlan(
    EditDocument doc,
    PhotoAsset photo,
    ui.Image image,
    PackageResources resources,
    String family,
    ui.Image? blur, {
    bool backgroundToned = false,
  }) {
    doc = currentFactoryMarks(doc);
    doc = StaruwNativeAdapter.project(doc);
    photo = StaruwNativeAdapter.photo(doc, photo);
    if (!doc.isStaruw) {
      doc = XiaomiCapabilities.fromConfig(
        doc.xiaomiConfig!,
        doc.xiaomiOptions,
        [...resources.images.keys, ...resources.vectors.keys],
      ).normalizeDocument(doc);
    }
    if (doc.modelOverride.isEmpty && doc.modelId.isNotEmpty) {
      final selected = assets.modelCatalog
          .where((item) => item['id'] == doc.modelId)
          .firstOrNull;
      if (selected != null) {
        doc = doc.copyWith(modelOverride: selected['title']?.toString() ?? '');
      }
    }
    return XiaomiRenderPlan.build(
      config: doc.xiaomiConfig!,
      document: doc,
      photo: photo,
      image: image,
      resources: XiaomiRenderResources(
        motionAssets: resources.motionAssets,
        regionAssets: assets.regionArtwork,
        modelLockup: modelLockup(doc, photo, resources),
        imageContentBounds: resources.imageContentBounds,
        modelInkCenters: resources.modelInkCenters,
        images: resources.images,
        vectors: resources.vectors,
        fonts: {
          'mi-sans': fallbackFamily(doc),
          ...resources.fonts,
          for (final entry
              in (doc.resourceBindings['fonts'] as Map? ?? {}).entries)
            if (resources.fonts[entry.value] != null)
              entry.key.toString(): resources.fonts[entry.value]!,
        },
        defaultFamily: family,
        fontCapHeights: assets.fontCapHeights,
        background: blur,
        backgroundToned: backgroundToned,
        localizations: {
          ...resources.localizations,
          ..._lunarLocalizations(doc, photo),
        },
      ),
    );
  }

  Set<String> _lunarPatterns(EditDocument doc) {
    final patterns = <String>{};
    void visit(dynamic value) {
      if (value is Map) {
        final text = value['text'];
        if (text is String && text.startsWith('@time=@lunar(')) {
          patterns.add(text.substring(6));
        }
        visit(value['childViews']);
      } else if (value is List) {
        for (final child in value) {
          visit(child);
        }
      }
    }

    if (doc.xiaomiConfig != null) {
      visit(XiaomiLayout.selectedLayouts(doc.xiaomiConfig!, doc.xiaomiOptions));
    }
    return patterns;
  }

  String? _civilDate(PhotoAsset photo) => RegExp(
    r'^\d{4}[:\-]\d{2}[:\-]\d{2}',
  ).firstMatch(photo.metadata.dateTime)?.group(0)?.replaceAll(':', '-');

  Future<void> prepareLunarBindings(EditDocument doc, PhotoAsset photo) async {
    if (_lunarPatterns(doc).isEmpty) return;
    final date = _civilDate(photo);
    if (date == null) return;
    final job = _lunarDateJobs.putIfAbsent(date, () async {
      final parts = date.split('-').map(int.parse).toList();

      return assets.media.lunar(parts[0], parts[1], parts[2]);
    });
    try {
      _lunarDates[date] = await job;
    } catch (_) {
      if (identical(_lunarDateJobs[date], job)) _lunarDateJobs.remove(date);
      rethrow;
    }
  }

  Map<String, String> _lunarLocalizations(EditDocument doc, PhotoAsset photo) {
    final values = _lunarDates[_civilDate(photo)];
    if (values == null) return const {};
    return {
      for (final pattern in _lunarPatterns(doc))
        pattern: pattern
            .substring(7, pattern.length - 1)
            .replaceAllMapped(
              RegExp(r'\$\{([^}]+)\}'),
              (match) =>
                  values[match[1]] ??
                  (throw FormatException('不支持的农历字段：${match[1]}')),
            ),
    };
  }

  ModelLockup? modelLockup(
    EditDocument doc,
    PhotoAsset photo,
    PackageResources? package,
  ) {
    if (doc.isStaruw && package?.scene?.catalogs.isNotEmpty == true) {
      return package!.scene!.nativeModel(
        StaruwNativeAdapter.photo(doc, photo).metadata,
      );
    }
    final modelId = doc.modelId.isEmpty
        ? resolveModelSvgId(photo.metadata, assets.modelCatalog)
        : doc.modelId;
    if (doc.modelOverride.isEmpty &&
        (doc.resourceBindings['models'] as Map? ?? {}).containsKey(modelId)) {
      return null;
    }
    final selected = assets.modelCatalog
        .where((row) => row['id'] == doc.modelId)
        .firstOrNull;
    return (package?.marks ?? assets.markAssets)?.compose(
      photo.metadata,
      modelOverride: doc.modelOverride.isNotEmpty
          ? doc.modelOverride
          : selected?['title']?.toString() ?? '',
      includeBrand: doc.showBrand,
      redmiFamily:
          package?.fonts[(doc.resourceBindings['fonts']
              as Map?)?['redmi-sans']] ??
          'RedmiSans',
      xiaomiFamily: fallbackFamily(doc),
    );
  }

  String fallbackFamily(EditDocument doc) {
    final path = (doc.resourceBindings['fonts'] as Map? ?? {})['mi-sans'];
    return assets.packageFor(doc.packageId)?.fonts[path] ?? miSansFamily;
  }

  final _retiredFactoryDefinitions = Expando<bool>();
  final _downloadedDefinitions = Expando<({Object current, bool changed})>();
  EditDocument currentFactoryMarks(EditDocument old) {
    if (!FactoryWatermarkCatalog.isFactoryId(old.packageId) ||
        old.isStaruw ||
        old.xiaomiConfig == null) {
      return old;
    }
    final definition = old.xiaomiConfig!;
    final updated = assets.factoryCatalog
        ?.downloadedStyle(old.packageId)
        ?.document
        .xiaomiConfig;
    if (identical(definition, updated)) return old;
    // Download updates may rename resources. Only refresh the immutable OEM
    // layout for the same factory and OEM ID. Never replace a user's choices.
    final previousMeta = definition['metadata'],
        currentMeta = updated?['metadata'];
    if (updated != null &&
        previousMeta is Map &&
        currentMeta is Map &&
        currentMeta['id'] != null &&
        previousMeta['id'] == currentMeta['id']) {
      var cached = _downloadedDefinitions[definition];
      if (cached == null || !identical(cached.current, updated)) {
        cached = (current: updated, changed: !staruwEqual(definition, updated));
        _downloadedDefinitions[definition] = cached;
      }
      if (cached.changed) return old.copyWith(xiaomiConfig: updated);
    }
    final retired = _retiredFactoryDefinitions[definition] ??= (() {
      final source = jsonEncode(definition);
      // Earlier holiday drafts already use SVG marks, but embed the original
      // single EXIF run (152) or the overlapping metadata row (153).
      final layoutNode = switch (old.packageId) {
        'factory-2026_leica_christmas_new_year-152' => 'exif_row',
        'factory-2026_leica_christmas_new_year-153' => 'metadata_width',
        _ => null,
      };
      return RegExp(r'leica(?:_p3|_black|_white)?\.webp').hasMatch(source) ||
          (layoutNode != null && !source.contains('"id":"$layoutNode"')) ||
          (source.contains('img_model') &&
              !source.contains('starmark_model_ink'));
    })();
    if (!retired) return old;
    final current = assets.presets
        .where((style) => style.id == old.packageId)
        .firstOrNull;
    return current == null
        ? old
        : old.copyWith(xiaomiConfig: current.document.xiaomiConfig);
  }

  bool needsBlur(EditDocument d) =>
      d.enabled &&
      ((d.xiaomiConfig != null &&
              XiaomiLayout.backgroundNeedsBlur(
                d.xiaomiConfig!,
                d.xiaomiOptions,
              )) ||
          (d.mode == WatermarkMode.frame && _isImageBackground(d.background)));

  String? blurTone(EditDocument d) {
    if (d.xiaomiConfig != null) {
      return XiaomiLayout.backgroundBlurTone(d.xiaomiConfig!, d.xiaomiOptions);
    }
    return switch (d.background) {
      BackgroundStyle.darkBlur || BackgroundStyle.darkGlass => 'dark',
      BackgroundStyle.lightBlur || BackgroundStyle.lightGlass => 'light',
      _ => null,
    };
  }

  static bool _isImageBackground(BackgroundStyle value) =>
      ![BackgroundStyle.white, BackgroundStyle.black].contains(value);

  bool glassRequested(EditDocument d) => d.xiaomiConfig != null
      ? d.xiaomiOptions['glassBackground'] == true
      : [
          BackgroundStyle.darkGlass,
          BackgroundStyle.lightGlass,
        ].contains(d.background);

  Future<({ui.Image image, bool toned})?> background(
    EditDocument d,
    PhotoAsset photo,
    CanvasLayout layout,
    String sourcePath,
  ) async {
    final (path, toned) = await assets.media.requestBlur(
      {
        'path': sourcePath,
        'orientation': photo.orientation,
        'width': layout.width,
        'height': layout.height,
        'radius': d.blur,
      },
      blurTone(d),
      glass: glassRequested(d),
      custom: d.xiaomiConfig == null,
    );
    if (path == null) return null;
    return (image: await assets.media.decodeTemporary(path), toned: toned);
  }
}
