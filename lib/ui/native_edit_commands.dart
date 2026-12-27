import '../platform/native_gateway.dart';
import 'package:watermark_engine/watermark_engine.dart';

import '../application/editing/document_patch.dart';
import '../application/editing/editing_workspace.dart';
import '../application/settings/ui_settings.dart';
import '../application/sharing/media_imports.dart';
import '../application/editor/editor_controller.dart';
import '../domain/editing/metadata_overrides.dart';
import '../protocol/staruw/staruw_native_adapter.dart';
import '../protocol/staruw/contract.dart';
import '../protocol/staruw/controls.dart';
import 'native_command_policy.dart';

/// Editing commands only. No access to the method channel, navigation, the
/// snapshot cache or the dialogs belonging to another workflow.
class NativeEditCommands {
  NativeEditCommands({
    required this.workspace,
    required this.preferences,
    required this.imports,
    required this.exclusive,
  });

  final EditingWorkspace workspace;
  final UiSettings preferences;
  final MediaImports imports;
  final Future<T> Function<T>(Future<T> Function() action, {String? title})
  exclusive;
  final _gate = NativeInteractionGate();

  EditorController get editor => workspace.editor;
  EditorController get photoEditor => workspace.photoEditor;

  void onEditorChanged() => _gate.invalidateUnlessRevision(editor.revision);

  void cancelInteraction() {
    _gate.clear();
    editor.cancelPendingFont();
    editor.cancel();
  }

  /// False means the host's idle cancel did not change any state.
  Future<bool> handle(String action, Map<String, dynamic> command) async {
    switch (action) {
      case 'parameterIcon.delete':
        await exclusive(() async {
          final asset = command['asset'] as String? ?? '';
          await photoEditor.parameterIconLibrary.delete(asset);
          if (preferences.values['defaultParameterIcon'] == asset) {
            await preferences.update({
              'defaultParameterIcon': preferences.defaultIcon,
            });
          }
          await imports.finishParameterIconDeletion();
          await imports.loadParameterIcons();
        }, title: '正在删除图标…');
      case 'parameterIcon.load':
        await imports.loadParameterIcons();
      case 'parameterIcon.import':
        await exclusive(() async {
          final picked = await photoEditor.native.request(
            NativeOperation.pickRegionImage,
          );
          if (picked == null || workspace.disposed) return;
          await imports.importParameterIcon(picked, select: true);
        }, title: '正在导入图标…');
      case 'staruw.set':
      case 'staruw.clear':
      case 'staruw.image':
      case 'staruw.font':
        final id = command['id'] as String? ?? '';
        final control = StaruwControls(
          editor.document,
        ).active.where((c) => c['id'] == id).firstOrNull;
        staruwNeed(control != null, 'E_BINDING', '此控件当前不可用');
        staruwNeed(
          workspace.templateEditor == null || control!['scope'] == 'template',
          'E_SCOPE',
          '模板不能保存照片参数',
        );
        cancelInteraction();
        await exclusive(
          () async {
            if (action == 'staruw.image') {
              await imports.finishParameterIconDeletion();
              await editor.importStaruwImage(id);
            } else if (action == 'staruw.font') {
              await editor.importStaruwFont(id);
            } else {
              await editor.setStaruwControl(
                id,
                command['value'],
                clear: action == 'staruw.clear',
              );
            }
          },
          title: action == 'staruw.image' || action == 'staruw.font'
              ? '正在准备素材…'
              : null,
        );
      case 'position.align':
        if (editor.document.xiaomiConfig != null) {
          throw const FormatException('原厂水印仅支持配置中声明的构图');
        }
        editor.alignWatermark('${command['axis']}', '${command['value']}');
      case 'document.apply':
        final patch = nativeMap(command['patch']);
        if (editor.document.isStaruw &&
            patch.length == 1 &&
            patch['xiaomiOptions'] is Map) {
          final options = nativeMap(patch['xiaomiOptions']);
          if (options.length == 1 &&
              const {
                'showTime',
                'showLocation',
              }.contains(options.keys.single)) {
            final key = options.keys.single;
            final toggle = StaruwNativeAdapter.metadataToggles(
              editor.document,
            )[key];
            staruwNeed(toggle != null, 'E_BINDING', '此模板未声明对应的显示开关');
            final metadata = StaruwNativeAdapter.photo(
              editor.document,
              editor.asset,
            ).metadata;
            if (key == 'showTime' && !hasCaptureTime(metadata)) {
              throw const FormatException('照片没有拍摄时间');
            }
            if (key == 'showLocation' && metadata.formatCoordinates().isEmpty) {
              throw const FormatException('照片没有经纬度');
            }
            cancelInteraction();
            await exclusive(
              () => editor.setStaruwControl(toggle!.id, options[key]),
              title: null,
            );
            break;
          }
        }
        final document = _patchedDocument(patch);
        await exclusive(() async {
          await editor.validateTextEdits(document);
          cancelInteraction();
          editor.apply(document, command['label']?.toString() ?? '修改水印');
        });
      case 'font.load':
        await editor.loadImportedFonts();
      case 'region.import':
        await exclusive(() async {
          final region = command['region']?.toString() ?? '';
          if (region == 'parameters' && editor.usesGlobalParameterIcon) {
            throw const FormatException('参数图标已由实验性功能统一设置');
          }
          if (region == 'parameters') {
            await imports.finishParameterIconDeletion();
          }
          await editor.importRegionImage(region);
          if (region == 'parameters') await imports.loadParameterIcons();
        });
      case 'region.icon':
        await exclusive(
          () => editor.useParameterIcon(command['asset']?.toString() ?? ''),
        );
      case 'region.builtin':
        await exclusive(
          () => editor.useBuiltinEmblem(command['id']?.toString() ?? ''),
        );
        break;
      case 'font.import':
        cancelInteraction();
        await exclusive(editor.importFont, title: '正在导入字体…');
      case 'font.auto':
        cancelInteraction();
        editor.useAutomaticFont();
      case 'font.choose':
        final font = nativeMap(command['font']);
        FontRef.fromJson(font);
        if (font['id'] is! String ||
            !['bundled', 'system', 'imported'].contains(font['source'])) {
          throw const FormatException('无效字体选择');
        }
        _gate.clear();
        editor.cancel();
        if (!await editor.chooseFont(font)) {
          throw FormatException(editor.message ?? '字体选择已取消');
        }
      case 'model.choose':
        final id = command['id'];
        if (id is! String ||
            (id.isNotEmpty && !editor.modelCatalog.any((m) => m['id'] == id))) {
          throw const FormatException('预设型号不存在');
        }
        cancelInteraction();
        editor.apply(
          editor.document.copyWith(
            modelId: id,
            modelOverride: id.isEmpty
                ? ''
                : editor.modelCatalog.firstWhere(
                        (row) => row['id'] == id,
                      )['title']
                      as String,
          ),
          '选择预设型号',
        );
      case 'history.undo':
        cancelInteraction();
        editor.undo();
      case 'history.redo':
        cancelInteraction();
        editor.redo();
      case 'history.jump':
        final index = command['index'];
        if (index is! num ||
            index != index.toInt() ||
            index < 0 ||
            index >= editor.history.entries.length) {
          throw const FormatException('历史记录不存在');
        }
        cancelInteraction();
        editor.history.jump(index.toInt());
        // Applying the same document publishes the jump and refreshes resources
        // without appending an entry or discarding the redo branch.
        editor.apply(editor.document, '恢复历史');
      case 'adjust':
        if (!_adjust(command)) throw FormatException('调整事件已过期，请重新操作');
      case 'interaction.cancel':
        _gate.clear();
        // Native tabs cancel any pending drag before changing panels. An idle
        // switch has no document change to send back across the platform channel.
        if (!editor.history.interacting) return false;
        editor.cancel();
      default:
        throw const FormatException('未知操作');
    }
    return true;
  }

