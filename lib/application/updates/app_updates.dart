import '../../domain/updates/release.dart';
import '../../domain/updates/release_check.dart';
import '../../infrastructure/updates/http_release_client.dart';

export '../../domain/updates/release.dart';

class AppUpdateService {
  AppUpdateService({
    UpdateReleaseReader? reader,
    DateTime Function()? now,
    Duration requestTimeout = const Duration(seconds: 12),
  }) : _reader = reader,
       _now = now ?? DateTime.now,
       _requestTimeout = requestTimeout {
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError.value(requestTimeout, 'requestTimeout');
    }
  }

  final UpdateReleaseReader? _reader;
  final DateTime Function() _now;
  final Duration _requestTimeout;

  Future<AvailableAppUpdate?> check(InstalledAppVersion installed) async {
    final client = _reader == null ? HttpReleaseClient(_requestTimeout) : null;
    try {
      return await ReleaseCheck(
        reader: _reader ?? client!.read,
        now: _now,
        requestTimeout: _requestTimeout,
      ).check(installed);
    } finally {
      client?.close();
    }
  }
}
