import '../../domain/settings/ui_settings_store.dart';

bool validExportPercent(Object? value) =>
    value is int && value >= 1 && value <= 100;

/// Settings are serialized here so two simultaneous selections cannot both
/// derive their new state from the same stale snapshot.
class UiSettings {
  UiSettings({
    required this.store,
    required this.defaultIcon,
    required this.validIconId,
    required this.removedIcon,
    required this.ensureIcon,
    required this.applyToEditor,
    required this.publish,
    this.allowInMemory = false,
  });

  final UiSettingsStore? Function() store;
  final String defaultIcon;
  final bool Function(String) validIconId;
  final bool Function(String) removedIcon;
  final Future<void> Function(String) ensureIcon;
  final Future<void> Function(Map<String, dynamic>) applyToEditor;
  final void Function() publish;
  final bool allowInMemory;
  static const _recentStyleLimit = 8;
  static const _glassModes = {'auto', 'frost', 'glass', 'miuix', 'off'};
  Map<String, dynamic> get values => Map.unmodifiable(_settings);

  Future<void> _settingsTail = Future.value();
  late Map<String, dynamic> _settings = {
    'theme': 'system',
    'glass': true,
    'glassMode': 'auto',
    'glassWatermark': false,
    'xiaomiImageBlur': true,
    'reduceMotion': false,
    'staticPhotoExport': false,
    'exportQualityPercent': 100,
    'exportSizePercent': 100,
    'exportEmbedOriginal': true,
    'exportPresets': <Map<String, dynamic>>[],
    'favoriteStyles': <String>[],
    'recentStyles': <String>[],
    'autoRemoveWatermark': false,
    'replaceDefaultParameterIcon': false,
    'defaultParameterIcon': defaultIcon,
    'defaultParameterIconShape': 'square',
  };

  Future<void> restore({required bool dark}) async {
    final source = store();
    if (source == null) return;
    await for (final candidate in source.candidates()) {
      try {
        final raw = {...candidate.values};
        if (!raw.containsKey('theme') && raw['dark'] is bool) {
          raw['theme'] = raw['dark'] == true ? 'dark' : 'light';
        }
        final next = _validatedSettings({
          for (final key in _settings.keys)
            if (raw.containsKey(key)) key: raw[key],
        });
        _settings = next;
        final storedRecent = raw['recentStyles'];
        if (storedRecent is List &&
            storedRecent.length != (next['recentStyles'] as List).length) {
          try {
            await update(
              {},
              derive: () => {'recentStyles': _settings['recentStyles']},
              preserveBackup: candidate.fromBackup,
            );
          } on Exception {
            // Retain normalized preferences when migration cannot write.
          }
        }
        await applyToEditor(next);
        publish();
        return;
      } catch (_) {
        // A complete backup remains usable after interrupted writes.
      }
    }
    if (dark) _settings['theme'] = 'dark';
    publish();
  }

  Future<void> toggleFavorite(String id) => update(
    {},
    derive: () {
      final favorites = List<String>.from(_settings['favoriteStyles'] as List);
      if (!favorites.remove(id)) favorites.insert(0, id);
      return {'favoriteStyles': favorites};
    },
  );

  Future<void> removeStyles(Iterable<String> removed) => update(
    {},
    derive: () => {
      for (final key in ['favoriteStyles', 'recentStyles'])
        key: (_settings[key] as List)
            .where((id) => !removed.contains(id))
            .toList(),
    },
  );

  Map<String, dynamic> _validatedSettings(Map<String, dynamic> patch) {
    if (patch.keys.any((key) => !_settings.containsKey(key)) ||
        ['favoriteStyles', 'recentStyles'].any(
          (key) =>
              patch.containsKey(key) &&
              !(patch[key] is List &&
                  (patch[key] as List).every(
                    (id) => id is String && id.isNotEmpty,
                  )),
        ) ||
        (patch.containsKey('exportPresets') &&
            !(patch['exportPresets'] is List &&
                (patch['exportPresets'] as List).every(
                  (row) =>
                      row is Map &&
                      row['name'] is String &&
                      (row['name'] as String).trim().isNotEmpty &&
                      (row['name'] as String).length <= 40 &&
                      validExportPercent(row['quality']) &&
                      validExportPercent(row['size']),
                ))) ||
        ['exportQualityPercent', 'exportSizePercent'].any(
          (key) => patch.containsKey(key) && !validExportPercent(patch[key]),
        ) ||
        (patch.containsKey('theme') &&
            !{'system', 'light', 'dark'}.contains(patch['theme'])) ||
        (patch.containsKey('glassMode') &&
            !_glassModes.contains(patch['glassMode'])) ||
        (patch.containsKey('defaultParameterIcon') &&
            (patch['defaultParameterIcon'] is! String ||
                !validIconId(patch['defaultParameterIcon']))) ||
        (patch.containsKey('defaultParameterIconShape') &&
            !{
              'square',
              'circle',
            }.contains(patch['defaultParameterIconShape'])) ||
        [
          'glass',
          'glassWatermark',
          'xiaomiImageBlur',
          'reduceMotion',
          'staticPhotoExport',
          'exportEmbedOriginal',
          'autoRemoveWatermark',
          'replaceDefaultParameterIcon',
        ].any((key) => patch.containsKey(key) && patch[key] is! bool)) {
      throw const FormatException('无效界面设置');
    }
    final result = {..._settings, ...patch};
    final recent = patch['recentStyles'];
    if (recent is List) {
      final seen = <String>{};
      result['recentStyles'] = recent
          .cast<String>()
          .where(seen.add)
          .take(_recentStyleLimit)
          .toList();
    }
    if (removedIcon(result['defaultParameterIcon'])) {
      result['defaultParameterIcon'] = defaultIcon;
    }
    if (patch.containsKey('glass') && !patch.containsKey('glassMode')) {
      result['glassMode'] = patch['glass'] == false ? 'off' : 'auto';
    }
    if (patch.containsKey('glassMode')) {
      result['glass'] = patch['glassMode'] != 'off';
    }
    return result;
  }

  Future<void> rememberAppliedStyle(String id) => update(
    {},
    derive: () => {
      'recentStyles': [id, ...(_settings['recentStyles'] as List)],
    },
  );

  Future<void> update(
    Map<String, dynamic> values, {
    Map<String, dynamic> Function()? derive,
    bool preserveBackup = false,
  }) async {
    final job = _settingsTail.then((_) async {
      final patch = derive?.call() ?? values;
      final next = _validatedSettings(patch);
      final preferenceOnly =
          patch.isNotEmpty &&
          patch.keys.every(
            const {
              'exportQualityPercent',
              'exportSizePercent',
              'exportEmbedOriginal',
              'exportPresets',
              'favoriteStyles',
              'recentStyles',
            }.contains,
          );
      final target = store();
      if (target == null && !allowInMemory) throw StateError('应用存储不可用');
      if (!preferenceOnly &&
          (next['replaceDefaultParameterIcon'] == true ||
              patch.containsKey('defaultParameterIcon'))) {
        if (target == null) throw StateError('应用存储不可用');
        await ensureIcon(next['defaultParameterIcon'] as String);
      }
      if (target != null) {
        await target.save(next, preserveBackup: preserveBackup);
      }
      _settings = next;
      if (!preferenceOnly) {
        await applyToEditor(next);
      }
      publish();
    });
    _settingsTail = job.catchError((Object _) {});
    await job;
  }
}
