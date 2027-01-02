import 'dart:async';

import 'package:flutter/foundation.dart';
import '../platform/ui_gateway.dart';

import '../application/editing/editing_workspace.dart';
import '../application/exporting/batch_export_runner.dart';
import '../application/sharing/media_imports.dart';
import '../application/sharing/share_planner.dart';
import '../application/updates/update_coordinator.dart';
import '../application/editor/editor_controller.dart';
import '../application/updates/app_updates.dart';
import '../application/batch/batch_photo_session.dart';
import '../domain/editing/photo_asset.dart';
import '../application/templates/template_archive.dart';
import '../application/settings/editor_settings.dart';
import 'batch_export_panel.dart';
import 'incoming_share.dart';
import 'native_command_policy.dart';
import 'native_edit_commands.dart';
import 'native_editor_projection.dart';
import 'native_errors.dart';
import 'native_state_publisher.dart';
import 'photo_export_workflow.dart';

final class _UnavailableBatchPhoto implements Exception {
  const _UnavailableBatchPhoto();
}

/// Routes native actions, connects the active workflows and owns page state.
class NativeUiBridge extends ChangeNotifier {
  NativeUiBridge(
    this.photoEditor, {
    this.transport = const MethodChannelUiGateway(),
    AppUpdateService? updateService,
  }) {
    _updates = UpdateCoordinator(
      native: photoEditor.native,
      findUpdate: (updateService ?? AppUpdateService()).check,
      inSettings: () => _page == 'settings',
      publish: publish,
      inform: _report,
    );
    _workspace = EditingWorkspace(
      photoEditor: photoEditor,
      onChange: _editorChanged,
      onBatchSwitch: (message) {
        _lastEditorMessage = message;
        _page = _batchEditor == null ? 'home' : 'editor';
        if (_batchEditor == null) {
          _batchPanel.dismiss();
          _export.clearBatchSettings();
        }
      },
      errorText: nativeErrorText,
    );
    _lastEditorMessage = editor.message;
    _message = editor.message ?? '';
  }

  static const channel = MethodChannelUiGateway.channel;
  final UiGateway transport;
  int canvasBackground = 0x00000000;
  double canvasHorizontalBias = 0;
  final EditorController photoEditor;
  late final UpdateCoordinator _updates;
  late final EditingWorkspace _workspace;
  EditorController? get _templateEditor => _workspace.templateEditor;
  EditorController? get _batchEditor => _workspace.batchEditor;
  EditorController get editor => _workspace.editor;
  StylePreset? get _editingTemplate => _workspace.editingTemplate;
  bool get motionPreviewActive =>
      _page == 'editor' || _page == 'templateEditor';
  bool get motionEnabled =>
      editor.nativePlan?.motion?.manualOnly != true ||
      editor.document.xiaomiOptions['motionEnabled'] == true;
  void enableManualMotion() {
    if (motionEnabled || editor.busy) return;
    final doc = editor.document;
    editor.apply(
      doc.copyWith(
        xiaomiOptions: {...doc.xiaomiOptions, 'motionEnabled': true},
      ),
      '播放动态水印',
      remember: false,
    );
    publish();
  }

  String _templateReturnPage = 'watermarks';

  Future<void> _openTemplate(StylePreset style) async {
    _templateReturnPage = {'watermarks', 'styles'}.contains(_page)
        ? _page
        : 'watermarks';
    if (await _workspace.openTemplate(style)) _page = 'templateEditor';
  }

  void _closeTemplate() {
    _workspace.closeTemplate();
    _page = _templateReturnPage;
  }

  late final _edits = NativeEditCommands(
    workspace: _workspace,
    preferences: _preferences,
    imports: _imports,
    exclusive: _exclusive,
  );
  BatchPhotoSession get _session => _workspace.session;
  List<PhotoAsset> get _batch => _session.photos;
  Set<String> get _selected => _session.selected;
  Map<String, dynamic>? _pendingBatchAction;
  StylePreset? _pendingBatchStyle;
  String? _unavailableBatchId;
  bool _offerBatchImport = false;
  late final BatchExportPanel _batchPanel = BatchExportPanel(
    _batchExport,
    publish,
  );

  Future<void> _resumeBatch([String? firstId]) async {
    if (_batch.isEmpty || _disposed || photoEditor.loading) return;
    if (_batchEditor != null) {
      _page = 'editor';
      return;
    }
    final id = firstId ?? _session.lastPhoto;
    final preferred = _batch.where((p) => p.id == id).firstOrNull;
    // A lost file must not strand the rest of a restored queue. Try the last
    // open photo first, then allow removal or retry of any unavailable ones.
    await _openAvailable([?preferred, ..._batch.where((p) => p != preferred)]);
  }

  Future<void> _openAvailable(
    List<PhotoAsset> choices, {
    bool collapse = false,
  }) async {
    final previous = _batchEditor;
    _unavailableBatchId = null;
    for (final photo in choices) {
      try {
        await _workspace.editBatchPhoto(
          photo.id,
          collapse: collapse,
          cancelInteraction: cancelInteraction,
        );
        _offerBatchImport = false;
        return;
      } catch (_) {
        // A save failure after a successful switch (or reselecting the
        // active photo) is not evidence that the photo cannot be opened.
        if (_disposed ||
            _batchEditor != previous ||
            previous?.asset.id == photo.id) {
          rethrow;
        }
      }
    }
    _unavailableBatchId = choices.first.id;
    throw const _UnavailableBatchPhoto();
  }

