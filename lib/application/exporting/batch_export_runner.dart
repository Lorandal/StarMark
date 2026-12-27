import 'dart:io';

import 'package:watermark_engine/watermark_engine.dart';

import '../../domain/editing/photo_asset.dart';
import '../batch/batch_photo_session.dart';

typedef ExportItem = ({PhotoAsset photo, EditDocument style});

extension BatchExportItems on BatchPhotoSession {
  ExportItem exportItem(PhotoAsset photo, EditDocument? design) {
    final current = histories[photo.id]!.current;
    return (
      photo: photo,
      style: design == null ? current : batchDesignForPhoto(design, current),
    );
  }
}

ExportItem withoutWatermarkPlace(PhotoAsset photo, EditDocument style) {
  final metadata = photo.metadata.toJson()
    ..remove('latitude')
    ..remove('longitude');
  final safePhoto = PhotoAsset.fromJson({
    ...photo.toJson(),
    'metadata': metadata,
  });
  // Imported scenes may contain handwritten coordinates or rasterized labels.
  // The prompt explicitly offers to omit their complete overlay.
  final safeStyle = style.isStaruw
      ? const EditDocument(enabled: false)
      : style.copyWith(
          xiaomiOptions: {
            ...style.xiaomiOptions,
            'showLocation': false,
            'locationAddress': '',
          },
        );
  return (photo: safePhoto, style: safeStyle);
}

/// Drives the gallery write and session journal as one ordered operation.
/// The writer closes over the options actually approved by the user.
class BatchExportRunner {
  BatchExportRunner({
    required this.session,
    required this.directory,
    required this.flushBatch,
    required this.failureReason,
    required this.publish,
    required this.report,
  });

  final BatchPhotoSession session;
  final Directory? Function() directory;
  final Future<void> Function() flushBatch;
  final String Function(Object) failureReason;
  final void Function() publish;
  final void Function(String) report;

  bool _batchRunning = false, _cancelled = false;
  int _completed = 0, _failed = 0, _total = 0;
  String? _batchResultMessage;
  final _failedIds = <String>{};

  bool get running => _batchRunning;
  bool get cancelled => _cancelled;
  int get completed => _completed;
  int get failed => _failed;
  int get total => _total;
  String? get resultMessage => _batchResultMessage;
  bool canRetry(String id) =>
      session.results[id] == '失败' && (_total == 0 || _failedIds.contains(id));

  void cancel() {
    if (_batchRunning) _cancelled = true;
  }

  void reset() {
    if (_batchRunning) return;
    _completed = _failed = _total = 0;
    _failedIds.clear();
    _cancelled = false;
    _batchResultMessage = null;
  }

  // Single saves from the batch editor and bulk exports must share the same
  // journal. Otherwise a successful retry stays in the failed-only selection.
  Future<({String? failure, String? interruption})> writeItem(
    ExportItem item,
    Future<void> Function(ExportItem) writePhoto,
  ) async {
    final id = item.photo.id;
    final directory = this.directory();
    try {
      await session.recordResult(directory, id, 'saving');
    } on FileSystemException {
      const reason = '无法记录导出进度，请检查存储空间后重试';
      session.results[id] = '失败';
      session.failureReasons[id] = reason;
      return (failure: reason, interruption: reason);
    }
    String? failure;
    try {
      await writePhoto(item);
    } catch (error) {
      failure = failureReason(error);
    }
    try {
      await session.recordResult(
        directory,
        id,
        failure == null ? '已导出' : '失败',
        reason: failure,
      );
    } on FileSystemException {
      // The album write and the local journal cannot commit atomically.
      if (failure == null) session.results[id] = '待核对';
      return (failure: failure, interruption: '导出结果未能记录，请核对相册并检查存储空间');
    }
    return (failure: failure, interruption: null);
  }

  Future<void> run(
    List<ExportItem> items,
    Future<void> Function(ExportItem) writePhoto,
  ) async {
    if (_batchRunning) throw StateError('批量导出进行中');
    _completed = 0;
    _failed = 0;
    _failedIds.clear();
    _total = items.length;
    _cancelled = false;
    _batchRunning = true;
    _batchResultMessage = null;
    String? interrupted;
    publish();
    try {
      try {
        await flushBatch();
      } on FileSystemException {
        interrupted = '无法保存批量任务，请检查存储空间后重试';
        _cancelled = true;
        return;
      }
      for (final item in items) {
        if (_cancelled) break;
        final result = await writeItem(item, writePhoto);
        _completed++;
        if (result.failure != null) {
          _failedIds.add(item.photo.id);
          _failed++;
        }
        if (result.interruption != null) {
          _cancelled = true;
          interrupted = result.interruption;
          break;
        }
        publish();
      }
    } finally {
      _batchRunning = false;
      final succeeded = _completed - _failed;
      _batchResultMessage =
          interrupted ??
          '${_cancelled ? '已停止，' : ''}已保存 $succeeded 张照片${_failed > 0 ? '，$_failed 张失败' : ''}';
      report(_batchResultMessage!);
      publish();
    }
  }
}
