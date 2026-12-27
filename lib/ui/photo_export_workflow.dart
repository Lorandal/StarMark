import 'dart:async';

import 'package:flutter/services.dart';
import 'package:watermark_engine/watermark_engine.dart';

import '../application/exporting/batch_export_runner.dart';
import '../application/settings/ui_settings.dart';
import '../application/editor/editor_controller.dart';
import '../application/batch/batch_photo_session.dart';
import 'native_errors.dart';

enum PhotoExportScope {
  photo,
  privatePhoto,
  batchPhoto,
  selection,
  failed;

  bool get isBatch => this == selection || this == failed;
}

// Keep the selection and the documents the user reviewed until confirmation.
class _PhotoExportDialog {
  _PhotoExportDialog(
    this.id,
    this.scope,
    this.items,
    this.staticOutput,
    this.options,
    this.quality,
    this.size,
    this.embedOriginal, {
    this.staticRetry = false,
  });

  final int id;
  final PhotoExportScope scope;
  final List<ExportItem> items;
  final bool staticOutput, options, staticRetry;
  int quality, size;
  bool embedOriginal;
  bool saving = false;
  int unconfirmedResults = 0;
  final layouts = <CanvasLayout>[];
  final estimates = <PhotoExportBasis>[];
  String? error;

  bool get dimensionsReady => layouts.length == items.length;

