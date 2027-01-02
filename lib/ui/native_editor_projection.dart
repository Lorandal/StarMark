import 'dart:convert';

import 'package:watermark_engine/watermark_engine.dart';

import '../domain/xiaomi/regions.dart';
import '../application/editor/editor_controller.dart';
import '../domain/editing/builtin_emblems.dart';
import '../domain/editing/photo_asset.dart';
import 'watermark_controls.dart';

typedef StyleRow = ({
  StylePreset style,
  bool custom,
  bool checked,
  bool selected,
});

/// One synchronous projection of the active editor and photo library. It
/// never schedules work or holds state across editor switches.
class NativeEditorProjection {
  const NativeEditorProjection({
    required this.editor,
    required this.photoEditor,
    required this.templateEditing,
    required this.parameterIcons,
    required this.selectedDrafts,
    required this.selectedWatermarks,
    required this.selectingDrafts,
    required this.selectingWatermarks,
  });

  final EditorController editor, photoEditor;
  final bool templateEditing, selectingDrafts, selectingWatermarks;
  final Set<String> selectedDrafts, selectedWatermarks;
  final List<Map<String, dynamic>> parameterIcons;

  List<StyleRow> styleRows(EditDocument doc) {
    final customIds = editor.userStyles.map((s) => s.id).toSet();
    late final selectedDesign = jsonEncode(doc.toJson());
    return [
      for (final style in editor.allStyles)
        (
          style: style,
          custom: customIds.contains(style.id),
          checked: selectedWatermarks.contains(style.id),
          selected: doc.packageId.isNotEmpty
              ? doc.packageId == style.document.packageId
              : style.document.packageId.isEmpty &&
                    selectedDesign == jsonEncode(style.document.toJson()),
        ),
    ];
  }

  Map<String, dynamic> project({
    required EditDocument doc,
    required List<StyleRow> rows,
    required bool includeModels,
    required bool reuseStyles,
  }) {
    final layout = editor.layout;
    return {
      'saveStatus': editor.saveStatus,
      'photo': {
        ...editor.asset.toJson(),
        'parameters': editor.asset.metadata.parameters,
        'displayFocal': editor.asset.metadata.displayFocal,
      },
      'layout': {
        'width': layout.width,
        'height': layout.height,
        'photoX': layout.photoX,
        'photoY': layout.photoY,
        'photoWidth': layout.photoWidth,
        'photoHeight': layout.photoHeight,
      },
      ...WatermarkControls(
        editor,
        templateEditing: templateEditing,
      ).project(doc),
      if (reuseStyles) 'reuseStyles': true,
      if (!reuseStyles)
        'styles': [
          for (final (:style, :custom, :checked, :selected) in rows)
            {
              'id': style.id,
              'title': style.title,
              'image': style.image,
              'stripImage': style.image,
              'mode': style.document.mode.name,
              'custom': custom,
              'native': style.document.xiaomiConfig != null,
              'staruw': style.document.isStaruw,
              'preserve': style.document.staruwPreserved,
              if (style.document.isStaruw)
                'compatibility': style.document.staruwReport,
              'factory': style.factory,
              'checked': checked,
              'category': style.category.isNotEmpty ? style.category : 'custom',
              'categoryTitle': style.categoryTitle.isNotEmpty
                  ? style.categoryTitle
                  : '自定义水印',
              'selected': selected,
            },
        ],
      'drafts': [for (final draft in editor.drafts) _draftRow(draft)],
      'homeResume': _homeResume(),
      'watermarkSelection': {
        'active': selectingWatermarks,
        'selectedCount': selectedWatermarks.length,
        'allSelected':
            rows.isNotEmpty && selectedWatermarks.length == rows.length,
        'canDelete':
            selectedWatermarks.isNotEmpty &&
            selectedWatermarks.every(
              (id) => editor.userStyles.any(
                (style) => style.id == id && !style.factory,
              ),
            ),
      },
      'draftSelection': {
        'active': selectingDrafts,
        'selectedCount': selectedDrafts.length,
        'allSelected':
            editor.drafts.isNotEmpty &&
            selectedDrafts.length == editor.drafts.length,
      },
      'fonts': {
        'bundled': [
          for (final f in bundledFonts.where((f) => f.selectable))
            {
              'id': f.id,
              'title': f.title,
              'source': 'bundled',
              if (f.id == 'mi-sans')
                ...editor.miSansPreview
              else
                'asset': f.asset,
              'weight': f.weight,
              'axes': f.axes,
            },
        ],
        'imported': [for (final f in editor.importedFonts) _copy(f)],
        'effective': editor.effectiveFont.toJson(),
        'automatic': doc.font.automatic,
      },
      if (includeModels)
        'models': [for (final model in editor.modelCatalog) _copy(model)],
      if (!includeModels) 'reuseModels': true,
      'regions': {
        ...regionSupport(doc),
        'marks': builtinEmblems,
        'globalDefault': editor.usesGlobalParameterIcon,
      },
      'parameterIcons': parameterIcons,
      'history': {
        'cursor': editor.history.cursor,
        'canUndo': editor.history.canUndo,
        'canRedo': editor.history.canRedo,
        'entries': [
          for (var i = 0; i < editor.history.entries.length; i++)
            {'index': i, 'label': editor.history.entries[i].label},
        ],
      },
    };
  }

  static Map<String, dynamic> _copy(Map value) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);

  static String photoTitle(PhotoAsset photo) => photo.sample
      ? '示例照片'
      : photo.metadata.model.isEmpty
      ? '未命名照片'
      : photo.metadata.model;

  Map<String, dynamic> _homeResume() {
    final editor = photoEditor;
    // A cold start has the bundled example in the editor. Preview the newest
    // draft without decoding/restoring its full image until Continue is tapped.
    // Older builds autosave the pristine bundled demo on lifecycle changes.
    // It must not displace a real photo or an intentionally edited demo.
    final recent =
        editor.drafts.where((draft) {
          final photo = draft['photo'] as Map;
          final history = draft['history'] as Map;
          return photo['sample'] != true ||
              (history['entries'] as List).length > 1;
        }).firstOrNull ??
        editor.drafts.firstOrNull;
    final draft =
        editor.asset.sample &&
            !editor.history.canUndo &&
            !editor.history.canRedo
        ? recent
        : null;
    final useDraft = draft != null;
    final photo = useDraft ? draft['photo'] as Map : editor.asset.toJson();
    var packageId = editor.document.packageId;
    if (useDraft) {
      final history = draft['history'] as Map;
      final entries = history['entries'] as List;
      final cursor = (history['cursor'] as num? ?? 0).toInt().clamp(
        0,
        entries.length - 1,
      );
      packageId =
          (entries[cursor] as Map)['document']['packageId'] as String? ?? '';
    }
    final style = editor.allStyles
        .where((s) => s.document.packageId == packageId && packageId.isNotEmpty)
        .firstOrNull;
    return {
      'draftId': useDraft ? draft['id'] : '',
      'image': useDraft || editor.hasPhoto ? photo['preview'] : '',
      'watermarkPreview': style?.image ?? '',
    };
  }

  Map<String, dynamic> _draftRow(Map<String, dynamic> draft) {
    final raw = draft['photo'];
    final photo = raw is Map
        ? PhotoAsset.fromJson(Map<String, dynamic>.from(raw))
        : editor.asset;
    return {
      'id': draft['id'] ?? photo.id,
      'title': photoTitle(photo),
      'image': photo.preview,
      'updated': draft['updated'] ?? '',
      'selected': selectedDrafts.contains(draft['id'] ?? photo.id),
    };
  }
}
