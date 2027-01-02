import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../protocol/watermark_package.dart';

/// Immutable, content-addressed resources shared by the downloaded ZIPs.
/// Scans and extraction run in a worker isolate. No archive entry name is
/// ever used as a filesystem path, including for temporary files.
final class FactoryResourceCache {
  FactoryResourceCache(this.base);

  final String base;
  String get _root => '$base/resources/StarWatermark';
  String get _cache => '$_root/.blobs';
  static const prefix = 'assets/watermarks/blobs/';
  static final _filename = RegExp(
    r'^[0-9a-f]{64}\.(?:json|webp|png|jpg|jpeg|svg|ttf|otf|txt|md)$',
  );

  static FileSystemEntityType _type(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false);

  bool get _insideApp =>
      _type(base) == FileSystemEntityType.directory &&
      _type('$base/resources') == FileSystemEntityType.directory &&
      _type(_root) == FileSystemEntityType.directory;

  static File _checkedFile(String path, int limit) {
    final file = File(path);
    if (_type(path) != FileSystemEntityType.file || file.lengthSync() > limit) {
      throw const FormatException('水印资源缺失或无效');
    }
    return file;
  }

  String? readIndex() {
    if (!_insideApp ||
        _type('$_root/catalog.json') == FileSystemEntityType.notFound) {
      return null;
    }
    return _checkedFile(
      '$_root/catalog.json',
      watermarkJsonLimit,
    ).readAsStringSync();
  }

  static String _matchedName(String asset, String digest) {
    if (!asset.startsWith(prefix)) throw const FormatException('无效的水印资源目录');
    final name = asset.substring(prefix.length);
    if (!_filename.hasMatch(name) || !name.startsWith('$digest.')) {
      throw const FormatException('水印资源路径与指纹不符');
    }
    return name;
  }

  String path(String asset, String digest) =>
      '$_cache/${_matchedName(asset, digest)}';

  Future<Uint8List> read(String asset, String digest) async {
    if (!_insideApp || _type(_cache) != FileSystemEntityType.directory) {
      throw const FormatException('水印资源目录无效');
    }
    return _checkedFile(path(asset, digest), watermarkFileLimit).readAsBytes();
  }

  final _verified = <String>{};
  late final _random = Random.secure();

  // Avoid reopening and hashing the full photo library on every cold start.
  // The receipt is written only after ZIP and resource hashes have passed.
  // The config and all files used for rendering are still hashed on read.
  String? _stamp(File zip, Map<String, String> paths) {
    final stamp = StringBuffer(jsonEncode(paths));
    for (final path in [zip.path, ...paths.values]) {
      final type = _type(path);
      if (type == FileSystemEntityType.notFound) return null;
      if (type != FileSystemEntityType.file) {
        throw const FormatException('无效的水印缓存文件');
      }
      final stat = FileStat.statSync(path);
      stamp.writeln(
        '${stat.size}:${stat.modified.microsecondsSinceEpoch}:${stat.changed.microsecondsSinceEpoch}',
      );
    }
    return sha256.convert(utf8.encode(stamp.toString())).toString();
  }

  void _store(String path, Uint8List bytes) {
    final temp = File('$path.${_random.nextInt(1 << 32)}.part');
    temp.createSync(exclusive: true);
    try {
      temp.writeAsBytesSync(bytes);
      temp.renameSync(path);
    } finally {
      if (temp.existsSync()) temp.deleteSync();
    }
  }

  /// Return null until a complete, indexed package has been committed.
  Uint8List? prepare(
    String id,
    Map<String, String> resources,
    Map<String, String> hashes,
  ) {
    if (!_insideApp || !RegExp(r'^factory-[a-z0-9_]+-[0-9]+$').hasMatch(id)) {
      throw const FormatException('水印目录或标识无效');
    }
    final archive = '$_root/$id.zip';
    if (_type(archive) == FileSystemEntityType.notFound) return null;
    final zip = _checkedFile(archive, watermarkZipLimit);
    if (_type(_cache) == FileSystemEntityType.notFound) {
      Directory(_cache).createSync();
    }
    if (_type(_cache) != FileSystemEntityType.directory) {
      throw const FormatException('水印缓存目录无效');
    }
    final paths = <String, String>{
      for (final entry in resources.entries)
        if (entry.value.startsWith(prefix))
          entry.key: path(entry.value, hashes[entry.key]!),
    };
    if (!paths.containsKey('config.json') ||
        !paths.containsKey('preview.webp')) {
      throw const FormatException('水印缺少配置或预览图');
    }
    final receipt = '$_cache/$id.verified';
    final stamp = _stamp(zip, paths);
    final known =
        _type(receipt) == FileSystemEntityType.file &&
        File(receipt).lengthSync() == 64 &&
        stamp != null &&
        File(receipt).readAsStringSync(encoding: latin1) == stamp;
    if (!known) {
      final extracted = WatermarkPackageCodec.readArchiveFiles(
        zip.readAsBytesSync(),
      );
      if (paths.length != extracted.length ||
          extracted.entries.any(
            (e) =>
                !paths.containsKey(e.key) ||
                sha256.convert(e.value).toString() != hashes[e.key],
          )) {
        throw const FormatException('下载的水印包校验失败');
      }
      // Verify every file before publishing any of them. Concurrent scans
      // only ever replace a blob with a byte-for-byte identical copy.
      for (final entry in extracted.entries) {
        final target = paths[entry.key]!;
        if (_verified.contains(target)) continue;
        final type = _type(target);
        if (type != FileSystemEntityType.notFound &&
            type != FileSystemEntityType.file) {
          throw const FormatException('无效的水印缓存文件');
        }
        if (type == FileSystemEntityType.notFound ||
            File(target).lengthSync() != entry.value.length ||
            sha256.convert(File(target).readAsBytesSync()).toString() !=
                hashes[entry.key]) {
          _store(target, entry.value);
        }
        _verified.add(target);
      }
      final verified = _stamp(zip, paths);
      if (verified != null &&
          (_type(receipt) == FileSystemEntityType.notFound ||
              _type(receipt) == FileSystemEntityType.file)) {
        _store(receipt, utf8.encode(verified));
      }
    } else {
      _verified.addAll(paths.values);
    }
    return _checkedFile(
      paths['config.json']!,
      watermarkJsonLimit,
    ).readAsBytesSync();
  }
}