  Map<String, dynamic> toJson() {
    final groups = <(int, int), int>{};
    if (dimensionsReady) {
      for (final layout in layouts) {
        final scaled = scaledExportLayout(layout, size);
        final key = (scaled.width, scaled.height);
        groups.update(key, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return {
      'id': id,
      'options': options,
      if (staticRetry) 'staticRetry': true,
      'unconfirmedResults': unconfirmedResults,
      'batch': scope.isBatch,
      'quality': quality,
      'size': size,
      'embedOriginal': embedOriginal,
      'saving': saving,
      'dimensions': [
        for (final group in groups.entries)
          {'width': group.key.$1, 'height': group.key.$2, 'count': group.value},
      ],
      if (estimates.length == items.length)
        'bytes': estimates.fold<int>(
          0,
          (total, basis) =>
              total +
              basis
                  .estimate(
                    qualityPercent: quality,
                    sizePercent: size,
                    staticOutput: staticOutput,
                    embedOriginal: embedOriginal,
                  )
                  .bytes,
        ),
      if (error != null) 'error': error,
    };
  }
}

/// Owns the confirmation lifecycle, including asynchronous estimates and
/// explicit fallback to still export. No dialog state lives on the bridge.
class PhotoExportWorkflow {
  PhotoExportWorkflow({
    required this.currentEditor,
    required this.currentPage,
    required this.batch,
    required this.preferences,
    required this.exclusive,
    required this.publish,
  });

  final EditorController Function() currentEditor;
  final String Function() currentPage;
  final BatchExportRunner batch;
  final UiSettings preferences;
  final Future<void> Function(Future<void> Function()) exclusive;
  final void Function() publish;

  EditorController get editor => currentEditor();
  BatchPhotoSession get _session => batch.session;
  Map<String, dynamic> get _settings => preferences.values;
  // The batch sheet can change size/quality for its queue without changing
  // the user's next single save (including "导出当前照片").
  Map<String, dynamic> _batchOverrides = const {};
  Map<String, dynamic> get batchSettings => {..._settings, ..._batchOverrides};
  void clearBatchSettings() => _batchOverrides = const {};
  _PhotoExportDialog? _exportDialog;
  int _exportDialogId = 0;
  bool _disposed = false;

  bool get hasDialog => _exportDialog != null;
  Map<String, dynamic>? get dialogSnapshot {
    final dialog = _exportDialog;
    return dialog == null
        ? null
        : {
            ...dialog.toJson(),
            if (dialog.options) 'presets': _settings['exportPresets'],
          };
  }

  void dismiss({bool force = false}) {
    if (force || _exportDialog?.saving != true) _exportDialog = null;
  }

  void dispose() {
    _disposed = true;
    batch.cancel();
    _exportDialog = null;
  }

  Future<void> request(
    PhotoExportScope scope, {
    bool options = false,
    bool hidePlace = true,
    EditDocument? unifiedDesign,
  }) async {
    if (_exportDialog != null) return;
    final items = scope.isBatch
        ? [
            for (final p in _session.photos)
              if (scope == PhotoExportScope.failed
                  ? batch.canRetry(p.id)
                  : _session.selected.contains(p.id))
                _session.exportItem(p, unifiedDesign),
          ]
        : [
            scope == PhotoExportScope.privatePhoto && hidePlace
                ? withoutWatermarkPlace(editor.asset, editor.document)
                : (photo: editor.asset, style: editor.document),
          ];
    if (items.isEmpty) throw const FormatException('请先选择要导出的照片');
    final settings = scope.isBatch ? batchSettings : _settings;
    final request = _PhotoExportDialog(
      ++_exportDialogId,
      scope,
      items,
      editor.staticPhotoExport,
      options,
      settings['exportQualityPercent'] as int,
      settings['exportSizePercent'] as int,
      scope != PhotoExportScope.privatePhoto &&
          settings['exportEmbedOriginal'] == true,
    );
    request.unconfirmedResults =
        scope.isBatch || scope == PhotoExportScope.batchPhoto
        ? items.where((item) => _session.results[item.photo.id] == '待核对').length
        : 0;
    if (!options &&
        request.unconfirmedResults == 0 &&
        request.quality == 100 &&
        request.size == 100) {
      await _performPhotoExport(request);
      return;
    }
    _exportDialog = request;
    publish();
    unawaited(_preparePhotoExportDialog(request, editor));
  }

  Future<void> _preparePhotoExportDialog(
    _PhotoExportDialog request,
    EditorController source,
  ) async {
    bool stillOpen() => !_disposed && identical(request, _exportDialog);
    try {
      for (final item in request.items) {
        final layout = await source.prepareExportLayout(
          photo: item.photo,
          style: item.style,
        );
        if (!stillOpen()) return;
        request.layouts.add(layout);
      }
      publish();
      if (!request.options) return;
      for (var i = 0; i < request.items.length; i++) {
        final item = request.items[i];
        final basis = await source.prepareExportEstimate(
          photo: item.photo,
          style: item.style,
          layout: request.layouts[i],
        );
        if (!stillOpen()) return;
        request.estimates.add(basis);
      }
    } catch (e) {
      if (!stillOpen()) return;
      request.error = request.dimensionsReady
          ? '暂时无法估算文件大小'
          : '无法读取导出尺寸：${nativeErrorText(e)}';
    }
    if (stillOpen()) publish();
  }

  Future<void> handleDialog(String action, Map<String, dynamic> args) async {
    final request = _exportDialog;
    if (request == null || args['id'] != request.id || request.saving) return;
    if (action == 'export.dismiss') {
      _exportDialog = null;
      return;
    }
    if (action == 'export.confirm') {
      if (request.options ||
          request.staticRetry != (args['staticRetry'] == true) ||
          (!request.staticRetry && !request.dimensionsReady)) {
        return;
      }
      _exportDialog = null;
      await _performPhotoExport(request);
      return;
    }
    if (!request.options) return;
    if (action == 'export.preset.save' || action == 'export.preset.remove') {
      final rawName = args['name'];
      final name = rawName is String ? rawName.trim() : '';
      if (name.isEmpty || name.length > 40) {
        throw const FormatException('预设名称需要 1–40 个字符');
      }
      final save = action == 'export.preset.save';
      final quality = args['quality'], size = args['size'];
      if (save && (!validExportPercent(quality) || !validExportPercent(size))) {
        throw const FormatException('请输入 1–100 的整数');
      }
      await preferences.update(
        {},
        derive: () => {
          'exportPresets': [
            if (save) {'name': name, 'quality': quality, 'size': size},
            for (final preset
                in (_settings['exportPresets'] as List).whereType<Map>())
              if (preset['name'] != name) preset,
          ],
        },
      );
      return;
    }
    final quality = args['quality'], size = args['size'];
    if (!validExportPercent(quality) || !validExportPercent(size)) {
      throw const FormatException('请输入 1–100 的整数');
    }
    if (args.containsKey('embedOriginal')) {
      final value = args['embedOriginal'];
      if (value is! bool) throw const FormatException('无效原片设置');
      request.embedOriginal = value;
    }
    request.quality = quality as int;
    request.size = size as int;
    if (action == 'export.apply') {
      request.saving = true;
      publish();
      try {
        final patch = {
          'exportQualityPercent': quality,
          'exportSizePercent': size,
          'exportEmbedOriginal': request.embedOriginal,
        };
        if (request.scope.isBatch) {
          _batchOverrides = patch;
        } else {
          await preferences.update(patch);
        }
        if (identical(_exportDialog, request)) _exportDialog = null;
      } finally {
        request.saving = false;
      }
    }
  }

  Future<void> _performPhotoExport(_PhotoExportDialog request) async {
    Future<void> writePhoto(ExportItem item) async {
      await editor.export(
        photo: item.photo,
        style: item.style,
        staticOutput: request.staticOutput,
        embedOriginal: request.embedOriginal,
        qualityPercent: request.quality,
        sizePercent: request.size,
      );
    }

    if (request.scope.isBatch) {
      await batch.run(request.items, writePhoto);
      return;
    }
    final source = editor;
    final item = request.items.single;
    await exclusive(() async {
      if (request.scope == PhotoExportScope.batchPhoto) {
        await batch.flushBatch();
        final result = await batch.writeItem(item, writePhoto);
        if (result.failure != null) throw FormatException(result.failure!);
        if (result.interruption != null) source.inform(result.interruption!);
        return;
      }
      final page = currentPage();
      try {
        await source.export(
          photo: item.photo,
          style: item.style,
          privateCopy: request.scope == PhotoExportScope.privatePhoto,
          embedOriginal: request.embedOriginal,
          staticOutput: request.staticOutput,
          qualityPercent: request.quality,
          sizePercent: request.size,
        );
      } on PlatformException catch (error) {
        // Only the compositor can report this code, before a gallery write.
        // Keep the reviewed document and options, but require a fresh explicit
        // confirmation for the loss of playback. Never change app preferences.
        if (error.code != 'motion_export' ||
            request.scope != PhotoExportScope.photo ||
            request.staticOutput ||
            _disposed ||
            page != currentPage() ||
            source != editor ||
            item.photo.id != source.asset.id) {
          rethrow;
        }
        _exportDialog = _PhotoExportDialog(
          ++_exportDialogId,
          request.scope,
          request.items,
          true,
          false,
          request.quality,
          request.size,
          request.embedOriginal,
          staticRetry: true,
        )..layouts.addAll(request.layouts);
        return;
      }
      if (request.scope == PhotoExportScope.photo) await source.saveDraft();
    });
  }
}
