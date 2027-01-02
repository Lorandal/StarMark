import '../../domain/xiaomi/layout.dart';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:vector_graphics/vector_graphics.dart' as vg;
import 'package:watermark_engine/watermark_engine.dart';
import '../../domain/editing/photo_asset.dart';
import '../../rendering/xiaomi_renderer.dart';
import '../../domain/xiaomi/xiaomi_background_choices.dart';
import '../../rendering/watermark_renderer.dart';
import '../../rendering/staruw_renderer.dart';
import '../../protocol/staruw/contract.dart';
import '../../infrastructure/editor/editor_resources.dart';
import 'render_preparation.dart';

/// Holds the displayed frame until its replacement is complete. The supplied
/// invalidation check rejects superseded work after every asynchronous step.
final class PreviewSession {
  PreviewSession(this.render);
  final RenderPreparation render;
  EditorResources get assets => render.assets;
  ui.Image? preview, background;
  vg.PictureInfo? model, brand;
  String family = 'Oxanium';

  String _backgroundKey = '';
  bool _backgroundToned = false;

  XiaomiRenderPlan? _plan;
  StaruwRenderPlan? _scenePlan;
  EditDocument? _planDocument;
  ui.Image? _planImage, _planBackground;
  String _planFamily = '';
  String _planFallbackFamily = '';

  CanvasLayout? get sceneLayout => _scenePlan?.layout;
  void invalidateBackground() => _backgroundKey = '';

  Future<void> validateStaruwEdit(
    EditDocument candidate,
    PhotoAsset photo,
  ) async {
    final image = preview;
    if (!candidate.isStaruw || image == null) return;
    final base = await assets.loadPackage(candidate.packageId);
    final resources = await assets.staruwResourcesFor(candidate, base);
    if (!identical(image, preview)) return;
    if (candidate.isStaruwScene) {
      final plan = await StaruwRenderPlan.create(
        candidate,
        photo,
        image,
        resources,
      );
      plan.dispose();
    } else {
      final plan = render.makeNativePlan(
        candidate,
        photo,
        image,
        base,
        family,
        null,
      );
      try {
        await plan.prepareStaruw(resources);
      } finally {
        plan.disposeStaruw();
      }
    }
  }

  void replaceImage(ui.Image image) {
    if (background != null && !identical(background, preview)) {
      background!.dispose();
    }
    preview?.dispose();
    preview = image;
    background = null;
    _backgroundKey = '';
    _backgroundToned = false;
  }

  XiaomiRenderPlan? nativePlan(EditDocument doc, PhotoAsset photo) {
    if (!doc.enabled || doc.xiaomiConfig == null || preview == null) {
      return null;
    }
    final resources = assets.packageFor(doc.packageId);
    if (resources == null) return null;
    final fallbackFamily = render.fallbackFamily(doc);
    if (!identical(doc, _planDocument) ||
        !identical(preview, _planImage) ||
        !identical(background, _planBackground) ||
        family != _planFamily ||
        fallbackFamily != _planFallbackFamily) {
      _plan = render.makeNativePlan(
        doc,
        photo,
        preview!,
        resources,
        family,
        background,
        backgroundToned: _backgroundToned,
      );
      _planDocument = doc;
      _planImage = preview;
      _planBackground = background;
      _planFamily = family;
      _planFallbackFamily = fallbackFamily;
    }
    return _plan;
  }

  RenderAssets? frame(EditDocument renderDocument, PhotoAsset renderAsset) {
    final nativePlan = renderDocument.isStaruwScene
        ? null
        : this.nativePlan(renderDocument, renderAsset);
    return preview == null ||
            (renderDocument.enabled &&
                renderDocument.isStaruwScene &&
                _scenePlan == null) ||
            (renderDocument.enabled &&
                renderDocument.xiaomiConfig != null &&
                nativePlan == null)
        ? null
        : RenderAssets(
            preview!,
            background: background,
            backgroundToned: _backgroundToned,
            regionAssets: assets.regionArtwork,
            model: model,
            brand: brand,
            family: family,
            fallbackFamily: render.fallbackFamily(renderDocument),
            xiaomi: nativePlan,
            scene: renderDocument.isStaruwScene ? _scenePlan : null,
            modelLockup: render.modelLockup(
              renderDocument,
              renderAsset,
              assets.packageFor(renderDocument.packageId),
            ),
          );
  }

