import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'native_editor_projection.dart';

/// Coalesces changes while a send is in flight. Deltas are only sent after
/// the current Android host acknowledges a complete catalog.
class NativeStatePublisher {
  NativeStatePublisher({
    required this.editorProjection,
    required this.workflowSnapshot,
    required this.send,
  });

  final NativeEditorProjection Function() editorProjection;
  final Map<String, dynamic> Function() workflowSnapshot;
  final Future<Object?> Function(Map<String, dynamic> state) send;

  bool _disposed = false;
  bool _statePending = false, _stateScheduled = false, _stateSending = false;
  List<Map<String, dynamic>>? _acknowledgedModels;
  List<StyleRow>? _acknowledgedStyles;
  int _hostGeneration = 0;

  Map<String, dynamic> get snapshot {
    final projection = editorProjection();
    final doc = projection.editor.effectiveDocument();
    return {
      ...workflowSnapshot(),
      ...projection.project(
        doc: doc,
        rows: projection.styleRows(doc),
        includeModels: true,
        reuseStyles: false,
      ),
    };
  }

  void invalidateHost() {
    _hostGeneration++;
    _acknowledgedModels = null;
    _acknowledgedStyles = null;
  }

  void dispose() {
    _disposed = true;
    invalidateHost();
  }

  void schedule() {
    if (_disposed) return;
    _statePending = true;
    if (_stateScheduled || _stateSending) return;
    _stateScheduled = true;
    scheduleMicrotask(() {
      _stateScheduled = false;
      unawaited(_drainState());
    });
  }

  Future<void> _drainState() async {
    if (_stateSending || _disposed) return;
    _stateSending = true;
    try {
      while (_statePending && !_disposed) {
        _statePending = false;
        await _sendState();
      }
    } finally {
      _stateSending = false;
    }
  }

  Future<void> _sendState() async {
    try {
      final generation = _hostGeneration;
      final projection = editorProjection();
      final models = projection.editor.modelCatalog;
      final full = !listEquals(models, _acknowledgedModels);
      final doc = projection.editor.effectiveDocument();
      final rows = projection.styleRows(doc);
      final reuseStyles = !full && listEquals(rows, _acknowledgedStyles);
      final accepted = await send({
        ...workflowSnapshot(),
        ...projection.project(
          includeModels: full,
          doc: doc,
          rows: rows,
          reuseStyles: reuseStyles,
        ),
      });
      if (_disposed || generation != _hostGeneration) return;
      _acknowledgedModels = accepted == true ? models : null;
      _acknowledgedStyles = accepted == true ? rows : null;
      if (!full && accepted == false) _statePending = true;
    } on MissingPluginException {
      _acknowledgedModels = null;
      _acknowledgedStyles = null;
    } on PlatformException {
      _acknowledgedModels = null;
      _acknowledgedStyles = null;
    }
  }
}
