import 'dart:convert';
import 'dart:io';

import '../../domain/settings/ui_settings_store.dart';

/// File format, migration sources and atomic replacement live here. The
/// application owns validation and chooses the first usable candidate.
class FileUiSettingsStore implements UiSettingsStore {
  const FileUiSettingsStore(this.directory);
  final Directory directory;

  @override
  Stream<StoredUiSettings> candidates() async* {
    for (final name in [
      'ui-settings.json',
      'ui-settings.json.bak',
      'settings.json',
    ]) {
      final file = File('${directory.path}/$name');
      try {
        if (!await file.exists()) continue;

        final value = jsonDecode(await file.readAsString());
        if (value is Map<String, dynamic>) {
          yield (values: value, fromBackup: name == 'ui-settings.json.bak');
        }
      } on FileSystemException {
        continue;
      } on FormatException {
        continue;
      }
    }
  }

  @override
  Future<void> save(
    Map<String, dynamic> next, {
    required bool preserveBackup,
  }) async {
    await directory.create(recursive: true);
    final file = File('${directory.path}/ui-settings.json');
    final temp = File('${file.path}.tmp');
    final backup = File('${file.path}.bak');
    await temp.writeAsString(jsonEncode(next), flush: true);
    if (!preserveBackup && await file.exists()) {
      if (await backup.exists()) await backup.delete();
      await file.rename(backup.path);
    }
    try {
      await temp.rename(file.path);
    } catch (_) {
      if (!preserveBackup && await backup.exists()) {
        await backup.rename(file.path);
      }
      rethrow;
    }
  }
}
