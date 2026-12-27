import 'native_operations.dart';
export 'native_operations.dart';
import 'package:flutter/services.dart';

/// The only transport for Dart requests to the Android host. Instance-scoped
/// so a detached editor can use the same host as the session that created it.
abstract interface class NativeGateway {
  Future<T?> call<T>(String method, [Map<String, dynamic>? args]);
}

final class MethodChannelGateway implements NativeGateway {
  const MethodChannelGateway();
  static const channel = MethodChannel('dev.starmark/native');

  @override
  Future<T?> call<T>(String method, [Map<String, dynamic>? args]) =>
      channel.invokeMethod<T>(method, args);
}

extension NativeRequests on NativeGateway {
  Future<T?> request<T>(
    NativeOperation<T> operation, [
    Map<String, dynamic>? arguments,
  ]) => call<T>(operation.name, arguments);
}
