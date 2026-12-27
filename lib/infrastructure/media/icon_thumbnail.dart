import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:vector_graphics/vector_graphics.dart' as vg;

import '../../domain/svg_fills.dart';

Future<Uint8List> renderIconThumbnail(
  Uint8List bytes, {
  required bool svg,
}) async {
  ui.Image? image;
  vg.PictureInfo? vector;
  ui.Picture? recording;
  ui.Image? thumbnail;
  try {
    ui.Size size;
    if (svg) {
      vector = await vg.vg.loadPicture(
        SvgStringLoader(inlineSvgFills(utf8.decode(bytes))),
        null,
      );
      size = vector.size;
    } else {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      ui.ImageDescriptor? descriptor;
      ui.Codec? codec;
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        final sample = math.min(
          1.0,
          144 / math.max(descriptor.width, descriptor.height),
        );
        codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (descriptor.width * sample).round()),
          targetHeight: math.max(1, (descriptor.height * sample).round()),
        );
        image = (await codec.getNextFrame()).image;
      } finally {
        codec?.dispose();
        descriptor?.dispose();
        buffer.dispose();
      }
      size = ui.Size(image.width.toDouble(), image.height.toDouble());
    }
    const edge = 144.0;
    final scale = math.min(edge / size.width, edge / size.height);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..translate(
        (edge - size.width * scale) / 2,
        (edge - size.height * scale) / 2,
      )
      ..scale(scale);
    if (vector != null) {
      canvas.drawPicture(vector.picture);
    } else {
      canvas.drawImage(
        image!,
        ui.Offset.zero,
        ui.Paint()..filterQuality = ui.FilterQuality.high,
      );
    }
    recording = recorder.endRecording();
    thumbnail = await recording.toImage(144, 144);
    final data = (await thumbnail.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image?.dispose();
    vector?.picture.dispose();
    recording?.dispose();
    thumbnail?.dispose();
  }
}
