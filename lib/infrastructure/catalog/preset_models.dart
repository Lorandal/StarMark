import 'dart:convert';

import 'package:flutter/services.dart';

export '../../domain/preset_model.dart';

Future<List<Map<String, dynamic>>> loadPresetModels() async =>
    (jsonDecode(
              await rootBundle.loadString('assets/presets/model_catalog.json'),
            )
            as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
