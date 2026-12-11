part of 'native_ui_bridge.dart';

class _ShareChoice {
  _ShareChoice(this.token, this.title, this.options);
  final String token, title;
  final Map<String, String> options;
  final answer = Completer<String?>();

  Map<String, dynamic> toJson() => {
    'token': token,
    'title': title,
    'options': [
      for (final entry in options.entries)
        {'id': entry.key, 'label': entry.value},
    ],
  };
}

extension IncomingShareImport on NativeUiBridge {
  void checkIncomingShares() {
    _sharePending = true;
    _scheduleShares();
  }

  bool get _canStartShare =>
      _shareReady &&
      !_disposed &&
      !busy &&
      !_openingTemplate &&
      !_switchingBatch &&
      !editor.history.interacting &&
      _availableUpdate == null &&
      _styleImportResult == null &&
      _pendingBatchAction == null &&
      _pendingBatchStyle == null &&
      _exportDialog == null &&
      !_privacyPrompt &&
      _describedStyle == null;

  void _scheduleShares() {
    if (!_sharePending || _shareDraining || !_canStartShare) return;
    _shareDraining = true;
    scheduleMicrotask(_drainShares);
  }

  Future<void> _drainShares() async {
    try {
      while (_sharePending && _canStartShare) {
        _sharePending = false;
        final request = await NativeBridge.call<Map>('share.next');
        if (request == null) continue;
        // The picker or an export may have started while Android resolved the files.
        _sharePending = true;
        if (!_canStartShare) break;
        final id = request['id'] as String;
        _applyingShare = true;
        try {
          await _exclusive(() => _receiveShare(id, request), title: null);
        } finally {
          _applyingShare = false;
          _shareChoice = null;
          if (!_disposed) {
            await NativeBridge.call<void>('share.finish', {'id': id});
          }
        }
      }
    } on MissingPluginException {
      _sharePending = false;
    } catch (error) {
      _sharePending = false;
      if (!_disposed) _failure(NativeUiBridge._errorText(error));
    } finally {
      _shareDraining = false;
      _scheduleShares();
    }
  }

  Map<String, dynamic> _answerShare(String action, Map command) {
    final choice = _shareChoice;
    if (choice == null ||
        choice.answer.isCompleted ||
        (command['token'] != null && choice.token != command['token'])) {
      return {'ok': false};
    }
    final id = command['id'];
    if (action == 'share.choose' && !choice.options.containsKey(id)) {
      return {'ok': false};
    }
    _shareChoice = null;
    choice.answer.complete(action == 'share.choose' ? id as String : null);
    publish();
    return {'ok': true};
  }

  Map<String, String> _shareOptions(String kind, List<Map> items) {
    if (kind == 'zip') return {'zip': '导入水印'};
    final single = items.length == 1;
    final font = kind == 'font';
    final batch =
        !single ||
        _batchEditor != null ||
        _templateEditor != null ||
        _page == 'batch';
    final forRegion = items.every((item) => item['canUseAsRegion'] == true);
    final options = {
      if (kind == 'photo')
        (batch ? 'batch' : 'photo'): batch ? '加入批量编辑' : '编辑照片',
      if (font) 'font': '加入字体库',
      if (forRegion) 'icon': '加入参数图标库',
    };
    if ((!forRegion && !font) ||
        !single ||
        !{'editor', 'templateEditor'}.contains(_page)) {
      return options;
    }
    final doc = editor.document;
    if (doc.isStaruw) {
      if (doc.staruwPreserved) return options;
      for (final control in StaruwControls(doc).active) {
        if (_templateEditor != null && control['scope'] != 'template') continue;
        if (editor.usesGlobalParameterIcon &&
            GlobalParameterIcon.controlsParameterIcon(control)) {
          continue;
        }
        final modes = control['allowModes'] as List? ?? [];
        final id = control['id'], label = control['label'];
        if (font && control['type'] == 'region' && modes.contains('text')) {
          options['staruwFont:$id'] = '用于$label的签名字体';
        }
        if (forRegion &&
            (control['type'] == 'image' ||
                (control['type'] == 'region' && modes.contains('image')))) {
          final mime = items.first['mime'];
          final types = control['allowTypes'] as List;
          if (mime == null || types.contains(mime)) {
            options['staruwImage:$id'] = '用于$label';
          }
        }
      }
    } else if (font) {
      options['selectFont'] = '应用为当前水印字体';
    } else {
      final regions = regionSupport(doc);
      if (regions['model'] == true) options['region:model'] = '用于机型区域';
      if (regions['parameters'] == true && !editor.usesGlobalParameterIcon) {
        options['region:parameters'] = '用于参数图标';
      }
    }
    return options;
  }

