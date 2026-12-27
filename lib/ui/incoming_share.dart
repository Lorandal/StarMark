import '../platform/native_gateway.dart';
import 'dart:async';

import 'package:flutter/services.dart';

import '../application/sharing/media_imports.dart';
import '../application/sharing/share_planner.dart';
import '../application/editor/editor_controller.dart';
import '../domain/editing/photo_asset.dart';
import '../application/templates/template_archive.dart';
import '../domain/watermark_import.dart';
import 'native_errors.dart';

/// Progress shared by the picker and incoming Android shares.
class ImportStatus {
  bool pending = false, cancelled = false;
  String? stage, operationTitle;
  Map<String, dynamic>? progress, result;

  Map<String, dynamic> toJson() => {
    'active': stage != null,
    'stage': stage,
    ...?progress,
    'result': result,
  };
}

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

/// Serializes Android share requests, matching each prompt to a unique
/// token. An unfinished request remains available if the host detaches.
class IncomingShareImport {
  IncomingShareImport({
    required this.imports,
    required this.status,
    required this.planner,
    required this.canStart,
    required this.exclusive,
    required this.publish,
    required this.report,
    required this.acceptPhotos,
  });

  final MediaImports imports;
  final ImportStatus status;
  final SharePlanner Function() planner;
  final bool Function() canStart;
  final Future<void> Function(Future<void> Function()) exclusive;
  final void Function() publish;
  final void Function(String) report;
  final Future<void> Function(List<PhotoAsset>, bool batch) acceptPhotos;
  EditorController get editor => imports.editor;
  EditorController get photoEditor => imports.photoEditor;

  bool _disposed = false, _sharePending = false, _shareDraining = false;
  bool _applyingShare = false;
  _ShareChoice? _shareChoice;

  bool get applying => _applyingShare;
  bool get choosing => _shareChoice != null;
  Map<String, dynamic>? get choiceSnapshot => _shareChoice?.toJson();

  void dispose() {
    _disposed = true;
    _shareChoice?.answer.complete(null);
    _shareChoice = null;
  }

  void checkIncomingShares() {
    _sharePending = true;
    schedule();
  }

  bool get _canStartShare => !_disposed && canStart();

  void schedule() {
    if (!_sharePending || _shareDraining || !_canStartShare) return;
    _shareDraining = true;
    scheduleMicrotask(_drainShares);
  }

  Future<void> _drainShares() async {
    try {
      while (_sharePending && _canStartShare) {
        _sharePending = false;
        final request = await photoEditor.native.request(
          NativeOperation.shareNext,
        );
        if (request == null) continue;
        // The picker or an export may have started while Android resolved the files.
        _sharePending = true;
        if (!_canStartShare) break;
        final id = request['id'] as String;
        _applyingShare = true;
        try {
          await exclusive(() => _receiveShare(id, request));
        } finally {
          _applyingShare = false;
          _shareChoice = null;
          if (!_disposed) {
            await photoEditor.native.request(NativeOperation.shareFinish, {
              'id': id,
            });
          }
        }
      }
    } on MissingPluginException {
      _sharePending = false;
    } catch (error) {
      _sharePending = false;
      if (!_disposed) {
        report(nativeErrorText(error));
        publish();
      }
    } finally {
      _shareDraining = false;
      schedule();
    }
  }

  Map<String, dynamic> answer(String action, Map command) {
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

  Future<void> _receiveShare(String id, Map request) async {
    final plan = await planner().resolve(id, request, (token, title, options) {
      final choice = _ShareChoice(token, title, options);
      _shareChoice = choice;
      publish();
      return choice.answer.future;
    });
    if (plan == null || _disposed) return;
    final (:jobs, :failures) = plan;
    final photos = <PhotoAsset>[];
    final zipResults = <WatermarkImportResult>[];
    var completed = 0, batch = false;
    status.cancelled = false;
    try {
      for (final (target, item) in jobs) {
        if (_disposed) return;
        final args = {'id': id, 'index': item['index']};
        try {
          if (target == 'photo' || target == 'batch') {
            batch = target == 'batch';
            status.stage = 'reading';
            publish();
            final row = await photoEditor.native
                .request(NativeOperation.shareRead, {
                  ...args,
                  'as': 'photo',
                  'autoRemoveWatermark': photoEditor.autoRemoveWatermark,
                });
            if (row == null) throw const FormatException('命令缺少有效参数');
            photos.add(PhotoAsset.fromJson(Map<String, dynamic>.from(row)));
          } else if (target == 'zip') {
            if (status.cancelled) {
              zipResults.add(
                WatermarkImportResult([
                  WatermarkImportItem(item['title'] as String, 'unprocessed'),
                ], cancelled: true),
              );
              continue;
            }
            status.stage = 'watermarks';
            status.progress = null;
            publish();
            final path = await photoEditor.native.request(
              NativeOperation.shareReadArchive,
              {...args, 'as': 'zip'},
            );
            if (path == null) throw const FormatException('水印包无法读取');
            final result = await TemplateArchive(photoEditor).importPickedFile(
              path,
              isCancelled: () => _disposed || status.cancelled,
              onProgress: (p) {
                status.progress = p.toJson();
                publish();
              },
            );
            zipResults.add(result);
            if (!identical(editor, photoEditor)) await editor.persistStyles();
          } else {
            status.stage = null;
            status.operationTitle = '正在导入素材…';
            publish();
            final font = item['kind'] == 'font';
            final picked = await photoEditor.native.request(
              NativeOperation.shareRead,
              {...args, 'as': font ? 'font' : 'region'},
            );
            if (picked == null) throw const FormatException('文件无法读取');
            await imports.useSharedAsset(target, picked);
            completed++;
          }
        } catch (error) {
          final detail = nativeErrorText(error);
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
          status.operationTitle = null;
        }
      }
      if (_disposed) return;
      if (photos.isNotEmpty) {
        await acceptPhotos(photos, batch);
        completed += photos.length;
      }
    } finally {
      status.stage = null;
      status.progress = null;
      if (zipResults.isNotEmpty && !_disposed) {
        final result = WatermarkImportResult(
          [for (final zip in zipResults) ...zip.items],
          cancelled: zipResults.any((zip) => zip.cancelled),
          ignored: [for (final zip in zipResults) ...zip.ignored],
          error: zipResults.map((zip) => zip.error).nonNulls.firstOrNull,
        );
        status.result = result.toJson();
        completed += result.installed;
      }
    }
    if (failures.isNotEmpty) {
      final prefix = completed > 0 ? '已导入 $completed 项，' : '';
      report(
        '$prefix${failures.length > 1 ? '${failures.length} 项未导入。' : ''}${failures.first}',
      );
    } else if (completed > 0 && zipResults.isEmpty) {
      report(
        batch && photos.isNotEmpty
            ? '已加入批量编辑 ${photos.length} 张'
            : '已导入 $completed 项',
      );
    }
  }
}
