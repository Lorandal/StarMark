import 'dart:convert';
import 'dart:io';

import 'package:watermark_engine/watermark_engine.dart';
import 'photo_asset.dart';

/// One resumable task, separate from the ordinary photo drafts.
class BatchPhotoSession {
  final photos = <PhotoAsset>[];
  final selected = <String>{};
  final histories = <String, EditHistory>{};
  final results = <String, String>{};
  final failureReasons = <String, String>{};
  final pendingContent = <String, Map<String, dynamic>>{};
  String? lastPhoto;
  bool expanded = true;
  EditDocument? defaultDesign;
  Future<void> _writes = Future.value();
  int _checkpoint = 0;
  int _nextCheckpoint = 1;
  bool _preserveBackup = false;

  void removeSelected() {
    photos.removeWhere((p) => selected.contains(p.id));
    for (final id in selected) {
      histories.remove(id);
      pendingContent.remove(id);
      results.remove(id);
      failureReasons.remove(id);
    }
    if (selected.contains(lastPhoto)) lastPhoto = photos.firstOrNull?.id;
    selected.clear();
    if (photos.isEmpty) {
      defaultDesign = null;
      expanded = true;
    }
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'items': [
      for (final p in photos)
        {
          'photo': p.toJson(),
          'selected': selected.contains(p.id),
          'history': ?histories[p.id]?.toJson(),
          'content': ?pendingContent[p.id],
          'result': ?results[p.id],
          if (results[p.id] == '失败') 'reason': ?failureReasons[p.id],
        },
    ],
    'lastPhoto': lastPhoto,
    'expanded': expanded,
    'defaultDesign': ?defaultDesign?.toJson(),
  };

  Future<void> load(Directory directory) async {
    final file = File('${directory.path}/batch-session.json');
    Object? failure;
    for (final candidate in [file, File('${file.path}.bak')]) {
      if (!await candidate.exists()) continue;
      try {
        final data = jsonDecode(await candidate.readAsString()) as Map;
        if (data['version'] != 1) throw const FormatException('未知批量任务版本');
        final loaded = BatchPhotoSession();
        loaded.lastPhoto = data['lastPhoto'] as String?;
        loaded.expanded = data['expanded'] != false;
        loaded.defaultDesign = data['defaultDesign'] == null
            ? null
            : EditDocument.fromJson(data['defaultDesign']);
        for (final item in data['items'] as List) {
          final photo = PhotoAsset.fromJson(
            item['photo'] as Map<String, dynamic>,
          );
          if (photo.id.isEmpty || loaded.histories.containsKey(photo.id)) {
            throw const FormatException('无效或重复的批量照片 ID');
          }
          loaded.photos.add(photo);
          if (item['selected'] == true) loaded.selected.add(photo.id);
          loaded.histories[photo.id] = item['history'] == null
              ? EditHistory(
                  loaded.defaultDesign ?? const EditDocument(enabled: false),
                )
              : EditHistory.fromJson(item['history']);
          if (item['content'] != null) {
            loaded.pendingContent[photo.id] =
                item['content'] as Map<String, dynamic>;
          }
          if (item['result'] case final String status) {
            loaded.results[photo.id] = status == 'saving' ? '待核对' : status;
            if (status == '失败' && item['reason'] is String) {
              loaded.failureReasons[photo.id] = item['reason'] as String;
            }
          }
        }
        final checkpoint = (data['checkpoint'] as int?) ?? 0;
        var nextCheckpoint = checkpoint + 1;
        final journal = File('${file.path}.results');
        if (await journal.exists()) {
          final lines = await journal.readAsString(
            encoding: const Utf8Codec(allowMalformed: true),
          );
          for (final line in const LineSplitter().convert(lines)) {
            if (line.isEmpty) continue;
            try {
              final entry = jsonDecode(line);
              if (entry is! Map) continue;
              // A discarded primary can own a newer journal. Never reuse its
              // generation, even if power fails before we can delete that log.
              final generation = entry['checkpoint'];
              if (generation is! int) continue;
              if (generation >= nextCheckpoint) nextCheckpoint = generation + 1;
              if (generation != checkpoint ||
                  !loaded.histories.containsKey(entry['id'])) {
                continue;
              }
              final id = entry['id'] as String;
              final status = entry['result'];
              if (status is! String) continue;
              loaded.results[id] = status == 'saving' ? '待核对' : status;
              if (status == '失败' && entry['reason'] is String) {
                loaded.failureReasons[id] = entry['reason'] as String;
              } else {
                loaded.failureReasons.remove(id);
              }
            } on FormatException {
              // Power loss may leave one incomplete append.
            }
          }
        }
        // Commit only a fully parsed candidate. A rejected primary must never
        // leave a partial selection or history in the recovered backup.
        _checkpoint = checkpoint;
        _nextCheckpoint = nextCheckpoint;
        _preserveBackup = candidate.path != file.path;
        photos
          ..clear()
          ..addAll(loaded.photos);
        selected
          ..clear()
          ..addAll(loaded.selected);
        histories
          ..clear()
          ..addAll(loaded.histories);
        pendingContent
          ..clear()
          ..addAll(loaded.pendingContent);
        results
          ..clear()
          ..addAll(loaded.results);
        failureReasons
          ..clear()
          ..addAll(loaded.failureReasons);
        expanded = loaded.expanded;
        lastPhoto = loaded.lastPhoto;
        defaultDesign = loaded.defaultDesign;
        return;
      } catch (error) {
        failure = error;
      }
    }
    if (failure != null) throw const FormatException('无法读取已保存的批量任务');
  }

