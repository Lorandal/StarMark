import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Size;

import '../../rendering/watermark_motion.dart';

/// Materializes the layer order and deduplicated sprite sheets used by
/// Android's Live photo encoder. The caller owns the temporary directory.
extension MotionExport on WatermarkMotion {
  Future<Map<String, dynamic>> exportPlan(
    Directory dir,
    void Function(Canvas, Size, String) paintPlate,
  ) async {
    await dir.create();
    final result = <Map<String, dynamic>>[];
    final scale = math.min(1.0, 2160 / canvas.longestSide);
    final w = math.max(1, (canvas.width * scale).round()),
        h = math.max(1, (canvas.height * scale).round());
    final files = <MotionPart, String>{};
    for (final group in assets.order) {
      if (group == 'src_img') {
        result.add({'photo': true});
      } else if (group == 'background' || group == 'static_content') {
        final recorder = ui.PictureRecorder();
        paintPlate(Canvas(recorder), Size(w.toDouble(), h.toDouble()), group);
        final picture = recorder.endRecording();
        try {
          final image = await picture.toImage(w, h);
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            final name = 'plate${result.length}.png';
            await File('${dir.path}/$name').writeAsBytes(
              bytes.buffer.asUint8List(
                bytes.offsetInBytes,
                bytes.lengthInBytes,
              ),
            );
            result.add({'file': name});
          } finally {
            image.dispose();
          }
        } finally {
          picture.dispose();
        }
      } else {
        for (final l in layers.where((l) => l.layer == group)) {
          final parts = <Map<String, dynamic>>[];
          for (final p in l.track.parts) {
            if (!files.containsKey(p)) {
              final name = 'sheet${files.length}.webp';
              await File('${dir.path}/$name').writeAsBytes(p.bytes);
              files[p] = name;
            }
            parts.add({
              'file': files[p],
              'first': p.first,
              'count': p.count,
              'columns': p.columns,
            });
          }
          final r = l.rect;
          result.add({
            'parts': parts,
            'frames': l.track.frames,
            'rect': [
              r.left / canvas.width,
              r.top / canvas.height,
              r.width / canvas.width,
              r.height / canvas.height,
            ],
            'opacity': opacity,
            'mode': assets.mode,
            'fit': assets.fit,
            'durationMs': assets.durationMs,
          });
        }
      }
    }
    return {'layers': result};
  }
}
