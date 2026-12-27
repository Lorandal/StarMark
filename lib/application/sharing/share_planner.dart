import 'package:watermark_engine/watermark_engine.dart';

import '../../domain/editing/global_parameter_icon.dart';
import '../../domain/xiaomi/regions.dart';
import '../../protocol/staruw/controls.dart';

typedef SharePlan = ({List<(String, Map)> jobs, List<String> failures});
typedef ChooseShareTarget =
    Future<String?> Function(
      String token,
      String title,
      Map<String, String> options,
    );

/// Resolve all ambiguous destinations up front. Cancelling any group
/// leaves the open document, photo queue and import libraries untouched.
class SharePlanner {
  const SharePlanner({
    required this.document,
    required this.usesGlobalParameterIcon,
    required this.templateEditing,
    required this.batchEditing,
    required this.editing,
  });

  final EditDocument document;
  final bool usesGlobalParameterIcon, templateEditing, batchEditing, editing;

  Future<SharePlan?> resolve(
    String id,
    Map request,
    ChooseShareTarget choose,
  ) async {
    final failures = <String>[];
    final groups = <String, List<Map>>{};
    for (final item in (request['items'] as List).whereType<Map>()) {
      final kind = item['kind'];
      if (item['error'] != null ||
          !{'photo', 'image', 'font', 'zip'}.contains(kind)) {
        failures.add('${item['title'] ?? '文件'}：${item['error'] ?? '不支持此文件类型'}');
      } else {
        groups.putIfAbsent(kind as String, () => []).add(item);
      }
    }
    if (request['error'] case final String error) failures.add(error);
    // Resolve every choice before mutating the open document or any library.
    final jobs = <(String, Map)>[];
    for (final group in groups.entries) {
      final items = group.value;
      final options = _shareOptions(group.key, items);
      if (options.isEmpty) {
        failures.add('无法导入${items.first['title']}');
        continue;
      }
      var target = options.keys.first;
      if (options.length > 1) {
        final answer = await choose(
          '$id:${items.first['index']}',
          group.key == 'font' ? '导入字体' : '导入图片',
          options,
        );
        if (answer == null) return null;
        if (!options.containsKey(answer)) {
          throw const FormatException('无效的分享导入方式');
        }
        target = answer;
      }
      for (final item in items) {
        jobs.add((target, item));
      }
    }

    return (jobs: jobs, failures: failures);
  }

  Map<String, String> _shareOptions(String kind, List<Map> items) {
    if (kind == 'zip') return {'zip': '导入水印'};
    final single = items.length == 1;
    final font = kind == 'font';
    final batch = !single || batchEditing || templateEditing;
    final forRegion = items.every((item) => item['canUseAsRegion'] == true);
    final options = {
      if (kind == 'photo')
        (batch ? 'batch' : 'photo'): batch ? '加入批量编辑' : '编辑照片',
      if (font) 'font': '加入字体库',
      if (forRegion) 'icon': '加入参数图标库',
    };
    if ((!forRegion && !font) || !single || !editing) {
      return options;
    }
    final doc = document;
    if (doc.isStaruw) {
      if (doc.staruwPreserved) return options;
      for (final control in StaruwControls(doc).active) {
        if (templateEditing && control['scope'] != 'template') continue;
        if (usesGlobalParameterIcon &&
            GlobalParameterIcon.controlsParameterIcon(control)) {
          continue;
        }
        final modes = control['allowModes'] as List? ?? [];
        final id = control['id'], label = control['label'];
        if (font && control['type'] == 'region' && modes.contains('text')) {
          options['staruwFont:$id'] = '用于$label的签名字体';
        }
        if (forRegion &&
            (control['type'] == 'image' ||
                (control['type'] == 'region' && modes.contains('image')))) {
          final mime = items.first['mime'];
          final types = control['allowTypes'] as List;
          if (mime == null || types.contains(mime)) {
            options['staruwImage:$id'] = '用于$label';
          }
        }
      }
    } else if (font) {
      options['selectFont'] = '应用为当前水印字体';
    } else {
      final regions = regionSupport(doc);
      if (regions['model'] == true) options['region:model'] = '用于机型区域';
      if (regions['parameters'] == true && !usesGlobalParameterIcon) {
        options['region:parameters'] = '用于参数图标';
      }
    }
    return options;
  }
}