  Future<void> save(Directory? directory) {
    if (directory == null) return Future.value();
    final job = _writes.then((_) async {
      final file = File('${directory.path}/batch-session.json');
      final temp = File('${file.path}.tmp');
      final next = _nextCheckpoint;
      await temp.writeAsString(
        jsonEncode({...toJson(), 'checkpoint': next}),
        flush: true,
      );
      // Never rotate a rejected primary over the only readable snapshot.
      if (!_preserveBackup && await file.exists()) {
        await file.rename('${file.path}.bak');
      }
      await temp.rename(file.path);
      _checkpoint = next;
      _nextCheckpoint = next + 1;
      _preserveBackup = false;
      final journal = File('${file.path}.results');
      if (await journal.exists()) await journal.delete();
    });
    _writes = job.catchError((Object _) {});
    return job;
  }

  /// A flushed start record lets recovery distinguish an interrupted save
  /// from a confirmed failure. Only explicit failures are retried by the UI.
  Future<void> recordResult(Directory? directory, String id, String status, {String? reason}) {
    results[id] = status;
    if (reason == null) {
      failureReasons.remove(id);
    } else {
      failureReasons[id] = reason;
    }
    if (directory == null) return Future.value();
    final job = _writes.then((_) async {
      final entry = jsonEncode({
        'checkpoint': _checkpoint,
        'id': id,
        'result': status,
        'reason': ?reason,
      });
      // A leading newline also isolates an interrupted previous append.
      await File('${directory.path}/batch-session.json.results')
          .writeAsString('\n$entry\n', mode: FileMode.append, flush: true);
    });
    _writes = job.catchError((Object _) {});
    return job;
  }
}

/// Design travels between photos. Manually entered camera data belongs to its original photo.
EditDocument batchDesignForPhoto(
  EditDocument design, [
  EditDocument target = const EditDocument(),
]) {
  const photoOptions = {'exifOverrides', 'locationAddress', 'filterName'};
  return design.copyWith(
    modelOverride: target.modelOverride,
    parametersOverride: target.parametersOverride,
    xiaomiOptions: {
      for (final e in design.xiaomiOptions.entries)
        if (!photoOptions.contains(e.key)) e.key: e.value,
      for (final key in photoOptions)
        if (target.xiaomiOptions.containsKey(key))
          key: target.xiaomiOptions[key],
    },
    staruwPhotoValues:
        design.isStaruw &&
            design.packageId == target.packageId &&
            design.staruwReport['payloadDigest'] ==
                target.staruwReport['payloadDigest']
        ? target.staruwPhotoValues
        : {},
  );
}
