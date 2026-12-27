import '../platform/native_gateway.dart';

/// Compatibility for clients that installed handlers on the original channel.
class NativeBridge {
  static const channel = MethodChannelGateway.channel;
  static Future<T?> call<T>(String method, [Map<String, dynamic>? args]) =>
      const MethodChannelGateway().call<T>(method, args);
}
