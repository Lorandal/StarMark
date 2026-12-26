import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'contract.dart';
import 'package_validation.dart' show staruwImageSize;

const motionCapability = 'starmark.motion.v1';

class MotionPart {
  final Uint8List bytes;
  final int first, count, columns;
  const MotionPart(this.bytes, this.first, this.count, this.columns);
  int get rows => count ~/ columns;
}

class MotionTrack {
  final String name;
  final int width, height, frames;
  final List<MotionPart> parts;
  MotionTrack(this.name, this.width, this.height, this.frames, this.parts);
  MotionPart partAt(int frame) =>
      parts.firstWhere((p) => frame >= p.first && frame < p.first + p.count);
}

typedef MotionBinding = ({String track, String layer, String anchor});

/// Only the compressed sheets are retained. Both renderers use the same
/// validated timeline, resource mapping and measured poster geometry.
class MotionAssets {
  final List<String> order;
  final Map<String, MotionTrack> tracks;
  final Map<(String, String), MotionBinding> bindings;
  final bool manualOnly;
  final String mode, fit;
  final int durationMs;
  MotionAssets(
    this.order,
    this.tracks,
    this.bindings,
    this.manualOnly,
    this.mode,
    this.fit,
    this.durationMs,
  );

  static MotionAssets? parse(Map root, Map<String, Uint8List> files) {
    final extension = root['staruw']?['extensions']?[motionCapability];
    final oem = root['wmRes']?['dynamic_images'];
    if (extension == null && (oem is! List || oem.isEmpty)) return null;
    try {
      final e = (extension ?? const {}) as Map;
      final meta = root['metadata'] as Map;
      void check(bool ok) => staruwNeed(ok, 'E_RESOURCE', '水印动画配置无效');
      if (extension != null) {
        check(
          e['version'] == 1 &&
              e['fallback'] == 'nativeStill' &&
              e['order'] == 'row-major',
        );
      }
      final mode = e['mode'] ?? 'loop',
          fit = e['fit'] ?? 'live',
          duration = e['durationMs'] ?? 3000;
      check(
        const ['loop', 'once', 'pingPong'].contains(mode) &&
            const ['live', 'fixed'].contains(fit),
      );
      check(duration is int && duration >= 100 && duration <= 60000);
      final order = List<String>.from(e['layerOrder'] ?? meta['layer_list']);
      check(
        order.length >= 4 &&
            order.length <= 7 &&
            order.first == 'background' &&
            order.toSet().length == order.length &&
            order.contains('src_img') &&
            order.contains('static_content'),
      );
      final tracks = <String, MotionTrack>{};
      final bindings = <(String, String), MotionBinding>{};
      ({int width, int height}) dimensions(String path) {
        final bytes = files[path]!;
        final size = staruwImageSize(bytes, 'image/webp', path);
        check(
          size.width <= 8192 &&
              size.height <= 8192 &&
              size.width * size.height <= 32000000,
        );
        return size;
      }

      if (e['tracks'] != null) {
        final table = e['tracks'] as Map;
        check(table.isNotEmpty && table.length <= 32);
        final used = <String>{};
        for (final entry in table.entries) {
          final t = entry.value as Map;
          final int count = t['frames'],
              columns = t['grid'][0],
              rows = t['grid'][1],
              w = t['frameSize'][0],
              h = t['frameSize'][1];
          check(
            count >= 2 &&
                count <= 600 &&
                columns > 0 &&
                columns <= 128 &&
                rows > 0 &&
                columns * rows == count &&
                w >= 2 &&
                h >= 2,
          );
          final parts = <MotionPart>[];
          var first = 0;
          for (final p in t['parts'] as List) {
            final String path = p['path'];
            final int n = p['count'];
            check(
              path.startsWith('source/motion/') &&
                  used.add(path) &&
                  first == p['first'] &&
                  n > 0 &&
                  n % columns == 0 &&
                  parts.length < 16,
            );
            final size = dimensions(path);
            check(
              size.width == columns * w &&
                  size.height == (n ~/ columns) * h &&
                  size.width == p['size'][0] &&
                  size.height == p['size'][1] &&
                  sha256.convert(files[path]!).toString() == p['sha256'],
            );
            parts.add(MotionPart(files[path]!, first, n, columns));
            first += n;
          }
          check(first == count);
          tracks[entry.key] = MotionTrack(entry.key, w, h, count, parts);
        }
        final variants = e['variants'] as List;
        check(variants.isNotEmpty && variants.length <= 128);
        for (final v in variants) {
          final layers = v['layers'] as List;
          check(layers.isNotEmpty && layers.length <= 4);
          for (final l in layers) {
            final String layer = l['layer'],
                track = l['track'],
                poster = l['poster'],
                node = l['nodeId'],
                anchor = l['anchor'];
            check(
              node.isNotEmpty &&
                  anchor
                      .split('|')
                      .every(
                        const {
                          'left',
                          'right',
                          'top',
                          'bottom',
                          'center_horizontal',
                          'center_vertical',
                          'center',
                        }.contains,
                      ) &&
                  order.skip(1).contains(layer) &&
                  layer != 'src_img' &&
                  layer != 'static_content' &&
                  files.containsKey(poster) &&
                  tracks.containsKey(track),
            );
            final key = (node, poster);
            final binding = (track: track, layer: layer, anchor: anchor);
            check(!bindings.containsKey(key) || bindings[key] == binding);
            bindings[key] = binding;
          }
        }
      } else {
        check(oem is List && oem.isNotEmpty && oem.length <= 32);
        for (final row in oem as List) {
          final name = (row['path'] as String).replaceFirst(
            RegExp('^@img='),
            '',
          );
          final int columns = row['grid_size'][0], rows = row['grid_size'][1];
          final size = dimensions(name);
          check(
            columns > 0 &&
                columns <= 128 &&
                rows > 0 &&
                columns * rows >= 2 &&
                columns * rows <= 600 &&
                size.width >= 2 * columns &&
                size.height >= 2 * rows &&
                size.width % columns == 0 &&
                size.height % rows == 0 &&
                !tracks.containsKey(name),
          );
          tracks[name] = MotionTrack(
            name,
            size.width ~/ columns,
            size.height ~/ rows,
            columns * rows,
            [MotionPart(files[name]!, 0, columns * rows, columns)],
          );
        }
      }
      return MotionAssets(
        order,
        tracks,
        bindings,
        e['oemStaticVersion'] ?? (meta['id'].toString() == '124'),
        mode,
        fit,
        duration,
      );
    } catch (_) {
      // Unknown legacy OEM animations must not break an otherwise usable still.
      if (extension == null) return null;
      throw const StaruwException('E_RESOURCE', '水印动画配置或图集无效');
    }
  }
}
