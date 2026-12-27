import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:watermark_engine/watermark_engine.dart';

import '../../rendering/watermark_renderer.dart';
import '../editor/editor_controller.dart';
import '../exporting/batch_export_runner.dart';

/// Render with the editor's normal resource resolution and layout without
/// changing the active photo, persisting a draft or writing to the gallery.
Future<Uint8List?> renderBatchExportPreview(
  EditorController source,
  ExportItem item,
  bool Function() current,
) async {
  final preview = EditorController(
    native: source.native,
    testMode: source.testMode,
    writesDrafts: false,
    remembersDesign: false,
  );
  try {
    await preview.initializePhotoSessionFrom(
      source,
      item.photo,
      EditHistory(item.style),
    );
    if (!current()) return null;
    final layout = preview.renderLayout;
    final scale = math.min(1.0, 1080 / math.max(layout.width, layout.height));
    final width = math.max(1, (layout.width * scale).round());
    final height = math.max(1, (layout.height * scale).round());
    final painter = WatermarkPainter(
      preview.renderDocument,
      preview.renderAsset,
      preview.renderAssets!,
    );
    final recorder = ui.PictureRecorder();
    painter.paint(
      ui.Canvas(recorder),
      ui.Size(width.toDouble(), height.toDouble()),
    );
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width, height);
      try {
        if (!current()) return null;
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw const FormatException('无法生成预览');
        return Uint8List.sublistView(data);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    preview.dispose();
  }
}
