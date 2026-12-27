import 'dart:convert';

import 'package:watermark_engine/watermark_engine.dart';

import '../application/editor/editor_controller.dart';
import '../domain/editing/global_parameter_icon.dart';
import '../domain/editing/metadata_overrides.dart';
import '../domain/xiaomi/layout.dart';
import '../domain/xiaomi/xiaomi_capabilities.dart';
import '../protocol/staruw/controls.dart';
import '../protocol/staruw/staruw_native_adapter.dart';

/// Read-only adapter for the native control vocabulary. Keep heavy package
/// payloads in Dart and expose only the effective values for this photo.
class WatermarkControls {
  const WatermarkControls(this.editor, {required this.templateEditing});

  final EditorController editor;
  final bool templateEditing;

  Map<String, dynamic> project(EditDocument doc) {
    final nativeStaruw =
        doc.isStaruw && !doc.isStaruwScene && doc.xiaomiConfig != null;
    final quick = nativeStaruw
        ? StaruwNativeAdapter.metadataToggles(doc)
        : null;
    final metadata = nativeStaruw
        ? StaruwNativeAdapter.photo(doc, editor.asset).metadata
        : editor.asset.metadata;
    final serialized = doc.toJson();
    final document = _copy(
      Map.of(serialized)
        ..remove('xiaomiConfig')
        ..remove('resourceBindings')
        ..remove('staruwConfig')
        ..remove('staruwReport'),
    );
    if (doc.xiaomiConfig != null) {
      document['xiaomiOptions'] = effectiveMetadataOptions(metadata, {
        ...doc.xiaomiOptions,
        if (quick != null)
          for (final entry in quick.entries) entry.key: entry.value.value,
      });
    }
    return {
      'document': document,
      'staruw': _staruwState(doc),
      'native': {
        ..._nativeState(doc, quick, metadata),
        ...editor.alignmentState,
      },
    };
  }

  static const _names = {
    'bottom_middle': '底部居中',
    'bottom_left': '左下角',
    'bottom_right': '右下角',
    'top_left': '左上角',
    'top_middle': '顶部居中',
    'top_right': '右上角',
    'center_left': '左侧居中',
    'center_middle': '居中',
    'center_right': '右侧居中',
    'center_top': '上方居中',
    'outer_border_left': '左侧外框',
    'outer_border_right': '右侧外框',
    'bottom': '底部',
    'top': '顶部',
    'center': '居中',
    'inner_border_right': '右侧内框',
    'inner_border_left': '左侧内框',
    'layout': '默认布局',
    'layout_loc_off': '隐藏位置布局',
    'white': '纯白',
    'black': '纯黑',
    'dark_blur': '暗色模糊',
    'light_blur': '亮色模糊',
    'noise_blur': '颗粒模糊',
    'layout_right_tennis': '右侧网球',
    'layout_left_tennis': '左侧网球',
  };