  void _dismissUnavailable() {
    if (_unavailableBatchId == null) return;
    // If the entire queue failed, the next visit must allow adding a photo
    // without forcing the user to remove their previous work first.
    _offerBatchImport = _batchEditor == null;
    _unavailableBatchId = null;
  }

  Future<void> _pickBatch() => _photoImport(() async {
    _offerBatchImport = false;
    _unavailableBatchId = null;
    final photos = await photoEditor.pick(multiple: true);
    if (photos.isEmpty || _disposed) return;
    await _acceptSharedPhotos(photos, true);
    _session.expanded = true;
    _workspace.scheduleBatchSave();
  });

  Future<void> _removeBatchPhotos(Set<String> ids) async {
    if (ids.isEmpty) return;
    final removingUnavailable = ids.contains(_unavailableBatchId);
    final current = _batchEditor?.asset.id;
    if (current != null && ids.contains(current)) {
      final index = _batch.indexWhere((p) => p.id == current);
      final remaining = [
        ..._batch.skip(index + 1),
        ..._batch.take(index).toList().reversed,
      ].where((p) => !ids.contains(p.id));
      if (remaining.isEmpty) {
        await _workspace.finishBatchPhoto();
      } else {
        // Load a replacement before releasing the active edit and its history.
        await _openAvailable(remaining.toList());
      }
    }
    _session.removePhotos(ids);
    if (removingUnavailable) _unavailableBatchId = null;
    _batchPanel.clearPreview();
    _batchExport.reset();
    _message = '';
    await flushBatch();
    if (removingUnavailable && _batchEditor == null && _batch.isNotEmpty) {
      try {
        await _resumeBatch();
      } on _UnavailableBatchPhoto {
        // Removal succeeded. The next item needs its own explicit decision.
      }
    }
  }

  void _pickBatchStyle() {
    if (_batchEditor == null || _selected.isEmpty) {
      throw const FormatException('请先勾选要导出的照片');
    }
    _cancelWatermarkSelection();
    _batchPanel.open();
    _batchPanel.selectMode('unified');
    _pickerReturnPage = 'batch';
    _page = 'watermarks';
  }

  Future<void> flushBatch() => _workspace.flushBatch();
  Future<void> saveBatchOnBackground() => _workspace.saveBatchOnBackground();

  final _selectedDrafts = <String>{};
  final _selectedWatermarks = <String>{};
  bool _selectingWatermarks = false;
  bool _selectingDrafts = false;
  String _page = 'home', _message = '', _pickerReturnPage = 'editor';
  String? _lastEditorMessage, _settingsDirectory;
  int _messageId = 0;
  bool _attached = false, _disposed = false, _operationBusy = false;
  bool _shareReady = false;
  final _importStatus = ImportStatus();
  late final _imports = MediaImports(
    photoEditor: photoEditor,
    currentEditor: () => editor,
    templateEditor: () => _templateEditor,
    session: _session,
    preferences: _preferences,
    flushBatch: flushBatch,
    publish: publish,
  );
  late final _shares = IncomingShareImport(
    imports: _imports,
    status: _importStatus,
    planner: () => SharePlanner(
      document: editor.document,
      usesGlobalParameterIcon: editor.usesGlobalParameterIcon,
      templateEditing: _templateEditor != null,
      batchEditing: _batchEditor != null,
      editing: _page == 'editor' || _page == 'templateEditor',
    ),
    canStart: () => _canStartShare,
    exclusive: (action) => _exclusive(action, title: null),
    publish: publish,
    report: _report,
    acceptPhotos: _acceptSharedPhotos,
  );

  void checkIncomingShares() => _shares.checkIncomingShares();

  bool get _canStartShare =>
      _shareReady &&
      !_disposed &&
      !busy &&
      !_workspace.openingTemplate &&
      !_workspace.switchingBatch &&
      !photoEditor.resources.visible &&
      !editor.history.interacting &&
      _updates.available == null &&
      _importStatus.result == null &&
      _pendingBatchAction == null &&
      _pendingBatchStyle == null &&
      _unavailableBatchId == null &&
      !_batchPanel.visible &&
      !_export.hasDialog &&
      !_privacyPrompt &&
      _describedStyle == null;

  Future<void> _openImportedPhoto(PhotoAsset photo) async {
    await _imports.openImportedPhoto(photo, inEditor: _page == 'editor');
    _page = 'editor';
  }

  Future<void> _acceptSharedPhotos(List<PhotoAsset> photos, bool batch) async {
    if (batch) {
      if (_page == 'editor' && _batchEditor == null) {
        await photoEditor.finishPhotoEditing();
      }
      await _imports.addImportedBatch(photos);
      // A detached template or batch editor keeps its unsaved field edits.
      if (_templateEditor == null && _batchEditor == null) {
        await _resumeBatch(photos.firstOrNull?.id);
      }
    } else {
      await _openImportedPhoto(photos.single);
    }
  }

  void _report(String message) {
    _message = message;
    _messageId++;
  }

