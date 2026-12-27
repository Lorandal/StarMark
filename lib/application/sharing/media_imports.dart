import 'dart:typed_data';

import 'package:watermark_engine/watermark_engine.dart';

import '../../domain/editing/photo_asset.dart';
import '../../domain/editing/reversible_edit.dart';
import '../batch/batch_photo_session.dart';
import '../editor/editor_controller.dart';
import '../settings/ui_settings.dart';

/// Both the Android share sheet and in-app picker commit their assets here.
/// Navigation and transient UI progress are left to the calling surface.
class MediaImports {
  MediaImports({
    required this.photoEditor,
    required this.currentEditor,
    required this.templateEditor,
    required BatchPhotoSession session,
    required this.preferences,
    required this.flushBatch,
    required this.publish,
  }) : _session = session;

  final EditorController photoEditor;
  final EditorController Function() currentEditor;
  final EditorController? Function() templateEditor;
  final BatchPhotoSession _session;
  final UiSettings preferences;
  final Future<void> Function() flushBatch;
  final void Function() publish;
  EditorController get editor => currentEditor();
  List<Map<String, dynamic>> parameterIcons = [];

  Future<void> finishParameterIconDeletion() async {
    await photoEditor.resetDeletedParameterIcons();
    await templateEditor()?.resetDeletedParameterIcons(persist: false);
  }

  Future<void> loadParameterIcons() async {
    if (photoEditor.directory == null) return;
    parameterIcons = await photoEditor.parameterIconLibrary.list(
      sources: [
        photoEditor.history.toJson(),
        if (templateEditor() != null) templateEditor()!.history.toJson(),
        ...photoEditor.drafts,
        for (final style in photoEditor.userStyles) style.document.toJson(),
      ],
    );
    publish();
  }

  Future<void> applyParameterIconSetting(Map<String, dynamic> settings) async {
    await photoEditor.setGlobalParameterIcon(
      enabled: settings['replaceDefaultParameterIcon'] == true,
      asset: settings['defaultParameterIcon'] as String,
      shape: settings['defaultParameterIconShape'] as String,
    );
  }

  Future<void> useSharedAsset(String target, Map picked) async {
    switch (target) {
      case 'icon':
        await importParameterIcon(picked, select: false);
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
          await finishParameterIconDeletion();
          if (kind == 'staruwImage') {
            await editor.importStaruwImage(key, sharedFile: picked);
          } else {
            await editor.importRegionImage(key, sharedFile: picked);
          }
          await loadParameterIcons();
        }
    }
  }

  Future<void> importParameterIcon(Map picked, {required bool select}) async {
    final bytes = picked['bytes'];
    if (bytes is! Uint8List) throw const FormatException('图片无法读取');
    await finishParameterIconDeletion();
    final asset = await photoEditor.parameterIconLibrary.importBytes(
      bytes,
      picked['title'] as String? ?? '自定义图标',
    );
    await loadParameterIcons();
    if (select) await preferences.update({'defaultParameterIcon': asset});
  }

  Future<void> openImportedPhoto(
    PhotoAsset photo, {
    required bool inEditor,
  }) async {
    if (inEditor) {
      await editor.finishPhotoEditing();
    } else {
      await editor.saveDraft();
      if (editor.saveStatus == '保存失败') {
        throw const FormatException('草稿保存失败，请重试');
      }
    }
    await editor.setAsset(photo);
  }

  Future<void> addImportedBatch(List<PhotoAsset> photos) async {
    for (final photo in photos) {
      if (!_session.histories.containsKey(photo.id)) {
        _session.defaultDesign ??= batchDesignForPhoto(photoEditor.document);
        _session.histories[photo.id] = EditHistory(
          restoreKnownEdit(photo.restoredDocument, photoEditor.allStyles) ??
              _session.defaultDesign!,
        );
        _session.photos.add(photo);
      }
      _session.selected.add(photo.id);
    }
    if (photos.isNotEmpty) await flushBatch();
  }
}
