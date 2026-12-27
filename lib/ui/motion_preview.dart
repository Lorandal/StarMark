import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:watermark_engine/watermark_engine.dart';

import '../rendering/watermark_motion.dart';
import 'watermark_motion_view.dart';
import '../rendering/watermark_renderer.dart';
import '../platform/native_gateway.dart';
import '../domain/editing/photo_asset.dart';

/// This surface is shared by the photo editor and the template editor. Never
/// attach a decoder to the offstage canvas behind the home page or lists.
class MotionPreview extends StatefulWidget {
  final NativeGateway native;
  final EditDocument document;
  final PhotoAsset asset;
  final RenderAssets resources;
  final CanvasLayout layout;
  final bool active, original, busy, enabled;
  final VoidCallback enableManualMotion;

  const MotionPreview({
    super.key,
    this.native = const MethodChannelGateway(),
    required this.document,
    required this.asset,
    required this.resources,
    required this.layout,
    required this.active,
    required this.original,
    required this.busy,
    required this.enabled,
    required this.enableManualMotion,
  });

  @override
  State<MotionPreview> createState() => _MotionPreviewState();
}

class _MotionPreviewState extends State<MotionPreview>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static int _nextSession = 0;
  int? _session;
  _LiveClip? _clip;
  bool _muted = true, _paused = false, _failed = false;
  bool _foreground = true;
  late final Ticker _ticker = createTicker(_tick);
  final _position = ValueNotifier(Duration.zero);
  Duration _anchor = Duration.zero, _elapsed = Duration.zero;
  Timer? _poll;
  int _command = 0;
  int? _sampling;

  WatermarkMotion? get _motion =>
      widget.document.enabled ? widget.resources.xiaomi?.motion : null;
  bool get _supportsPlayback => widget.asset.live || _motion != null;
  bool get _manual => !widget.enabled && _motion?.manualOnly == true;
  bool get _playing => !_paused && !_failed && !_manual;
  bool get _running => _playing && !widget.original && !widget.busy;
  bool get _visible => widget.active && _foreground && _supportsPlayback;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void didUpdateWidget(MotionPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.native, widget.native) ||
        oldWidget.asset.path != widget.asset.path ||
        oldWidget.asset.live != widget.asset.live) {
      _release(oldWidget.native);
    }
    if (widget.document.packageId != oldWidget.document.packageId ||
        widget.document.enabled != oldWidget.document.enabled) {
      _paused = false;
      _failed = false;
      if (!widget.asset.live) _seek(Duration.zero);
    }
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    setState(() {
      _foreground = foreground;
      _sync();
    });
  }

  void _sync() {
    if (!_visible || _manual) {
      _release();
      return;
    }
    if (widget.asset.live) {
      if (_session == null && _running) {
        final id = _session = ++_nextSession;
        unawaited(_open(id));
      } else if (_session != null && !_running && _clip == null) {
        // A paused preparation cannot produce the first-frame callback.
        _release();
      } else if (_clip != null && _running != (_poll != null)) {
        unawaited(_control());
      }
    }
    _syncClock();
  }

  void _syncClock() {
    final animate =
        _running && _motion != null && (!widget.asset.live || _clip != null);
    if (animate && !_ticker.isActive) {
      _elapsed = Duration.zero;
      _anchor = _position.value;
      _ticker.start();
    } else if (!animate && _ticker.isActive) {
      _ticker.stop();
    }
    if (_clip != null && _running) {
      _poll ??= Timer.periodic(const Duration(milliseconds: 200), (_) {
        unawaited(_sample());
      });
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  void _tick(Duration elapsed) {
    _elapsed = elapsed;
    final time = _anchor + elapsed;
    final duration = _clip?.duration;
    final next = duration == null
        ? time
        : Duration(microseconds: time.inMicroseconds % duration.inMicroseconds);
    // The texture updates at the video's native frame rate independently.
    if ((next - _position.value).abs().inMilliseconds >= 16) {
      _position.value = next;
    }
  }

  void _seek(Duration position) {
    _position.value = position;
    _anchor = position - _elapsed;
  }

  Future<void> _open(int id) async {
    final info = await _native(NativeOperation.motionOpen, id, {
      'path': widget.asset.path,
    });
    if (_session != id) return;
    if (info == null) {
      _fail();
      return;
    }
    setState(() {
      _clip = _LiveClip(info);
      _seek(Duration(milliseconds: info['position'] as int));
      _syncClock();
    });
  }

  Future<void> _control() async {
    final id = _session;
    if (id == null || _clip == null) return;
    final command = ++_command;
    final ms = await _native(NativeOperation.motionControl, id, {
      'playing': _running,
      'muted': _muted,
    });
    if (_session != id || _command != command) return;
    if (ms == null) {
      _fail();
    } else {
      _seek(Duration(milliseconds: ms));
    }
  }

  Future<void> _sample() async {
    final id = _session;
    if (id == null || _sampling == id) return;
    _sampling = id;
    final command = _command;
    final ms = await _native(NativeOperation.motionPosition, id);
    if (_sampling == id) _sampling = null;
    if (id != _session || command != _command || !_running) return;
    if (ms == null) {
      _fail();
    } else if (_motion != null) {
      // Correct drift against the actual decoder clock, including loop wraps.
      _anchor = Duration(milliseconds: ms) - _elapsed;
    }
  }

  Future<T?> _native<T>(
    NativeOperation<T> method,
    int id, [
    Map<String, dynamic> args = const {},
    NativeGateway? owner,
  ]) async {
    try {
      return await (owner ?? widget.native)
          .request(method, {'session': id, ...args})
          .timeout(const Duration(seconds: 12));
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  void _fail() {
    setState(() {
      _release();
      _failed = true;
    });
  }

  void _release([NativeGateway? owner]) {
    _ticker.stop();
    _poll?.cancel();
    _poll = null;
    final id = _session;
    _clip = null;
    _session = null;
    _muted = true;
    _seek(Duration.zero);
    if (id != null) {
      unawaited(_native(NativeOperation.motionClose, id, const {}, owner));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _release();
    _position.dispose();
    _ticker.dispose();
    super.dispose();
  }

  void _togglePlayback() {
    if (_manual) widget.enableManualMotion();
    setState(() {
      _paused = _playing;
      _failed = false;
      _sync();
    });
  }

  Widget _paint(Map<String, MotionSprite>? frames, {bool overlay = false}) =>
      CustomPaint(
        painter: WatermarkPainter(
          widget.document,
          widget.asset,
          widget.resources,
          original: widget.original,
          motionFrames: frames,
          abovePhotoOnly: overlay,
          pixelRatio: View.of(context).devicePixelRatio,
        ),
        child: const SizedBox.expand(),
      );

  Widget _surface(Map<String, MotionSprite>? frames) {
    // Keep the paused animation view and its sheets alive during a comparison.
    // Reopening them on release would briefly flash the still artwork.
    if (widget.original) return _paint(null);
    final clip = _clip;
    if (clip == null) return _paint(frames);
    final layout = widget.layout;
    return LayoutBuilder(
      builder: (context, constraints) {
        final sx = constraints.maxWidth / layout.width;
        final sy = constraints.maxHeight / layout.height;
        final photo = Rect.fromLTWH(
          layout.photoX * sx,
          layout.photoY * sy,
          layout.photoWidth * sx,
          layout.photoHeight * sy,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            if (photo != (Offset.zero & constraints.biggest)) _paint(frames),
            Positioned.fromRect(
              rect: photo,
              child: ColoredBox(
                color: const Color(0xff000000),
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    width: clip.width,
                    height: clip.height,
                    child: Texture(textureId: clip.texture),
                  ),
                ),
              ),
            ),
            if (widget.document.enabled)
              // Isolate the decoration painter's BlendMode.clear from the video.
              ClipRect(
                clipper: _PhotoRect(photo),
                clipBehavior: Clip.antiAliasWithSaveLayer,
                child: _paint(frames, overlay: true),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return _paint(null);
    final motion = _motion;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (motion != null && !_manual && (!widget.asset.live || _clip != null))
          ValueListenableBuilder<Duration>(
            valueListenable: _position,
            builder: (context, position, _) => WatermarkMotionView(
              motion: motion,
              position: position,
              duration: _clip?.duration ?? const Duration(seconds: 3),
              live: widget.asset.live,
              childBuilder: _surface,
            ),
          )
        else
          _surface(null),
        if (!widget.original)
          Positioned(
            right: 4,
            top: 4,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_clip?.audio == true)
                  _PlaybackButton(
                    key: const ValueKey('motion-sound'),
                    icon: _muted ? _Icon.mute : _Icon.audio,
                    label: _muted ? '打开声音' : '关闭声音',
                    onTap: () {
                      setState(() => _muted = !_muted);
                      unawaited(_control());
                    },
                  ),
                _PlaybackButton(
                  key: const ValueKey('motion-play'),
                  icon: _playing ? _Icon.pause : _Icon.play,
                  label: _playing ? '暂停动效' : '播放动效',
                  onTap: _togglePlayback,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PhotoRect extends CustomClipper<Rect> {
  final Rect rect;
  const _PhotoRect(this.rect);
  @override
  Rect getClip(Size size) => rect;
  @override
  bool shouldReclip(_PhotoRect oldClipper) => oldClipper.rect != rect;
}

class _LiveClip {
  final int texture;
  final double width, height;
  final bool audio;
  final Duration duration;

  _LiveClip(Map info)
    : texture = info['texture'] as int,
      width = (info['width'] as num).toDouble(),
      height = (info['height'] as num).toDouble(),
      audio = info['audio'] as bool,
      duration = Duration(milliseconds: info['duration'] as int);
}

enum _Icon { play, pause, mute, audio }

class _PlaybackButton extends StatefulWidget {
  final _Icon icon;
  final String label;
  final VoidCallback onTap;
  const _PlaybackButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  State<_PlaybackButton> createState() => _PlaybackButtonState();
}

class _PlaybackButtonState extends State<_PlaybackButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => Semantics(
    // The parent canvas recognises long-press. Keep each action's bounds
    // separate so accessibility activation hits the icon, not the image.
    container: true,
    button: true,
    label: widget.label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          child: AnimatedScale(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            scale: _pressed ? .88 : 1,
            child: CustomPaint(
              painter: _PlaybackIcon(widget.icon),
              size: const Size.square(30),
            ),
          ),
        ),
      ),
    ),
  );
}

class _PlaybackIcon extends CustomPainter {
  final _Icon icon;
  const _PlaybackIcon(this.icon);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      size.center(Offset.zero),
      15,
      Paint()..color = const Color(0x99000000),
    );
    final paint = Paint()
      ..color = const Color(0xffffffff)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2;
    switch (icon) {
      case _Icon.play:
        canvas.drawPath(
          Path()
            ..moveTo(11, 8.5)
            ..lineTo(22, 15)
            ..lineTo(11, 21.5)
            ..close(),
          paint,
        );
      case _Icon.pause:
        paint.strokeWidth = 3;
        for (final x in [12.0, 18.0]) {
          canvas.drawLine(Offset(x, 10), Offset(x, 20), paint);
        }
      case _Icon.mute:
      case _Icon.audio:
        canvas.drawPath(
          Path()
            ..moveTo(7, 12)
            ..lineTo(10, 12)
            ..lineTo(15, 8)
            ..lineTo(15, 22)
            ..lineTo(10, 18)
            ..lineTo(7, 18)
            ..close(),
          paint,
        );
        if (icon == _Icon.audio) {
          paint.style = PaintingStyle.stroke;
          for (final r in [5.0, 8.5]) {
            canvas.drawArc(
              Rect.fromCircle(center: const Offset(15, 15), radius: r),
              -math.pi / 4,
              math.pi / 2,
              false,
              paint,
            );
          }
        } else {
          canvas.drawLine(const Offset(18, 13), const Offset(22, 17), paint);
          canvas.drawLine(const Offset(18, 17), const Offset(22, 13), paint);
        }
    }
  }

  @override
  bool shouldRepaint(_PlaybackIcon oldDelegate) => oldDelegate.icon != icon;
}
