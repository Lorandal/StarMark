import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:vector_graphics/vector_graphics.dart' as vg;
import 'package:watermark_engine/watermark_engine.dart';
import 'photo_export.dart';
import 'preview_session.dart';
import 'render_preparation.dart';
import 'resource_coordinator.dart';
import 'staruw_asset_edit.dart';
import 'style_selection.dart';
import '../../infrastructure/editor/editor_media.dart';
import '../../infrastructure/editor/editor_resources.dart';
import '../../infrastructure/editor/mi_sans.dart';
import '../../infrastructure/editor/editor_storage.dart';
import '../../infrastructure/editor/export_writer.dart';
import '../../platform/native_gateway.dart';
import '../../infrastructure/storage/template_preferences.dart';
import '../../domain/editing/reversible_edit.dart';
import '../../infrastructure/storage/imported_fonts.dart';
import '../../infrastructure/storage/region_assets.dart';
import '../../infrastructure/catalog/builtin_emblems.dart';
import '../../infrastructure/storage/parameter_icon_library.dart';
import '../../domain/editing/global_parameter_icon.dart';
import '../../rendering/region_replacements.dart';
import '../../domain/editing/photo_asset.dart';
import '../../infrastructure/storage/draft_store.dart';
import '../../infrastructure/catalog/preset_models.dart';
import '../../domain/editing/watermark_style.dart';
import '../../protocol/watermark_package.dart';
import '../../infrastructure/templates/watermark_package_builder.dart';
import '../../infrastructure/storage/watermark_repository.dart';
import '../../infrastructure/catalog/factory_watermarks.dart';
import '../../rendering/xiaomi_renderer.dart';
import '../../domain/xiaomi/xiaomi_background_choices.dart';
import '../../infrastructure/editor/high_resolution_export.dart';
import '../../domain/editing/photo_export_options.dart';
import '../../domain/xiaomi/xiaomi_capabilities.dart';
import '../../rendering/watermark_renderer.dart';
import '../../protocol/staruw/staruw_native_adapter.dart';
import '../../protocol/staruw/contract.dart';
import '../../protocol/staruw/controls.dart';
import '../../domain/editing/parameter_icon_removal.dart';
export '../../domain/editing/watermark_style.dart';
export '../../domain/editing/photo_export_options.dart';

class EditorController extends ChangeNotifier {
  final bool testMode;
  final bool writesDrafts;
  final bool remembersDesign;

  final NativeGateway native;
  late final _media = EditorMedia(native);
  late final _assets = EditorResources(_media);
  late final resources = ResourceCoordinator(native, notifyListeners, () async {
    await _assets.reloadFactoryCatalog();
    _preparedResourceKey = null;
    if (!_disposed) await prepareResources();
    return _assets.factoryCatalog!.readyIds;
  });
  Map<String, Object?> get resourceState => resources.state;
  Map<String, String> get miSansPreview => miSansPreviewFields;
  late final _render = RenderPreparation(_assets, resolveFont: resolveFont);
  late final _preview = PreviewSession(_render);
  late final _exports = PhotoExport(_render, ExportWriter(native));

  TemplatePreferences? _preferences;
  TemplatePreferences? get templatePreferences => directory == null
      ? null
      : (_preferences ??= TemplatePreferences(directory!));
  EditorController({
    this.testMode = false,
    this.writesDrafts = true,
    this.remembersDesign = true,
    this.native = const MethodChannelGateway(),
  });
  void rememberDesign() {
    if (!remembersDesign) return;
    unawaited(
      templatePreferences?.save(document.packageId, document).catchError((
        Object e,
      ) {
        inform('偏好保存失败：$e');
      }),
    );
  }

  bool staticPhotoExport = false;
  bool autoRemoveWatermark = false;
  ParameterIconLibrary? _parameterIconLibrary;
  ParameterIconLibrary get parameterIconLibrary =>
      _parameterIconLibrary ??= ParameterIconLibrary(directory!);
  GlobalParameterIcon? _globalParameterIcon;
  int _iconRemovalRevision = -1;
  Expando<EditDocument> _iconFallbacks = Expando<EditDocument>();
  bool get usesGlobalParameterIcon => _globalParameterIcon != null;
  EditDocument _withoutDeletedIcons(EditDocument value) {
    final removed = _parameterIconLibrary?.removed ?? const <String>{};
    if (removed.isEmpty) return value;
    if (_iconRemovalRevision != _parameterIconLibrary!.removalRevision) {
      _iconRemovalRevision = _parameterIconLibrary!.removalRevision;
      _iconFallbacks = Expando<EditDocument>();
    }
    return _iconFallbacks[value] ??= EditDocument.fromJson(
      withoutParameterIcons(value.toJson(), removed),
    );
  }

  EditDocument effectiveDocument([EditDocument? value]) {
    final local = _withoutDeletedIcons(value ?? document);
    return _globalParameterIcon?.apply(local) ?? local;
  }

  Future<void> setGlobalParameterIcon({
    required bool enabled,
    required String asset,
    required String shape,
  }) async {
    if (enabled) {
      await parameterIconLibrary.initialize();
      if (parameterIconLibrary.removed.contains(asset)) {
        asset = builtinEmblems.first['asset']!;
      }
      await parameterIconLibrary.ensureAsset(asset);
    }
    if (_globalParameterIcon?.asset == asset &&
            _globalParameterIcon?.shape == shape &&
            enabled ||
        !enabled && _globalParameterIcon == null) {
      return;
    }
    _globalParameterIcon = enabled ? GlobalParameterIcon(asset, shape) : null;
    if (preview != null) await prepareResources();
    if (!_disposed) notifyListeners();
  }

