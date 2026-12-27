import 'xiaomi_background_choices.dart';

/// Layout selection and material policy shared by validation, preview and export.
abstract final class XiaomiLayout {
  static Map<String, dynamic>? selectedBackground(
    Map<String, dynamic> config, [
    Map<String, dynamic> options = const {},
  ]) {
    final backgrounds = xiaomiBackgroundChoices(config);
    if (backgrounds.isEmpty) return null;
    final requested = options['background'];
    if (requested != null) {
      for (final b in backgrounds) {
        if (b['name'] == requested || b['starmarkPreviousName'] == requested) {
          return b;
        }
      }
      throw FormatException('Unknown Xiaomi background: $requested');
    }
    String? declared;
    void visit(dynamic value) {
      if (value is Map) {
        final background = value['background'];
        if (declared == null &&
            background is String &&
            background.startsWith('@background=')) {
          declared = background.substring(12);
        }
        for (final child in value.values) {
          visit(child);
        }
      } else if (value is List) {
        for (final child in value) {
          visit(child);
        }
      }
    }

    visit(selectedLayouts(config, options));
    for (final b in backgrounds) {
      if (_map(b)['name'] == declared) return _map(b);
    }
    return _map(backgrounds.first);
  }

  static bool backgroundNeedsBlur(
    Map<String, dynamic> config, [
    Map<String, dynamic> options = const {},
  ]) {
    final selected = selectedBackground(config, options);
    final backgrounds = _map(config['wmRes'])['background'] as List? ?? [];
    bool visit(dynamic value) {
      if (value is Map) {
        if (value['enable'] == false) return false;
        var background = '${value['background'] ?? ''}';
        if (background.startsWith('@background=') &&
            value['background_optional'] == true &&
            selected != null) {
          background = '${selected['value']}';
        } else if (background.startsWith('@background=')) {
          final name = background.substring(12);
          final resource = backgrounds
              .where((b) => _map(b)['name'] == name)
              .firstOrNull;
          background = '${_map(resource)['value'] ?? ''}';
        }
        return xiaomiPhotoBlurAlgorithm(background) != null ||
            visit(value['childViews']);
      }
      return value is List && value.any(visit);
    }

    return visit(selectedLayouts(config, options));
  }

  /// A single pre-toned Xiaomi filter image is safe only when every blurred
  /// photo-blurred area requests the same lightness. Noise is a separate material.
  static String? backgroundBlurTone(
    Map<String, dynamic> config, [
    Map<String, dynamic> options = const {},
  ]) {
    final selected = selectedBackground(config, options);
    final backgrounds = _map(config['wmRes'])['background'] as List? ?? [];
    final tones = <String>{};
    void visit(dynamic value) {
      if (value is Map) {
        if (value['enable'] == false) return;
        var background = '${value['background'] ?? ''}';
        if (background.startsWith('@background=') &&
            value['background_optional'] == true &&
            selected != null) {
          background = '${selected['value']}';
        } else if (background.startsWith('@background=')) {
          final name = background.substring(12);
          final resource = backgrounds
              .where((b) => _map(b)['name'] == name)
              .firstOrNull;
          background = '${_map(resource)['value'] ?? ''}';
        }
        final algorithm = xiaomiPhotoBlurAlgorithm(background);
        if (algorithm != null) {
          tones.add(algorithm == 'dark_blur' ? 'dark' : 'light');
        }
        visit(value['childViews']);
      } else if (value is List) {
        for (final child in value) {
          visit(child);
        }
      }
    }

    visit(selectedLayouts(config, options));
    return tones.length == 1 ? tones.single : null;
  }

  static List<dynamic> selectedLayouts(
    Map<String, dynamic> config, [
    Map<String, dynamic> options = const {},
  ]) {
    final groups = xiaomiMaterialConfig(config)['layout_group'];
    if (groups is! List || groups.isEmpty) {
      throw const FormatException('Xiaomi layout_group is missing');
    }
    var index = 0;
    final choice = options['layoutGroup'];
    if (choice is num) index = choice.toInt();
    if (choice is String) {
      index = groups.indexWhere(
        (g) => _map(g).containsKey(choice) || _map(g)['id'] == choice,
      );
    }
    if (index < 0 || index >= groups.length) {
      throw const FormatException('Unknown Xiaomi layout group');
    }
    final group = _map(groups[index]);
    final layouts = options['layout'] == null
        ? group.values.whereType<List>().firstOrNull
        : group[options['layout']];
    if (layouts is! List || layouts.isEmpty) {
      throw const FormatException('Xiaomi layout is missing');
    }
    return layouts;
  }

  static bool hasBinding(
    Map<String, dynamic> config,
    String prefix, [
    Map<String, dynamic> options = const {},
  ]) {
    bool visit(dynamic value) {
      if (value is Map) {
        return value['enable'] != false &&
            ('${value['text'] ?? ''}'.startsWith(prefix) ||
                visit(value['childViews']));
      }
      return value is List && value.any(visit);
    }

    return visit(selectedLayouts(config, options));
  }

  static List<Map<String, dynamic>> selectableBackgrounds(
    Map<String, dynamic> config, [
    Map<String, dynamic> options = const {},
  ]) {
    bool optional(dynamic value) {
      if (value is Map) {
        return value['enable'] != false &&
            (value['background_optional'] == true ||
                optional(value['childViews']));
      }
      return value is List && value.any(optional);
    }

    if (!optional(selectedLayouts(config, options))) return [];
    return xiaomiBackgroundChoices(config);
  }
}

Map<String, dynamic> _map(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

// OEM noise_blur is a tiled bitmap material, not a photograph blur.
String? xiaomiPhotoBlurAlgorithm(String value) =>
    RegExp(r'@algo=(light_blur|dark_blur)(?:;|$)').firstMatch(value)?.group(1);
