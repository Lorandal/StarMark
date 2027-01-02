import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;

/// Only the immutable, packaged index is trusted when skipping bundled ZIPs.
Future<Map<String, String>> loadBundledWatermarkHashes() async {
  final text = await rootBundle.loadString(
    'assets/watermarks/offline/index.json',
  );
  final index = jsonDecode(text) as Map;
  final result = <String, String>{};
  for (final style in index['styles'] as List) {
    final files = Map<String, String>.from(style['sha256'] as Map);
    if (files.isEmpty) continue;
    final names = files.keys.toList()..sort();
    final contents = names.map((key) => '$key:${files[key]}\n').join();
    result[style['id'] as String] = sha256
        .convert(utf8.encode(contents))
        .toString();
  }
  return result;
}

final class ResourceDownloadCancelled implements Exception {
  const ResourceDownloadCancelled();

  @override
  String toString() => '下载已取消';
}

final class ResourceDownloadException implements Exception {
  const ResourceDownloadException(this.message);
  final String message;

  @override
  String toString() => message;
}

typedef ResourceDownloadProgress =
    void Function(int completed, int total, int bytes, int totalBytes);

/// One batch at a time, with at most four files in flight. Retrying revalidates
/// files committed before an interruption. The catalog is always last.
final class ResourceDownloader {
  ResourceDownloader({
    required this.root,
    required List<Uri> sources,
    Map<String, String> bundledWatermarks = const {},
  }) : sources = List.unmodifiable(sources.toSet()),
       bundledWatermarks = Map.unmodifiable(bundledWatermarks) {
    if (this.sources.isEmpty || !this.sources.every(_https)) {
      throw ArgumentError('需要 HTTPS 资源地址');
    }
  }

  final Directory root;
  final List<Uri> sources;
  final Map<String, String> bundledWatermarks;
  _Transfer? _active;

  void cancel() => _active?.cancel();

  Future<void> download(
    String directory, {
    ResourceDownloadProgress? onProgress,
  }) async {
    if (directory != 'StarWatermark' && directory != 'StarFont') {
      throw ArgumentError.value(directory, 'directory');
    }
    if (_active != null) throw StateError('已有资源正在下载');
    final transfer = _active = _Transfer(directory, sources, bundledWatermarks);
    try {
      await transfer.run(root, onProgress);
    } on FileSystemException {
      throw const ResourceDownloadException('无法保存资源，请检查可用存储空间');
    } finally {
      transfer.cancel();
      _active = null;
    }
  }
}

bool _https(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    !uri.hasFragment;

const _indexLimit = 2 * 1024 * 1024;
const _itemLimit = 128 * 1024 * 1024;
const _totalLimit = 2 * 1024 * 1024 * 1024;
const _invalidIndex = FormatException('资源清单无效');
const _badFile = FormatException('资源校验失败');
final _digest = RegExp(r'^[0-9a-fA-F]{64}$');
final _unsafeName = RegExp(
  r'[\x00-\x1f\x7f/\\:*?"<>|\u202a-\u202e\u2066-\u2069]',
);
final _deviceName = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
  caseSensitive: false,
);

typedef _Asset = ({String name, int bytes, String hash});
typedef _Manifest = ({List<_Asset> files, _Asset? bundle});
const _bundleName = 'StarWatermark.zip';

// The mirrors only host metadata for MiSans. Pin the official ZIP member and
// its raw DEFLATE span locally so a manifest cannot choose a new URL or font.
const _fontUrl = 'https://hyperos.mi.com/font-download/MiSans.zip';
const _archiveBytes = 227880072;
const _offset = 213458546;
const _compressedBytes = 14410630;
const _end = _offset + _compressedBytes - 1;
const _compressedHash =
    '4edeacb9ec0015aa67e4d48376b7615f642655ce8e01e5cdff1fec60ddd1ca91';
const miSansBytes = 20093424;
const miSansSha256 =
    '0ddef90648998900175cfdca9a6f087a2544c182f130b0ad4f7e94a03a115e79';

