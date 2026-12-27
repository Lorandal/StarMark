import 'dart:io';

import '../../domain/batch/batch_state.dart';
import '../../infrastructure/batch/batch_session_store.dart';

export '../../domain/batch/batch_state.dart';

/// Session facade. The state survives storage failures and remains usable
/// in memory while the native storage directory is unavailable.
class BatchPhotoSession extends BatchState {
  final _store = BatchSessionStore();

  Future<void> load(Directory directory) => _store.load(directory, this);
  Future<void> save(Directory? directory) => _store.save(directory, this);

  Future<void> recordResult(
    Directory? directory,
    String id,
    String status, {
    String? reason,
  }) {
    setResult(id, status, reason: reason);
    return _store.recordResult(directory, id, status, reason: reason);
  }
}