  Map<String, dynamic> _nativeState(
    EditDocument doc,
    Map<String, ({String id, bool value})>? quick,
    PhotoMetadata metadata,
  ) {
    final config = doc.xiaomiConfig;
    if (config == null) {
      return {
        'enabled': false,
        'supportsCaption': true,
        'supportsModel': true,
        'supportsParameters': true,
        'parameterFields': {
          for (final key in photoParameterValues(editor.asset.metadata).keys)
            key: true,
        },
        'supportsBrand': true,
        'supportsTime': false,
        'supportsLocation': false,
        'supportsScale': true,
        'supportsPosition': true,
        'supportsOpacity': true,
        'supportsColor': true,
        'supportsBlur': true,
        'supportsModelToggle': true,
        'supportsParametersToggle': true,
        'supportsBrandToggle': true,
        'needsBlur':
            doc.mode == WatermarkMode.frame &&
            [
              BackgroundStyle.darkBlur,
              BackgroundStyle.lightBlur,
              BackgroundStyle.darkGlass,
              BackgroundStyle.lightGlass,
            ].contains(doc.background),
        'layouts': <Map<String, dynamic>>[],
        'backgrounds': <Map<String, dynamic>>[],
        'canChooseStyle': false,
        'groupIndex': 0,
        'backgroundName': '',
      };
    }
    final options = doc.xiaomiOptions;
    final capabilities = XiaomiCapabilities.fromConfig(
      config,
      options,
      editor.watermarkImageNames,
    );
    final glassBackgrounds = editor.useXiaomiGlassWatermark
        ? capabilities.backgroundChoices
              .where(
                (row) =>
                    '${row['value']}'.contains('dark_blur') ||
                    '${row['value']}'.contains('light_blur'),
              )
              .toList()
        : <Map<String, dynamic>>[];
    final location = _locationControl(
      config,
      quick == null ? options : StaruwNativeAdapter.project(doc).xiaomiOptions,
      hasCoordinates: metadata.formatCoordinates().isNotEmpty,
    );
    final parameterFields = {
      for (final entry in photoParameterValues(editor.asset.metadata).entries)
        entry.key: capabilities.canEditParameters || entry.value.isEmpty,
    };
    return {
      'enabled': true,
      'supportsCaption': capabilities.canEditCaption,
      'supportsModel': true,
      'supportsParameters': parameterFields.values.any((enabled) => enabled),
      'parameterFields': parameterFields,
      'supportsBrand': capabilities.canToggleBrand,
      'supportsModelToggle': capabilities.canToggleModel,
      'supportsParametersToggle': capabilities.canToggleParameters,
      'supportsBrandToggle': capabilities.canToggleBrand,
      'supportsTime':
          quick?.containsKey('showTime') ?? capabilities.canToggleTime,
      'supportsLocation':
          quick?.containsKey('showLocation') ?? capabilities.canToggleLocation,
      if (quick != null) 'timeAvailable': hasCaptureTime(metadata),
      ...location,
      'supportsScale': capabilities.supportsScale,
      'scale': capabilities.normalizeDocument(doc).scale,
      'supportsPosition': false,
      'supportsOpacity': false,
      'supportsColor': false,
      'supportsBlur': false,
      'needsBlur': XiaomiLayout.backgroundNeedsBlur(config, options),
      'supportsGlassBackground': capabilities.allowsOption('glassBackground'),
      'canChooseStyle':
          capabilities.backgroundChoices.length + glassBackgrounds.length > 1 ||
          capabilities.customizeSettings.any(
            (setting) =>
                (setting['options'] as List? ?? []).length +
                    (setting['supportOff'] == true ? 1 : 0) >
                1,
          ),
      'layouts': [
        for (final choice in capabilities.layoutChoices)
          {
            'value': choice.groupIndex,
            'layout': choice.name,
            'label': _names[choice.name] ?? '布局 ${choice.groupIndex + 1}',
          },
      ],
      'patterns': [
        for (final setting in capabilities.customizeSettings)
          {
            'id': setting['id'],
            'label':
                setting['label'] ??
                editor.watermarkLabel('${setting['name'] ?? ''}', '图形'),
            'selected':
                _map(options['customizeSettings'] ?? {})[setting['id']] ??
                setting['default'] ??
                ((setting['options'] as List? ?? []).firstOrNull
                    as Map?)?['id'],
            'options': [
              if (setting['supportOff'] == true)
                {'value': 'off', 'label': '关闭'},
              for (final (index, row)
                  in (setting['options'] as List? ?? []).indexed)
                {
                  'value': (row as Map)['id'],
                  'label': _optionLabel(
                    row,
                    _optionNames[(row['sub_options'] as List? ?? [])
                            .firstOrNull] ??
                        '图案 ${index + 1}',
                  ),
                  ..._optionVisuals(row),
                },
            ],
          },
      ],
      'mixFields': [
        for (final (index, field) in capabilities.mixFields.indexed)
          {
            'id': field.id,
            'label': '内容 ${index + 1}',
            'type': field.selectedType(
              options,
              showParameters: doc.showParameters,
            ),
            'text': field.state(options)['text'] ?? '',
            'types': [
              for (final type in field.types)
                {
                  'value': type,
                  'label': const {
                    'off': '关闭',
                    'time': '拍摄时间',
                    'location_latlng': '经纬度',
                    'exif': '拍摄参数',
                    'custom_text': '自定义文字',
                  }[type],
                },
            ],
          },
      ],
      'backgrounds': [
        for (final (index, row) in capabilities.backgroundChoices.indexed)
          {
            'value': row['name'].toString(),
            'label': _optionLabel(
              row,
              _optionNames[row['name']] ??
                  _names[row['name']] ??
                  '款式 ${index + 1}',
            ),
            ..._optionVisuals(row),
            'glass': false,
          },
        for (final row in glassBackgrounds)
          {
            'value': row['name'].toString(),
            'label': '${row['value']}'.contains('dark_blur') ? '黑透玻璃' : '白透玻璃',
            ..._optionVisuals(row),
            'glass': true,
          },
      ],
      'glassBackground':
          editor.useXiaomiGlassWatermark && options['glassBackground'] == true,
      'groupIndex': capabilities.groupIndex,
      'backgroundName':
          XiaomiLayout.selectedBackground(
            config,
            options,
          )?['name']?.toString() ??
          '',
    };
  }

