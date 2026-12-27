import 'dart:async';
import 'dart:convert';

import 'package:watermark_engine/watermark_engine.dart';

import '../../protocol/staruw/contract.dart';
import '../batch/batch_photo_session.dart';
import '../editor/editor_controller.dart';

/// Owns the detached template and batch controllers. The main editor is
/// borrowed, never disposed here. Only the active one forwards changes.
class EditingWorkspace {
  EditingWorkspace({
    required this.photoEditor,
    required this.onChange,
    required this.onBatchSwitch,
    required this.errorText,
  }) {
    photoEditor.liveDraftReferences = () => [
      _session.toJson(),
      if (_templateEditor != null) _templateEditor!.history.toJson(),
    ];
    photoEditor.addListener(_editorChanged);
  }

  final EditorController photoEditor;
  final void Function() onChange;
  final void Function(String?) onBatchSwitch;
  final String Function(Object) errorText;
  final _session = BatchPhotoSession();
  BatchPhotoSession get session => _session;
  EditorController? _templateEditor, _batchEditor;
  StylePreset? _editingTemplate;
  String? _initialTemplate;
  Timer? _batchSaveTimer;
  int _batchRevision = -1;
  bool _switchingBatch = false, _openingTemplate = false, _disposed = false;

  EditorController get editor => _templateEditor ?? _batchEditor ?? photoEditor;
  EditorController? get templateEditor => _templateEditor;
  EditorController? get batchEditor => _batchEditor;
  StylePreset? get editingTemplate => _editingTemplate;
  bool get disposed => _disposed;
  bool get openingTemplate => _openingTemplate;
  bool get switchingBatch => _switchingBatch;
  bool get templateDirty =>
      _templateEditor != null &&
      _initialTemplate != jsonEncode(editor.document.toJson());

  EditorController _detached() => EditorController(
    native: photoEditor.native,
    testMode: photoEditor.testMode,
    writesDrafts: false,
    remembersDesign: false,
  );

  void cancelOpeningTemplate() => _openingTemplate = false;

  void _editorChanged() {
    if (_disposed) return;
    final active = _batchEditor;
    if (active != null &&
        !active.history.interacting &&
        active.revision != _batchRevision) {
      _batchRevision = active.revision;
      _session.histories[active.asset.id] = active.history;
      _session.results.remove(active.asset.id);
      _session.failureReasons.remove(active.asset.id);
      scheduleBatchSave();
    }
    onChange();
  }

  Future<bool> openTemplate(StylePreset style) async {
    staruwNeed(
      !style.document.staruwPreserved,
      'E_CAPABILITY',
      '此水印仅保留原包，可长按导出',
    );
    _openingTemplate = true;
    final next = _detached();
    try {
      await photoEditor.templatePreferences?.flush();
      if (_disposed || !_openingTemplate) {
        next.dispose();
        return false;
      }
      next.useXiaomiImageBlur = photoEditor.useXiaomiImageBlur;
      next.useXiaomiGlassWatermark = photoEditor.useXiaomiGlassWatermark;
      final document =
          await photoEditor.templatePreferences?.remembered(
            style.document.packageId.isEmpty
                ? style.id
                : style.document.packageId,
            style.document,
          ) ??
          style.document;
      await next.initializeTemplateFrom(photoEditor, document);
    } catch (_) {
      _openingTemplate = false;
      next.dispose();
      rethrow;
    }
    if (_disposed || !_openingTemplate) {
      next.dispose();
      return false;
    }
    _openingTemplate = false;
    editor.removeListener(_editorChanged);
    _templateEditor = next;
    _editingTemplate = style;
    _initialTemplate = jsonEncode(next.document.toJson());
    next.addListener(_editorChanged);
    return true;
  }

  void closeTemplate() {
    final old = _templateEditor;
    if (old == null) return;
    old.removeListener(_editorChanged);
    _templateEditor = null;
    _editingTemplate = null;
    old.dispose();
    editor.addListener(_editorChanged);
    _initialTemplate = null;
  }

  Future<void> saveTemplate() async {
    final style = _editingTemplate;
    if (style == null) throw const FormatException('未打开模板');
    await photoEditor.templatePreferences?.save(
      style.document.packageId.isEmpty ? style.id : style.document.packageId,
      editor.document,
    );
  }

  /// Resolve the template without changing the individual photo histories or
  /// the default for future imports. Only this export uses the chosen design.
  Future<EditDocument> batchExportDesign(StylePreset style) async {
    final design =
        await photoEditor.templatePreferences?.remembered(
          style.document.packageId.isEmpty
              ? style.id
              : style.document.packageId,
          style.document,
        ) ??
        style.document;
    if (design.staruwPreserved) {
      throw const FormatException('此水印不能用于照片');
    }
    return design.copyWith(enabled: true);
  }

  void scheduleBatchSave() {
    _batchSaveTimer?.cancel();
    _batchSaveTimer = Timer(const Duration(milliseconds: 400), () {
      flushBatch().catchError((Object e) {
        if (!_disposed) editor.inform('批量任务保存失败：${errorText(e)}');
      });
    });
  }

  Future<void> flushBatch() {
    _batchSaveTimer?.cancel();
    return _session.save(photoEditor.directory);
  }

  Future<void> saveBatchOnBackground() async {
    if (_session.photos.isEmpty) return;
    try {
      await flushBatch();
    } catch (error) {
      if (!_disposed) editor.inform('批量任务保存失败：${errorText(error)}');
    }
  }

  Future<void> editBatchPhoto(
    String id, {
    required bool collapse,
    required void Function() cancelInteraction,
  }) async {
    final photo = _session.photos.where((p) => p.id == id).firstOrNull;
    if (photo == null) throw const FormatException('批量照片不存在');
    if (_batchEditor?.asset.id == id) {
      if (collapse) _session.expanded = false;
      await flushBatch();
      return;
    }
    cancelInteraction();
    final previous = _batchEditor;
    final next = _detached();
    _switchingBatch = true;
    try {
      final history = _session.histories[id]!;
      await next.initializePhotoSessionFrom(photoEditor, photo, history);
      if (_disposed) {
        next.dispose();
        return;
      }
    } catch (_) {
      next.dispose();
      rethrow;
    } finally {
      _switchingBatch = false;
    }
    editor.removeListener(_editorChanged);
    _batchEditor = next;
    _batchRevision = next.revision;
    _session.histories[id] = next.history;
    _session.lastPhoto = id;
    if (collapse) _session.expanded = false;
    next.addListener(_editorChanged);
    onBatchSwitch(next.message);
    previous?.dispose();
    await flushBatch();
  }

  Future<void> finishBatchPhoto() async {
    await flushBatch();
    if (_disposed) return;
    final previous = _batchEditor!;
    previous.removeListener(_editorChanged);
    _batchEditor = null;
    previous.dispose();
    photoEditor.addListener(_editorChanged);
    onBatchSwitch(photoEditor.message);
  }

  void dispose() {
    _disposed = true;
    editor.removeListener(_editorChanged);
    _templateEditor?.dispose();
    _batchEditor?.dispose();
    _batchSaveTimer?.cancel();
    photoEditor.liveDraftReferences = null;
  }
}
