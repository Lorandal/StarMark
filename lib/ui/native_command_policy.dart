import '../protocol/staruw/contract.dart';

Map<String, dynamic> nativeMap(dynamic value) {
  if (value is! Map) throw const FormatException('命令缺少有效参数');
  return Map<String, dynamic>.from(value);
}

/// Protocol admission rules are shared by all action handlers. Validate
/// before dispatch so a restricted action never reaches an editor or picker.
abstract final class NativeCommandPolicy {
  static const _allowedWhileBusy = {
    'app.checkUpdateOnLaunch',
    'settings.openUpdate',
    'settings.dismissUpdate',
    'parameterIcon.load',
    'material.changed',
    'sync',
    'navigate',
    'navigate.back',
    'interaction.cancel',
    'batch.cancel',
    'batch.openExport',
    'batch.dismissExport',
    'style.import.cancel',
    'settings.update',
    'message.clear',
  };

  static void validate(
    String action,
    Map<String, dynamic> command, {
    required bool busy,
    required bool templateEditing,
    required bool staruw,
  }) {
    if (busy && !_allowedWhileBusy.contains(action)) {
      throw const FormatException('请等待当前任务完成');
    }
    if (staruw &&
        const {
          'position.align',
          'font.auto',
          'font.import',
          'font.choose',
          'region.import',
          'region.builtin',
          'region.icon',
          'model.choose',
          'adjust',
        }.contains(action)) {
      throw const StaruwException('E_BINDING', '请使用模板声明的 StarUW 控件');
    }
    if (templateEditing &&
        !{
          'app.checkUpdateOnLaunch',
          'settings.openUpdate',
          'settings.dismissUpdate',
          'sync',
          'navigate.back',
          'template.save',
          'template.favorite',
          'style.describe',
          'template.reset',
          'position.align',
          'document.apply',
          'font.load',
          'font.import',
          'region.import',
          'region.builtin',
          'region.icon',
          'parameterIcon.load',
          'parameterIcon.delete',
          'font.auto',
          'font.choose',
          'model.choose',
          'history.undo',
          'history.redo',
          'history.jump',
          'adjust',
          'interaction.cancel',
          'material.changed',
          'message.clear',
          'staruw.set',
          'staruw.clear',
          'staruw.image',
          'staruw.font',
        }.contains(action)) {
      throw const FormatException('模板编辑中不可执行此操作');
    }
    if (templateEditing && action == 'document.apply') {
      final patch = nativeMap(command['patch']);
      final options = nativeMap(patch['xiaomiOptions'] ?? {});
      if (patch.containsKey('modelOverride') ||
          patch.containsKey('parametersOverride') ||
          options.keys.any(
            (key) => {
              'exifOverrides',
              'locationAddress',
              'filterName',
            }.contains(key),
          )) {
        throw const FormatException('模板不能修改照片信息');
      }
    }
  }
}