  PhotoAsset asset = PhotoAsset.demo;
  EditHistory history = EditHistory(const EditDocument());
  EditDocument get document => history.current;
  FontRef get effectiveFont => document.font.resolveFor(asset.metadata);
  ui.Rect? get watermarkBounds {
    final resources = renderAssets;
    if (resources == null || !document.enabled) return null;
    return WatermarkPainter(
      renderDocument,
      renderAsset,
      resources,
    ).measureDecorationBounds();
  }

  Map<String, String> get alignmentState {
    final bounds = watermarkBounds;
    if (bounds == null) return {};
    final area = layout;
    final margin = math.min(area.width, area.height) * .025;
    String value(double start, double end, double extent) {
      if ((start - margin).abs() < 2) return 'start';
      if ((end - (extent - margin)).abs() < 2) return 'end';
      if (((start + end) / 2 - extent / 2).abs() < 2) return 'center';
      return '';
    }

    return {
      'alignmentHorizontal': value(
        bounds.left,
        bounds.right,
        area.width.toDouble(),
      ),
      'alignmentVertical': value(
        bounds.top,
        bounds.bottom,
        area.height.toDouble(),
      ),
    };
  }

  void alignWatermark(String axis, String value) {
    if (!['vertical', 'horizontal'].contains(axis) ||
        !['start', 'center', 'end'].contains(value)) {
      throw const FormatException('无效对齐方式');
    }
    cancel();
    final bounds = watermarkBounds;
    if (bounds == null) throw const FormatException('请先开启照片水印');
    final area = layout;
    final horizontal = axis == 'horizontal';
    final extent = (horizontal ? area.width : area.height).toDouble();
    final size = horizontal ? bounds.width : bounds.height;
    final margin = math.min(area.width, area.height) * .025;
    final target = switch (value) {
      'start' => margin,
      'center' => (extent - size) / 2,
      _ => extent - margin - size,
    };
    final delta = (target - (horizontal ? bounds.left : bounds.top)) / extent;
    apply(
      document.copyWith(
        x: horizontal ? (document.x + delta).clamp(0.0, 1.0) : document.x,
        y: horizontal ? document.y : (document.y + delta).clamp(0.0, 1.0),
      ),
      '水印对齐',
    );
  }

  ui.Image? get preview => _preview.preview;
  set preview(ui.Image? value) => _preview.preview = value;
  ui.Image? get background => _preview.background;
  set background(ui.Image? value) => _preview.background = value;
  vg.PictureInfo? get model => _preview.model;
  set model(vg.PictureInfo? value) => _preview.model = value;
  vg.PictureInfo? get brand => _preview.brand;
  set brand(vg.PictureInfo? value) => _preview.brand = value;
  String get family => _preview.family;
  set family(String value) => _preview.family = value;
  Directory? get directory => _media.directory;
  set directory(Directory? value) => _media.directory = value;
  String? message;
  String saveStatus = '';
  bool busy = false, loading = true, dark = false;
  String? exportStage;
  bool exportHighResolution = false;

  void _exportProgress(String stage) {
    exportStage = stage;
    notifyListeners();
  }

  int revision = 0;
  Timer? _saveTimer;
  final Set<String> _deletedDraftIds = {};
  DraftStore? _draftStore;
  final _activeDraftResources = <Map<String, dynamic>>{};
  Iterable<Object?> Function()? liveDraftReferences;
  DraftStore get _store => _draftStore ??= DraftStore(
    directory!,
    retainedReferences: () => [
      asset.toJson(),
      history.toJson(),
      ..._activeDraftResources,
      for (final style in userStyles) style.toJson(),
      ...?liveDraftReferences?.call(),
    ],
  );
  bool get sampleAvailable => _draftStore?.sampleAvailable ?? true;
  bool get hasPhoto => !asset.sample || sampleAvailable;
  int _resourcesToken = 0;
  int _assetToken = 0;
  int _fontIntent = 0;
  bool _disposed = false;

  bool get useXiaomiImageBlur => _media.useXiaomiImageBlur;
  set useXiaomiImageBlur(bool value) => _media.useXiaomiImageBlur = value;
  bool get useXiaomiGlassWatermark => _media.useXiaomiGlassWatermark;
  set useXiaomiGlassWatermark(bool value) =>
      _media.useXiaomiGlassWatermark = value;
  int nativeMaterialRevision = 0;
  EditDocument? _renderedDocument;
  PhotoAsset? _renderedAsset;
  String? _preparedResourceKey;
  EditDocument? _keyDocument;
  PhotoAsset? _keyPhoto;
  String _key = '';
  String _resourceKey(EditDocument doc, PhotoAsset photo) {
    doc = effectiveDocument(doc);
    if (identical(doc, _keyDocument) && identical(photo, _keyPhoto)) {
      return _key;
    }
    _keyDocument = doc;
    _keyPhoto = photo;
    return _key = jsonEncode({
      'photo': photo.toJson(),
      'packageId': doc.packageId,
      if (!doc.isStaruw) ...{
        'font': doc.font.toJson(),
        'bindings': doc.resourceBindings,
        'regions': doc.regionReplacements,
        'modelId': doc.modelId,
        if (doc.xiaomiConfig case final config?
            when xiaomiMaterialConfig(config)['starmarkCenterModelInk'] == true)
          'modelInk': [doc.modelOverride, doc.showBrand, doc.showModel],
      } else ...{
        'addedImages': doc.resourceBindings['staruwAssets'],
        'addedFonts': doc.resourceBindings['staruwFonts'],
      },
      'enabled': doc.enabled,
      'mode': doc.mode.name,
      'background': doc.background.name,
      'blur': doc.blur,
      if (!doc.isStaruw) 'config': doc.xiaomiConfig,
      if (!doc.isStaruw) 'options': doc.xiaomiOptions,
      if (doc.isStaruw) 'staruw': doc.staruwConfig,
      if (doc.isStaruw) 'staruwValues': doc.staruwValues,
      if (doc.isStaruw) 'staruwPhotoValues': doc.staruwPhotoValues,
    });
  }

