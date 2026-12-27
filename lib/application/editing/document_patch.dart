import 'dart:convert';

import 'package:watermark_engine/watermark_engine.dart';

import '../../domain/editing/metadata_overrides.dart';
import '../../domain/xiaomi/layout.dart';
import '../../domain/xiaomi/regions.dart';
import '../../domain/xiaomi/xiaomi_capabilities.dart';
import '../../protocol/staruw/contract.dart';

/// Validates a proposed edit against the active template and photo. A failure
/// never mutates the document or the caller's input.
class DocumentPatch {
  const DocumentPatch({
    required this.document,
    required this.metadata,
    required this.watermarkImageNames,
    required this.usesGlobalParameterIcon,
  });

  final EditDocument document;
  final PhotoMetadata metadata;
  final Iterable<String> watermarkImageNames;
  final bool usesGlobalParameterIcon;

  static const _editable = {
    'regionReplacements',
    'enabled',
    'mode',
    'background',
    'border',
    'x',
    'y',
    'scale',
    'opacity',
    'blur',
    'tint',
    'caption',
    'parametersOverride',
    'modelOverride',
    'showParameters',
    'showModel',
    'showBrand',
    'textColor',
    'xiaomiOptions',
  };

  EditDocument apply(Map<String, dynamic> patch) {
    if (document.isStaruw && patch.keys.any((k) => k != 'enabled')) {
      throw const StaruwException('E_BINDING', '请使用模板声明的 StarUW 控件');
    }
    if (patch.keys.any((k) => !_editable.contains(k))) {
      throw const FormatException('此字段不能由界面直接修改');
    }
    if (patch.containsKey('regionReplacements')) {
      final input = _map(patch['regionReplacements']);
      if (usesGlobalParameterIcon) {
        // The native model editor sends the whole visible region map, including
        // the temporary global icon. Persist only the user's underlying choice.
        input.remove('parameters');
        if (document.regionReplacements.containsKey('parameters')) {
          input['parameters'] = document.regionReplacements['parameters'];
        }
      }
      final regions = validateRegionReplacements(input);
      final supported = regionSupport(document);
      if (regions.keys.any((k) => supported[k] != true)) {
        throw const FormatException('Unsupported replacement region');
      }
      patch = {...patch, 'regionReplacements': regions};
    }
    final config = document.xiaomiConfig;
    final capabilities = config == null
        ? null
        : XiaomiCapabilities.fromConfig(
            config,
            document.xiaomiOptions,
            watermarkImageNames,
          );
    if (capabilities != null) {
      if (patch.keys.any(
        (key) => key != 'regionReplacements' && !capabilities.allowsField(key),
      )) {
        throw const FormatException('此原厂水印未声明该调整');
      }
      if (patch.containsKey('scale') &&
          ![.85, 1.0, 1.15].contains(patch['scale'])) {
        throw const FormatException('原厂内容大小仅支持小、中、大');
      }
    }
    for (final key in ['x', 'y', 'scale', 'opacity', 'blur', 'tint']) {
      if (patch.containsKey(key) &&
          (patch[key] is! num || !(patch[key] as num).isFinite)) {
        throw const FormatException('无效数值');
      }
    }
    for (final key in ['showParameters', 'showModel', 'showBrand']) {
      if (patch.containsKey(key) && patch[key] is! bool) {
        throw const FormatException('无效开关值');
      }
    }
    for (final key in ['caption', 'parametersOverride', 'modelOverride']) {
      if (patch.containsKey(key) &&
          (patch[key] is! String || (patch[key] as String).length > 2000)) {
        throw const FormatException('无效水印文字');
      }
    }
    final json = document.toJson();
    final merged = {...json, ...patch};
    if (patch.containsKey('border')) {
      final border = _map(patch['border']);
      if (border.keys.any(
            (k) => !['top', 'bottom', 'left', 'right'].contains(k),
          ) ||
          border.values.any((v) => v is! num || !v.isFinite)) {
        throw const FormatException('无效边框');
      }
      merged['border'] = {...document.border.toJson(), ...border};
    }
    if (patch.containsKey('textColor') &&
        (patch['textColor'] is! num ||
            (patch['textColor'] as num) < 0 ||
            (patch['textColor'] as num) > 0xffffffff)) {
      throw const FormatException('无效颜色');
    }
    if (patch.containsKey('xiaomiOptions')) {
      final options = _map(patch['xiaomiOptions']);
      if (capabilities == null &&
          options.keys.any((key) => key != 'exifOverrides')) {
        throw const FormatException('当前样式没有原厂选项');
      }
      if (capabilities != null &&
          options.keys.any((key) => !capabilities.allowsOption(key))) {
        throw const FormatException('此原厂选项未声明为可编辑');
      }
      if (options.keys.any(
        (k) =>
            !{
              'layoutGroup',
              'layout',
              'background',
              'glassBackground',
              'exifOverrides',
              'textColor',
              'locationAddress',
              'filterName',
              'showTime',
              'showLocation',
              'customizeSettings',
              'mix',
            }.contains(k) &&
            (!document.xiaomiOptions.containsKey(k) ||
                jsonEncode(options[k]) !=
                    jsonEncode(document.xiaomiOptions[k])),
      )) {
        throw const FormatException('此原厂选项不可编辑');
      }
      final group = options['layoutGroup'];
      if (options.containsKey('layoutGroup') &&
          !(group is String ||
              (group is num && group.isFinite && group == group.toInt()))) {
        throw const FormatException('无效原厂布局');
      }
      final color = options['textColor'];
      for (final key in ['showTime', 'showLocation', 'glassBackground']) {
        if (options.containsKey(key) && options[key] is! bool) {
          throw const FormatException('无效时间/经纬度开关');
        }
      }
      if (options.containsKey('textColor') &&
          (color is! num ||
              !color.isFinite ||
              color != color.toInt() ||
              color < 0 ||
              color > 0xffffffff)) {
        throw const FormatException('无效颜色');
      }
      for (final key in [
        'layout',
        'background',
        'locationAddress',
        'filterName',
      ]) {
        final value = options[key];
        if (options.containsKey(key) &&
            (value is! String || value.length > 2000)) {
          throw const FormatException('无效原厂选项');
        }
      }
      final next = {...document.xiaomiOptions, ...options};
      if (options.containsKey('mix')) {
        final changes = _map(options['mix']);
        final states = {..._map(document.xiaomiOptions['mix'] ?? {})};
        for (final entry in changes.entries) {
          final field = capabilities!.mixFields
              .where((field) => field.id == entry.key)
              .firstOrNull;
          final state = _map(entry.value);
          if (field == null ||
              state.keys.any((key) => !{'type', 'text'}.contains(key)) ||
              (state.containsKey('type') &&
                  !field.types.contains(state['type'])) ||
              (state.containsKey('text') &&
                  (state['text'] is! String ||
                      (state['type'] ??
                              field.selectedType(document.xiaomiOptions)) !=
                          'custom_text'))) {
            throw const FormatException('未声明的原厂混合内容选项');
          }
          if (state['type'] == 'location_latlng' && !_hasPhotoCoordinates) {
            throw const FormatException('照片无地理位置信息');
          }
          states[entry.key] = {
            ...field.state(document.xiaomiOptions),
            ...state,
            if (state['text'] is String)
              'text': (state['text'] as String)
                  .replaceAll(RegExp(r'[\r\n]'), '')
                  .trim(),
          };
        }
        next['mix'] = states;
      }
      if (options.containsKey('customizeSettings')) {
        if (options['customizeSettings'] is! Map) {
          throw const FormatException('无效原厂图形选项');
        }
        final selections = _map(options['customizeSettings']);
        for (final entry in selections.entries) {
          final setting = capabilities!.customizeSettings
              .where((row) => row['id'] == entry.key)
              .firstOrNull;
          if (setting == null ||
              !(entry.value == 'off' && setting['supportOff'] == true) &&
                  !(setting['options'] as List? ?? []).whereType<Map>().any(
                    (row) => row['id'] == entry.value,
                  )) {
            throw const FormatException('未声明的原厂图形选项');
          }
        }
        next['customizeSettings'] = {
          ..._map(document.xiaomiOptions['customizeSettings'] ?? {}),
          ...selections,
        };
      }
      if (options.containsKey('layoutGroup') &&
          !options.containsKey('layout')) {
        next.remove('layout');
      }
      if (options.containsKey('exifOverrides')) {
        final exif = _map(options['exifOverrides']);
        if (exif.keys.any(
              (k) => !{'focal', 'aperture', 'speed', 'iso'}.contains(k),
            ) ||
            exif.values.any((v) => v is! String || v.length > 32)) {
          throw const FormatException('无效分栏参数');
        }
        if (capabilities != null && !capabilities.canEditParameters) {
          final originals = photoParameterValues(metadata);
          final previous = _map(document.xiaomiOptions['exifOverrides'] ?? {});
          if (exif.entries.any(
            (entry) =>
                originals[entry.key]!.isNotEmpty &&
                (entry.value as String).trim().isNotEmpty &&
                entry.value != previous[entry.key],
          )) {
            throw const FormatException('此原厂水印仅可补充缺失的拍摄参数');
          }
        }
        next['exifOverrides'] = {
          ..._map(document.xiaomiOptions['exifOverrides'] ?? {}),
          ...exif,
        };
      }
      final config = document.xiaomiConfig;
      if (config != null) {
        final nextCapabilities = XiaomiCapabilities.fromConfig(
          config,
          next,
          watermarkImageNames,
        );
        if (options.keys.any((key) => !nextCapabilities.allowsOption(key))) {
          throw const FormatException('所选原厂布局未声明该调整');
        }
        if (options['mix'] is Map &&
            (options['mix'] as Map).keys.any(
              (id) =>
                  !nextCapabilities.mixFields.any((field) => field.id == id),
            )) {
          throw const FormatException('所选原厂布局没有此混合内容');
        }
        if (options['mix'] is Map &&
            (options['mix'] as Map).values.any(
              (value) => value is Map && value['type'] == 'off',
            ) &&
            !_hasEnabledWatermarkItem(
              config,
              EditDocument.fromJson({...merged, 'xiaomiOptions': next}),
            )) {
          throw const FormatException('请至少保留一个选项');
        }
        if (options.containsKey('layoutGroup') ||
            options.containsKey('layout')) {
          if (!nextCapabilities.layoutChoices.any(
            (choice) =>
                choice.groupIndex == nextCapabilities.groupIndex &&
                (!options.containsKey('layout') ||
                    choice.name == options['layout']),
          )) {
            throw const FormatException('此原厂水印没有声明该构图');
          }
        }
        XiaomiLayout.selectedLayouts(config, next);
        XiaomiLayout.selectedBackground(config, next);
        if (options.containsKey('background') &&
            options['background'] != document.xiaomiOptions['background'] &&
            !XiaomiLayout.selectableBackgrounds(
              config,
              next,
            ).any((b) => b['name'] == options['background'])) {
          throw const FormatException('此布局没有可选背景');
        }
      }
      merged['xiaomiOptions'] = next;
    }
    return EditDocument.fromJson(merged);
  }

