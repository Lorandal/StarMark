part of 'native_ui_bridge.dart';

enum _PhotoExportScope {
  photo,
  privatePhoto,
  batchPhoto,
  selection,
  failed;

  bool get isBatch => this == selection || this == failed;
}

typedef _ExportItem = ({PhotoAsset photo, EditDocument style});

bool _validExportPercent(Object? value) =>
    value is int && value >= 1 && value <= 100;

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
  final _PhotoExportScope scope;
  final List<_ExportItem> items;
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

extension _PhotoExportWorkflow on NativeUiBridge {
  Future<void> _requestPhotoExport(
    _PhotoExportScope scope, {
    bool options = false,
    bool hidePlace = true,
  }) async {
    if (_exportDialog != null) return;
    final items = scope.isBatch
        ? [
            for (final p in _batch)
              if (scope == _PhotoExportScope.failed
                  ? _session.results[p.id] == '失败'
                  : _selected.contains(p.id))
                (photo: p, style: _session.histories[p.id]!.current),
          ]
        : [scope == _PhotoExportScope.privatePhoto && hidePlace
            ? _withoutWatermarkPlace(editor.asset, editor.document)
            : (photo: editor.asset, style: editor.document)];
    if (items.isEmpty) throw const FormatException('请先选择要导出的照片');
    final request = _PhotoExportDialog(
      ++_exportDialogId,
      scope,
      items,
      editor.staticPhotoExport,
      options,
      _settings['exportQualityPercent'] as int,
      _settings['exportSizePercent'] as int,
      scope != _PhotoExportScope.privatePhoto && _settings['exportEmbedOriginal'] == true,
    );
    request.unconfirmedResults = scope.isBatch || scope == _PhotoExportScope.batchPhoto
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
          : '无法读取导出尺寸：${NativeUiBridge._errorText(e)}';
    }
    if (stillOpen()) publish();
  }

  Future<void> _handlePhotoExportDialog(
    String action,
    Map<String, dynamic> args,
  ) async {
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
      if (save &&
          (!_validExportPercent(quality) || !_validExportPercent(size))) {
        throw const FormatException('请输入 1–100 的整数');
      }
      await _updateSettings(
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
    if (!_validExportPercent(quality) || !_validExportPercent(size)) {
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
        await _updateSettings({
          'exportQualityPercent': quality,
          'exportSizePercent': size,
          'exportEmbedOriginal': request.embedOriginal,
        });
        if (identical(_exportDialog, request)) _exportDialog = null;
      } finally {
        request.saving = false;
      }
    }
  }

  Future<void> _performPhotoExport(_PhotoExportDialog request) async {
    if (request.scope.isBatch) {
      await _exportBatch(request);
      return;
    }
    final source = editor;
    final item = request.items.single;
    await _exclusive(() async {
      if (request.scope == _PhotoExportScope.batchPhoto) {
        await flushBatch();
        final result = await _exportBatchItem(request, item);
        if (result.failure != null) throw FormatException(result.failure!);
        if (result.interruption != null) source.inform(result.interruption!);
        return;
      }
      final page = _page;
      try {
        await source.export(
          photo: item.photo,
          style: item.style,
          privateCopy: request.scope == _PhotoExportScope.privatePhoto,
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
            request.scope != _PhotoExportScope.photo ||
            request.staticOutput ||
            _disposed ||
            page != _page ||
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
      if (request.scope == _PhotoExportScope.photo) await source.saveDraft();
    }, title: null);
  }
}

_ExportItem _withoutWatermarkPlace(PhotoAsset photo, EditDocument style) {
  final metadata = photo.metadata.toJson()
    ..remove('latitude')
    ..remove('longitude');
  final safePhoto = PhotoAsset.fromJson({...photo.toJson(), 'metadata': metadata});
  // Imported scenes may contain handwritten coordinates or rasterized labels.
  // The prompt explicitly offers to omit their complete overlay.
  final safeStyle = style.isStaruw
      ? const EditDocument(enabled: false)
      : style.copyWith(xiaomiOptions: {
          ...style.xiaomiOptions, 'showLocation': false, 'locationAddress': '',
        });
  return (photo: safePhoto, style: safeStyle);
}