  bool get _usingPreparedResources =>
      _renderedDocument != null &&
      _preparedResourceKey != _resourceKey(document, asset);
  EditDocument get renderDocument {
    if (_usingPreparedResources) return _renderedDocument!;
    // Position, scale and text edits can use the prepared resources immediately.
    // Retain that latest visible document if the next template needs more work.
    final effective = StaruwNativeAdapter.project(effectiveDocument());
    if (_preparedResourceKey != null) _renderedDocument = effective;
    return effective;
  }

  PhotoAsset get renderAsset =>
      _usingPreparedResources ? _renderedAsset! : asset;
  CanvasLayout get renderLayout =>
      (renderDocument.enabled && renderDocument.isStaruwScene
          ? _preview.sceneLayout
          : null) ??
      nativePlan?.layout ??
      renderDocument.layout(renderAsset.width, renderAsset.height);

  WatermarkRepository get watermarkRepository => _assets.watermarkRepository;
  CanvasLayout get layout => renderLayout;

  XiaomiRenderPlan? get nativePlan =>
      _preview.nativePlan(renderDocument, renderAsset);
  String watermarkLabel(String key, String fallback) {
    final translations = _assets.packageFor(document.packageId)?.localizations;
    return translations?[key.replaceFirst(RegExp(r'^@'), '')] ?? fallback;
  }

  Iterable<String> get watermarkImageNames => [
    ...?_assets.packageFor(document.packageId)?.images.keys,
    ...?_assets.packageFor(document.packageId)?.vectors.keys,
  ];

  String staruwFontLabel(String id) {
    final r =
        _assets.activeScene ??
        _assets.activeNativeScene ??
        _assets.packageFor(document.packageId)?.scene;
    final rid = r?.fonts[id]?['resourceId'];
    return r?.fontFiles[rid]?.displayName ?? '模板字体';
  }

  /// Expose only images already decoded from the current validated package.
  /// Snapshot generation stays synchronous and performs no filesystem reads.
  String? watermarkResourcePath(String reference) {
    final name = reference.startsWith('@img=')
        ? reference.substring(5)
        : reference;
    final id = document.packageId;
    if (!safeWatermarkPath(name) ||
        !(_assets.packageFor(id)?.images.containsKey(name) ?? false)) {
      return null;
    }
    if (FactoryWatermarkCatalog.isFactoryId(id)) {
      return _assets.factoryCatalog?.resourceAsset(id, name);
    }
    return directory == null
        ? null
        : watermarkRepository.resource(id, name).path;
  }

  Future<void> validateTextEdits(EditDocument candidate) async {
    if (document.xiaomiConfig == null) return;
    final capabilities = XiaomiCapabilities.fromConfig(
      document.xiaomiConfig!,
      candidate.xiaomiOptions,
    );
    if ((!capabilities.limitsCaptionWidth ||
            candidate.caption == document.caption) &&
        jsonEncode(candidate.xiaomiOptions['mix']) ==
            jsonEncode(document.xiaomiOptions['mix'])) {
      return;
    }
    final before = revision;
    await prepareResources();
    if (_disposed || revision != before) {
      throw const FormatException('水印已变更，请重新应用文案');
    }
    final resources = _assets.packageFor(document.packageId), image = preview;
    if (resources == null || image == null) {
      throw const FormatException('请等待水印字体加载完成');
    }
    _render
        .makeNativePlan(document, asset, image, resources, family, background)
        .validateEditableText(candidate);
  }

  List<Map<String, dynamic>> get modelCatalog => _assets.modelCatalog;
  set modelCatalog(List<Map<String, dynamic>> value) =>
      _assets.modelCatalog = value;
  List<Map<String, dynamic>> systemFonts = [], drafts = [];
  List<Map<String, dynamic>> importedFonts = [];
  List<StylePreset> userStyles = [];

  List<StylePreset> get presets => _assets.presets;
  set presets(List<StylePreset> value) => _assets.presets = value;
  List<StylePreset> get allStyles => [...presets, ...userStyles];

  RenderAssets? get renderAssets => _preview.frame(renderDocument, renderAsset);
  void inform(String value) {
    if (_disposed) return;
    message = value;
    notifyListeners();
  }

  /// A template editor needs its own history/decoded photo, but not another
  /// catalog scan, draft scan or preparation of the unrelated default style.
  Future<void> initializeTemplateFrom(
    EditorController source,
    EditDocument design,
  ) => initializePhotoSessionFrom(
    source,
    PhotoAsset.templatePreview,
    EditHistory(design),
  );

  Future<void> initializePhotoSessionFrom(
    EditorController source,
    PhotoAsset photo,
    EditHistory edits,
  ) async {
    if (writesDrafts || remembersDesign || source._disposed || source.loading) {
      throw StateError('照片编辑器必须使用已就绪的独立会话');
    }

    _assets.inherit(source._assets);
    userStyles = List.of(source.userStyles);
    importedFonts = List.of(source.importedFonts);
    systemFonts = List.of(source.systemFonts);
    directory = source.directory;
    _parameterIconLibrary = source._parameterIconLibrary;
    _globalParameterIcon = source._globalParameterIcon;
    useXiaomiImageBlur = source.useXiaomiImageBlur;
    useXiaomiGlassWatermark = source.useXiaomiGlassWatermark;
    staticPhotoExport = source.staticPhotoExport;
    autoRemoveWatermark = source.autoRemoveWatermark;
    await setAsset(photo, restored: edits, save: false);
  }

