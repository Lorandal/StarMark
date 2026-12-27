import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:watermark_engine/watermark_engine.dart';
import '../../platform/native_gateway.dart';
import 'high_resolution_export.dart';
import '../../rendering/watermark_renderer.dart';
import 'motion_export.dart';

/// Renders decoration layers and owns every temporary file until the native
/// save completes. The photo itself is always composed from the original.
final class ExportWriter {
  const ExportWriter(this.gateway);
  final NativeGateway gateway;

  Future<Map<String, dynamic>> write({
    required Directory directory,
    required WatermarkPainter painter,
    required CanvasLayout originalLayout,
    required CanvasLayout layout,
    required String sourcePath,
    required Map? features,
    required bool tiled,
    required bool requiresHdr,
    required bool preserveMotion,
    required bool embedOriginal,
    required bool privateCopy,
    required int qualityPercent,
    required int sizePercent,
    required bool Function() cancelled,
    required void Function() beforeSave,
  }) async {
    final a = painter.asset, d = painter.document;
    final native = painter.images.xiaomi;
    ui.Image? output;
    ui.Picture? recording;
    File? temp, hdrMask, photoBackground, motionFrame;
    Directory? motionDir;
    TiledDecorationExport? tiledExport;
    try {
      final recorder = ui.PictureRecorder(), canvas = ui.Canvas(recorder);
      painter.paintDecorationLayer(
        canvas,
        ui.Size(layout.width.toDouble(), layout.height.toDouble()),
      );
      recording = recorder.endRecording();
      if (tiled) {
        ui.Picture? backgroundPicture;
        try {
          if (features?['sourceHasAlpha'] == true) {
            final backgroundRecorder = ui.PictureRecorder();
            painter.paintBackgroundLayer(
              ui.Canvas(backgroundRecorder),
              ui.Size(layout.width.toDouble(), layout.height.toDouble()),
            );
            backgroundPicture = backgroundRecorder.endRecording();
          }
          tiledExport = await TiledDecorationExport.create(
            parent: directory,
            width: layout.width,
            height: layout.height,
            decoration: recording,
            background: backgroundPicture,
            includePreview:
                qualityPercent == 100 &&
                (requiresHdr ||
                    !const {
                      'sdr_jpeg',
                      'sdr_png',
                      'sdr_webp',
                    }.contains(features?['hdrStatus'])),
            onProgress: (done, total) {
              if (cancelled()) throw StateError('导出已取消');
            },
          );
          temp = tiledExport.manifest;
        } finally {
          backgroundPicture?.dispose();
        }
      } else {
        output = await recording.toImage(layout.width, layout.height);
        temp = File(
          '${directory.path}/export-${DateTime.now().microsecondsSinceEpoch}.rgba',
        );
        await _writeExportPixels(output, temp);
        output.dispose();
        output = null;
      }
      recording.dispose();
      recording = null;

      if (!tiled && features?['sourceHasAlpha'] == true) {
        photoBackground = File('${temp.path}.background.png');
        await _paintPng(
          photoBackground,
          layout.width,
          layout.height,
          painter.paintBackgroundLayer,
        );
      }
      if (requiresHdr) {
        final factor = math.min(
          1.0,
          1024 / math.max(layout.width, layout.height),
        );
        final maskWidth = math.max(1, (layout.width * factor).round());
        final maskHeight = math.max(1, (layout.height * factor).round());

        hdrMask = File('${temp.path}.mask.png');
        await _paintPng(
          hdrMask,
          maskWidth,
          maskHeight,
          painter.paintPhotoContribution,
        );
      }
      final hasFrame =
          originalLayout.photoX != 0 ||
          originalLayout.photoY != 0 ||
          originalLayout.photoWidth != originalLayout.width ||
          originalLayout.photoHeight != originalLayout.height;
      final live = preserveMotion && (a.live || features?['live'] == true);
      final animation = live ? native?.motion : null;
      Map<String, dynamic>? motionPlan;
      if (animation != null &&
          (!animation.manualOnly || d.xiaomiOptions['motionEnabled'] == true)) {
        motionDir = Directory('${temp.path}.motion');
        try {
          motionPlan = await animation.exportPlan(
            motionDir,
            native!.paintMotionPlate,
          );
        } catch (error) {
          debugPrint('生成动态水印失败 $error');
          throw PlatformException(
            code: 'motion_export',
            message: '动态水印导出失败，请选择静态照片导出后重试',
          );
        }
      }
      final motionLayout =
          motionPlan != null || (sizePercent < 100 && live && hasFrame)
          ? originalLayout
          : null;
      if (motionPlan == null &&
          motionLayout != null &&
          math.max(layout.width, layout.height) <
              math.min(
                2160,
                math.max(motionLayout.width, motionLayout.height),
              )) {
        // Motion playback has its own resolution. A small JPEG cover cannot
        // supply the exterior material of a much larger playback frame.
        final factor = math.min(
          1.0,
          2160 / math.max(motionLayout.width, motionLayout.height),
        );
        final w = math.max(1, (motionLayout.width * factor).round());
        final h = math.max(1, (motionLayout.height * factor).round());

        motionFrame = File('${temp.path}.motion-frame.png');
        await _paintPng(motionFrame, w, h, painter.paintDecorationLayer);
      }
      beforeSave();
      return Map<String, dynamic>.from(
        (await gateway.request(NativeOperation.saveJpeg, {
          'path': temp.path,
          'pixelFormat': tiled ? 'tiled-png' : 'rgba8888',
          'photoLayerSeparated': true,
          'linearComposition': painter.images.scene != null,
          'photoBackgroundPath': ?photoBackground?.path,
          'width': layout.width,
          'height': layout.height,
          'sourcePath': sourcePath,
          'sourceName': ?a.originalName,
          'photoX': layout.photoX,
          'photoY': layout.photoY,
          'photoWidth': layout.photoWidth,
          'photoHeight': layout.photoHeight,
          'sourceOrientation': a.orientation,
          'hdrMaskPath': ?hdrMask?.path,
          'hdrExpected': requiresHdr,
          'preserveMotion': preserveMotion,
          'embedOriginal': embedOriginal && !privateCopy,
          if (privateCopy) 'privateCopy': true,
          if (embedOriginal && !privateCopy)
            'documentJson': jsonEncode(d.toJson()),
          'quality': qualityPercent,
          if (motionLayout != null)
            'motionGeometry': [
              motionLayout.width,
              motionLayout.height,
              motionLayout.photoX,
              motionLayout.photoY,
              motionLayout.photoWidth,
              motionLayout.photoHeight,
            ],
          'motionFramePath': ?motionFrame?.path,
          'motionPlan': ?motionPlan,
        }))!,
      );
    } finally {
      output?.dispose();
      recording?.dispose();
      if (tiledExport != null) {
        try {
          await tiledExport.dispose();
        } on FileSystemException catch (error) {
          debugPrint('清理导出分块失败：$error');
        }
      } else {
        await _removeExportFile(temp);
      }
      await _removeExportFile(hdrMask);
      await _removeExportFile(photoBackground);
      await _removeExportFile(motionFrame);
      if (motionDir != null) {
        try {
          if (await motionDir.exists()) {
            await motionDir.delete(recursive: true);
          }
        } on FileSystemException catch (error) {
          debugPrint('清理水印动效缓存失败 $error');
        }
      }
    }
  }

  Future<void> _paintPng(
    File target,
    int width,
    int height,
    void Function(ui.Canvas, ui.Size) paint,
  ) async {
    final recorder = ui.PictureRecorder();
    paint(ui.Canvas(recorder), ui.Size(width.toDouble(), height.toDouble()));
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width, height);
      try {
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await target.writeAsBytes(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  static Future<void> _removeExportFile(File? file) async {
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (error) {
      debugPrint('清理导出缓存失败：$error');
    }
  }

  Future<void> _writeExportPixels(ui.Image image, File target) async {
    // Keep the full-resolution buffer out of the native JPEG/EXIF await scope.
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (bytes == null) throw StateError('导出像素读取失败');
    await target.writeAsBytes(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
  }
}
