import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import '../services/staruw/motion.dart';
export '../services/staruw/motion.dart';

class MotionLayer {
  final String nodeId, layer;
  final Rect rect;
  final MotionTrack track;
  MotionLayer(this.nodeId, this.layer, this.rect, this.track);
}

class MotionSprite {
  final ui.Image image;
  final Rect source;
  const MotionSprite(this.image, this.source);
}

class WatermarkMotion {
  final MotionAssets assets;
  final List<MotionLayer> layers;
  final double opacity;
  final Size canvas;
  WatermarkMotion(this.assets, this.layers, this.opacity, this.canvas);
  bool get manualOnly => assets.manualOnly;
  late final nodes = layers.map((l) => l.nodeId).toSet();

  // Keep integer arithmetic identical to MotionWatermarkPlan.Track.frameAt.
  int frameAt(
    MotionTrack track,
    Duration time,
    Duration liveDuration,
    bool live,
  ) {
    final d = live && assets.fit == 'live' && liveDuration.inMicroseconds > 0
        ? liveDuration.inMicroseconds
        : assets.durationMs * 1000;
    final t = math.max(0, time.inMicroseconds);
    if (assets.mode == 'once' && t >= d) return track.frames - 1;
    if (assets.mode == 'pingPong') {
      final span = 2 * (track.frames - 1);
      final step = (t % d) * span ~/ d;
      return math.min(step, span - step);
    }
    return (t % d) * track.frames ~/ d;
  }

  Future<Map<String, dynamic>> exportPlan(
    Directory dir,
    void Function(Canvas, Size, String) paintPlate,
  ) async {
    await dir.create();
    final result = <Map<String, dynamic>>[];
    final scale = math.min(1.0, 2160 / canvas.longestSide);
    final w = math.max(1, (canvas.width * scale).round()),
        h = math.max(1, (canvas.height * scale).round());
    final files = <MotionPart, String>{};
    for (final group in assets.order) {
      if (group == 'src_img') {
        result.add({'photo': true});
      } else if (group == 'background' || group == 'static_content') {
        final recorder = ui.PictureRecorder();
        paintPlate(Canvas(recorder), Size(w.toDouble(), h.toDouble()), group);
        final picture = recorder.endRecording();
        try {
          final image = await picture.toImage(w, h);
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            final name = 'plate${result.length}.png';
            await File('${dir.path}/$name').writeAsBytes(
              bytes.buffer.asUint8List(
                bytes.offsetInBytes,
                bytes.lengthInBytes,
              ),
            );
            result.add({'file': name});
          } finally {
            image.dispose();
          }
        } finally {
          picture.dispose();
        }
      } else {
        for (final l in layers.where((l) => l.layer == group)) {
          final parts = <Map<String, dynamic>>[];
          for (final p in l.track.parts) {
            if (!files.containsKey(p)) {
              final name = 'sheet${files.length}.webp';
              await File('${dir.path}/$name').writeAsBytes(p.bytes);
              files[p] = name;
            }
            parts.add({
              'file': files[p],
              'first': p.first,
              'count': p.count,
              'columns': p.columns,
            });
          }
          final r = l.rect;
          result.add({
            'parts': parts,
            'frames': l.track.frames,
            'rect': [
              r.left / canvas.width,
              r.top / canvas.height,
              r.width / canvas.width,
              r.height / canvas.height,
            ],
            'opacity': opacity,
            'mode': assets.mode,
            'fit': assets.fit,
            'durationMs': assets.durationMs,
          });
        }
      }
    }
    return {'layers': result};
  }
}

class WatermarkMotionView extends StatefulWidget {
  final WatermarkMotion motion;
  final Duration position, duration;
  final bool live;
  final Widget Function(Map<String, MotionSprite>) childBuilder;
  const WatermarkMotionView({
    super.key,
    required this.motion,
    required this.position,
    required this.duration,
    required this.live,
    required this.childBuilder,
  });
  @override
  State<WatermarkMotionView> createState() => _WatermarkMotionState();
}

class _WatermarkMotionState extends State<WatermarkMotionView> {
  final _loaded = <MotionPart, ui.Image>{};
  final _pending = <MotionPart>{};
  final _failed = <MotionPart>{};
  final _wanted = <MotionPart>{};
  Map<String, MotionSprite> _sprites = const {};
  Map<String, int> _last = const {};

  @override
  void dispose() {
    for (final im in _loaded.values) {
      im.dispose();
    }
    super.dispose();
  }

  Future<void> _load(MotionPart p) async {
    _pending.add(p);
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(p.bytes);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          // Scale the sheet in whole cells only, so rows never drift.
          final s = math.min(
            1.0,
            math.sqrt(4000000 / (descriptor.width * descriptor.height)),
          );
          final codec = await descriptor.instantiateCodec(
            targetWidth:
                math.max(1, (descriptor.width * s / p.columns).floor()) *
                p.columns,
            targetHeight:
                math.max(1, (descriptor.height * s / p.rows).floor()) * p.rows,
          );
          try {
            final image = (await codec.getNextFrame()).image;
            if (mounted && _wanted.contains(p)) {
              setState(() => _loaded[p] = image);
            } else {
              image.dispose();
            }
          } finally {
            codec.dispose();
          }
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
    } catch (error) {
      if (mounted && _wanted.contains(p)) _failed.add(p);
      debugPrint('水印动效解码失败，显示静态封面 $error');
    } finally {
      _pending.remove(p);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.motion;
    final frames = <String, int>{};
    _wanted.clear();
    for (final l in m.layers) {
      final t = l.track;
      final f = m.frameAt(t, widget.position, widget.duration, widget.live);
      frames[l.nodeId] = f;
      final p = t.partAt(f);
      _wanted.add(p);
      // Preload just the neighbouring part, including across the loop seam.
      if (t.parts.length > 1) {
        final future = m.frameAt(
          t,
          widget.position + const Duration(milliseconds: 400),
          widget.duration,
          widget.live,
        );
        _wanted.add(t.partAt(future));
      }
    }
    _loaded.removeWhere((p, im) {
      if (_wanted.contains(p)) return false;
      im.dispose();
      return true;
    });
    _failed.removeWhere((p) => !_wanted.contains(p));
    for (final p in _wanted) {
      if (!_loaded.containsKey(p) &&
          !_pending.contains(p) &&
          !_failed.contains(p)) {
        _load(p);
      }
    }
    if (_sprites.isEmpty ||
        frames.length != _last.length ||
        m.layers.any(
          (l) =>
              frames[l.nodeId] != _last[l.nodeId] ||
              _sprites[l.nodeId]?.image !=
                  _loaded[l.track.partAt(frames[l.nodeId]!)],
        )) {
      final next = <String, MotionSprite>{};
      for (final l in m.layers) {
        final f = frames[l.nodeId]!, p = l.track.partAt(f);
        final image = _loaded[p];
        if (image == null) {
          next.clear();
          break;
        }
        final i = f - p.first,
            w = image.width / p.columns,
            h = image.height / p.rows;
        next[l.nodeId] = MotionSprite(
          image,
          Rect.fromLTWH(
            (i % p.columns) * w,
            (i ~/ p.columns) * h,
            w,
            h,
          ).deflate(.5),
        );
      }
      _last = frames;
      _sprites = next.isEmpty ? const {} : next;
    }
    return widget.childBuilder(_sprites);
  }
}