  late final _batchExport = BatchExportRunner(
    session: _session,
    directory: () => photoEditor.directory,
    flushBatch: flushBatch,
    failureReason: batchFailureReason,
    publish: () {
      if (_batchPanel.previewing) _batchPanel.clearPreview();
      publish();
    },
    report: _report,
  );
  late final _export = PhotoExportWorkflow(
    currentEditor: () => editor,
    currentPage: () => _page,
    batch: _batchExport,
    preferences: _preferences,
    exclusive: (action) => _exclusive(action, title: null),
    publish: publish,
  );
  bool _privacyPrompt = false;
  int _operationId = 0;
  StylePreset? _describedStyle;
  late final _preferences = editorSettings(
    photoEditor,
    applyToEditor: _applySettings,
    publish: publish,
  );
  Map<String, dynamic> get _settings => _preferences.values;

  bool get busy => _operationBusy || _batchExport.running || editor.busy;

  late final _publisher = NativeStatePublisher(
    editorProjection: () => NativeEditorProjection(
      editor: editor,
      photoEditor: photoEditor,
      templateEditing: _templateEditor != null,
      parameterIcons: _imports.parameterIcons,
      selectedDrafts: _selectedDrafts,
      selectedWatermarks: _selectedWatermarks,
      selectingDrafts: _selectingDrafts,
      selectingWatermarks: _selectingWatermarks,
    ),
    workflowSnapshot: _workflowSnapshot,
    send: transport.send,
  );

  Map<String, dynamic> get snapshot => _publisher.snapshot;

  Map<String, dynamic> _workflowSnapshot() {
    final stylesByPackage = {
      if (_batch.isNotEmpty)
        for (final style in editor.allStyles)
          if (style.document.packageId.isNotEmpty)
            style.document.packageId: style,
    };
    StylePreset? photoStyle(String id) {
      final document = _session.histories[id]!.current;
      if (!document.enabled) return BatchExportPanel.none;
      return stylesByPackage[document.packageId];
    }

    return {
      'template': {
        'active': _templateEditor != null,
        'id': _editingTemplate?.id,
        'title': _editingTemplate?.title,
        'favorite': (_settings['favoriteStyles'] as List).contains(
          _editingTemplate?.id,
        ),
        'hasDiagnostics':
            (_editingTemplate?.document.staruwReport['diagnostics'] as List?)
                ?.isNotEmpty ==
            true,
        'dirty': _workspace.templateDirty,
      },
      'version': 1,
      'page': _page,
      'shareImport': _shares.choiceSnapshot,
      'returnPage': _templateEditor != null
          ? _templateReturnPage
          : _page == 'watermarks'
          ? _pickerReturnPage
          : 'home',
      'ready': !editor.loading && editor.renderAssets != null,
      'busy': busy,
      'appUpdate': {
        'checking': _updates.checking,
        'opening': _updates.opening,
        'available': _updates.available != null,
        'versionName': _updates.available?.versionName ?? '',
        'releaseNotes': _updates.available?.releaseNotes ?? '',
      },
      'operation': {
        'active': _operationBusy && _importStatus.operationTitle != null,
        'title': _importStatus.operationTitle,
        'id': _operationId,
      },
      'import': _importStatus.toJson(),
      'resources': photoEditor.resourceState,
      'privacyPrompt': _privacyPrompt,
      if (_privacyPrompt) 'privacyCustomScene': editor.document.isStaruw,
      'exportDialog': _export.dialogSnapshot,
      'export': {
        'active': editor.exportStage != null,
        'stage': editor.exportStage,
        'single': !_batchExport.running,
        'highResolution': editor.exportHighResolution,
      },
      'revision': editor.revision,
      if (_describedStyle case final style?)
        'templateDiagnostics': {
          'title': style.title,
          'preserve': style.document.staruwPreserved,
          'items': style.document.staruwReport['diagnostics'] ?? const [],
        },
      'materialRevision': editor.nativeMaterialRevision,
      'message': _message,
      'messageId': _messageId,
      'batch': {
        ..._batchPanel.snapshot(
          editing: _page == 'editor' && _batchEditor != null,
        ),
        'active': _batchEditor != null,
        'currentId': _session.lastPhoto,
        'expanded': _session.expanded,
        'defaultPackage': _session.defaultDesign?.packageId,
        'pendingContent': _session.pendingContent[_session.lastPhoto],
        'confirmContent': _pendingBatchAction != null,
        'unavailableId': _unavailableBatchId,
        'confirmStyle': _pendingBatchStyle?.title,
        'confirmStyleId': _pendingBatchStyle?.id,
        'items': [
          for (final photo in _batch)
            {
              'id': photo.id,
              'title': photo.originalName?.trim().isNotEmpty == true
                  ? photo.originalName
                  : NativeEditorProjection.photoTitle(photo),
              'image': photo.preview,
              'styleTitle': photoStyle(photo.id)?.title ?? '自定义水印',
              'styleId': photoStyle(photo.id)?.id,
              'width': photo.width,
              'height': photo.height,
              'selected': _selected.contains(photo.id),
              'adjusted': _session.histories[photo.id]?.canUndo == true,
              'result': _session.results[photo.id],
              'canRetry': _batchExport.canRetry(photo.id),
              if (_session.results[photo.id] == '失败')
                'failureReason': _session.failureReasons[photo.id],
            },
        ],
        'selectedCount': _selected.length,
        'completed': _batchExport.completed,
        'total': _batchExport.total,
        'failed': _batchExport.failed,
        'running': _batchExport.running,
        'cancelled': _batchExport.cancelled,
        'resultMessage': _batchExport.resultMessage,
      },
      'settings': _batchPanel.visible
          ? _export.batchSettings
          : Map<String, dynamic>.from(_settings),
    };
  }

