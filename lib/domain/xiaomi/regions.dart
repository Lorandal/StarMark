import 'package:watermark_engine/watermark_engine.dart';
import 'layout.dart';

bool isParameterEmblem(Map node) =>
    node['type'] == 'ImageView' &&
    ['leica', 'brand_leica'].contains(node['id']) &&
    RegExp(
      r'path=(?:leica(?:_p3|_black|_white)?\.webp|Mark[CS]\.svg)(?:;|$)',
    ).hasMatch('${node['path']}');
bool isModelRun(Map node) {
  final children = (node['childViews'] as List? ?? [])
      .whereType<Map>()
      .toList();
  final models = children
      .where(
        (n) =>
            n['type'] == 'TextView' &&
            '${n['text'] ?? ''}'.startsWith('@model='),
      )
      .toList();
  final brands = children
      .where(
        (n) =>
            n['type'] == 'ImageView' &&
            '${n['path'] ?? ''}'.contains(r'path=${logo}'),
      )
      .toList();
  return node['type'] == 'Layout' &&
      models.length == 2 &&
      brands.length == 1 &&
      [...models, ...brands].every((n) => n['enable'] != false);
}

Map<String, bool> regionSupport(EditDocument doc) {
  if (doc.xiaomiConfig == null) return {'model': true, 'parameters': false};
  var model = false, parameters = false;
  void visit(dynamic value) {
    if (value is List) {
      for (final child in value) {
        visit(child);
      }
    }
    if (value is! Map || value['enable'] == false) return;
    if (isModelRun(value) ||
        (value['type'] == 'ImageView' && value['id'] == 'img_model')) {
      model = true;
    }
    if (isParameterEmblem(value)) parameters = true;
    visit(value['childViews']);
  }

  visit(XiaomiLayout.selectedLayouts(doc.xiaomiConfig!, doc.xiaomiOptions));
  return {'model': model, 'parameters': parameters};
}
