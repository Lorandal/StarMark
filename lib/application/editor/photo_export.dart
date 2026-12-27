import 'dart:convert';
import 'dart:ui' as ui;
import 'package:watermark_engine/watermark_engine.dart';
import '../../domain/editing/photo_asset.dart';
import '../../rendering/xiaomi_renderer.dart';
import '../../infrastructure/editor/high_resolution_export.dart';
import '../../domain/editing/photo_export_options.dart';
import '../../rendering/watermark_renderer.dart';
import '../../rendering/staruw_renderer.dart';
import '../../protocol/staruw/contract.dart';
import '../../protocol/staruw/controls.dart';
import '../../infrastructure/editor/editor_resources.dart';
import '../../infrastructure/editor/export_writer.dart';
import 'render_preparation.dart';

/// Computes output geometry and runs one export from a frozen document.
/// The controller retains draft references and owns notifications.
final class PhotoExport {
  PhotoExport(this.render, this.writer);
  final RenderPreparation render;
  final ExportWriter writer;
  EditorResources get assets => render.assets;

  Future<CanvasLayout> prepareLayout(
    PhotoAsset a,
    EditDocument d,
    ui.Image? Function() preview,
  ) async {
    if (!d.enabled) return d.layout(a.width, a.height);
    if (d.isStaruwScene) {
      return StaruwGeometry(
        a.width,
        a.height,
        StaruwControls(d).scene()['canvas'] as Map,
      ).layout;
    }
    if (d.xiaomiConfig == null) return d.layout(a.width, a.height);
    await assets.prepareRegions(d);
    final package = await assets.loadPackage(d.packageId);
    final resolved = await render.resolveFont(
      d.font.resolveFor(a.metadata),
      packageId: d.packageId,
      bindings: d.resourceBindings,
    );
    await render.prepareLunarBindings(d, a);
    // The OEM builder measures using the specified photo's EXIF and logical
    // dimensions. Its image is only drawn later, so any loaded preview suffices.
    final available = preview();
    final image =
        available ?? await assets.media.decode(a.preview, bundled: a.sample);
    try {
      return render.makeNativePlan(d, a, image, package, resolved, null).layout;
    } finally {
      if (available == null) image.dispose();
    }
  }

  final _exportSizeProbes = Expando<Future<Map>>();

  Future<PhotoExportBasis> estimate(
    PhotoAsset a,
    EditDocument d,
    CanvasLayout canvas,
  ) async {
    final job = _exportSizeProbes[a] ??= assets.media.readExportSizeProbe(a);
    late final Map probe;
    try {
      probe = await job;
    } catch (_) {
      if (identical(job, _exportSizeProbes[a])) _exportSizeProbes[a] = null;
      rethrow;
    }
    final sourceBytes = (probe['sourceBytes'] as num).toInt();
    final motionBytes = (probe['motionBytes'] as num?)?.toInt() ?? 0;
    final gainmapBytes = (probe['gainmapBytes'] as num?)?.toInt() ?? 0;
    final sourceDensity =
        ((sourceBytes - motionBytes - gainmapBytes) / (a.width * a.height))
            .clamp(.025, 4.0);
    List<double> rates(String key, List<double> fallback) {
      final values = probe[key];
      if (values is! List ||
          values.length != PhotoExportBasis.qualityLevels.length) {
        return fallback;
      }
      return [for (final rate in values) (rate as num).toDouble()];
    }

    final native = rates('jpegBytesPerPixel', [
      for (final factor in [.05, .25, .4, .65, 1.0, 1.4, 2.5])
        sourceDensity * factor,
    ]);
    return PhotoExportBasis(
      layout: canvas,
      sourceBytes: sourceBytes,
      motionBytes: motionBytes,
      documentBytes: utf8.encode(jsonEncode(d.toJson())).length,
      gainmapBytes: gainmapBytes,
      nativeRates: native,
      reducedRates: rates('reducedJpegBytesPerPixel', native),
    );
  }