  EditDocument _patchedDocument(Map<String, dynamic> patch) => DocumentPatch(
    document: editor.document,
    metadata: editor.asset.metadata,
    watermarkImageNames: editor.watermarkImageNames,
    usesGlobalParameterIcon: editor.usesGlobalParameterIcon,
  ).apply(patch);

  bool _adjust(Map<String, dynamic> command) {
    // OEM support_scale applies only to flagged nodes through the three presets.
    // Canvas transforms and continuous document-wide sliders are custom-only.
    if (editor.document.xiaomiConfig != null) return false;
    final control = command['control'], phase = command['phase'];
    final id = command['interactionId'], revision = command['revision'];
    if (!{'scale', 'x', 'y', 'opacity', 'blur', 'tint'}.contains(control) ||
        id is! String ||
        id.isEmpty ||
        revision is! num ||
        revision != revision.toInt()) {
      return false;
    }
    final base = revision.toInt();
    if (phase == 'begin') {
      if (editor.history.interacting ||
          !_gate.begin(id, control as String, base, editor.revision)) {
        return false;
      }
      editor.cancelPendingFont();
      editor.begin();
      return true;
    }
    if (!_gate.accepts(id, control as String, base, editor.revision)) {
      return false;
    }
    if (phase == 'cancel') {
      _gate.clear();
      editor.cancel();
      return true;
    }
    if (phase != 'update' && phase != 'end') return false;
    if (command.containsKey('value')) {
      final document = _patchedDocument({control: command['value']});
      editor.previewEdit(document);
    } else if (phase == 'update') {
      return false;
    }
    if (phase == 'end') {
      _gate.clear();
      editor.commit(
        '调整${const {'scale': '大小', 'x': '水平位置', 'y': '垂直位置', 'opacity': '不透明度', 'blur': '模糊强度', 'tint': '背景明暗'}[control]}',
      );
    }
    return true;
  }

  void applyBatchContent() {
    final fields =
        workspace.session.pendingContent[workspace.session.lastPhoto];
    if (fields == null || workspace.batchEditor == null) return;
    final patch = <String, dynamic>{
      for (final key in ['modelOverride', 'caption'])
        if (fields.containsKey(key)) key: fields[key],
    };
    final exif = {
      ...?editor.document.xiaomiOptions['exifOverrides'] as Map?,
      for (final key in ['focal', 'aperture', 'speed', 'iso'])
        if (fields.containsKey(key)) key: fields[key],
    };
    if (exif.isNotEmpty) patch['xiaomiOptions'] = {'exifOverrides': exif};
    editor.apply(_patchedDocument(patch), '修改水印内容');
    workspace.session.pendingContent.remove(workspace.session.lastPhoto);
  }
}
