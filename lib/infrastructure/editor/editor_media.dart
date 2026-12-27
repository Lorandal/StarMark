import 'dart:math' as math;
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../platform/native_gateway.dart';
import '../../domain/editing/photo_asset.dart';
import 'high_resolution_export.dart';
import '../../domain/editing/photo_export_options.dart';

/// Native media and picker protocol. No dependency on UI or edit history.
final class EditorMedia {
  EditorMedia(this.native);
  final NativeGateway native;
  Directory? directory;
  bool useXiaomiImageBlur = true;
  bool useXiaomiGlassWatermark = false;

  Future<Directory> appDirectory() async =>
      Directory((await native.request(NativeOperation.directory))!);

  Future<Map?> pickRegionImage() =>
      native.request(NativeOperation.pickRegionImage);
  Future<Map?> pickFont() => native.request(NativeOperation.pickFont);
  Future<List?> fonts() => native.request(NativeOperation.fonts);
  Future<Map<String, dynamic>> prepareFont(String id) async =>
      Map<String, dynamic>.from(
        (await native.request(NativeOperation.prepareFont, {'id': id}))!,
      );

  Future<Map?> features(String sourcePath) =>
      native.request(NativeOperation.photoFeatures, {'path': sourcePath});

  Future<Map<String, String>> lunar(int year, int month, int day) async {
    final result = await native.request(NativeOperation.dateLunar, {
      'year': year,
      'month': month,
      'day': day,
    });
    if (result == null) throw const FormatException('无法计算照片的农历日期');
    return result.map((key, value) => MapEntry('$key', '$value'));
  }

  Future<List<PhotoAsset>> pickPhotos({
    required bool multiple,
    required bool autoRemoveWatermark,
  }) async {
    final rows = await native.request(NativeOperation.pickPhotos, {
      'multiple': multiple,
      'autoRemoveWatermark': autoRemoveWatermark,
    });
    return rows
            ?.map(
              (e) => PhotoAsset.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList() ??
        [];
  }

  Future<PhotoAsset> withEquivalentFocalLength(PhotoAsset photo) async {
    var preparedPhoto = photo;
    if (!photo.sample && photo.metadata.focal35mm <= 0) {
      try {
        final metadata = await native.request(NativeOperation.photoMetadata, {
          'path': photo.path,
        });
        final equivalent = metadata?['focal35mm'];
        if (equivalent is num && equivalent.isFinite && equivalent > 0) {
          preparedPhoto = PhotoAsset.fromJson({
            ...photo.toJson(),
            'metadata': {
              ...photo.metadata.toJson(),
              'focal35mm': equivalent.toDouble(),
            },
          });
        }
      } catch (_) {
        // Legacy drafts remain usable if their private original is missing or
        // unreadable. Only a real equivalent EXIF tag upgrades stored metadata.
      }
    }

    return preparedPhoto;
  }

  Future<ui.Image> decode(String path, {bool bundled = false}) async {
    final buffer = bundled
        ? await ui.ImmutableBuffer.fromAsset(path)
        : await ui.ImmutableBuffer.fromFilePath(path);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final factor = math.min(
        1.0,
        previewMaxEdge / math.max(descriptor.width, descriptor.height),
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * factor).round()),
        targetHeight: math.max(1, (descriptor.height * factor).round()),
      );
      return (await codec.getNextFrame()).image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  Future<ui.Image> decodeTemporary(String path) async {
    try {
      return await decode(path);
    } finally {
      try {
        await File(path).delete();
      } on FileSystemException catch (error) {
        debugPrint('清理模糊背景缓存失败：$error');
      }
    }
  }

  Future<(String?, bool)> requestBlur(
    Map<String, dynamic> args,
    String? tone, {
    bool glass = false,
    bool custom = false,
  }) async {
    final width = (args['width'] as num).toInt();
    final height = (args['height'] as num).toInt();
    final factor = math.min(1.0, previewMaxEdge / math.max(width, height));
    args = {
      ...args,
      'width': math.max(1, (width * factor).round()),
      'height': math.max(1, (height * factor).round()),
    };
    if (useXiaomiGlassWatermark && glass && tone != null) {
      try {
        final path = await native.request(NativeOperation.xiaomiGlass, {
          ...args,
          'tone': tone,
        });
        if (path != null) return (path, true);
      } on PlatformException catch (_) {
        // Vendor rendering failure falls back to the original blur background.
      } on MissingPluginException catch (_) {
        // Portable packages also work on devices without the vendor bridge.
      }
    }
    if (useXiaomiImageBlur && tone != null) {
      try {
        final path = await native.request(NativeOperation.xiaomiBlur, {
          ...args,
          'tone': tone,
          'custom': custom,
        });
        if (path != null) return (path, !custom);
      } on PlatformException catch (_) {
        // An unavailable vendor GPU implementation must not block export.
      } on MissingPluginException catch (_) {
        // The bridge may be unavailable in previews/tests or older builds.
      }
    }
    return (await native.request(NativeOperation.blur, args), false);
  }

  Future<String> nativeSource(PhotoAsset photo) async {
    if (!photo.sample) return photo.path;
    if (directory == null) throw StateError('应用存储不可用');
    final extension = photo.path.split('.').last.toLowerCase();
    final file = File('${directory!.path}/sample-${photo.id}.$extension');
    if (!await file.exists()) {
      await file.writeAsBytes(
        (await rootBundle.load(photo.path)).buffer.asUint8List(),
        flush: true,
      );
    }
    return file.path;
  }

  Future<Map> readExportSizeProbe(PhotoAsset photo) async {
    final path = await nativeSource(photo);
    final probe = await native.request(NativeOperation.photoExportSizeProbe, {
      'path': path,
      'qualityLevels': PhotoExportBasis.qualityLevels,
    });
    return probe ?? {'sourceBytes': await File(path).length()};
  }
}