bool _validFont(Map row, _Asset asset) =>
    asset.name == 'MiSansVF.ttf' &&
    asset.bytes == miSansBytes &&
    asset.hash == miSansSha256 &&
    row['url'] == _fontUrl &&
    row['entry'] == 'MiSans/可变字体/MiSansVF.ttf' &&
    row['archiveBytes'] == _archiveBytes &&
    row['archiveSha256'] ==
        'b6aa1fc827035922612df8edf36e5609bca1c5441e25cd57572204569b7b81d9' &&
    row['compression'] == 'deflate-raw' &&
    row['offset'] == _offset &&
    row['compressedBytes'] == _compressedBytes &&
    row['compressedSha256'] == _compressedHash;

_Manifest _parseIndex(
  Uint8List data,
  String directory,
  Map<String, String> bundledWatermarks,
) {
  final json = jsonDecode(utf8.decode(data));
  if (json is! Map || json['schema'] != 1 || json['schema'] is! int) {
    throw _invalidIndex;
  }
  final rows = json['files'];
  if (rows is! List || rows.isEmpty || rows.length > 4096) throw _invalidIndex;
  final names = <String>{'index.json'};
  final assets = <_Asset>[];
  var total = 0;
  var eligible = directory == 'StarWatermark';
  _Asset? catalog;
  for (final row in rows) {
    if (row is! Map) throw _invalidIndex;
    final name = row['name'], size = row['bytes'], hash = row['sha256'];
    if (name is! String ||
        name.isEmpty ||
        name.trim() != name ||
        name.startsWith('.') ||
        name.endsWith('.') ||
        utf8.encode(name).length > 255 ||
        _unsafeName.hasMatch(name) ||
        _deviceName.hasMatch(name) ||
        !names.add(name.toLowerCase()) ||
        size is! int ||
        size <= 0 ||
        size > _itemLimit ||
        hash is! String ||
        !_digest.hasMatch(hash)) {
      throw _invalidIndex;
    }
    total += size;
    if (total > _totalLimit) throw _invalidIndex;
    final asset = (name: name, bytes: size, hash: hash.toLowerCase());
    if (directory == 'StarFont') {
      if (rows.length != 1 || !_validFont(row, asset)) throw _invalidIndex;
    } else if (row.containsKey('url')) {
      throw _invalidIndex;
    }
    if (name == 'catalog.json') {
      catalog = asset;
    } else if (row['bundled'] == true &&
        row['id'] is String &&
        name == '${row['id']}.zip' &&
        row['sourceSha256'] is String &&
        _digest.hasMatch(row['sourceSha256']) &&
        row['sourceSha256'] == bundledWatermarks[row['id']]) {
      continue;
    } else {
      if (row['bundled'] == true || !name.toLowerCase().endsWith('.zip')) {
        eligible = false;
      }
      assets.add(asset);
    }
  }
  // Start large animated templates while the other workers can still help
  // with the backlog. Display order comes from the unchanged catalog.
  assets.sort((a, b) => b.bytes.compareTo(a.bytes));
  _Asset? bundle;
  final bulk = json['bundle'];
  if (eligible &&
      catalog != null &&
      assets.isNotEmpty &&
      !names.contains(_bundleName.toLowerCase()) &&
      bulk is Map &&
      bulk['name'] == _bundleName) {
    final bytes = bulk['bytes'], hash = bulk['sha256'];
    if (bytes is int &&
        bytes > 0 &&
        bytes <= _itemLimit &&
        hash is String &&
        _digest.hasMatch(hash)) {
      bundle = (name: _bundleName, bytes: bytes, hash: hash.toLowerCase());
    }
  }
  if (catalog != null) assets.add(catalog);
  return (files: assets, bundle: bundle);
}

final class _Transfer {
  _Transfer(this.directory, this.sources, this.bundledWatermarks);
  final String directory;
  final List<Uri> sources;
  final Map<String, String> bundledWatermarks;
  final _workers = <_Worker>[];
  var _cancelled = false;