  // OEM a.I/g0 count an enabled setting group as one item; ordinary layouts
  // recurse into their leaves. The source photograph never counts as an item.
  bool _hasEnabledWatermarkItem(Map<String, dynamic> config, EditDocument doc) {
    bool visit(dynamic value) {
      if (value is List) return value.any(visit);
      if (value is! Map || value['enable'] == false) return false;
      final text = '${value['text'] ?? ''}',
          setting = '${value['setting_optional_type'] ?? ''}';
      if (value['optional'] == true &&
          ((setting == 'type_time' || text.startsWith('@time=')) &&
                  doc.xiaomiOptions['showTime'] == false ||
              (setting == 'type_location' || text.startsWith('@location=')) &&
                  doc.xiaomiOptions['showLocation'] == false ||
              (setting == 'type_exif' || text.startsWith('@exif=')) &&
                  !doc.showParameters ||
              (setting == 'type_model' || text.startsWith('@model=')) &&
                  !doc.showModel)) {
        return false;
      }
      if (value['type'] == 'Layout') {
        return setting.isNotEmpty || visit(value['childViews']);
      }
      if (value['id'] == 'src_image_view' || value['path'] == 'source_image') {
        return false;
      }
      if (text.startsWith('@mix=')) {
        return XiaomiMixField(Map<String, dynamic>.from(value)).selectedType(
              doc.xiaomiOptions,
              showParameters: doc.showParameters,
            ) !=
            'off';
      }
      return value['type'] == 'TextView' || value['type'] == 'ImageView';
    }

    return visit(XiaomiLayout.selectedLayouts(config, doc.xiaomiOptions));
  }

  bool get _hasPhotoCoordinates {
    final lat = metadata.latitude, lng = metadata.longitude;
    return lat != null &&
        lng != null &&
        lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;
  }

  static Map<String, dynamic> _map(dynamic value) {
    if (value is! Map) throw const FormatException('命令缺少有效参数');
    return Map<String, dynamic>.from(value);
  }
}
