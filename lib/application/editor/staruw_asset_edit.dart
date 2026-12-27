import 'dart:convert';
import 'dart:typed_data';

import 'package:watermark_engine/watermark_engine.dart';

import '../../infrastructure/editor/editor_resources.dart';
import '../../infrastructure/storage/region_assets.dart';
import '../../infrastructure/templates/share_image.dart';
import '../../protocol/staruw/contract.dart';
import '../../protocol/staruw/controls.dart';
import '../../protocol/staruw/font_file.dart';
import '../../protocol/staruw/package_validation.dart';

/// Adds a resource to a copy of the current package, preserving the original
/// for undo. The caller validates the resulting frame before committing it.
final class StaruwAssetEdit {
  const StaruwAssetEdit(this.assets);
  final EditorResources assets;

  Future<({EditDocument candidate, Map control, String assetId, String title})?>
  image(
    EditDocument document,
    String controlId, {
    Map? sharedFile,
    required bool Function() stale,
  }) async {
    final controls = StaruwControls(document);
    final control = controls.controls
        .where((c) => c['id'] == controlId)
        .firstOrNull;
    staruwNeed(
      assets.directory != null &&
          control != null &&
          ['image', 'region'].contains(control['type']),
      'E_BINDING',
      '此控件不允许导入图片',
    );

    final picked = sharedFile ?? await assets.media.pickRegionImage();
    if (picked == null || stale()) return null;
    final input = picked['bytes'];
    staruwNeed(input is Uint8List, 'E_RESOURCE', '图片无法读取');
    await RegionAssets.validate(input as Uint8List);
    final bytes = await staruwShareImage(input);

    final assetId = await assets.importRegion(bytes);
    if (stale()) return null;
    final extension = assetId.split('.').last;
    final mime = {
      'png': 'image/png',
      'jpg': 'image/jpeg',
      'svg': 'image/svg+xml',
    }[extension]!;
    staruwNeed(
      (control!['allowTypes'] as List).contains(mime),
      'E_BINDING',
      '模板不允许这种图片格式',
    );
    final hash = staruwHash(bytes);
    final rid = 'user$hash',
        config =
            jsonDecode(jsonEncode(document.staruwConfig))
                as Map<String, dynamic>;
    config['staruw']['resources'][rid] = {
      'path': 'resources/user/$assetId',
      'kind': 'image',
      'mediaType': mime,
      'sha256': hash,
    };
    var candidate = document.copyWith(
      staruwConfig: config,
      resourceBindings: {
        ...document.resourceBindings,
        'staruwAssets': {
          ...document.resourceBindings['staruwAssets'] as Map? ?? {},
          rid: assetId,
        },
      },
    );
    candidate = StaruwControls(candidate).set(controlId, {
      'mode': 'image',
      'resourceId': rid,
      if (control['type'] == 'region')
        'fit': (control['allowFits'] as List).first
      else
        'shape': (control['allowShapes'] as List).first,
    });

    return (
      candidate: candidate,
      control: control,
      assetId: assetId,
      title: picked['title'] as String? ?? '自定义图标',
    );
  }

  Future<EditDocument?> font(
    EditDocument document,
    String controlId, {
    Map? sharedFile,
    required bool Function() stale,
  }) async {
    final controls = StaruwControls(document),
        control = controls.controls
            .where((c) => c['id'] == controlId)
            .firstOrNull;
    staruwNeed(
      assets.directory != null &&
          control?['type'] == 'region' &&
          (control!['allowModes'] as List).contains('text'),
      'E_BINDING',
      '此控件不允许导入签名字体',
    );

    final picked = sharedFile ?? await assets.media.pickFont();
    if (picked == null || stale()) return null;
    final bytes = picked['bytes'];
    staruwNeed(bytes is Uint8List, 'E_RESOURCE', '字库无法读取');
    StaruwFontFile(bytes as Uint8List);

    final imported = await assets.importFont(
      bytes,
      picked['title'] as String? ?? '签名字体',
    );
    if (stale()) return null;
    final hash = staruwHash(bytes), rid = 'font$hash', fid = 'font$hash';
    final config =
            jsonDecode(jsonEncode(document.staruwConfig))
                as Map<String, dynamic>,
        u = config['staruw'] as Map;
    final otf = String.fromCharCodes(bytes.take(4)) == 'OTTO';
    u['resources'][rid] = {
      'path': 'resources/user/$hash.${otf ? 'otf' : 'ttf'}',
      'kind': 'font',
      'mediaType': otf ? 'font/otf' : 'font/ttf',
      'sha256': hash,
    };
    (u['scene'] ?? u['xiaomi'])['fonts'][fid] = {
      'resourceId': rid,
      'axes': <String, dynamic>{},
      'fallbackFontIds': <String>[],
    };
    var candidate = document.copyWith(
      staruwConfig: config,
      resourceBindings: {
        ...document.resourceBindings,
        'staruwFonts': {
          ...document.resourceBindings['staruwFonts'] as Map? ?? {},
          rid: imported,
        },
      },
    );
    final current = controls.allValues[controlId] as Map? ?? {};
    candidate = StaruwControls(candidate).set(controlId, {
      'mode': 'text',
      'text': current['mode'] == 'text' ? current['text'] : '',
      'fontId': fid,
    });

    return candidate;
  }
}
