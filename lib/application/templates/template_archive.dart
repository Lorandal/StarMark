import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:watermark_engine/watermark_engine.dart';
import '../editor/editor_controller.dart';
import '../../rendering/watermark_renderer.dart';
import 'template_transfer.dart';
import '../../infrastructure/storage/template_preferences.dart';

export 'template_transfer.dart';

/// Connects a live editor to the transfer use case. Resolves its storage and
/// preferences lazily because the editor can still be initializing at creation.
final class TemplateArchive extends TemplateTransfer {
  TemplateArchive(EditorController editor)
    : super(
        native: editor.native,
        repository: () =>
            editor.directory == null ? null : editor.watermarkRepository,
        catalog: () => editor.modelCatalog,
        remembered: (id, original) async =>
            editor.templatePreferences?.remembered(id, original),
        preview: (doc) => _preview(editor, doc),
        persist: editor.persistStyles,
        inform: editor.inform,
      );

  static Future<Uint8List> _preview(
    EditorController editor,
    EditDocument document,
  ) async {
    final detached = EditorController(
      testMode: editor.testMode,
      native: editor.native,
      writesDrafts: false,
      remembersDesign: false,
    );
    try {
      final clean = document.copyWith(
        staruwPhotoValues: const {},
        modelOverride: '',
        parametersOverride: '',
        xiaomiOptions: document.isStaruw
            ? const {}
            : Map<String, dynamic>.from(
                TemplatePreferences.capture(document)['xiaomiOptions'] as Map,
              ),
      );
      await detached.initializeTemplateFrom(editor, clean);
      await detached.prepareResources();
      final layout = detached.renderLayout,
          scale =
              480 /
              (layout.width > layout.height ? layout.width : layout.height);
      final width = (layout.width * scale).round().clamp(1, 480),
          height = (layout.height * scale).round().clamp(1, 480);
      final recorder = ui.PictureRecorder();
      WatermarkPainter(
        detached.renderDocument,
        detached.renderAsset,
        detached.renderAssets!,
      ).paint(
        ui.Canvas(recorder),
        ui.Size(width.toDouble(), height.toDouble()),
      );
      final picture = recorder.endRecording();
      ui.Image? image;
      try {
        image = await picture.toImage(width, height);
        return (await image.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
      } finally {
        image?.dispose();
        picture.dispose();
      }
    } finally {
      detached.dispose();
    }
  }
}
