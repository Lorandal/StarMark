import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../rendering/watermark_motion.dart';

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
