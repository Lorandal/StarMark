import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../infrastructure/editor/mi_sans.dart';
import '../../infrastructure/resources/resource_downloader.dart';
import '../../platform/native_gateway.dart';

/// The initial offer is local. No resource request is sent before consent.
/// Update the installation in place so drafts keep their original package IDs.
final class ResourceCoordinator {
  ResourceCoordinator(this.native, this.changed, this.reload);

  final NativeGateway native;
  final void Function() changed;
  final Future<Set<String>> Function() reload;
  static final _sources = [
    Uri.parse('https://gitlab.com/Lorandal/StarMark/-/raw/codex/resources/'),
    Uri.parse(
      'https://raw.githubusercontent.com/Lorandal/StarMark/codex/resources/',
    ),
  ];

  Directory? _base;
  File get _offer => File('${_base!.path}/resources/offered-v1');
  bool visible = false;
  bool _manual = false, _running = false, _cancel = false, _closed = false;
  bool _watermarks = false, _font = false;
  int _total = 0, _completed = 0, _bytes = 0, _totalBytes = 0;
  String _error = '';
  ResourceDownloader? _active;

  Map<String, Object?> get state => {
    'visible': visible,
    'running': _running,
    'manual': _manual,
    'watermarks': _watermarks,
    'font': _font,
    'completed': _completed,
    'total': _total,
    'bytes': _bytes,
    'totalBytes': _totalBytes,
    'error': _error,
  };

  Future<void> _detectFont() async {
    final status = await native.request(NativeOperation.fontStatus);
    final system = status?['systemMiSans'];
    await refreshMiSans(_base!, systemMiSans: system == true);
    // An unknown host is not evidence that the user needs another font.
    _font = system == false && miSansPreviewFields['kind'] != 'resource';
  }

  Future<bool> _complete(Set<String> installed) async {
    final file = File('${_base!.path}/resources/StarWatermark/catalog.json');
    try {
      if (!await file.exists() || await file.length() > 4 * 1024 * 1024) {
        return false;
      }
      final catalog = jsonDecode(await file.readAsString()) as Map;
      final styles = catalog['styles'] as List;
      return styles.isNotEmpty &&
          styles.every((row) => installed.contains(row['id']));
    } catch (_) {
      return false;
    }
  }

  Future<void> initialize(Directory base, Set<String> installed) async {
    _base = base;
    _watermarks = !await _complete(installed);
    try {
      await _detectFont();
    } catch (_) {
      _font = false;
    }
    visible = (_watermarks || _font) && !await _offer.exists();
  }

  Future<void> _acknowledge() async {
    try {
      await _offer.create(recursive: true);
    } on FileSystemException {
      // Storage failures must never keep the user in a blocking dialog.
    }
  }

  Future<void> open() async {
    if (_base == null || _running) return;
    _clearProgress();
    _manual = true;
    _error = '';
    try {
      await _detectFont();
    } catch (_) {
      _font = false;
    }
    if (!_closed) {
      visible = true;
      changed();
    }
  }

  void _clearProgress() {
    _total = _completed = _bytes = _totalBytes = 0;
  }

  void dismiss() {
    if (!visible || _running) return;
    visible = false;
    unawaited(_acknowledge());
    changed();
  }

  void cancel() {
    if (!_running) return;
    _cancel = true;
    _active?.cancel();
  }

  void _progress(int completed, int total, int bytes, int totalBytes) {
    if (_closed || _cancel) return;
    _completed = completed;
    _total = total;
    _bytes = bytes;
    _totalBytes = totalBytes;
    changed();
  }

  void _guard() {
    if (_closed || _cancel) throw const ResourceDownloadCancelled();
  }

  Future<void> start() async {
    if (!visible || _running || _base == null || _closed) return;
    _clearProgress();
    _running = true;
    _cancel = false;
    _error = '';
    changed();
    try {
      await _acknowledge();
      final download = _active = ResourceDownloader(
        root: Directory('${_base!.path}/resources'),
        sources: _sources,
        bundledWatermarks: await loadBundledWatermarkHashes(),
      );
      _guard();
      if (_watermarks || _manual && !_font) {
        await download.download('StarWatermark', onProgress: _progress);
        _guard();
        final installed = await reload();
        _guard();
        _watermarks = !await _complete(installed);
        if (_watermarks) throw const ResourceDownloadException('部分水印未能载入，请重试');
      }
      if (_font) {
        _guard();
        _clearProgress();
        changed();
        await download.download('StarFont', onProgress: _progress);
        _guard();
        await _detectFont();
        _guard();
        if (_font) throw const ResourceDownloadException('字体未能载入，请重试');
      }
      _manual = false;
    } on ResourceDownloadCancelled {
      visible = false;
    } on ResourceDownloadException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = '资源加载失败，请重试';
    } finally {
      if (_cancel) visible = false;
      _running = false;
      _active = null;
      _clearProgress();
      if (!_closed) changed();
    }
  }

  void dispose() {
    _closed = true;
    cancel();
  }
}
