import '../../domain/editing/builtin_emblems.dart';
import '../../domain/region_asset_id.dart';
import '../../domain/settings/ui_settings_store.dart';
import '../../infrastructure/storage/ui_settings_store.dart';
import '../editor/editor_controller.dart';
import 'ui_settings.dart';

/// Resolve storage at use time. The host may attach before editor initialization.
UiSettings editorSettings(
  EditorController photoEditor, {
  required Future<void> Function(Map<String, dynamic>) applyToEditor,
  required void Function() publish,
  UiSettingsStore? Function()? store,
}) => UiSettings(
  store:
      store ??
      (() => photoEditor.directory == null
          ? null
          : FileUiSettingsStore(photoEditor.directory!)),
  defaultIcon: builtinEmblems.first['asset']!,
  validIconId: isRegionAssetId,
  removedIcon: (id) =>
      photoEditor.directory != null &&
      photoEditor.parameterIconLibrary.removed.contains(id),
  ensureIcon: (id) => photoEditor.parameterIconLibrary.ensureAsset(id),
  applyToEditor: applyToEditor,
  publish: publish,
  allowInMemory: photoEditor.testMode,
);