  void cancel() {
    _cancelled = true;
    for (final worker in _workers) {
      worker.cancel();
    }
  }

  void _check() {
    if (_cancelled) throw const ResourceDownloadCancelled();
  }

  _Worker _newWorker(int preferred) {
    final worker = _Worker(directory, sources, preferred);
    _workers.add(worker);
    return worker;
  }

  // Give the preferred source a head start. Only one validated manifest wins.
  // A slow or failed response must not make us wait for every other host.
  Future<_Manifest> _manifest() async {
    final result = Completer<_Manifest>();
    var failures = 0;
    _Worker? winner;
    Future<void> probe() async {
      if (result.isCompleted || _workers.length == sources.length) return;
      final worker = _newWorker(_workers.length);
      try {
        final data = await worker.index();
        if (result.isCompleted) return;
        final files = _parseIndex(data, directory, bundledWatermarks);
        winner = worker;
        result.complete(files);
      } catch (error, trace) {
        if (result.isCompleted) return;
        worker.cancel();
        if (_cancelled || error is! Exception || ++failures == sources.length) {
          result.completeError(error, trace);
        } else {
          unawaited(probe());
        }
      }
    }

    unawaited(probe());
    final backup = sources.length > 1
        ? Timer(const Duration(seconds: 1), () => unawaited(probe()))
        : null;
    try {
      return await result.future;
    } finally {
      backup?.cancel();
      _workers.removeWhere((worker) {
        if (worker == winner) return false;
        worker.cancel();
        return true;
      });
    }
  }

  Future<void> run(Directory root, ResourceDownloadProgress? progress) async {
    late final _Manifest manifest;
    try {
      manifest = await _manifest();
    } on Exception {
      _check();
      await Future<void>.delayed(const Duration(milliseconds: 350));
      _check();
      try {
        manifest = await _manifest();
      } on Exception catch (error) {
        _check();
        throw _downloadFailure(error);
      }
    }
    _check();
    final destination = Directory('${root.path}/$directory');
    await destination.create(recursive: true);
    if (await FileSystemEntity.type(destination.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const ResourceDownloadException('资源目录无效');
    }
    final stage = await destination.createTemp('.download-');
    try {
      final files = manifest.files;
      final font = directory == 'StarFont';
      final total = font
          ? _compressedBytes
          : files.fold<int>(0, (n, item) => n + item.bytes);
      final meter = _Progress(files.length, total, progress);
      final catalog = files.isNotEmpty && files.last.name == 'catalog.json';
      final count = files.length - (catalog ? 1 : 0);
      final winner = _workers.single;
      final bundle = manifest.bundle;
      if (bundle != null &&
          !await destination
              .list(followLinks: false)
              .any((entry) => entry.path.toLowerCase().endsWith('.zip')) &&
          await winner.installBundle(
            bundle,
            files.take(count).toList(),
            destination,
            stage,
            meter,
          )) {
        await winner.install(files.last, destination, stage, meter);
        return;
      }
      while (_workers.length < count && _workers.length < 4) {
        _newWorker(winner.preferred);
      }
      var next = 0;
      ResourceDownloadException? failure;
      Future<void> pump(_Worker worker) async {
        while (next < count) {
          _check();
          final item = files[next++];
          try {
            await worker.install(item, destination, stage, meter);
          } on ResourceDownloadException catch (error) {
            // Keep downloading independent files. Retry will skip verified ones.
            failure ??= error;
          }
        }
      }

      await Future.wait(_workers.map(pump));
      _check();
      if (failure != null) throw failure!;
      if (catalog) {
        await winner.install(files.last, destination, stage, meter);
      }
    } finally {
      await stage.delete(recursive: true);
    }
  }
}

ResourceDownloadException _downloadFailure(Object error) =>
    ResourceDownloadException(
      error is FormatException ? '资源校验失败，请稍后重试' : '下载失败，请检查网络后重试',
    );

/// Charge each item only once, even when a failed mirror restarts its stream.
final class _Progress {
  _Progress(this.total, this.expected, this.notify) {
    notify?.call(0, total, 0, expected);
  }
  final int total;
  final ResourceDownloadProgress? notify;
  final _clock = Stopwatch()..start();
  int expected;
  int _completed = 0, _bytes = 0;
  int _shown = 0;

