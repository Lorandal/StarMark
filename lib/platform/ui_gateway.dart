import 'package:flutter/services.dart';

typedef UiRequest = Future<Object?> Function(String method, dynamic arguments);

/// One listener per Flutter engine. The host acknowledges a full snapshot
/// before Dart can send incremental editor state.
abstract interface class UiGateway {
  void listen(UiRequest? request);
  Future<Object?> send(Map<String, dynamic> state);
}

final class MethodChannelUiGateway implements UiGateway {
  const MethodChannelUiGateway();
  static const channel = MethodChannel('dev.starmark/ui');

  @override
  void listen(UiRequest? request) {
    channel.setMethodCallHandler(
      request == null ? null : (call) => request(call.method, call.arguments),
    );
  }

  @override
  Future<Object?> send(Map<String, dynamic> state) =>
      channel.invokeMethod<Object?>('state', state);
}