  static const _optionNames = <String, String>{
    'texture_black': '纹理黑',
    'texture_white': '纹理白',
    'texture_rose_gray': '玫瑰灰',
    'texture_blue_gray_light': '浅蓝灰',
    'texture_blue_gray_dark': '深蓝灰',
    'texture_blue_gray': '蓝灰',
    'texture_green_dark': '深绿',
    'texture_green_gray_light': '浅绿灰',
    'texture_brown_gray': '棕灰',
    'gradient_color_red': '渐变红',
    'gradient_color_yellow': '渐变黄',
    'gradient_color_blue_dark': '孔雀蓝',
    'gradient_color_blue_light': '晴朗蓝',
    'wm_background_blue': '运动蓝',
    'running': '跑步',
    'icon_running': '跑步',
    'pingPong': '乒乓球',
    'icon_tableTennis': '乒乓球',
    'swim': '游泳',
    'icon_swimming': '游泳',
    'diving': '跳水',
    'icon_diving': '跳水',
    'shooting': '射击',
    'icon_shooting': '射击',
    'badminton': '羽毛球',
    'icon_badminton': '羽毛球',
    'basketball': '篮球',
    'icon_basketBall': '篮球',
    'volleyball': '排球',
    'icon_volleyball': '排球',
    'tennis': '网球',
    'icon_tennis': '网球',
    'football': '足球',
    'gymnastics': '体操',
    'icon_gymnastics': '体操',
    'red_national': '国庆',
    'red_76': '周年',
    'yellow': '中秋',
    'wm_background_rabbit_1': '玉兔一',
    'wm_background_rabbit_2': '玉兔二',
    'wm_background_moon': '明月',
    'red': '红色',
    'black1': '黑色',
    'green': '绿色',
    'white_tree': '白底圣诞树',
    'white_merry': '白底祝福',
    'red_tree': '红底圣诞树',
    'green_merryChristmas': '圣诞绿',
    'red_merryChristmas': '圣诞红',
    'white_merryChristmas': '圣诞白',
    'FF8F0403': '醒狮',
    'FFFFFFFF': '游鱼',
    'fireworks': '烟花',
    'tangyuan': '汤圆',
    'golden': '金色',
  };

  String _optionLabel(Map row, String fallback) {
    final description = row['description'];
    if (description is String && description.isNotEmpty) {
      final translated = description.startsWith('@')
          ? editor.watermarkLabel(description, '')
          : description;
      if (translated.isNotEmpty) return translated;
    }
    return editor.watermarkLabel('${row['name'] ?? ''}', fallback);
  }

  Map<String, dynamic> _optionVisuals(Map row) {
    final icon = '${row['icon'] ?? ''}';
    final image = editor.watermarkResourcePath(icon);
    final darkImage = editor.watermarkResourcePath('${row['icon_dark'] ?? ''}');
    final value = '${row['value'] ?? ''}';
    final colorMatch = RegExp(
      r'(?:^|;)@color=#([0-9a-fA-F]{8}|[0-9a-fA-F]{6})(?:;|$)',
    ).firstMatch(value);
    final colorText = colorMatch?.group(1);
    final color = colorText == null
        ? null
        : int.parse(
            colorText.length == 6 ? 'FF$colorText' : colorText,
            radix: 16,
          );
    // Generic OEM color icons do not necessarily match the template's literal
    // color. Texture and artwork icons remain the original bitmap.
    final swatch =
        color != null &&
        RegExp(r'^@color=#[0-9a-fA-F]{6,8}$').hasMatch(value) &&
        (image == null ||
            RegExp(
              r'^@img=icon_background_(?:white|black|blue|red|green)\.webp$',
            ).hasMatch(icon));
    return {
      'imagePath': ?image,
      'blurTone': ?RegExp(
        r'@algo=(light|dark)_blur(?:;|$)',
      ).firstMatch(value)?.group(1),
      'darkImagePath': ?darkImage,
      'color': ?color,
      'useColorSwatch': swatch,
    };
  }

