import 'dart:convert';
import 'dart:io';

import '../../domain/batch/batch_state.dart';

/// One serialized checkpoint/journal writer per batch. The state is read at
/// execution time so successive asynchronous saves see the latest edits.
final class BatchSessionStore {
  Future<void> _writes = Future.value();
  int _checkpoint = 0;
  int _nextCheckpoint = 1;
  bool _preserveBackup = false;

  Future<void> load(Directory directory, BatchState state) async {
    final file = File('${directory.path}/batch-session.json');
    Object? failure;
    for (final candidate in [file, File('${file.path}.bak')]) {
      if (!await candidate.exists()) continue;
      try {
        final data = jsonDecode(await candidate.readAsString()) as Map;
        final loaded = BatchState.fromJson(data);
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
        state.restore(loaded);
        return;
      } catch (error) {
        failure = error;
      }
    }
    if (failure != null) throw const FormatException('无法读取已保存的批量任务');
  }

  Future<void> save(Directory? directory, BatchState state) {
    if (directory == null) return Future.value();
    final job = _writes.then((_) async {
      final file = File('${directory.path}/batch-session.json');
      final temp = File('${file.path}.tmp');
      final next = _nextCheckpoint;
      await temp.writeAsString(
        jsonEncode({...state.toJson(), 'checkpoint': next}),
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
  Future<void> recordResult(
    Directory? directory,
    String id,
    String status, {
    String? reason,
  }) {
    if (directory == null) return Future.value();
    final job = _writes.then((_) async {
      final entry = jsonEncode({
        'checkpoint': _checkpoint,
        'id': id,
        'result': status,
        'reason': ?reason,
      });
      // A leading newline also isolates an interrupted previous append.
      await File(
        '${directory.path}/batch-session.json.results',
      ).writeAsString('\n$entry\n', mode: FileMode.append, flush: true);
    });
    _writes = job.catchError((Object _) {});
    return job;
  }
}
