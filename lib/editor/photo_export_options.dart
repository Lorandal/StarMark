import 'dart:math' as math;

import 'package:watermark_engine/watermark_engine.dart';

/// Coordinates are upright. Scale the completed canvas, then round absolute
/// photo edges so that a flush right or bottom edge stays flush.
CanvasLayout scaledExportLayout(CanvasLayout layout, int sizePercent) {
  RangeError.checkValueInInterval(sizePercent, 1, 100, 'sizePercent');
  if (sizePercent == 100) return layout;
  int dimension(int pixels) => math.max(1, (pixels * sizePercent + 50) ~/ 100);
  final width = dimension(layout.width);
  final height = dimension(layout.height);
  (int, int) edges(int start, int length, int original, int target) {
    int edge(int value) => (value * target + original ~/ 2) ~/ original;
    final first = edge(start).clamp(0, target - 1);
    final end = edge(start + length).clamp(first + 1, target);
    return (first, end - first);
  }

  final (x, w) = edges(layout.photoX, layout.photoWidth, layout.width, width);
  final (y, h) = edges(
    layout.photoY,
    layout.photoHeight,
    layout.height,
    height,
  );
  return CanvasLayout(width, height, x, y, w, h);
}

/// Photo-specific JPEG rates measured on Android. The two curves sample
/// native detail and downsampled detail. Slider updates only interpolate.
class PhotoExportBasis {
  final CanvasLayout layout;
  final int sourceBytes, motionBytes, documentBytes, gainmapBytes;
  final List<double> _nativeRates, _reducedRates;
  static const qualityLevels = [1, 25, 50, 75, 90, 95, 100];

  PhotoExportBasis({
    required this.layout,
    required this.sourceBytes,
    required this.motionBytes,
    required this.documentBytes,
    required this.gainmapBytes,
    required List<double> nativeRates,
    required List<double> reducedRates,
  }) : _nativeRates = nativeRates,
       _reducedRates = reducedRates;

  ({int width, int height, int bytes}) estimate({
    int qualityPercent = 100,
    int sizePercent = 100,
    bool staticOutput = false,
    bool embedOriginal = true,
  }) {
    RangeError.checkValueInInterval(qualityPercent, 1, 100, 'qualityPercent');
    final target = scaledExportLayout(layout, sizePercent);
    final upper = qualityLevels.indexWhere((q) => q >= qualityPercent);
    double atQuality(List<double> rates) {
      if (upper == 0) return rates.first;
      final low = qualityLevels[upper - 1], high = qualityLevels[upper];
      return rates[upper - 1] +
          (rates[upper] - rates[upper - 1]) *
              (qualityPercent - low) /
              (high - low);
    }

    final reduced = atQuality(_reducedRates);
    final nativeWeight = ((sizePercent / 100 - 1 / 3) * 1.5).clamp(0.0, 1.0);
    final rate = reduced + (atQuality(_nativeRates) - reduced) * nativeWeight;
    final photoArea = target.photoWidth * target.photoHeight;
    final frameArea = target.width * target.height - photoArea;
    // Borders generally contain flat fills, blurred material and lettering.
    final cover = photoArea * rate + frameArea * math.max(.015, rate * .18);
    // HDR reconstruction caps the auxiliary at a 1024 px long edge.
    final gainScale = math.min(
      1.0,
      math.max(target.width, target.height) /
          math.min(1024, math.max(layout.width, layout.height)),
    );
    // The reversible block embeds the original in full, including its camera
    // video. A Live export also carries its own playable MP4 after that block.
    return (
      width: target.width,
      height: target.height,
      bytes:
          (embedOriginal ? sourceBytes + documentBytes : 0) +
          3072 +
          cover.round() +
          (gainmapBytes * gainScale * gainScale).round() +
          (staticOutput ? 0 : motionBytes),
    );
  }
}
