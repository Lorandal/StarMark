import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:vector_graphics/vector_graphics.dart' as vg;
import 'package:watermark_engine/watermark_engine.dart';
import '../storage/imported_fonts.dart';
import '../storage/region_assets.dart';
import '../../rendering/region_replacements.dart';
import '../../domain/editing/photo_asset.dart';
import '../../domain/editing/watermark_style.dart';
import '../../protocol/watermark_package.dart';
import '../storage/watermark_repository.dart';
import '../catalog/factory_watermarks.dart';
import '../../rendering/model_lockup.dart';
import '../../protocol/font_metrics.dart';
import '../../rendering/staruw_renderer.dart';
import '../../protocol/staruw/contract.dart';
import '../templates/export.dart';
import '../../protocol/staruw/package_validation.dart';
import 'editor_media.dart';
import 'mi_sans.dart';
import 'package_decoder.dart';

/// Owner of decoded assets for a single edit session. Preview and export borrow
/// the same resources. A detached editor retains the model marks explicitly.
final class EditorResources {
  EditorResources(this.media);
  final EditorMedia media;
  Directory? get directory => media.directory;
  bool _disposed = false;
  StaruwRenderResources? activeScene, activeNativeScene;
  List<Map<String, dynamic>> modelCatalog = [];
  List<StylePreset> presets = [];
  WatermarkRepository get watermarkRepository =>
      WatermarkRepository(directory!, factoryCatalog: factoryCatalog);
  final Map<String, Future<vg.PictureInfo?>> _pictureJobs = {};
  final Map<String, vg.PictureInfo> _models = {};
  final Map<String, String> _fontFamilies = {};
  final Map<String, double> _fontCapHeights = {};
  final Map<String, Future<PackageResources>> _packageJobs = {};
  final Map<String, PackageResources> _packages = {};
  // A rendered frame may still borrow the old images while an updated pack
  // is being prepared. Keep those alive for the current editing session.
  final List<PackageResources> _superseded = [];
  int _catalogRequest = 0;
  final Map<String, PackageResources> _staruwVariants = {};
  FactoryWatermarkCatalog? factoryCatalog;
  ModelLockupAssets? markAssets;

  Map<String, double> get fontCapHeights => _fontCapHeights;
  PackageResources? packageFor(String id) => _packages[id];

  Future<List<StylePreset>> reloadFactoryCatalog() async {
    final request = ++_catalogRequest;
    final catalog = await FactoryWatermarkCatalog.load(base: directory);
    final styles = await catalog.loadStyles();
    if (_disposed || request != _catalogRequest) return presets;
    final previous = factoryCatalog;
    for (final id in _packageJobs.keys.toList()) {
      if (!FactoryWatermarkCatalog.isFactoryId(id) ||
          previous?.sameResources(id, catalog) == true) {
        continue;
      }
      _packageJobs.remove(id);
      final old = _packages.remove(id);
      if (old != null) _superseded.add(old);
    }
    factoryCatalog = catalog;
    presets = styles;
    return presets;
  }

  Future<FactoryWatermarkCatalog> _catalog() async {
    if (factoryCatalog == null) {
      final loaded = await FactoryWatermarkCatalog.load(base: directory);
      factoryCatalog ??= loaded;
    }
    return factoryCatalog!;
  }

  void inherit(EditorResources source) {
    factoryCatalog = source.factoryCatalog;
    presets = List.of(source.presets);
    modelCatalog = List.of(source.modelCatalog);
    markAssets = source.markAssets?.retain();
    _fontFamilies.addAll(source._fontFamilies);
    _fontCapHeights.addAll(source._fontCapHeights);
  }

  Future<void> loadMarks() async {
    final marks = await ModelLockupAssets.load();
    if (_disposed) {
      marks.dispose();
      return;
    }
    markAssets = marks;
  }

  Future<Uint8List> packageFont(String id, String path) async {
    if (!FactoryWatermarkCatalog.isFactoryId(id)) {
      return watermarkRepository.resource(id, path).readAsBytes();
    }
    final files = await (await _catalog()).files(id);
    return files[path] ?? (throw const FormatException('包内字库无法读取'));
  }

