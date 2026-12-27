import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:watermark_engine/watermark_engine.dart';
import 'application/editor/editor_controller.dart';
import 'ui/motion_preview.dart';
import 'platform/native_gateway.dart';
import 'platform/ui_gateway.dart';
import 'application/updates/app_updates.dart';
import 'ui/native_ui_bridge.dart';

/// Flutter owns the photo surface and its playback controls under Compose.
class StarMarkApp extends StatefulWidget {
  final NativeGateway native;
  final UiGateway transport;
  final AppUpdateService? updates;
  final bool testMode;
  final EditorController? controller;
  final NativeUiBridge? uiBridge;
  const StarMarkApp({
    super.key,
    this.native = const MethodChannelGateway(),
    this.transport = const MethodChannelUiGateway(),
    this.updates,
    this.testMode = false,
    this.controller,
    this.uiBridge,
  });

  @override
  State<StarMarkApp> createState() => _StarMarkAppState();
}

class _StarMarkAppState extends State<StarMarkApp> with WidgetsBindingObserver {
  late final EditorController photoEditor =
      widget.uiBridge?.editor ??
      widget.controller ??
      EditorController(testMode: widget.testMode, native: widget.native);
  late final NativeUiBridge bridge =
      widget.uiBridge ??
      NativeUiBridge(
        photoEditor,
        transport: widget.transport,
        updateService: widget.updates,
      );
  EditorController get editor => bridge.editor;
  EditDocument? _gestureStart;
  Offset? _focalStart;
  int? _gestureRevision;
  bool _original = false;

  @override
  void initState() {
    super.initState();
    assert(
      widget.controller == null ||
          widget.uiBridge == null ||
          identical(widget.controller, widget.uiBridge!.editor),
      'The injected bridge and canvas must use the same EditorController.',
    );
    WidgetsBinding.instance.addObserver(this);
    bridge.addListener(_changed);
    bridge.attach();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    if (widget.controller == null && widget.uiBridge == null) {
      await editor.initialize();
    }
    if (!mounted) return;
    await bridge.initialize();
    bridge.publish();
  }

  void _changed() {
    if (_gestureStart != null &&
        (_gestureRevision != editor.revision || !editor.history.interacting)) {
      _gestureStart = null;
      _focalStart = null;
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) bridge.checkIncomingShares();
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _gestureStart = null;
      _focalStart = null;
      _original = false;
      bridge.cancelInteraction();
      unawaited(editor.saveDraft());
      unawaited(bridge.saveBatchOnBackground());
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: Color(bridge.canvasBackground),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final resources = editor.renderAssets;
          if (resources == null || editor.loading) {
            return const SizedBox.expand();
          }
          final layout = editor.renderLayout;
          final ratio = layout.width / layout.height;
          var width = constraints.maxWidth;
          var height = width / ratio;
          if (height > constraints.maxHeight) {
            height = constraints.maxHeight;
            width = height * ratio;
          }
          if (!width.isFinite ||
              !height.isFinite ||
              width <= 0 ||
              height <= 0) {
            return const SizedBox.shrink();
          }
          return Align(
            alignment: Alignment(bridge.canvasHorizontalBias, 0),
            child: SizedBox(
              width: width,
              height: height,
              child: IgnorePointer(
                ignoring: bridge.busy,
                child: GestureDetector(
                  key: const Key('watermark-canvas'),
                  behavior: HitTestBehavior.opaque,
                  onLongPressStart: (_) => setState(() => _original = true),
                  onLongPressEnd: (_) => setState(() => _original = false),
                  onLongPressCancel: () => setState(() => _original = false),
                  onScaleStart: (details) {
                    if (bridge.busy ||
                        editor.history.interacting ||
                        editor.document.xiaomiConfig != null) {
                      return;
                    }
                    editor.cancelPendingFont();
                    _gestureStart = editor.document;
                    _gestureRevision = editor.revision;
                    _focalStart = details.localFocalPoint;
                    editor.begin();
                  },
                  onScaleUpdate: (details) {
                    final start = _gestureStart;
                    if (start == null ||
                        bridge.busy ||
                        editor.document.xiaomiConfig != null ||
                        _gestureRevision != editor.revision) {
                      return;
                    }
                    final delta = details.localFocalPoint - _focalStart!;
                    editor.previewEdit(
                      start.copyWith(
                        x: (start.x + delta.dx / width).clamp(.02, .98),
                        y: (start.y + delta.dy / height).clamp(.02, .98),
                        scale: (start.scale * details.scale).clamp(.3, 2.5),
                      ),
                    );
                  },
                  onScaleEnd: (_) {
                    if (_gestureStart == null) return;
                    _gestureStart = null;
                    _focalStart = null;
                    if (!bridge.busy && _gestureRevision == editor.revision) {
                      editor.commit('移动 / 缩放水印');
                    } else {
                      editor.cancel();
                    }
                  },
                  child: MotionPreview(
                    key: ValueKey((
                      editor.renderAsset.id,
                      editor.renderAsset.path,
                    )),
                    native: editor.native,
                    document: editor.renderDocument,
                    asset: editor.renderAsset,
                    resources: resources,
                    layout: layout,
                    original: _original,
                    // Give the export decoder exclusive access to scarce
                    // hardware codecs and release the preview atlas cache.
                    active:
                        bridge.motionPreviewActive &&
                        editor.exportStage == null,
                    busy: bridge.busy,
                    enabled: bridge.motionEnabled,
                    enableManualMotion: bridge.enableManualMotion,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    bridge.removeListener(_changed);
    if (widget.uiBridge == null) bridge.dispose();
    if (widget.controller == null && widget.uiBridge == null) {
      photoEditor.dispose();
    }
    super.dispose();
  }
}