  Future<void> _receiveShare(String id, Map request) async {
    final failures = <String>[];
    final groups = <String, List<Map>>{};
    for (final item in (request['items'] as List).whereType<Map>()) {
      final kind = item['kind'];
      if (item['error'] != null ||
          !{'photo', 'image', 'font', 'zip'}.contains(kind)) {
        failures.add('${item['title'] ?? '文件'}：${item['error'] ?? '不支持此文件类型'}');
      } else {
        groups.putIfAbsent(kind as String, () => []).add(item);
      }
    }
    if (request['error'] case final String error) failures.add(error);
    // Resolve every choice before mutating the open document or any library.
    final jobs = <(String, Map)>[];
    for (final group in groups.entries) {
      final items = group.value;
      final options = _shareOptions(group.key, items);
      if (options.isEmpty) {
        failures.add('无法导入${items.first['title']}');
        continue;
      }
      var target = options.keys.first;
      if (options.length > 1) {
        final choice = _ShareChoice(
          '$id:${items.first['index']}',
          group.key == 'font' ? '导入字体' : '导入图片',
          options,
        );
        _shareChoice = choice;
        publish();
        final answer = await choice.answer.future;
        if (answer == null || _disposed) return;
        target = answer;
      }
      for (final item in items) {
        jobs.add((target, item));
      }
    }

    final photos = <PhotoAsset>[];
    final zipResults = <WatermarkImportResult>[];
    var completed = 0, batch = false;
    _styleImportCancelled = false;
    try {
      for (final (target, item) in jobs) {
        if (_disposed) return;
        final args = {'id': id, 'index': item['index']};
        try {
          if (target == 'photo' || target == 'batch') {
            batch = target == 'batch';
            _importStage = 'reading';
            publish();
            final row = await NativeBridge.call<Map>('share.read', {
              ...args,
              'as': 'photo',
              'autoRemoveWatermark': photoEditor.autoRemoveWatermark,
            });
            photos.add(PhotoAsset.fromJson(NativeUiBridge._map(row)));
          } else if (target == 'zip') {
            if (_styleImportCancelled) {
              zipResults.add(
                WatermarkImportResult([
                  WatermarkImportItem(item['title'] as String, 'unprocessed'),
                ], cancelled: true),
              );
              continue;
            }
            _importStage = 'watermarks';
            _styleImportProgress = null;
            publish();
            final path = await NativeBridge.call<String>('share.read', {
              ...args,
              'as': 'zip',
            });
            if (path == null) throw const FormatException('水印包无法读取');
            final result = await TemplateArchive(photoEditor).importPickedFile(
              path,
              isCancelled: () => _disposed || _styleImportCancelled,
              onProgress: (p) {
                _styleImportProgress = p.toJson();
                publish();
              },
            );
            zipResults.add(result);
            if (!identical(editor, photoEditor)) await editor.persistStyles();
          } else {
            _importStage = null;
            _operationTitle = '正在导入素材…';
            publish();
            final font = item['kind'] == 'font';
            final picked = await NativeBridge.call<Map>('share.read', {
              ...args,
              'as': font ? 'font' : 'region',
            });
            if (picked == null) throw const FormatException('文件无法读取');
            await _useSharedAsset(target, picked);
            completed++;
          }
        } catch (error) {
          final detail = NativeUiBridge._errorText(error);
          if (target == 'zip') {
            zipResults.add(
              WatermarkImportResult([
                WatermarkImportItem(
                  item['title'] as String,
                  'failed',
                  message: detail,
                ),
              ]),
            );
          } else {
            failures.add('${item['title']}：$detail');
          }
        } finally {
          _operationTitle = null;
        }
      }
      if (_disposed) return;
      if (photos.isNotEmpty) {
        if (batch) {
          if (_page == 'editor' && _batchEditor == null) {
            await photoEditor.finishPhotoEditing();
          }
          await _addImportedBatch(photos);
          // A detached template or batch editor keeps its unsaved field edits.
          if (_templateEditor == null && _batchEditor == null) _page = 'batch';
        } else {
          await _openImportedPhoto(photos.single);
        }
        completed += photos.length;
      }
    } finally {
      _importStage = null;
      _styleImportProgress = null;
      if (zipResults.isNotEmpty && !_disposed) {
        final result = WatermarkImportResult(
          [for (final zip in zipResults) ...zip.items],
          cancelled: zipResults.any((zip) => zip.cancelled),
          ignored: [for (final zip in zipResults) ...zip.ignored],
          error: zipResults.map((zip) => zip.error).nonNulls.firstOrNull,
        );
        _styleImportResult = result.toJson();
        completed += result.installed;
      }
    }
    if (failures.isNotEmpty) {
      final prefix = completed > 0 ? '已导入 $completed 项，' : '';
      _failure(
        '$prefix${failures.length > 1 ? '${failures.length} 项未导入。' : ''}${failures.first}',
      );
    } else if (completed > 0 && zipResults.isEmpty) {
      _message = batch && photos.isNotEmpty
          ? '已加入批量编辑 ${photos.length} 张'
          : '已导入 $completed 项';
      _messageId++;
    }
  }