  void add(int delta, {bool done = false}) {
    _bytes += delta;
    if (done) _completed++;
    preview(_bytes);
  }

  // The bundle and the fallback individual downloads represent the same bytes.
  // Report progress only once when switching sources or switching strategies.
  void preview(int bytes) {
    if (_completed == total || _clock.elapsedMilliseconds >= 100) {
      _shown = bytes.clamp(_shown > expected ? 0 : _shown, expected);
      notify?.call(_completed, total, _shown, expected);
      _clock.reset();
    }
  }
}

final class _Worker {
  _Worker(this.directory, this.sources, this.preferred);
  final String directory;
  final List<Uri> sources;
  int preferred;
  static const _timeout = Duration(seconds: 18);
  HttpClient? _client;
  HttpClientRequest? _request;
  Completer<Never>? _interruption;
  var _cancelled = false;

  void _close() {
    _request?.abort();
    _request = null;
    _client?.close(force: true);
    _client = null;
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _interruption?.completeError(const ResourceDownloadCancelled());
    _close();
  }

  void _check() {
    if (_cancelled) throw const ResourceDownloadCancelled();
  }

  Future<T> _wait<T>(Future<T> task) async {
    final stop = _interruption = Completer<Never>();
    try {
      return await Future.any<T>([task, stop.future]);
    } finally {
      _interruption = null;
    }
  }

