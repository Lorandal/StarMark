import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';

import '../../domain/editing/watermark_style.dart';
import '../../protocol/watermark_package.dart';
import 'factory_resource_cache.dart';

/// Factory IDs stay stable across the bundled library, downloaded updates,
/// drafts and exports. User imports have a separate repository and lifecycle.
class FactoryWatermarkCatalog {
  final AssetBundle _bundle;
  final Map<String, _FactoryStyle> _styles;
  final Map<String, Future<Uint8List>> _assetJobs = {};
  final FactoryResourceCache? _cache;

  /// A usable older built-in template may be available even when the newer
  /// download is damaged. Only verified matches count toward completion.
  final Set<String> readyIds;

  FactoryWatermarkCatalog._(
    this._bundle,
    this._styles,
    this._cache,
    Set<String> ready,
  ) : readyIds = Set.unmodifiable(ready);

  int get availableCount => _styles.length;
  int get downloadedCount => _styles.values.where((s) => s.downloaded).length;

  StylePreset? downloadedStyle(String id) => _styles[id]?.prepared;

  bool sameResources(String id, FactoryWatermarkCatalog other) {
    final before = _styles[id], after = other._styles[id];
    return before != null &&
        after != null &&
        mapEquals(before.hashes, after.hashes);
  }

  /// Pure index lookup for native UI images. Only verified blobs receive
  /// absolute paths. Other resources stay in the APK.
  String? resourceAsset(String id, String name) {
    if (!safeWatermarkPath(name)) return null;
    final style = _styles[id];
    final asset = style?.resources[name];
    if (asset == null || style == null) return null;
    return style.downloaded && asset.startsWith(FactoryResourceCache.prefix)
        ? _cache!.path(asset, style.hashes[name]!)
        : asset;
  }

  static bool isFactoryId(String id) => id.startsWith('factory-');
  static bool isRetiredId(String id) => id.startsWith('factory-disney-');

  static Future<FactoryWatermarkCatalog> load({
    AssetBundle? bundle,
    Directory? base,
  }) async {
    final source = bundle ?? rootBundle;
    // The desktop test harness can still supply the complete source catalog.
    final offline = base != null || (bundle == null && Platform.isAndroid);
    final embedded = _parseIndex(
      await source.loadString(
        offline
            ? 'assets/watermarks/offline/index.json'
            : 'assets/watermarks/index.json',
      ),
    );
    if (base == null) {
      return FactoryWatermarkCatalog._(
        source,
        embedded,
        null,
        embedded.keys.toSet(),
      );
    }
    final path = base.absolute.path;
    final installed = await _scan(path);
    final merged = <String, _FactoryStyle>{};
    final ready = <String>{};
    final dependencies = <String, String?>{};

    Future<bool> hasBundledDependencies(_FactoryStyle style) async {
      for (final entry in style.resources.entries) {
        final asset = entry.value;
        if (asset.startsWith(FactoryResourceCache.prefix)) continue;
        if (!dependencies.containsKey(asset)) {
          try {
            final data = await source.load(asset);
            dependencies[asset] = sha256
                .convert(Uint8List.sublistView(data))
                .toString();
          } catch (_) {
            dependencies[asset] = null;
          }
        }
        if (dependencies[asset] != style.hashes[entry.key]) return false;
      }
      return true;
    }

    // The complete index controls ordering, including slots occupied by the
    // offline subset. Incomplete or unavailable ZIPs never shadow those slots.
    for (final entry in installed.entries) {
      final style =
          entry.value.downloaded && await hasBundledDependencies(entry.value)
          ? entry.value
          : embedded[entry.key];
      if (style == null) continue;
      merged[entry.key] = style;
      if (mapEquals(style.hashes, entry.value.hashes)) ready.add(entry.key);
    }
    for (final entry in embedded.entries) {
      merged.putIfAbsent(entry.key, () => entry.value);
    }
    return FactoryWatermarkCatalog._(
      source,
      merged,
      FactoryResourceCache(path),
      ready,
    );
  }

  // Do not capture the AssetBundle or editor in the worker closure.
  static Future<Map<String, _FactoryStyle>> _scan(String base) =>
      Isolate.run(() => _scanLocal(base), debugName: 'StarWatermark');

  static Map<String, _FactoryStyle> _scanLocal(String base) {
    final cache = FactoryResourceCache(base);
    try {
      final text = cache.readIndex();
      if (text == null) return {};
      final catalog = _parseIndex(text);
      for (final style in catalog.values) {
        try {
          final config = cache.prepare(style.id, style.resources, style.hashes);
          if (config == null) continue;
          style.prepared = style.build(
            config,
            cache.path(
              style.resources['preview.webp']!,
              style.hashes['preview.webp']!,
            ),
          );
        } catch (_) {
          // A failed or interrupted replacement affects only this ID. Leave the
          // ZIP untouched for the download manager to verify and retry.
        }
      }
      return catalog;
    } catch (_) {
      // An unavailable catalog must never prevent offline editing.
      return {};
    }
  }