  Future<void> initialize() async {
    final startup = Stopwatch()..start();
    void stage(String name) {
      if (kDebugMode) {
        debugPrint('StarMarkInit $name: ${startup.elapsedMilliseconds}ms');
      }
    }

    stage('begin');
    try {
      if (!testMode) directory = await _media.appDirectory();
      await Future.wait<void>([
        () async {
          _assets.factoryCatalog = await FactoryWatermarkCatalog.load(
            base: testMode ? null : directory,
          );
          presets = await _assets.factoryCatalog!.loadStyles();
          stage('factory');
        }(),
        () async {
          await _assets.loadMarks();
          stage('marks');
        }(),
        () async {
          modelCatalog = await loadPresetModels();
        }(),
      ]);
      history = EditHistory(
        presets.firstWhere((s) => s.id == 'factory-standard-8').document,
      );
      if (!testMode) {
        // Establish first-install state before catalogs/preferences create files.
        await loadDrafts();
        await resources.initialize(
          directory!,
          _assets.factoryCatalog!.readyIds,
        );
        await parameterIconLibrary.initialize();
        await loadImportedFonts();
        stage('private-directory');
        userStyles = await watermarkRepository.list();
        stage('user-styles');

        await EditorStorage(
          directory!,
        ).restoreStyles(userStyles, watermarkRepository, modelCatalog, native);
        stage('drafts');
      }
      if (directory != null) {
        await parameterIconLibrary.initialize();
        // Finish an interrupted deletion before a later import can clear its
        // tombstone and expose unsanitized draft or preference references.
        if (parameterIconLibrary.removed.isNotEmpty) {
          await resetDeletedParameterIcons();
        }
      }
      final remembered = await templatePreferences?.remembered(
        document.packageId,
        document,
      );
      if (remembered != null) history = EditHistory(remembered);
      await setAsset(asset, save: false);
      stage('ready');
    } catch (e) {
      inform('初始化失败：$e');
      loading = false;
      notifyListeners();
    }
  }