  Uri _uri(int index, String name) {
    final base = sources[index];
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((s) => s.isNotEmpty),
        directory,
        name,
      ],
    );
  }

  Future<Uint8List> index() async {
    final data = BytesBuilder(copy: false);
    await for (final chunk in _read(
      _uri(preferred, 'index.json'),
      _indexLimit,
    )) {
      data.add(chunk);
    }
    return data.takeBytes();
  }

  Future<void> _stageFile(
    File part,
    Stream<List<int>> data,
    int size,
    String digest,
  ) async {
    final sink = await part.open(mode: FileMode.writeOnly);
    var received = 0;
    try {
      await for (final chunk in data) {
        _check();
        received += chunk.length;
        if (received > size) throw _badFile;
        await sink.writeFrom(chunk);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (received != size || !await _matches(part, size, digest)) {
      throw _badFile;
    }
  }

  Future<bool> installBundle(
    _Asset bundle,
    List<_Asset> items,
    Directory destination,
    Directory stage,
    _Progress meter,
  ) async {
    final archive = File('${stage.path}/.bundle');
    final payload = items.fold<int>(0, (n, item) => n + item.bytes);
    final first = preferred;
    for (var i = 0; i < sources.length && i < 2; i++) {
      _check();
      final index = (first + i) % sources.length;
      try {
        await _stageFile(
          archive,
          _read(
            _uri(index, bundle.name),
            bundle.bytes,
            onRead: (n, limit) => meter.preview(n * payload ~/ limit),
          ),
          bundle.bytes,
          bundle.hash,
        );
        await _unpackStored(archive, items, stage);
      } on FileSystemException {
        rethrow;
      } catch (error) {
        _close();
        _check();
        if (error is! Exception) rethrow;
        continue;
      }
      preferred = index;
      // Never commit a prefix of a malformed bundle. If cancelled during
      // publication, the verified prefix is reusable by incremental downloads.
      for (final item in items) {
        _check();
        await File(
          '${stage.path}/${item.name}',
        ).rename('${destination.path}/${item.name}');
        meter.add(item.bytes, done: true);
      }
      return true;
    }
    return false;
  }

  // This envelope is deliberately a strict subset of ZIP. Parse only regular
  // stored entries, with no compression, descriptors, ZIP64 or extra fields.
  // Never use a path from the ZIP, or allocate based on an advertised size.
  Future<void> _unpackStored(
    File archive,
    List<_Asset> items,
    Directory stage,
  ) async {
    final input = await archive.open();
    final pending = {for (final item in items) item.name: item};
    final headers = <String, ({int offset, int flags, int crc, int size})>{};
    var offset = 0;
    Future<Uint8List> read(int length) async {
      _check();
      final bytes = await input.read(length);
      if (bytes.length != length) throw _badFile;
      offset += length;
      return bytes;
    }

    Future<String> name(int length) async {
      if (length == 0 || length > 255) throw _badFile;
      final value = utf8.decode(await read(length));
      if (utf8.encode(value).length != length) throw _badFile;
      return value;
    }

    const le = Endian.little;
    try {
      for (var i = 0; i < items.length; i++) {
        final start = offset;
        final local = ByteData.sublistView(await read(30));
        final flags = local.getUint16(6, le);
        final crc = local.getUint32(14, le);
        if (local.getUint32(0, le) != 0x04034b50 ||
            flags & ~0x800 != 0 ||
            local.getUint16(8, le) != 0 ||
            local.getUint16(28, le) != 0) {
          throw _badFile;
        }
        final item = pending.remove(await name(local.getUint16(26, le)));
        if (item == null ||
            local.getUint32(18, le) != item.bytes ||
            local.getUint32(22, le) != item.bytes) {
          throw _badFile;
        }
        headers[item.name] = (
          offset: start,
          flags: flags,
          crc: crc,
          size: item.bytes,
        );
        Stream<List<int>> chunks() async* {
          var remaining = item.bytes, checksum = 0;
          while (remaining > 0) {
            final chunk = await read(remaining > 65536 ? 65536 : remaining);
            remaining -= chunk.length;
            checksum = getCrc32(chunk, checksum);
            yield chunk;
          }
          if (checksum != crc) throw _badFile;
        }

        await _stageFile(
          File('${stage.path}/${item.name}'),
          chunks(),
          item.bytes,
          item.hash,
        );
      }
      final central = offset;
      for (var i = 0; i < items.length; i++) {
        final entry = ByteData.sublistView(await read(46));
        final local = headers.remove(await name(entry.getUint16(28, le)));
        final attributes = entry.getUint32(38, le);
        final type = attributes >> 16 & 0xf000;
        if (local == null ||
            entry.getUint32(0, le) != 0x02014b50 ||
            entry.getUint16(8, le) != local.flags ||
            entry.getUint16(10, le) != 0 ||
            entry.getUint32(16, le) != local.crc ||
            entry.getUint32(20, le) != local.size ||
            entry.getUint32(24, le) != local.size ||
            entry.getUint32(30, le) != 0 ||
            entry.getUint16(34, le) != 0 ||
            attributes & 0x10 != 0 ||
            (type != 0 && type != 0x8000) ||
            entry.getUint32(42, le) != local.offset) {
          throw _badFile;
        }
      }
      final directorySize = offset - central;
      final end = ByteData.sublistView(await read(22));
      if (end.getUint32(0, le) != 0x06054b50 ||
          end.getUint32(4, le) != 0 ||
          end.getUint16(8, le) != items.length ||
          end.getUint16(10, le) != items.length ||
          end.getUint32(12, le) != directorySize ||
          end.getUint32(16, le) != central ||
          end.getUint16(20, le) != 0 ||
          offset != await input.length()) {
        throw _badFile;
      }
    } finally {
      await input.close();
    }
  }

  Future<void> install(
    _Asset item,
    Directory destination,
    Directory stage,
    _Progress meter,
  ) async {
    _check();
    final target = File('${destination.path}/${item.name}');
    final font = directory == 'StarFont';
    final size = font ? _compressedBytes : item.bytes;
    var peak = 0;
    if (!await _matches(target, item.bytes, item.hash)) {
      final staged = File('${stage.path}/${item.name}');
      final part = font ? File('${stage.path}/font.deflate') : staged;
      void report(int current, int expected) {
        if (font && meter.expected != expected) {
          meter.expected = expected;
          meter.add(-peak);
          peak = 0;
        }
        if (current > peak && current < expected) {
          meter.add(current - peak);
          peak = current;
        }
      }

      await _retry(item.name, (uri) async {
        await _stageFile(
          part,
          _read(uri, size, official: font, onRead: report),
          size,
          font ? _compressedHash : item.hash,
        );
        if (font) {
          await _extractFont(part, staged);
          if (!await _matches(staged, item.bytes, item.hash)) throw _badFile;
        }
      }, official: font);
      _check();
      await staged.rename(target.path);
    }
    _check();
    meter.add((font ? meter.expected : size) - peak, done: true);
  }

  Future<void> _extractFont(File raw, File staged) async {
    final output = await staged.open(mode: FileMode.writeOnly);
    var size = 0;
    try {
      await for (final chunk in ZLibDecoder(raw: true).bind(raw.openRead())) {
        _check();
        size += chunk.length;
        if (size > miSansBytes) throw _badFile;
        await output.writeFrom(chunk);
      }
      await output.flush();
    } finally {
      await output.close();
    }
  }

  Future<bool> _matches(File file, int size, String hash) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.file) {
      throw const ResourceDownloadException('资源文件路径无效');
    }
    if (await file.length() != size) return false;
    final stream = file.openRead().map((chunk) {
      _check();
      return chunk;
    });
    return (await sha256.bind(stream).single).toString() == hash;
  }

  Future<void> _retry(
    String name,
    Future<void> Function(Uri) read, {
    bool official = false,
  }) async {
    final count = official ? 1 : sources.length;
    final first = preferred;
    for (var attempt = 0; attempt < count * 2; attempt++) {
      _check();
      if (attempt == count) {
        await _wait(Future<void>.delayed(const Duration(milliseconds: 350)));
        _check();
      }
      final index = (first + attempt) % count;
      final uri = official ? Uri.parse(_fontUrl) : _uri(index, name);
      try {
        await read(uri);
        _check();
        if (!official) preferred = index;
        return;
      } on FileSystemException {
        rethrow;
      } on ResourceDownloadException {
        rethrow;
      } catch (error) {
        _close();
        _check();
        if (error is! Exception) rethrow;
        if (attempt == count * 2 - 1) throw _downloadFailure(error);
      }
    }
  }

  Stream<List<int>> _read(
    Uri uri,
    int limit, {
    bool official = false,
    void Function(int current, int expected)? onRead,
  }) async* {
    final client = _client ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    for (var hop = 0; hop <= 4; hop++) {
      _check();
      if (!_https(uri) ||
          (official && uri.origin != Uri.parse(_fontUrl).origin)) {
        throw _badFile;
      }
      final request = await _wait(client.getUrl(uri).timeout(_timeout));
      _request = request;
      _check();
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (official) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$_offset-$_end');
      }
      final response = await _wait(request.close().timeout(_timeout));
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.listen(null).cancel();
        if (location == null) throw _badFile;
        uri = uri.resolve(location);
        continue;
      }
      final ranged =
          official && response.statusCode == HttpStatus.partialContent;
      if (ranged) {
        if (response.headers.value(HttpHeaders.contentRangeHeader) !=
            'bytes $_offset-$_end/$_archiveBytes') {
          throw _badFile;
        }
      } else if (response.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      // CDN caches sometimes ignore Range. Retain only the pinned byte span,
      // never save or unpack the complete ZIP.
      final fullArchive = official && !ranged;
      final cap = fullArchive ? _archiveBytes : limit;
      if (response.contentLength > cap) throw _badFile;
      var size = 0;
      await for (final chunk in response.timeout(_timeout)) {
        _check();
        final start = size;
        size += chunk.length;
        if (size > cap) throw _badFile;
        onRead?.call(size, cap);
        if (!fullArchive) {
          yield chunk;
        } else if (size > _offset && start <= _end) {
          yield chunk.sublist(
            start < _offset ? _offset - start : 0,
            size > _end ? _end + 1 - start : null,
          );
        }
      }
      _request = null;
      return;
    }
    throw const HttpException('资源重定向次数过多');
  }
}
