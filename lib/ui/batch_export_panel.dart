import 'dart:typed_data';

import 'package:watermark_engine/watermark_engine.dart';

import '../application/batch/batch_export_preview.dart';
import '../application/editor/editor_controller.dart';
import '../application/exporting/batch_export_runner.dart';

/// Transient export choices. Never serialize these into the batch draft.
class BatchExportPanel {
  BatchExportPanel(this.runner, this.publish);

  static const none = StylePreset(
    'none',
    '无水印',
    '',
    EditDocument(enabled: false),
  );
  final BatchExportRunner runner;
  final void Function() publish;
  bool visible = false;
  bool unified = false;
  bool _awaitingResult = false;
  StylePreset? _choice;
  EditDocument? _design;
  String? _previewId;
  Uint8List? _bytes;
  String? _error;
  int _revision = 0;
  Future<void> _rendering = Future.value();

  bool get previewing => _previewId != null;
  bool get hasChoice => _choice != null;
  Map<String, dynamic> snapshot({required bool editing}) => {
    'showExport': visible && editing,
    'mode': unified ? 'unified' : 'each',
    'unifiedId': _choice?.id,
    'unifiedTitle': _choice?.title,
    'previewId': _previewId,
    'previewBytes': _bytes,
    'previewError': _error,
  };

  void open() {
    if (!visible && !runner.running && !_awaitingResult) runner.reset();
    _awaitingResult = false;
    visible = true;
  }

  void dismiss() {
    visible = false;
    clearPreview();
    _awaitingResult = runner.running;
    if (_awaitingResult) return;
    unified = false;
    _design = null;
    _choice = null;
  }

  void selectMode(Object? mode) {
    if (mode != 'each' && mode != 'unified') {
      throw const FormatException('无效的水印选项');
    }
    clearPreview();
    unified = mode == 'unified';
  }

  void confirm(StylePreset style, EditDocument design) {
    clearPreview();
    _choice = style;
    _design = design;
    unified = true;
    visible = true;
  }

  EditDocument? get design {
    if (!unified) return null;
    if (_design == null) throw const FormatException('请先选择水印');
    return _design;
  }

  void clearPreview() {
    _revision++;
    _previewId = null;
    _bytes = null;
    _error = null;
  }

  void preview(EditorController source, String? id) {
    clearPreview();
    if (id == null) return;
    final session = runner.session;
    if (!visible || !session.selected.contains(id)) {
      throw const FormatException('请先选择要预览的照片');
    }
    final item = session.exportItem(
      session.photos.firstWhere((p) => p.id == id),
      design,
    );
    _previewId = id;
    final revision = _revision;
    bool current() => revision == _revision;
    // A fast swipe can request several photos. Decode at most one at a time
    // and skip requests superseded before their turn.
    _rendering = _rendering.then((_) async {
      if (!current()) return;
      try {
        final bytes = await renderBatchExportPreview(source, item, current);
        if (current()) _bytes = bytes;
      } catch (_) {
        if (current()) _error = '无法生成预览，请检查照片或水印';
      }
      if (current()) publish();
    });
  }
}