  Future<void> _useSharedAsset(String target, Map picked) async {
    switch (target) {
      case 'icon':
        await _importParameterIcon(picked, select: false);
      case 'font':
        await photoEditor.importFont(sharedFile: picked, select: false);
        if (!identical(editor, photoEditor)) await editor.loadImportedFonts();
      case 'selectFont':
        await editor.importFont(sharedFile: picked);
        if (!identical(editor, photoEditor)) {
          await photoEditor.loadImportedFonts();
        }
      default:
        final separator = target.indexOf(':');
        final key = target.substring(separator + 1);
        final kind = target.substring(0, separator);
        if (kind == 'staruwFont') {
          await editor.importStaruwFont(key, sharedFile: picked);
        } else {
          await _finishParameterIconDeletion();
          if (kind == 'staruwImage') {
            await editor.importStaruwImage(key, sharedFile: picked);
          } else {
            await editor.importRegionImage(key, sharedFile: picked);
          }
          await _loadParameterIcons();
        }
    }
  }

  Future<void> _importParameterIcon(Map picked, {required bool select}) async {
    final bytes = picked['bytes'];
    if (bytes is! Uint8List) throw const FormatException('图片无法读取');
    await _finishParameterIconDeletion();
    final asset = await photoEditor.parameterIconLibrary.importBytes(
      bytes,
      picked['title'] as String? ?? '自定义图标',
    );
    await _loadParameterIcons();
    if (select) await _updateSettings({'defaultParameterIcon': asset});
  }

  Future<void> _openImportedPhoto(PhotoAsset photo) async {
    if (_page == 'editor') {
      await editor.finishPhotoEditing();
    } else {
      await editor.saveDraft();
      if (editor.saveStatus == '保存失败') {
        throw const FormatException('草稿保存失败，请重试');
      }
    }
    await editor.setAsset(photo);
    _page = 'editor';
  }

  Future<void> _addImportedBatch(List<PhotoAsset> photos) async {
    for (final photo in photos) {
      if (!_session.histories.containsKey(photo.id)) {
        _session.defaultDesign ??= batchDesignForPhoto(photoEditor.document);
        _session.histories[photo.id] = EditHistory(
          restoreKnownEdit(photo.restoredDocument, photoEditor.allStyles) ??
              _session.defaultDesign!,
        );
        _batch.add(photo);
      }
      _selected.add(photo.id);
    }
    if (photos.isNotEmpty) await flushBatch();
  }
}