  Future<Map<String, dynamic>> save({
    required PhotoAsset photo,
    required EditDocument document,
    required ui.Image? Function() preview,
    required bool preserveMotion,
    required bool embedOriginal,
    required bool privateCopy,
    required int qualityPercent,
    required int sizePercent,
    required bool Function() cancelled,
    required void Function(String stage) onProgress,
    required void Function(bool value) onTiling,
  }) async {
    final a = photo, d = document;
    ui.Image? full, blurImage;
    var blurToned = false;
    StaruwRenderPlan? scene;
    XiaomiRenderPlan? native;
    try {
      await assets.prepareRegions(d);
      final sourcePath = await assets.media.nativeSource(a);

      final features = await assets.media.features(sourcePath);
      final requiresHdr =
          a.hdr ||
          features?['hdr'] == true ||
          features?['hdrUncertain'] == true ||
          (features?['hdr'] == null &&
              (a.hdrUncertain || features?['hdrPossible'] == true));
      if (privateCopy && (requiresHdr || a.live || features?['live'] == true)) {
        throw const FormatException('隐私副本目前仅支持静态 SDR 照片');
      }
      final package = d.packageId.isNotEmpty
          ? await assets.loadPackage(d.packageId)
          : null;
      final resolvedFamily = d.isStaruwScene
          ? ''
          : await render.resolveFont(
              d.font.resolveFor(a.metadata),
              packageId: d.packageId,
              bindings: d.resourceBindings,
            );
      await render.prepareLunarBindings(d, a);
      if (cancelled()) throw StateError('导出已取消');
      // Only StarUW scene materials can sample the source while painting the
      // decoration. Native composition opens the exact original for each item.
      final image = d.enabled && d.isStaruwScene
          ? await assets.media.decode(a.path, bundled: a.sample)
          : preview()?.clone() ??
                await assets.media.decode(a.path, bundled: a.sample);
      full = image;
      if (d.enabled && d.isStaruwScene) {
        staruwNeed(package?.scene != null, 'E_RESOURCE', '缺少通用场景资源');
        scene = await StaruwRenderPlan.create(
          d,
          a,
          image,
          await assets.staruwResourcesFor(d, package!),
        );
      }
      native = !d.enabled || d.xiaomiConfig == null
          ? null
          : render.makeNativePlan(d, a, image, package!, resolvedFamily, null);
      final originalLayout =
          scene?.layout ?? native?.layout ?? d.layout(a.width, a.height);
      final layout = scaledExportLayout(originalLayout, sizePercent);
      if (!originalLayout.withinBudget || !layout.withinBudget) {
        throw const FormatException(
          '照片超过 2.1 亿像素、画布超过 5.2 亿像素或边长超过 32768；原图不会被修改',
        );
      }
      final tiled = needsTiledExport(
        layout.width,
        layout.height,
        a.width,
        a.height,
      );

      onTiling(tiled);
      if (!d.isStaruwScene && render.needsBlur(d)) {
        final background = (await render.background(
          d,
          a,
          originalLayout,
          sourcePath,
        ))!;
        blurImage = background.image;
        blurToned = background.toned;
        if (native != null) {
          native = render.makeNativePlan(
            d,
            a,
            image,
            package!,
            resolvedFamily,
            blurImage,
            backgroundToned: blurToned,
          );
        }
      }
      // Rebind the model SVG for each photo during batch export.

      final modelPicture = d.isStaruwScene
          ? null
          : await assets.modelPicture(d, a);
      final brandPicture = d.isStaruwScene
          ? null
          : await assets.brandPicture(d, a);
      if (d.isStaruw && native != null) {
        await native.prepareStaruw(
          await assets.staruwResourcesFor(d, package!),
        );
      }
      if (native != null) await native.prepareModelAlignment();
      onProgress('rendering');
      final painter = WatermarkPainter(
        d,
        a,
        RenderAssets(
          image,
          background: blurImage,
          backgroundToned: blurToned,
          regionAssets: assets.regionArtwork,
          model: modelPicture,
          brand: brandPicture,
          family: resolvedFamily,
          fallbackFamily: render.fallbackFamily(d),
          xiaomi: native,
          scene: scene,
          modelLockup: render.modelLockup(d, a, package),
        ),
      );

      return await writer.write(
        directory: assets.directory!,
        painter: painter,
        originalLayout: originalLayout,
        layout: layout,
        sourcePath: sourcePath,
        features: features,
        tiled: tiled,
        requiresHdr: requiresHdr,
        preserveMotion: preserveMotion,
        embedOriginal: embedOriginal,
        privateCopy: privateCopy,
        qualityPercent: qualityPercent,
        sizePercent: sizePercent,
        cancelled: cancelled,
        beforeSave: () {
          full?.dispose();
          full = null;
          blurImage?.dispose();
          blurImage = null;
          onProgress('saving');
        },
      );
    } finally {
      scene?.dispose();
      native?.disposeStaruw();
      full?.dispose();
      blurImage?.dispose();
    }
  }
}