  void rememberFont(FontRef ref, String alias) {
    _fontFamilies['${ref.id}:${ref.fingerprint}'] = alias;
  }

  Future<String> importRegion(Uint8List bytes) =>
      RegionAssets(directory!).importBytes(bytes);

  Future<Map<String, dynamic>> importFont(Uint8List bytes, String title) =>
      ImportedFonts(directory!).importBytes(bytes, title);

  Future<String> loadImportedFont(Uint8List bytes) async {
    ImportedFonts.validate(bytes);
    final hash = sha256.convert(bytes).toString();
    final alias = 'ImportedFont_$hash';
    await (FontLoader(
      alias,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();

    return alias;
  }

  void rememberImportedFont(
    Map<String, dynamic> font,
    String alias,
    Uint8List bytes,
  ) {
    final cap = fontCapHeight(bytes);
    if (cap != null) _fontCapHeights[alias] = cap;

    rememberFont(FontRef.fromJson(font), alias);
  }

  Future<String> resolveFont(
    FontRef ref, {
    String packageId = '',
    Map<String, dynamic> bindings = const {},
  }) async {
    if (packageId.isNotEmpty && directory != null) {
      final resources = await loadPackage(packageId);
      final path = (bindings['fonts'] as Map? ?? {})[ref.id] as String?;
      if (path != null) {
        final alias = resources.fonts[path];
        if (alias == null) throw const FormatException('包内字库无法加载');
        if (ref.fingerprint.isNotEmpty &&
            resources.fontHashes[path] != ref.fingerprint) {
          throw const FormatException('包内字体指纹不匹配');
        }
        return alias;
      }
    }
    if (ref.source == 'bundled') {
      final spec = bundledFontSpec(ref.id);
      if (miSansCapHeight case final double cap) {
        _fontCapHeights[miSansFamily] = cap;
      } else {
        _fontCapHeights.remove(miSansFamily);
      }
      if (spec.id == 'mi-sans') return miSansFamily;
      if (!_fontCapHeights.containsKey(spec.family)) {
        final data = await rootBundle.load(spec.asset);
        final cap = fontCapHeight(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        if (cap != null) _fontCapHeights[spec.family] = cap;
      }
      return spec.family;
    }
    final key = '${ref.id}:${ref.fingerprint}';
    if (_fontFamilies.containsKey(key)) return _fontFamilies[key]!;
    if (ref.source == 'imported') {
      if (directory == null) throw const FormatException('导入字库存储不可用');
      final bytes = await ImportedFonts(directory!).bytes(ref);
      final alias = 'ImportedFont_${ref.fingerprint}';
      final cap = fontCapHeight(bytes);
      if (cap != null) _fontCapHeights[alias] = cap;
      await (FontLoader(
        alias,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      _fontFamilies[key] = alias;
      return alias;
    }

    await media.fonts();
    final result = await media.prepareFont(ref.id);
    if (ref.fingerprint.isNotEmpty &&
        result['fingerprint'] != ref.fingerprint) {
      throw const FormatException('系统字体已变化，请重新选择字体');
    }
    final alias = result['family'] as String;
    final bytes = await File(result['path'] as String).readAsBytes();
    final cap = fontCapHeight(bytes);
    if (cap != null) _fontCapHeights[alias] = cap;
    await (FontLoader(
      alias,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    _fontFamilies[key] = alias;
    return alias;
  }

  final Map<String, RegionArtwork> regionArtwork = {};
  Future<void> prepareRegions(EditDocument doc) async {
    for (final row in doc.regionReplacements.values.whereType<Map>()) {
      final id = row['asset'];
      if (id is! String || regionArtwork.containsKey(id)) continue;
      final path = (doc.resourceBindings['regions'] as Map? ?? {})[id];
      final bytes = path is String
          ? await watermarkRepository
                .resource(doc.packageId, path)
                .readAsBytes()
          : await RegionAssets(directory!).bytes(id);
      await RegionAssets.verify(id, bytes);
      final RegionArtwork art;
      if (id.endsWith('.svg')) {
        art = RegionArtwork.vector(
          await vg.vg.loadPicture(
            SvgStringLoader(ModelLockupAssets.inlineFills(utf8.decode(bytes))),
            null,
          ),
        );
      } else {
        final codec = await ui.instantiateImageCodec(bytes);
        try {
          art = RegionArtwork.image((await codec.getNextFrame()).image);
        } finally {
          codec.dispose();
        }
      }
      if (_disposed || regionArtwork.containsKey(id)) {
        art.dispose();
      } else {
        regionArtwork[id] = art;
      }
    }
  }

  Future<StaruwRenderResources> staruwResourcesFor(
    EditDocument doc,
    PackageResources base,
  ) async {
    final assets = doc.resourceBindings['staruwAssets'] as Map? ?? {};
    final fonts = doc.resourceBindings['staruwFonts'] as Map? ?? {};
    if (assets.isEmpty && fonts.isEmpty) return base.scene!;
    final key = staruwHash(
      utf8.encode(
        jsonEncode([
          doc.packageId,
          doc.staruwConfig!['staruw']['resources'],
          doc.staruwConfig!['staruw']['scene']?['fonts'] ??
              doc.staruwConfig!['staruw']['xiaomi']['fonts'],
          assets,
          fonts,
        ]),
      ),
    );
    if (_staruwVariants[key]?.scene case final StaruwRenderResources cached) {
      return cached;
    }
    final files = {
      ...await watermarkRepository.files(doc.packageId),
      ...await staruwAddedFiles(doc, directory!),
    };
    final checked = WatermarkPackageCodec.fromFiles(
      staruwSeal({
        ...files,
        'config.json': utf8.encode(jsonEncode(doc.staruwConfig)),
      }),
    );
    staruwNeed(
      !checked.document.staruwPreserved,
      'E_CAPABILITY',
      '新增资源需要未支持的能力',
    );
    final variant = PackageResources()..motionAssets = base.motionAssets;
    try {
      var pixels = base.images.values.fold<int>(
        0,
        (n, i) => n + i.width * i.height,
      );
      for (final row
          in (doc.staruwConfig!['staruw']['resources'] as Map).values) {
        final path = row['path'] as String;
        if (row['kind'] == 'font' && !base.fonts.containsKey(path)) {
          final hash = row['sha256'] as String,
              alias = 'WatermarkFont_${row['sha256']}';
          if (!_fontFamilies.containsKey('bytes:$hash')) {
            await (FontLoader(alias)
                  ..addFont(Future.value(ByteData.sublistView(files[path]!))))
                .load();
            _fontFamilies['bytes:$hash'] = alias;
          }
          variant.fonts[path] = alias;
        } else if (row['kind'] == 'image' &&
            row['mediaType'] != 'image/svg+xml' &&
            !base.images.containsKey(path)) {
          final buffer = await ui.ImmutableBuffer.fromUint8List(files[path]!);
          ui.ImageDescriptor? descriptor;
          ui.Codec? codec;
          try {
            descriptor = await ui.ImageDescriptor.encoded(buffer);
            pixels += descriptor.width * descriptor.height;
            staruwNeed(pixels <= 64000000, 'E_LIMIT', '水印图片像素预算超限');
            codec = await descriptor.instantiateCodec();
            variant.images[path] = (await codec.getNextFrame()).image;
          } finally {
            codec?.dispose();
            descriptor?.dispose();
            buffer.dispose();
          }
        }
      }
      variant.scene = await StaruwRenderResources.load(
        doc.staruwConfig!,
        files,
        {...base.images, ...variant.images},
        {...base.fonts, ...variant.fonts},
      );
      if (_disposed) throw StateError('编辑器已关闭');

      // A concurrent preparation may have won while we were decoding.
      final existing = _staruwVariants[key]?.scene;
      if (existing != null) {
        variant.dispose();
        return existing;
      }
      // Bound additional decoded resources while keeping the displayed plan alive.
      while (_staruwVariants.length >= 2) {
        final old = _staruwVariants.entries
            .where(
              (e) =>
                  !identical(e.value.scene, activeScene) &&
                  !identical(e.value.scene, activeNativeScene),
            )
            .firstOrNull;
        if (old == null) break;
        _staruwVariants.remove(old.key)?.dispose();
      }
      _staruwVariants[key] = variant;
      return variant.scene!;
    } catch (_) {
      variant.dispose();
      rethrow;
    }
  }

  Future<PackageResources> loadPackage(String id) async {
    if (_disposed) throw StateError('编辑器已关闭');
    final job = _packageJobs.putIfAbsent(id, () => _readPackage(id));
    try {
      return await job;
    } catch (_) {
      if (identical(_packageJobs[id], job)) _packageJobs.remove(id);
      rethrow;
    }
  }

  Future<PackageResources> _readPackage(String id) async {
    final catalog = FactoryWatermarkCatalog.isFactoryId(id)
        ? await _catalog()
        : null;
    final files = catalog != null
        ? await catalog.files(id)
        : await watermarkRepository.files(id);

    if (_disposed) throw StateError('编辑器已关闭');
    final decoded = await PackageDecoder(
      _fontFamilies,
      _fontCapHeights,
    ).decode(files);
    if (_disposed) {
      decoded.dispose();
      throw StateError('编辑器已关闭');
    }
    if (catalog != null &&
        !identical(catalog, factoryCatalog) &&
        !catalog.sameResources(id, factoryCatalog!)) {
      decoded.dispose();
      return loadPackage(id);
    }
    _packages[id] = decoded;
    return decoded;
  }

  Future<void> rollbackInstall(String id) async {
    _packages.remove(id)?.dispose();
    _packageJobs.remove(id);
    await watermarkRepository.directory(id).delete(recursive: true);
  }

  Future<vg.PictureInfo?> modelPicture(EditDocument d, PhotoAsset photo) async {
    final id = d.modelId.isEmpty
        ? resolveModelSvgId(photo.metadata, modelCatalog)
        : d.modelId;
    final mappedModel =
        (d.resourceBindings['models'] as Map? ?? {})[id] as String?;
    return mappedModel != null
        ? await _picture(
            'pkg:${d.packageId}:$id',
            watermarkRepository.resource(d.packageId, mappedModel).path,
            bundled: false,
          )
        : null;
  }

  Future<vg.PictureInfo?> brandPicture(EditDocument d, PhotoAsset photo) async {
    final brandId = resolveBrand(photo.metadata.make);
    return brandId == 'generic'
        ? null
        : (d.resourceBindings['brands'] as Map? ?? {})[brandId] != null
        ? await _picture(
            'pkg:${d.packageId}:brand-$brandId',
            watermarkRepository
                .resource(
                  d.packageId,
                  (d.resourceBindings['brands'] as Map)[brandId] as String,
                )
                .path,
            bundled: false,
          )
        : null;
  }

  Future<vg.PictureInfo?> _picture(
    String key,
    String path, {
    bool bundled = true,
  }) {
    return _pictureJobs.putIfAbsent(key, () async {
      final picture = await vg.vg.loadPicture(
        SvgStringLoader(
          bundled
              ? await rootBundle.loadString(path)
              : await File(path).readAsString(),
        ),
        null,
      );
      if (_disposed) {
        picture.picture.dispose();
        return null;
      }
      _models[key] = picture;
      return picture;
    });
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final variant in _staruwVariants.values) {
      variant.dispose();
    }
    _staruwVariants.clear();
    for (final p in _models.values) {
      p.picture.dispose();
    }
    for (final package in _packages.values) {
      package.dispose();
    }
    for (final package in _superseded) {
      package.dispose();
    }
    _superseded.clear();
    markAssets?.dispose();
    for (final art in regionArtwork.values) {
      art.dispose();
    }

    _packages.clear();
    _packageJobs.clear();
    _models.clear();
    _pictureJobs.clear();
    regionArtwork.clear();
    markAssets = null;
    activeScene = activeNativeScene = null;
  }
}