  /// The optional location control follows the selected layout's bindings.
  /// An unresolved address falls back to the photo's real GPS coordinates.
  Map<String, dynamic> _locationControl(
    Map<String, dynamic> config,
    Map<String, dynamic> options, {
    required bool hasCoordinates,
  }) {
    var coordinates = false, address = false;
    void visit(dynamic value, bool optionalLocation) {
      if (value is List) {
        for (final child in value) {
          visit(child, optionalLocation);
        }
      } else if (value is Map && value['enable'] != false) {
        final binding = '${value['text'] ?? ''}';
        final optional =
            optionalLocation ||
            (value['optional'] == true &&
                (value['setting_optional_type'] == 'type_location' ||
                    binding.startsWith('@location=')));
        if (optional && binding.startsWith('@location=')) {
          if (binding.contains('latlng')) {
            coordinates = true;
          } else {
            address = true;
          }
        }
        visit(value['childViews'], optional);
      }
    }

    visit(XiaomiLayout.selectedLayouts(config, options), false);
    coordinates |= address;
    final available = coordinates && hasCoordinates;
    return {
      'locationKind': coordinates ? 'coordinates' : 'address',
      'locationAvailable': available,
      'locationUnavailableReason': available
          ? null
          : coordinates
          ? '照片没有经纬度'
          : '照片没有地址',
    };
  }

  Map<String, dynamic> _staruwState(EditDocument doc) {
    if (!doc.isStaruw) return {'enabled': false};
    final report = doc.staruwReport;
    if (doc.staruwPreserved) {
      return {
        'enabled': true,
        'preserve': true,
        'report': report,
        'controls': <Map>[],
      };
    }
    final controls = StaruwControls(doc);
    final u = doc.staruwConfig!['staruw'] as Map;
    final fonts = (u['scene'] ?? u['xiaomi'])['fonts'] as Map;
    final replacementFonts = <String, String>{};
    void visit(List nodes) {
      for (final node in nodes) {
        if (node['replacementStyle'] is Map) {
          replacementFonts[node['id'] as String] =
              node['replacementStyle']['fontId'] as String;
        }
        if (node['children'] is List) visit(node['children'] as List);
      }
    }

    if (doc.isStaruwScene) {
      visit(u['scene']['nodes'] as List);
    } else {
      for (final binding in u['xiaomi']['bindings'] as List) {
        if (binding['replacementStyle'] is Map) {
          replacementFonts[binding['id'] as String] =
              binding['replacementStyle']['fontId'] as String;
        }
      }
    }
    return {
      'enabled': true,
      'preserve': false,
      'report': report,
      'fonts': [
        for (final id in fonts.keys)
          {'id': id, 'label': editor.staruwFontLabel(id as String)},
      ],
      'controls': [
        for (final c in controls.active)
          if (!templateEditing || c['scope'] == 'template')
            {
              ...c,
              'value': controls.allValues[c['id']],
              'hasValue': controls.allValues.containsKey(c['id']),
              'globalParameterIcon':
                  editor.usesGlobalParameterIcon &&
                  GlobalParameterIcon.controlsParameterIcon(c),
              if (c['type'] == 'region')
                'defaultFontId':
                    replacementFonts[(c['targets'] as List).first['id']],
            },
      ],
    };
  }

  static Map<String, dynamic> _copy(Map value) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);

  static Map<String, dynamic> _map(dynamic value) {
    if (value is! Map) throw const FormatException('命令缺少有效参数');
    return Map<String, dynamic>.from(value);
  }
}