  Future<ui.Image> decode(String path, {bool bundled = false}) =>
      _media.decode(path, bundled: bundled);
  Future<void> setAsset(
    PhotoAsset photo, {
    EditHistory? restored,
    bool save = true,
  }) async {
    final token = ++_assetToken;
    loading = true;
    notifyListeners();
    try {
      final preparedPhoto = testMode
          ? photo
          : await _media.withEquivalentFocalLength(photo);
      if (_disposed || token != _assetToken) return;
      final recovered = preparedPhoto.restoredDocument;
      final requestedId =
          restored?.current.packageId ??
          recovered?['packageId']?.toString() ??
          '';
      if (FactoryWatermarkCatalog.isFactoryId(requestedId) &&
          !FactoryWatermarkCatalog.isRetiredId(requestedId) &&
          !presets.any((style) => style.id == requestedId)) {
        // Never replace a missing library entry with the active design. This
        // check runs before replacing the current image or scheduling autosave.
        throw const FormatException('请先在设置中下载更多水印，再打开这张照片');
      }
      var recoveredDocument =
          recovered != null &&
              FactoryWatermarkCatalog.isRetiredId(
                recovered['packageId']?.toString() ?? '',
              )
          ? EditDocument.fromJson(recovered)
          : restoreKnownEdit(recovered, allStyles);
      if (restored == null &&
          recovered != null &&
          recoveredDocument == null &&
          directory != null) {
        final retained = await watermarkRepository.retainedStyle(
          recovered['packageId']?.toString() ?? '',
        );
        if (retained != null) {
          recoveredDocument = restoreKnownEdit(recovered, [retained]);
        }
      }
      if (_disposed || token != _assetToken) return;
      final image = await decode(
        preparedPhoto.preview,
        bundled: preparedPhoto.sample,
      );
      if (_disposed || token != _assetToken) {
        image.dispose();
        return;
      }
      _fontIntent++;
      _resourcesToken++;
      _renderedDocument = null;
      _renderedAsset = null;
      _preparedResourceKey = null;

      _preview.replaceImage(image);
      asset = preparedPhoto;
      history = _supportedHistory(
        restored ?? EditHistory(recoveredDocument ?? document),
      );
      revision++;
      await prepareResources();
      if (save) scheduleSave();
    } finally {
      if (token == _assetToken) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<List<PhotoAsset>> pick({bool multiple = false}) => _media.pickPhotos(
    multiple: multiple,
    autoRemoveWatermark: autoRemoveWatermark,
  );
  void apply(EditDocument doc, String label, {bool remember = true}) {
    if (busy) return;
    _fontIntent++;
    history.apply(doc, label);
    if (remember) rememberDesign();
    revision++;
    notifyListeners();
    scheduleSave();
    unawaited(_safePrepare());
  }

  Future<void> applyStyle(StylePreset style) async {
    if (style.document.staruwPreserved) {
      throw const StaruwException('E_CAPABILITY', '此水印暂不能应用，可在水印库查看说明并导出原包');
    }
    final base = document, baseRevision = revision, intent = ++_fontIntent;
    final remembered = await templatePreferences?.remembered(
      style.document.packageId.isEmpty ? style.id : style.document.packageId,
      style.document,
    );
    bool stale() =>
        _disposed || intent != _fontIntent || revision != baseRevision;
    final next = await StyleSelection(_assets).select(
      style: style,
      base: base,
      remembered: remembered,
      stale: stale,
      onFontImported: loadImportedFonts,
    );
    if (next == null || stale()) return;
    apply(next, '应用${style.title}', remember: false);
  }

  void undo() {
    if (busy) return;
    _fontIntent++;
    history.undo();
    rememberDesign();
    revision++;
    notifyListeners();
    scheduleSave();
    unawaited(_safePrepare());
  }

  void redo() {
    if (busy) return;
    _fontIntent++;
    history.redo();
    rememberDesign();
    revision++;
    notifyListeners();
    scheduleSave();
    unawaited(_safePrepare());
  }

  void begin() {
    if (!busy) history.beginInteraction();
  }

  void previewEdit(EditDocument doc) {
    if (busy) return;
    history.preview(doc);
    notifyListeners();
  }

  void commit(String label) {
    if (busy) return;
    history.commitInteraction(label);
    rememberDesign();
    revision++;
    notifyListeners();
    scheduleSave();
    unawaited(_safePrepare());
  }

  void cancel() {
    history.cancelInteraction();
    notifyListeners();
  }

  Future<void> _safePrepare() async {
    final token = _resourcesToken + 1;
    final resourceKey = _resourceKey(document, asset);
    try {
      await prepareResources();
    } catch (e) {
      if (_disposed ||
          token != _resourcesToken ||
          _resourceKey(document, asset) != resourceKey) {
        return;
      }
      inform('资源加载失败：$e');
    }
  }

  Future<String> resolveFont(
    FontRef ref, {
    String packageId = '',
    Map<String, dynamic> bindings = const {},
  }) => _assets.resolveFont(ref, packageId: packageId, bindings: bindings);
  void cancelPendingFont() {
    _fontIntent++;
  }

  Future<bool> chooseFont(Map<String, dynamic> font) async {
    final intent = ++_fontIntent, baseRevision = revision;
    try {
      if (font['source'] == 'imported') {
        if (directory == null) throw const FormatException('导入字库存储不可用');
        final id = font['id'];
        final stored = (await ImportedFonts(
          directory!,
        ).list()).where((row) => row['id'] == id).firstOrNull;
        if (stored == null) throw const FormatException('导入字体不存在');
        final ref = FontRef.fromJson(stored);
        await resolveFont(ref);
        if (_disposed || intent != _fontIntent || baseRevision != revision) {
          return false;
        }
        apply(_selectedFont(ref), '切换导入字体');
      } else if (font['source'] == 'system') {
        final result = await _media.prepareFont(font['id'] as String);
        final ref = FontRef(
          source: 'system',
          id: font['id'] as String,
          fingerprint: result['fingerprint'] as String,
          weight: (font['weight'] as num?)?.toInt() ?? 500,
          style: font['style']?.toString() ?? 'normal',
          axes: Map.unmodifiable(
            Map<String, dynamic>.from(
              font['axes'] as Map? ?? {},
            ).map((k, v) => MapEntry(k, (v as num).toDouble())),
          ),
        );
        await resolveFont(ref);
        if (_disposed || intent != _fontIntent || baseRevision != revision) {
          return false;
        }
        apply(_selectedFont(ref), '切换系统字体');
      } else {
        apply(_selectedFont(FontRef.bundled(font['id'] as String)), '切换预设字体');
      }
    } catch (e) {
      inform('字体不可用：$e');
      return false;
    }
    return true;
  }

  EditDocument _selectedFont(FontRef ref) {
    final fonts = Map<String, dynamic>.from(
      document.resourceBindings['fonts'] as Map? ?? {},
    )..remove(ref.id);
    return document.copyWith(
      font: ref,
      resourceBindings: {...document.resourceBindings, 'fonts': fonts},
    );
  }

  void useAutomaticFont() {
    final fonts = Map<String, dynamic>.from(
      document.resourceBindings['fonts'] as Map? ?? {},
    );
    for (final id in ['oxanium', 'lg1056', 'mi-sans']) {
      fonts.remove(id);
    }
    cancelPendingFont();
    apply(
      document.copyWith(
        font: const FontRef.photoDefault(),
        resourceBindings: {...document.resourceBindings, 'fonts': fonts},
      ),
      '按照片自动选择字体',
    );
  }

  Future<void> loadSystemFonts() async {
    try {
      systemFonts = ((await _media.fonts()) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      notifyListeners();
    } catch (e) {
      inform('读取系统字体失败：$e');
    }
  }

  Future<void> loadImportedFonts() async {
    if (directory == null) return;
    importedFonts = await ImportedFonts(directory!).list();
    if (!_disposed) notifyListeners();
  }

  Future<void> importRegionImage(String region, {Map? sharedFile}) async {
    if (directory == null || regionSupport(document)[region] != true) {
      throw const FormatException('Unsupported region');
    }
    final baseRevision = revision;
    final picked = sharedFile ?? await _media.pickRegionImage();
    if (picked == null || _disposed || baseRevision != revision) return;
    final bytes = picked['bytes'];
    if (bytes is! Uint8List) throw const FormatException('Invalid image');
    final id = await _assets.importRegion(bytes);
    if (_disposed || baseRevision != revision) return;
    final candidate = document.copyWith(
      regionReplacements: validateRegionReplacements({
        ...document.regionReplacements,
        region: {
          ...(document.regionReplacements[region] as Map? ?? {}),
          'source': 'image',
          'asset': id,
        },
      }),
    );
    await _assets.prepareRegions(candidate);
    if (_disposed || baseRevision != revision) return;
    if (region == 'parameters') {
      await parameterIconLibrary.register(
        id,
        picked['title'] as String? ?? '自定义图标',
        restore: true,
      );
    }
    apply(candidate, '导入区域图片');
  }

  Future<void> useBuiltinEmblem(String id) async {
    if (directory == null || regionSupport(document)['parameters'] != true) {
      throw const FormatException('当前水印没有可替换的参数图标');
    }
    final token = revision;
    final asset = await RegionAssets(
      directory!,
    ).importBytes(await builtinEmblemBytes(id));
    if (_disposed || token != revision) return;
    final candidate = document.copyWith(
      regionReplacements: validateRegionReplacements({
        ...document.regionReplacements,
        'parameters': {'source': 'image', 'asset': asset, 'shape': 'square'},
      }),
    );
    await _assets.prepareRegions(candidate);
    if (_disposed || token != revision) return;
    apply(candidate, '使用 $id 图标');
  }

  Future<void> useParameterIcon(String asset) async {
    if (directory == null || regionSupport(document)['parameters'] != true) {
      throw const FormatException('当前水印没有可替换的参数图标');
    }
    if (usesGlobalParameterIcon) {
      throw const FormatException('参数图标已由实验性功能统一设置');
    }
    final token = revision;
    await parameterIconLibrary.ensureAsset(asset);
    if (_disposed || token != revision) return;
    final previous = document.regionReplacements['parameters'] as Map? ?? {};
    final candidate = document.copyWith(
      regionReplacements: validateRegionReplacements({
        ...document.regionReplacements,
        'parameters': {...previous, 'source': 'image', 'asset': asset},
      }),
    );
    await _assets.prepareRegions(candidate);
    if (_disposed || token != revision) return;
    apply(candidate, '更换参数图标');
  }

  Future<void> resetDeletedParameterIcons({bool persist = true}) async {
    final removed = parameterIconLibrary.removed;
    if (removed.isEmpty) return;
    if (_globalParameterIcon != null &&
        removed.contains(_globalParameterIcon!.asset)) {
      await setGlobalParameterIcon(
        enabled: true,
        asset: builtinEmblems.first['asset']!,
        shape: _globalParameterIcon!.shape,
      );
    }
    _saveTimer?.cancel();
    await _store.pendingWrites;
    history = EditHistory.fromJson(
      withoutParameterIcons(history.toJson(), removed),
    );
    userStyles = [
      for (final style in userStyles)
        StylePreset.fromJson(withoutParameterIcons(style.toJson(), removed)),
    ];
    revision++;
    if (persist) {
      await templatePreferences?.removeParameterIcons(removed);

      await EditorStorage(directory!).removeParameterIcons(removed);
      await loadDrafts();
    }
    await prepareResources();
    notifyListeners();
  }

  Future<void> setStaruwControl(
    String id,
    dynamic value, {
    bool clear = false,
  }) async {
    final before = revision;
    final candidate = clear
        ? StaruwControls(document).clearPhoto(id)
        : StaruwControls(document).set(id, value);
    await _preview.validateStaruwEdit(candidate, asset);
    if (!_disposed && before == revision) {
      apply(candidate, clear ? '恢复照片参数' : '调整水印');
    }
  }

  Future<void> importStaruwImage(String controlId, {Map? sharedFile}) async {
    final before = revision;
    bool stale() => _disposed || before != revision;
    final result = await StaruwAssetEdit(
      _assets,
    ).image(document, controlId, sharedFile: sharedFile, stale: stale);
    if (result == null || stale()) return;
    await _preview.validateStaruwEdit(result.candidate, asset);
    if (stale()) return;
    if (GlobalParameterIcon.controlsParameterIcon(result.control)) {
      await parameterIconLibrary.register(
        result.assetId,
        result.title,
        restore: true,
      );
      if (stale()) return;
    }
    apply(result.candidate, '导入水印图片');
  }

  Future<void> importStaruwFont(String controlId, {Map? sharedFile}) async {
    final before = revision;
    bool stale() => _disposed || before != revision;
    final candidate = await StaruwAssetEdit(
      _assets,
    ).font(document, controlId, sharedFile: sharedFile, stale: stale);
    if (candidate == null || stale()) return;
    await _preview.validateStaruwEdit(candidate, asset);
    if (!stale()) apply(candidate, '导入签名字体');
  }

  Future<void> importFont({Map? sharedFile, bool select = true}) async {
    if (directory == null) throw const FormatException('导入字库存储不可用');
    final baseRevision = revision;
    final picked = sharedFile ?? await _media.pickFont();
    if (picked == null || _disposed || baseRevision != revision) {
      return;
    }
    // Opening Android's picker makes this Activity inactive and cancels pending
    // render/font work. Start the loading token after that expected lifecycle.
    final intent = ++_fontIntent;
    final bytes = picked['bytes'];
    if (bytes is! Uint8List) throw const FormatException('无法读取字体文件');
    // Validate and load before publishing either the catalog or a history edit.

    final alias = await _assets.loadImportedFont(bytes);
    if (_disposed || intent != _fontIntent || baseRevision != revision) return;
    final font = await _assets.importFont(
      bytes,
      picked['title']?.toString() ?? '导入字体',
    );
    await loadImportedFonts();
    if (_disposed || intent != _fontIntent || baseRevision != revision) return;

    _assets.rememberImportedFont(font, alias, bytes);
    if (select) apply(_selectedFont(FontRef.fromJson(font)), '导入字体');
  }

  Future<StylePreset> installWatermark(WatermarkPackage package) async {
    if (directory == null) throw StateError('存储不可用');
    if (busy) throw StateError('请等待导出完成');
    final style = await watermarkRepository.install(package);
    try {
      final resources = await _assets.loadPackage(style.id);
      await _assets.prepareRegions(style.document);
      final font = await resolveFont(
        style.document.font.resolveFor(asset.metadata),
        packageId: style.id,
        bindings: style.document.resourceBindings,
      );
      if (style.document.xiaomiConfig != null && preview != null) {
        await _render.prepareLunarBindings(style.document, asset);
        _render.makeNativePlan(
          style.document,
          asset,
          preview!,
          resources,
          font,
          null,
        );
      }
      userStyles.insert(0, style);
      notifyListeners();
      return style;
    } catch (_) {
      await _assets.rollbackInstall(style.id);
      rethrow;
    }
  }

  Future<void> prepareResources() async {
    final token = ++_resourcesToken,
        d = StaruwNativeAdapter.project(effectiveDocument()),
        photo = asset;
    final image = preview;
    final resourceKey = _resourceKey(d, photo);
    bool stale() =>
        _disposed ||
        token != _resourcesToken ||
        !identical(preview, image) ||
        _resourceKey(document, asset) != resourceKey;

    await _preview.prepare(
      document: d,
      photo: photo,
      nativeMaterialRevision: nativeMaterialRevision,
      testMode: testMode,
      stale: stale,
      onPrepared: () {
        _renderedDocument = d;
        _renderedAsset = photo;
        _preparedResourceKey = resourceKey;
        notifyListeners();
      },
    );
  }

  Future<void> setXiaomiImageBlur(bool value) async {
    if (useXiaomiImageBlur == value) return;
    useXiaomiImageBlur = value;
    _preview.invalidateBackground();
    if (preview != null) await prepareResources();
  }

  Future<void> setXiaomiGlassWatermark(bool value) async {
    if (useXiaomiGlassWatermark == value) return;
    useXiaomiGlassWatermark = value;
    _preview.invalidateBackground();
    if (preview != null) await prepareResources();
  }

  Future<void> invalidateNativeMaterial() async {
    nativeMaterialRevision++;
    _preview.invalidateBackground();
    if (preview != null) await prepareResources();
  }

  void scheduleSave() {
    if (!writesDrafts || testMode || directory == null) return;
    if (asset.sample && !sampleAvailable) return;
    _deletedDraftIds.remove(asset.id);
    saveStatus = '保存中';
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(saveDraft()),
    );
  }

  Future<void> saveDraft({bool explicit = false}) async {
    if (!writesDrafts || directory == null || testMode) return;
    if (asset.sample && !sampleAvailable) return;
    if (explicit) _deletedDraftIds.remove(asset.id);
    if (_deletedDraftIds.contains(asset.id)) return;
    final snapshot = {
      'id': asset.id,
      'updated': DateTime.now().toIso8601String(),
      'photo': asset.toJson(),
      'history': history.toJson(),
    };
    try {
      _acceptDrafts(await _store.save(snapshot, completesEditing: explicit));
      saveStatus = '已保存';
    } catch (e) {
      saveStatus = '保存失败';
      message = '草稿保存失败：$e';
      if (explicit) rethrow;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> loadDrafts() async {
    if (directory == null) return;
    _acceptDrafts(await _store.load());
    if (!_disposed) notifyListeners();
  }

  void _acceptDrafts(List<Map<String, dynamic>> value) {
    drafts = value;
    _deletedDraftIds.addAll(_store.removedIds);
    _store.removedIds.clear();
  }

  /// Leaving a real-photo session completes its already-applied watermark;
  /// import cancellation and background autosaves never call this transition.
  Future<void> finishPhotoEditing() async {
    if (!writesDrafts || directory == null || testMode || !hasPhoto) return;
    if (asset.sample && !history.canUndo && !history.canRedo) return;
    if (!_deletedDraftIds.contains(asset.id)) {
      await saveDraft();
      if (saveStatus != '已保存') throw StateError('草稿保存失败，请重试');
    }
    _acceptDrafts(await _store.completeEditing());
    if (!_disposed) notifyListeners();
  }

  Future<void> deleteDrafts(Iterable<String> ids) async {
    if (directory == null) throw StateError('草稿存储不可用');
    final selected = ids.toSet();
    if (selected.isEmpty ||
        selected.any((id) => !drafts.any((row) => row['id'] == id))) {
      throw const FormatException('草稿不存在或未选择');
    }
    if (selected.contains(asset.id)) _saveTimer?.cancel();
    _deletedDraftIds.addAll(selected);
    try {
      _acceptDrafts(await _store.delete(selected));
      if (selected.contains(asset.id)) saveStatus = '草稿已删除';
    } finally {
      await loadDrafts();
    }
  }

  Future<void> restore(Map<String, dynamic> draft) async {
    _saveTimer?.cancel();
    _activeDraftResources.add(draft);
    try {
      await saveDraft();
      await setAsset(
        PhotoAsset.fromJson(Map<String, dynamic>.from(draft['photo'] as Map)),
        restored: EditHistory.fromJson(
          Map<String, dynamic>.from(draft['history'] as Map),
        ),
        save: false,
      );
    } finally {
      _activeDraftResources.remove(draft);
    }
  }

  EditHistory _supportedHistory(EditHistory candidate) {
    // Drafts embed their native definition. Refresh retired bundled resources
    // without changing the saved photo, user controls, signatures or history.
    final refreshed = candidate.entries
        .map(
          (entry) =>
              _withoutDeletedIcons(_render.currentFactoryMarks(entry.document)),
        )
        .toList();
    if (List.generate(
      refreshed.length,
      (index) =>
          !identical(refreshed[index], candidate.entries[index].document),
    ).any((changed) => changed)) {
      final json = candidate.toJson();
      json['entries'] = [
        for (var index = 0; index < refreshed.length; index++)
          {
            'label': candidate.entries[index].label,
            'document': refreshed[index].toJson(),
          },
      ];
      candidate = EditHistory.fromJson(json);
    }
    if (!candidate.entries.any(
      (e) => FactoryWatermarkCatalog.isRetiredId(e.document.packageId),
    )) {
      return candidate;
    }
    final fallback = presets
        .firstWhere((s) => s.id == 'factory-standard-8')
        .document;
    final migrated = candidate.toJson();
    migrated['entries'] = candidate.entries.map((entry) {
      final old = entry.document;
      if (!FactoryWatermarkCatalog.isRetiredId(old.packageId)) {
        return entry.toJson();
      }
      return {
        'label': entry.label,
        'document': fallback
            .copyWith(
              enabled: old.enabled,
              caption: old.caption,
              modelOverride: old.modelOverride,
              parametersOverride: old.parametersOverride,
              showModel: old.showModel,
              showParameters: old.showParameters,
              showBrand: old.showBrand,
            )
            .toJson(),
      };
    }).toList();
    inform('迪士尼模板已下线，已切换为标准水印；照片与编辑历史已保留');
    return EditHistory.fromJson(migrated);
  }

  Future<void> saveStyle(String name) async {
    if (name.trim().isEmpty) return;
    final preset = StylePreset(
      'user-${DateTime.now().microsecondsSinceEpoch}',
      name.trim(),
      'assets/samples/watermark_standard.webp',
      document,
    );
    if (directory == null) throw StateError('存储不可用');
    final pkg = await WatermarkPackageBuilder(
      watermarkRepository,
      modelCatalog,
      native: native,
    ).build(preset);
    userStyles.add(await watermarkRepository.install(pkg));
    inform('样式已保存到“自定义”');
  }

  Future<void> persistStyles() async {
    if (directory != null) userStyles = await watermarkRepository.list();
    notifyListeners();
  }

  EditDocument _exportDocument(EditDocument? style) =>
      StaruwNativeAdapter.project(
        withPresetModelTitle(
          effectiveDocument(style ?? document),
          modelCatalog,
        ),
      );

  // The active photo was prepared by setAsset. A restored batch can also
  // export unopened photos, whose old metadata lacks the EXIF equivalent.
  Future<PhotoAsset> _exportPhoto(PhotoAsset photo) async {
    if (testMode || identical(photo, asset)) return photo;
    return _media.withEquivalentFocalLength(photo);
  }

  Future<CanvasLayout> prepareExportLayout({
    PhotoAsset? photo,
    EditDocument? style,
  }) async {
    final design = _exportDocument(style);
    final source = await _exportPhoto(photo ?? asset);
    return _exports.prepareLayout(source, design, () => preview);
  }

  Future<({int width, int height})> exportDimensions({
    PhotoAsset? photo,
    EditDocument? style,
    int sizePercent = 100,
  }) async {
    final layout = scaledExportLayout(
      await prepareExportLayout(photo: photo, style: style),
      sizePercent,
    );
    return (width: layout.width, height: layout.height);
  }

  Future<PhotoExportBasis> prepareExportEstimate({
    PhotoAsset? photo,
    EditDocument? style,
    CanvasLayout? layout,
  }) async {
    final a = photo ?? asset;
    final canvas = layout ?? await prepareExportLayout(photo: a, style: style);

    return _exports.estimate(a, _exportDocument(style), canvas);
  }

  Future<Map<String, dynamic>> export({
    PhotoAsset? photo,
    EditDocument? style,
    bool? staticOutput,
    bool privateCopy = false,
    bool embedOriginal = true,
    int qualityPercent = 100,
    int sizePercent = 100,
  }) async {
    if (busy) throw StateError('导出任务进行中');
    RangeError.checkValueInInterval(qualityPercent, 1, 100, 'qualityPercent');
    RangeError.checkValueInInterval(sizePercent, 1, 100, 'sizePercent');
    final a = photo ?? asset, d = _exportDocument(style);
    staruwNeed(!d.staruwPreserved, 'E_CAPABILITY', '保留模式水印不能导出照片');
    final preserveMotion = !privateCopy && !(staticOutput ?? staticPhotoExport);
    if (directory == null) throw StateError('应用存储不可用');
    final heldResources = {'photo': a.toJson(), 'document': d.toJson()};
    _activeDraftResources.add(heldResources);
    busy = true;
    exportHighResolution = needsTiledExport(
      a.width,
      a.height,
      a.width,
      a.height,
    );
    _exportProgress('preparing');

    try {
      final outputPhoto = privateCopy ? a : await _exportPhoto(a);
      if (_disposed) throw StateError('导出已取消');
      final result = await _exports.save(
        photo: outputPhoto,
        document: d,
        preview: () => preview,
        preserveMotion: preserveMotion,
        privateCopy: privateCopy,
        embedOriginal: embedOriginal,
        qualityPercent: qualityPercent,
        sizePercent: sizePercent,
        cancelled: () => _disposed,
        onProgress: _exportProgress,
        onTiling: (tiled) {
          if (exportHighResolution != tiled) {
            exportHighResolution = tiled;
            notifyListeners();
          }
        },
      );
      message = '已保存 ${result['width']} × ${result['height']} 到相册';
      if (writesDrafts && !testMode && sampleAvailable) {
        try {
          _acceptDrafts(await _store.completeEditing());
        } on FileSystemException {
          // The gallery write has committed. Retrying this photo would create
          // a duplicate if only the local draft index failed to update.
          message = '照片已保存，草稿更新失败';
        }
      }
      return result;
    } finally {
      _activeDraftResources.remove(heldResources);
      busy = false;
      exportStage = null;
      exportHighResolution = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    resources.dispose();
    _fontIntent++;
    _resourcesToken++;
    _saveTimer?.cancel();
    _preview.dispose();
    _assets.dispose();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }
}