  /// Attach before editor initialization so a native sync is never dropped.
  void attach() {
    if (_attached || _disposed) return;
    _attached = true;
    transport.listen((method, arguments) async {
      if (method == 'share.available') {
        checkIncomingShares();
        return null;
      }
      if (method == 'canvas.presentation') {
        final values = arguments as Map;
        final color = (values['background'] as int).toUnsigned(32);
        final bias = (values['horizontalBias'] as num).toDouble().clamp(
          -1.0,
          1.0,
        );
        if (canvasBackground != color || canvasHorizontalBias != bias) {
          canvasBackground = color;
          canvasHorizontalBias = bias;
          notifyListeners();
        }
        return null;
      }
      if (method == 'import.progress') {
        if (_importStatus.pending &&
            ['reading', 'preparing'].contains(arguments)) {
          _importStatus.stage = arguments as String;
          publish();
        }
        return null;
      }
      if (method != 'command') return _failure('未知界面方法');
      try {
        if (arguments is! Map) throw const FormatException('无效命令');
        return await handleCommand(Map<String, dynamic>.from(arguments));
      } catch (error) {
        return _failure(nativeErrorText(error));
      }
    });
    publish();
  }

  Future<void> initialize() async {
    await _loadUiSettings();
    _shareReady = true;
    checkIncomingShares();
  }

  Future<void> _loadUiSettings() async {
    final directory = editor.directory;
    if (directory == null || directory.path == _settingsDirectory) return;
    _settingsDirectory = directory.path;
    try {
      await _session.load(directory);
    } on FormatException catch (e) {
      editor.inform(e.message);
    }
    await _preferences.restore(dark: editor.dark);
  }

  Future<void> _applySettings(Map<String, dynamic> next) async {
    await editor.setXiaomiImageBlur(next['xiaomiImageBlur'] == true);
    await editor.setXiaomiGlassWatermark(next['glassWatermark'] == true);
    editor.staticPhotoExport = next['staticPhotoExport'] == true;
    editor.autoRemoveWatermark = next['autoRemoveWatermark'] == true;
    await _imports.applyParameterIconSetting(next);
  }

  void _editorChanged() {
    if (_disposed) return;
    final watermarkIds = photoEditor.allStyles.map((style) => style.id).toSet();
    _selectedWatermarks.removeWhere((id) => !watermarkIds.contains(id));
    if (watermarkIds.isEmpty) _selectingWatermarks = false;
    final draftIds = photoEditor.drafts.map((draft) => draft['id']).toSet();
    _selectedDrafts.removeWhere((id) => !draftIds.contains(id));
    if (draftIds.isEmpty) _selectingDrafts = false;
    _edits.onEditorChanged();
    if (editor.message != null && editor.message != _lastEditorMessage) {
      _message = editor.message!;
      _messageId++;
    }
    _lastEditorMessage = editor.message;
    publish();
  }

  void publish() {
    if (_disposed) return;
    _shares.schedule();
    notifyListeners();
    if (!_attached) return;
    _publisher.schedule();
  }

  void cancelInteraction() => _edits.cancelInteraction();

  Map<String, dynamic> _failure(String message) {
    _report(message);
    publish();
    return {'ok': false, 'message': message};
  }

  Future<void> _photoImport(Future<void> Function() action) =>
      _exclusive(() async {
        _importStatus.pending = true;
        _importStatus.result = null;
        _importStatus.progress = null;
        try {
          await action();
        } finally {
          _importStatus.pending = false;
          _importStatus.stage = null;
          publish();
        }
      }, title: null);

  Future<T> _exclusive<T>(
    Future<T> Function() action, {
    String? title = '正在处理…',
  }) async {
    _operationBusy = true;
    _importStatus.operationTitle = title;
    _operationId++;
    publish();
    try {
      return await action();
    } finally {
      _operationBusy = false;
      _importStatus.operationTitle = null;
      publish();
    }
  }

