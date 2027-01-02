import 'dart:convert';
import 'dart:io';

import '../../domain/editing/parameter_icon_removal.dart';
import '../../domain/editing/watermark_style.dart';
import '../../platform/native_gateway.dart';
import '../storage/watermark_repository.dart';
import '../templates/watermark_package_builder.dart';

/// Recovery and compatibility writes for documents predating packaged styles.
final class EditorStorage {
  const EditorStorage(this.directory);
  final Directory directory;

  Future<void> restoreStyles(
    List<StylePreset> userStyles,
    WatermarkRepository watermarkRepository,
    List<Map<String, dynamic>> modelCatalog,
    NativeGateway native,
  ) async {
    final styles = File('${directory.path}/styles.json');
    final storedStyles = await _readJsonRecovery(
      styles,
      validate: (data) {
        if (data is! List) throw const FormatException('无效样式库');
        for (final item in data) {
          StylePreset.fromJson(Map<String, dynamic>.from(item as Map));
        }
      },
    );
    if (storedStyles != null) {
      final removed = await watermarkRepository.removedIds();
      final legacy = (storedStyles as List)
          .map((e) => StylePreset.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      for (final style in legacy) {
        if (style.factory ||
            style.id.startsWith('factory-') ||
            removed.contains(style.id) ||
            userStyles.any((s) => s.id == style.id)) {
          continue;
        }
        try {
          final pkg = await WatermarkPackageBuilder(
            watermarkRepository,
            modelCatalog,
            native: native,
          ).build(style);
          userStyles.add(await watermarkRepository.install(pkg, id: style.id));
        } catch (_) {
          userStyles.add(style);
        }
      }
    }
  }

  Future<void> removeParameterIcons(Set<String> removed) async {
    final folder = Directory('${directory.path}/drafts');
    final files = <File>[
      if (await folder.exists())
        ...await folder
            .list(followLinks: false)
            .where(
              (e) =>
                  e is File &&
                  (e.path.endsWith('.json') || e.path.endsWith('.json.bak')),
            )
            .cast<File>()
            .toList(),
      for (final suffix in ['', '.bak'])
        File('${directory.path}/styles.json$suffix'),
    ];
    for (final file in files) {
      if (!await file.exists()) continue;
      final original = await file.readAsString();
      dynamic data;
      try {
        data = jsonDecode(original);
      } on FormatException {
        continue;
      }
      final cleaned = jsonEncode(withoutParameterIcons(data, removed));
      if (cleaned == original) continue;
      final pending = File('${file.path}.icon-clean.tmp');
      try {
        await pending.writeAsString(cleaned, flush: true);
        await pending.rename(file.path);
      } finally {
        if (await pending.exists()) await pending.delete();
      }
    }
  }

  Future<dynamic> _readJsonRecovery(
    File file, {
    void Function(dynamic)? validate,
  }) async {
    for (final candidate in [file, File('${file.path}.bak')]) {
      try {
        if (await candidate.exists()) {
          final data = jsonDecode(await candidate.readAsString());
          validate?.call(data);
          return data;
        }
      } catch (_) {
        /* Try last complete backup. */
      }
    }
    return null;
  }
}