  static Map<String, _FactoryStyle> _parseIndex(String indexText) {
    if (indexText.length > watermarkJsonLimit) {
      throw const FormatException('内置水印索引过大');
    }
    final index = jsonDecode(indexText) as Map;
    if (index['schemaVersion'] != 1) {
      throw const FormatException('不支持的内置水印索引版本');
    }
    final categories = <String, String>{};
    for (final row in index['categories'] as List) {
      final category = Map<String, dynamic>.from(row as Map);
      categories[category['id'] as String] = category['title'] as String;
    }
    final styles = <String, _FactoryStyle>{};
    if ((index['styles'] as List).length > 512) {
      throw const FormatException('内置水印数量超限');
    }
    for (final row in index['styles'] as List) {
      final style = Map<String, dynamic>.from(row as Map);
      final id = style['id'] as String;
      if (!RegExp(r'^factory-[a-z0-9_]+-[0-9]+$').hasMatch(id) ||
          id.length > 100 ||
          styles.containsKey(id) ||
          !categories.containsKey(style['category'])) {
        throw const FormatException('无效的内置水印索引');
      }
      if (isRetiredId(id)) continue;
      styles[id] = _FactoryStyle(
        id,
        style['title'] as String,
        style['category'] as String,
        categories[style['category']]!,
        _resources(style),
        Map<String, String>.from(style['sha256'] as Map),
      );
    }
    return styles;
  }

  static Map<String, String> _resources(Map<String, dynamic> style) {
    final resources = style['resources'], hashes = style['sha256'];
    if (resources is! Map ||
        hashes is! Map ||
        resources.isEmpty ||
        resources.length > 512 ||
        !resources.containsKey('config.json') ||
        !resources.containsKey('preview.webp') ||
        style['preview'] != resources['preview.webp'] ||
        resources.length != hashes.length) {
      throw const FormatException('无效的内置水印资源索引');
    }
    final result = <String, String>{};
    final names = <String>{};
    for (final entry in resources.entries) {
      final name = entry.key, path = entry.value, hash = hashes[entry.key];
      if (name is! String ||
          !safeWatermarkPath(name) ||
          !names.add(name.toLowerCase()) ||
          path is! String ||
          !safeWatermarkPath(path) ||
          !(path.startsWith(FactoryResourceCache.prefix) ||
              path.startsWith('assets/fonts/') ||
              path.startsWith('assets/marks/')) ||
          hash is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
        throw const FormatException('无效的内置水印资源路径或指纹');
      }
      result[name] = path;
    }
    return result;
  }

  Future<Uint8List> _asset(String path) => _assetJobs.putIfAbsent(
    path,
    () async {
      try {
        final data = await _bundle.load(path);
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } catch (_) {
        _assetJobs.remove(path);
        rethrow;
      }
    },
  );

  Future<Map<String, Uint8List>> files(String id) async {
    final style = _styles[id];
    if (style == null) throw const FormatException('内置水印不存在');
    final result = <String, Uint8List>{};
    var total = 0;
    for (final entry in style.resources.entries) {
      final path = entry.value, digest = style.hashes[entry.key]!;
      final local =
          style.downloaded && path.startsWith(FactoryResourceCache.prefix);
      final bytes = local
          ? await _cache!.read(path, digest)
          : await _asset(path);
      total += bytes.length;
      if (bytes.length > watermarkFileLimit ||
          total > watermarkTotalLimit ||
          sha256.convert(bytes).toString() != digest) {
        throw const FormatException('内置水印资源校验失败');
      }
      // File reads already return a private buffer. Copy shared asset buffers
      // so export edits never mutate the bundle cache.
      result[entry.key] = local ? bytes : Uint8List.fromList(bytes);
    }
    WatermarkPackageCodec.validateFiles(result);
    return result;
  }

  Future<List<StylePreset>> loadStyles() async {
    final styles = <StylePreset>[];
    for (final style in _styles.values) {
      styles.add(
        style.prepared ??
            style.build(
              await _asset(style.resources['config.json']!),
              style.resources['preview.webp']!,
            ),
      );
    }
    return styles;
  }
}

final class _FactoryStyle {
  _FactoryStyle(
    this.id,
    this.title,
    this.category,
    this.categoryTitle,
    this.resources,
    this.hashes,
  );
  final String id, title, category, categoryTitle;
  final Map<String, String> resources, hashes;
  StylePreset? prepared;
  bool get downloaded => prepared != null;

  StylePreset build(Uint8List config, String preview) {
    if (config.length > watermarkJsonLimit ||
        sha256.convert(config).toString() != hashes['config.json']) {
      throw const FormatException('内置水印配置过大或校验失败');
    }
    final document = WatermarkPackageCodec.documentFromConfig(
      config,
      resourceNames: resources.keys,
    );
    return StylePreset(
      id,
      title,
      preview,
      document.copyWith(packageId: id),
      factory: true,
      category: category,
      categoryTitle: categoryTitle,
    );
  }
}
