import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show Rect, Size;

import '../protocol/staruw/motion.dart';

export '../protocol/staruw/motion.dart';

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
}