  Future<void> prepare({
    required EditDocument document,
    required PhotoAsset photo,
    required int nativeMaterialRevision,
    required bool testMode,
    required bool Function() stale,
    required void Function() onPrepared,
  }) async {
    final d = document;
    final image = preview;
    final package = d.packageId.isNotEmpty
        ? await assets.loadPackage(d.packageId)
        : null;
    if (stale()) return;
    if (d.isStaruwScene && image != null) {
      staruwNeed(
        !d.staruwPreserved && package?.scene != null,
        'E_CAPABILITY',
        '通用场景资源尚不可用',
      );
      final scene = await StaruwRenderPlan.create(
        d,
        photo,
        image,
        await assets.staruwResourcesFor(d, package!),
      );
      if (stale()) {
        scene.dispose();
        return;
      }
      final previous = _scenePlan;
      _scenePlan = scene;

      assets.activeScene = scene.resources;
      previous?.dispose();
      onPrepared();
      return;
    }
    await assets.prepareRegions(d);
    if (stale()) return;
    await render.prepareLunarBindings(d, photo);
    if (stale()) return;
    // Original JSON can mix MiSans and Oxanium independently of the selected
    // face. Prepare both references so cap-height normalization does not depend
    // on which fonts the user happened to select earlier in this session.
    if (d.xiaomiConfig != null) {
      await render.resolveFont(FontRef.bundled('mi-sans'));
      if (stale()) return;
      await render.resolveFont(FontRef.bundled('oxanium'));
      if (stale()) return;
    }
    final resolvedFamily = await render.resolveFont(
      d.font.resolveFor(photo.metadata),
      packageId: d.packageId,
      bindings: d.resourceBindings,
    );
    if (stale()) return;

    final picture = await assets.modelPicture(d, photo);
    if (stale()) return;
    final brandPicture = await assets.brandPicture(d, photo);
    if (stale()) return;
    final blurEnabled = render.needsBlur(d);
    var nextBackground = background;
    var nextBackgroundKey = _backgroundKey;
    var nextBackgroundToned = _backgroundToned;
    var ownsBackground = false;
    if (blurEnabled && image != null && !testMode) {
      final layout = d.xiaomiConfig != null
          ? render
                .makeNativePlan(d, photo, image, package!, resolvedFamily, null)
                .layout
          : d.layout(photo.width, photo.height);
      final tone = render.blurTone(d);
      final backgroundChoice = d.xiaomiConfig == null
          ? null
          : XiaomiLayout.selectedBackground(d.xiaomiConfig!, d.xiaomiOptions);
      // Text, timestamps and GPS do not change the sampled background. Reuse
      // the GPU result while those fields change instead of regenerating it.
      final key =
          '${photo.id}:${layout.width}:${layout.height}:${d.blur}:${jsonEncode(backgroundChoice)}:$tone:${assets.media.useXiaomiImageBlur}:${assets.media.useXiaomiGlassWatermark}:${d.background.name}:${render.glassRequested(d)}:$nativeMaterialRevision';
      if (key != _backgroundKey) {
        final source = await assets.media.nativeSource(photo);
        if (stale()) return;

        final result = await render.background(d, photo, layout, source);
        if (result != null) {
          final blurred = result.image;
          if (stale()) {
            blurred.dispose();
            return;
          }
          nextBackground = blurred;
          nextBackgroundKey = key;
          nextBackgroundToned = result.toned;
          ownsBackground = true;
        }
      }
    } else if (blurEnabled && photo.sample) {
      nextBackground = image?.clone();
      nextBackgroundKey = '';
      nextBackgroundToned = false;
      ownsBackground = nextBackground != null;
    } else {
      nextBackground = null;
      nextBackgroundKey = '';
      nextBackgroundToned = false;
    }
    if (stale()) {
      if (ownsBackground) nextBackground?.dispose();
      return;
    }
    XiaomiRenderPlan? preparedNative;

    StaruwRenderResources? nativeResources;
    try {
      final config = d.xiaomiConfig;
      if (image != null &&
          config != null &&
          !d.isStaruwScene &&
          (d.isStaruw ||
              xiaomiMaterialConfig(config)['starmarkCenterModelInk'] == true)) {
        preparedNative = render.makeNativePlan(
          d,
          photo,
          image,
          package!,
          resolvedFamily,
          nextBackground,
          backgroundToned: nextBackgroundToned,
        );
        if (d.isStaruw) {
          nativeResources = await assets.staruwResourcesFor(d, package);
          await preparedNative.prepareStaruw(nativeResources);
        }
        await preparedNative.prepareModelAlignment();
        if (stale()) return;
      }
      // Publish one complete render state. The previous document, face, pictures
      // and background remain usable throughout first-use package preparation.
      final previousBackground = background;
      if (preparedNative != null) {
        _plan?.disposeStaruw();
        _plan = preparedNative;
        _planDocument = d;
        _planImage = image;
        _planBackground = nextBackground;
        _planFamily = resolvedFamily;
        _planFallbackFamily = render.fallbackFamily(d);

        assets.activeNativeScene = nativeResources;
        preparedNative = null;
      }
      family = resolvedFamily;
      model = picture;
      brand = brandPicture;
      background = nextBackground;
      _backgroundKey = nextBackgroundKey;
      _backgroundToned = nextBackgroundToned;

      ownsBackground = false;
      if (previousBackground != null &&
          !identical(previousBackground, background) &&
          !identical(previousBackground, preview)) {
        previousBackground.dispose();
      }

      onPrepared();
    } finally {
      preparedNative?.disposeStaruw();
      if (ownsBackground) nextBackground?.dispose();
    }
  }

  void dispose() {
    _scenePlan?.dispose();
    _plan?.disposeStaruw();
    if (background != null && !identical(background, preview)) {
      background!.dispose();
    }
    preview?.dispose();
  }
}