  static const _pages = {
    'home',
    'editor',
    'styles',
    'watermarks',
    'batch',
    'settings',
    'components',
    'licenses',
    'experiments',
  };
  Future<Map<String, dynamic>> handleCommand(
    Map<String, dynamic> command,
  ) async {
    if (_disposed) return {'ok': false, 'message': '编辑器已关闭'};
    try {
      if (command['version'] != 1) throw const FormatException('不支持此界面协议版本');
      final action = command['action'];
      if (action is! String) throw const FormatException('命令缺少操作名称');
      final resources = photoEditor.resources;
      if (resources.visible && action == 'navigate.back') {
        resources.dismiss();
        return {'ok': true};
      }
      if (action == 'share.choose' ||
          action == 'share.cancel' ||
          (action == 'navigate.back' && _shares.choosing)) {
        return _shares.answer(action, command);
      }
      if (_shares.applying &&
          (action == 'navigate' ||
              action == 'navigate.back' ||
              action == 'settings.update')) {
        return _failure('请等待分享导入完成');
      }
      if (_describedStyle != null &&
          (action == 'navigate.back' || action == 'style.describe.dismiss')) {
        _describedStyle = null;
        publish();
        return {'ok': true};
      }
      if (action == 'navigate') _describedStyle = null;
      if (_unavailableBatchId != null && action == 'navigate.back') {
        _dismissUnavailable();
        publish();
        return {'ok': true};
      }
      if (action == 'navigate') _dismissUnavailable();
      if (_privacyPrompt && action == 'navigate.back') {
        _privacyPrompt = false;
        publish();
        return {'ok': true};
      }
      if (action == 'navigate') _privacyPrompt = false;
      if (_export.hasDialog && action == 'navigate.back') {
        _export.dismiss();
        publish();
        return {'ok': true};
      }
      if (action == 'navigate') _export.dismiss(force: true);
      if (action == 'navigate.back' &&
          _page == 'editor' &&
          _batchPanel.visible) {
        if (_batchPanel.previewing) {
          _batchPanel.clearPreview();
        } else {
          _batchPanel.dismiss();
        }
        publish();
        return {'ok': true};
      }
      if ((_workspace.switchingBatch ||
              (_batchEditor != null && busy) ||
              (busy && command['page'] == 'batch')) &&
          (action == 'navigate' || action == 'navigate.back')) {
        return _failure('请等待当前任务完成');
      }
      if (_batchEditor != null &&
          _session.pendingContent.containsKey(_session.lastPhoto) &&
          {
            'batch.edit',
            'batch.done',
            'batch.remove',
            'batch.removeSelected',
            'batch.openExport',
            'batch.export',
            'batch.exportCurrent',
            'photo.export',
            'navigate',
            'navigate.back',
            'style.apply',
          }.contains(action) &&
          _page == 'editor') {
        _pendingBatchAction = Map.of(command);
        publish();
        return {'ok': true};
      }
      NativeCommandPolicy.validate(
        action,
        command,
        busy: busy,
        templateEditing: _templateEditor != null,
        staruw: editor.document.isStaruw,
      );
      switch (action) {
        case 'style.describe':
          _describedStyle = _editingTemplate ?? _style(command['id']);
        case 'template.edit':
          cancelInteraction();
          await _exclusive(
            () => _openTemplate(_style(command['id'])),
            title: '正在打开模板…',
          );
        case 'template.favorite':
          final style = _editingTemplate;
          if (style == null) throw const FormatException('未打开模板');
          await _preferences.toggleFavorite(style.id);
        case 'template.save':
          final style = _editingTemplate;
          if (style == null) throw const FormatException('未打开模板');
          cancelInteraction();
          await _exclusive(() async {
            await _workspace.saveTemplate();
            if (!_disposed) _closeTemplate();
          });
        case 'template.reset':
          if (_editingTemplate == null) throw const FormatException('未打开模板');
          editor.apply(_editingTemplate!.document, '恢复出厂设置');
        case 'sync':
          _publisher.invalidateHost();
          break;
        case 'navigate':
          _workspace.cancelOpeningTemplate();
          final page = command['page'];
          if (!_pages.contains(page)) throw const FormatException('未知页面');
          if (page == 'batch') {
            cancelInteraction();
            _cancelWatermarkSelection();
            _pendingBatchStyle = null;
            if (_batch.isEmpty || _offerBatchImport) {
              await _pickBatch();
            } else {
              if (_page == 'editor' && _batchEditor == null) {
                await photoEditor.finishPhotoEditing();
              }
              await _exclusive(_resumeBatch, title: null);
            }
            break;
          }
          if (page == 'watermarks') {
            final previous =
                command['returnPage'] ?? (_page == 'editor' ? _page : 'home');
            if (previous == 'batch') {
              _pickBatchStyle();
              break;
            }
            if (!['editor', 'home', 'styles', 'batch'].contains(previous)) {
              throw const FormatException('无效水印页返回位置');
            }
            _pickerReturnPage = previous as String;
          }
          cancelInteraction();
          if (_page == 'editor' &&
              !['editor', 'watermarks', 'styles'].contains(page)) {
            if (_batchEditor != null) {
              await _workspace.finishBatchPhoto();
            } else {
              await editor.finishPhotoEditing();
            }
          }
          if (page == 'editor' && !editor.hasPhoto) {
            _message = '请选择照片';
            _messageId++;
            _page = 'home';
            break;
          }
          _page = page as String;
          if (_page == 'experiments') {
            await _exclusive(_imports.loadParameterIcons, title: '正在读取图标…');
          }
          if (!['watermarks', 'styles'].contains(_page)) {
            _cancelWatermarkSelection();
          }
        case 'navigate.back':
          if (_pendingBatchAction != null || _pendingBatchStyle != null) {
            _pendingBatchAction = null;
            _pendingBatchStyle = null;
            break;
          }
          if (_selectingWatermarks &&
              ['watermarks', 'styles'].contains(_page)) {
            _cancelWatermarkSelection();
            break;
          }
          if (_workspace.openingTemplate) {
            _workspace.cancelOpeningTemplate();
            break;
          }
          if (_templateEditor != null) {
            _closeTemplate();
            break;
          }
          cancelInteraction();
          if (_page == 'editor' && _batchEditor != null) {
            await _exclusive(_workspace.finishBatchPhoto, title: null);
            break;
          }
          if (_page == 'editor') await editor.finishPhotoEditing();
          _page = _page == 'watermarks'
              ? _pickerReturnPage == 'batch'
                    ? 'editor'
                    : _pickerReturnPage
              : ['components', 'licenses', 'experiments'].contains(_page)
              ? 'settings'
              : 'home';
        case 'photo.import':
          cancelInteraction();
          await _photoImport(() async {
            final photos = await editor.pick();
            if (photos.isEmpty) return;
            await _openImportedPhoto(photos.first);
          });
        case 'photo.export':
          cancelInteraction();
          await _export.request(
            _batchEditor == null
                ? PhotoExportScope.photo
                : PhotoExportScope.batchPhoto,
          );
        case 'photo.privacy':
          if (_page != 'editor' || _batchEditor != null || _export.hasDialog) {
            throw const FormatException('请在单张编辑中保存隐私副本');
          }
          cancelInteraction();
          _privacyPrompt = true;
        case 'photo.privacy.cancel':
          _privacyPrompt = false;
        case 'photo.privacy.save':
          if (!_privacyPrompt || _page != 'editor' || _batchEditor != null) {
            return {'ok': false};
          }
          _privacyPrompt = false;
          await _export.request(
            PhotoExportScope.privatePhoto,
            hidePlace: command['hidePlace'] != false,
          );
        case 'export.options':
          cancelInteraction();
          final batchOptions = _batchPanel.visible && _batchEditor != null;
          await _export.request(
            batchOptions
                ? PhotoExportScope.selection
                : _batchEditor != null
                ? PhotoExportScope.batchPhoto
                : PhotoExportScope.photo,
            options: true,
            unifiedDesign:
                batchOptions && _batchPanel.unified && _batchPanel.hasChoice
                ? _batchPanel.design
                : null,
          );
        case 'export.preview':
        case 'export.preset.save':
        case 'export.preset.remove':
        case 'export.apply':
        case 'export.confirm':
        case 'export.dismiss':
          await _export.handleDialog(action, command);
        case 'draft.restore':
          final draft = editor.drafts
              .where((d) => d['id'] == command['id'])
              .firstOrNull;
          if (draft == null) throw const FormatException('草稿不存在');
          cancelInteraction();
          await _exclusive(() => editor.restore(draft), title: '正在打开草稿…');
          _page = 'editor';
        case 'draft.save':
          cancelInteraction();
          await _exclusive(
            () => editor.saveDraft(explicit: true),
            title: '正在保存草稿…',
          );
        case 'draft.selection.begin':
        case 'draft.selection.toggle':
          final id = command['id'];
          if (id is! String || !editor.drafts.any((row) => row['id'] == id)) {
            throw const FormatException('草稿不存在');
          }
          if (action == 'draft.selection.begin') {
            _selectingDrafts = true;
            _selectedDrafts.add(id);
          } else {
            if (!_selectingDrafts) throw const FormatException('请先选择草稿');
            if (!_selectedDrafts.remove(id)) _selectedDrafts.add(id);
          }
        case 'draft.selection.all':
          if (command['selected'] is! bool) {
            throw const FormatException('无效选择状态');
          }
          _selectingDrafts = true;
          _selectedDrafts.clear();
          if (command['selected'] == true) {
            _selectedDrafts.addAll(
              editor.drafts.map((row) => row['id'] as String),
            );
          }
        case 'draft.selection.cancel':
          _selectingDrafts = false;
          _selectedDrafts.clear();
        case 'draft.delete':
          final ids = command['ids'];
          if (command['confirmed'] != true ||
              !_selectingDrafts ||
              ids is! List ||
              ids.isEmpty ||
              ids.any((id) => id is! String || !_selectedDrafts.contains(id))) {
            throw const FormatException('请确认删除选中的草稿');
          }
          await _exclusive(
            () => editor.deleteDrafts(ids.cast<String>()),
            title: '正在删除草稿…',
          );
          _selectedDrafts.clear();
          _selectingDrafts = false;
        case 'style.apply':
          final destination =
              _page == 'watermarks' && _pickerReturnPage == 'batch'
              ? 'batch'
              : 'editor';
          cancelInteraction();
          if (destination == 'batch') {
            if (_selected.isEmpty) throw const FormatException('请先勾选要导出的照片');
            _pendingBatchStyle = command['id'] == 'none'
                ? BatchExportPanel.none
                : _style(command['id']);
            break;
          }
          final style = _style(command['id']);
          final startingRevision = editor.revision;
          await _exclusive(() => editor.applyStyle(style), title: '正在准备水印…');
          if (editor.revision != startingRevision) {
            await _preferences.rememberAppliedStyle(style.id);
          }
          if (command['stayOnPage'] != true) {
            _page = destination == 'editor' && !editor.hasPhoto
                ? 'home'
                : destination;
            if (_page == 'home' && !editor.hasPhoto) {
              _message = '请选择照片';
              _messageId++;
            }
          }
        case 'watermark.selection.begin':
        case 'watermark.selection.toggle':
          _requireWatermarkLibrary();
          final style = _style(command['id']);
          if (action == 'watermark.selection.begin') {
            _selectingWatermarks = true;
            _selectedWatermarks.add(style.id);
          } else {
            if (!_selectingWatermarks) throw const FormatException('请先选择水印');
            if (!_selectedWatermarks.remove(style.id)) {
              _selectedWatermarks.add(style.id);
            }
          }
        case 'watermark.selection.all':
          _requireWatermarkLibrary();
          if (command['selected'] is! bool) {
            throw const FormatException('无效选择状态');
          }
          _selectingWatermarks = true;
          _selectedWatermarks.clear();
          if (command['selected'] == true) {
            _selectedWatermarks.addAll(
              editor.allStyles.map((style) => style.id),
            );
          }
        case 'watermark.selection.cancel':
          _cancelWatermarkSelection();
        case 'watermark.export':
          final styles = _selectedWatermarkStyles(command['ids']);
          await _exclusive(
            () => TemplateArchive(editor).exportStyles(styles),
            title: '正在导出水印…',
          );
        case 'watermark.delete':
          final styles = _selectedWatermarkStyles(command['ids']);
          if (command['confirmed'] != true ||
              styles.any(
                (style) =>
                    style.factory ||
                    !editor.userStyles.any(
                      (custom) => custom.id == style.id && !custom.factory,
                    ),
              )) {
            throw const FormatException('仅可确认删除选中的自定义水印');
          }
          await _exclusive(() async {
            try {
              await editor.watermarkRepository.removeFromLibrary(
                styles.map((style) => style.id),
              );
            } finally {
              await editor.persistStyles();
            }
          }, title: '正在删除水印…');
          final removed = styles.map((style) => style.id).toSet();
          await _preferences.removeStyles(removed);
          _cancelWatermarkSelection();
          editor.inform('已删除 ${styles.length} 款自定义水印');
        case 'style.export':
          final style = _style(command['id']);
          await _exclusive(
            () => TemplateArchive(editor).exportStyle(style),
            title: '正在导出水印…',
          );
        case 'style.save':
          final title = command['title'];
          if (title is! String ||
              title.trim().isEmpty ||
              title.trim().length > 40) {
            throw const FormatException('样式名称需要 1–40 个字符');
          }
          cancelInteraction();
          await _exclusive(() => editor.saveStyle(title), title: '正在保存水印…');
        case 'style.import':
          _importStatus.cancelled = false;
          _importStatus.result = null;
          _importStatus.progress = null;
          await _exclusive(() async {
            _importStatus.stage = 'watermarks';
            publish();
            try {
              final result = await TemplateArchive(editor).importFromPicker(
                isCancelled: () => _importStatus.cancelled || _disposed,
                onProgress: (progress) {
                  _importStatus.progress = progress.toJson();
                  publish();
                },
              );
              _importStatus.result = result?.toJson();
            } catch (error) {
              _importStatus.result = {
                'installed': 0,
                'skipped': 0,
                'failed': 1,
                'conflicts': 0,
                'cancelled': false,
                'aborted': true,
                'error': nativeErrorText(error),
                'total': 0,
                'completed': 0,
                'remaining': <String>[],
                'ignored': <String>[],
                'items': <Map>[],
              };
              rethrow;
            } finally {
              _importStatus.stage = null;
              publish();
            }
          }, title: null);
        case 'style.import.cancel':
          _importStatus.cancelled = true;
        case 'style.import.dismiss':
          _importStatus.result = null;
          _importStatus.progress = null;
        case 'styles.refresh':
          await _exclusive(editor.persistStyles, title: '正在刷新水印…');
        case 'batch.add':
          await _pickBatch();
        case 'batch.dismissUnavailable':
          _dismissUnavailable();
        case 'batch.edit':
          if (_page != 'editor' || _batchEditor == null) {
            throw const FormatException('请先进入批量任务');
          }
          final photo = _batch.where((p) => p.id == command['id']).firstOrNull;
          if (photo == null) throw const FormatException('批量照片不存在');
          await _exclusive(
            () =>
                _openAvailable([photo], collapse: command['collapse'] == true),
            title: null,
          );
        case 'batch.done':
          if (_batchEditor == null) throw const FormatException('请先打开批量照片');
          cancelInteraction();
          await _exclusive(_workspace.finishBatchPhoto, title: null);
        case 'batch.tray':
          if (_batchEditor == null) break;
          _session.expanded = command['expanded'] == true;
          _workspace.scheduleBatchSave();
        case 'batch.stageContent':
          if (_batchEditor?.asset.id != command['id'] || _batchEditor == null) {
            break;
          }
          final fields = nativeMap(command['fields']);
          if (fields.isEmpty) {
            _session.pendingContent.remove(command['id']);
          } else {
            _session.pendingContent[command['id'] as String] = fields;
          }
          _workspace.scheduleBatchSave();
        case 'batch.resolveContent':
          final pending = _pendingBatchAction;
          if (pending == null) break;
          final decision = command['decision'];
          if (decision == 'apply') {
            _edits.applyBatchContent();
          } else if (decision == 'discard') {
            _session.pendingContent.remove(_session.lastPhoto);
          } else {
            _pendingBatchAction = null;
            break;
          }
          _pendingBatchAction = null;
          _workspace.scheduleBatchSave();
          return await handleCommand(pending);
        case 'batch.applyContent':
          _edits.applyBatchContent();
          _workspace.scheduleBatchSave();
        case 'batch.confirmStyle':
          final style = _pendingBatchStyle;
          if (style == null) break;
          _pendingBatchStyle = null;
          if (command['confirmed'] == true) {
            await _exclusive(() async {
              final design = style == BatchExportPanel.none
                  ? style.document
                  : await _workspace.batchExportDesign(style);
              if (style != BatchExportPanel.none) {
                await _preferences.rememberAppliedStyle(style.id);
              }
              if (_disposed) return;
              _batchPanel.confirm(style, design);
              _page = 'editor';
            }, title: null);
          }
        case 'batch.openExport':
          if (busy && !_batchExport.running) {
            throw const FormatException('请等待当前任务完成');
          }
          if (_batchEditor == null || _page != 'editor') {
            throw const FormatException('请先打开批量照片');
          }
          if (!_batchExport.running) cancelInteraction();
          _batchPanel.open();
        case 'batch.dismissExport':
          _batchPanel.dismiss();
        case 'batch.mode':
          _batchPanel.selectMode(command['mode']);
        case 'batch.pickStyle':
          _pickBatchStyle();
        case 'batch.preview':
          _batchPanel.preview(editor, command['id'] as String?);
        case 'batch.exportCurrent':
          if (_batchEditor == null) throw const FormatException('请先打开批量照片');
          await _export.request(PhotoExportScope.batchPhoto);
        case 'batch.toggle':
          _batchPanel.clearPreview();
          final id = command['id'];
          if (!_batch.any((p) => p.id == id)) {
            throw const FormatException('批量照片不存在');
          }
          if (!_selected.remove(id)) _selected.add(id as String);
          _workspace.scheduleBatchSave();
        case 'batch.selectAll':
          _batchPanel.clearPreview();
          if (command['selected'] is! bool) {
            throw const FormatException('无效选择状态');
          }
          _selected.clear();
          if (command['selected'] == true) {
            _selected.addAll(_batch.map((p) => p.id));
          }
          _workspace.scheduleBatchSave();
        case 'batch.remove':
          final id = command['id'];
          if (id is! String ||
              !_session.histories.containsKey(id) ||
              (_unavailableBatchId != null && id != _unavailableBatchId)) {
            throw const FormatException('批量照片不存在');
          }
          await _exclusive(() => _removeBatchPhotos({id}), title: null);
        case 'batch.removeSelected':
          await _exclusive(
            () => _removeBatchPhotos(Set.of(_selected)),
            title: null,
          );
        case 'batch.export':
          cancelInteraction();
          await _export.request(
            command['failedOnly'] == true
                ? PhotoExportScope.failed
                : PhotoExportScope.selection,
            unifiedDesign: _batchPanel.design,
          );
        case 'batch.cancel':
          _batchExport.cancel();
        case 'resources.open':
          if (_page == 'settings') await resources.open();
        case 'resources.start':
          unawaited(resources.start());
        case 'resources.dismiss':
          resources.dismiss();
        case 'resources.cancel':
          resources.cancel();
        case 'settings.update':
          await _preferences.update(nativeMap(command['patch']));
        case 'settings.checkUpdate':
          await _updates.check();
        case 'app.checkUpdateOnLaunch':
          await _updates.check(onLaunch: true);
        case 'settings.dismissUpdate':
          _updates.dismiss();
        case 'settings.openUpdate':
          await _updates.open();
        case 'material.changed':
          await editor.invalidateNativeMaterial();
        case 'message.clear':
          _message = '';
          editor.message = null;
          _lastEditorMessage = null;
        default:
          if (!await _edits.handle(action, command)) return {'ok': true};
      }
      if (_page != 'settings') _updates.leaveSettings();
      publish();
      return {'ok': true};
    } on _UnavailableBatchPhoto {
      // The native recovery dialog already explains the problem.
      publish();
      return {'ok': false, 'message': '无法打开这张照片'};
    } catch (error) {
      return _failure(nativeErrorText(error));
    }
  }

  void _cancelWatermarkSelection() {
    _selectingWatermarks = false;
    _selectedWatermarks.clear();
  }

  void _requireWatermarkLibrary() {
    if (!['watermarks', 'styles'].contains(_page) || _templateEditor != null) {
      throw const FormatException('请先打开水印页');
    }
  }

  List<StylePreset> _selectedWatermarkStyles(dynamic ids) {
    _requireWatermarkLibrary();
    if (!_selectingWatermarks ||
        ids is! List ||
        ids.isEmpty ||
        ids.length != _selectedWatermarks.length ||
        ids.toSet().length != ids.length ||
        ids.any((id) => id is! String || !_selectedWatermarks.contains(id))) {
      throw const FormatException('请先选择水印');
    }
    return ids.map(_style).toList();
  }

  StylePreset _style(dynamic id) {
    final style = editor.allStyles.where((s) => s.id == id).firstOrNull;
    if (style == null) throw const FormatException('水印样式不存在');
    return style;
  }

  @override
  void dispose() {
    _disposed = true;
    _publisher.dispose();
    _updates.dispose();
    _shares.dispose();
    _batchPanel.clearPreview();
    _export.dispose();
    _workspace.dispose();
    if (_attached) transport.listen(null);
    super.dispose();
  }
}
