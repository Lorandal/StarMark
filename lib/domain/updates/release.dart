class InstalledAppVersion {
  const InstalledAppVersion({
    required this.versionName,
    required this.channel,
    required this.installedAbis,
    required this.runtimeAbi,
  });

  factory InstalledAppVersion.fromNative(Map<dynamic, dynamic> value) =>
      InstalledAppVersion(
        versionName: value['versionName'] is String
            ? value['versionName'] as String
            : '',
        channel: value['channel'] is String ? value['channel'] as String : '',
        installedAbis: value['installedAbis'] is List
            ? List<String>.unmodifiable(
                (value['installedAbis'] as List).whereType<String>(),
              )
            : const [],
        runtimeAbi: value['runtimeAbi'] is String
            ? value['runtimeAbi'] as String
            : '',
      );

  final String versionName;
  final String channel;
  final List<String> installedAbis;
  final String runtimeAbi;
}

class AvailableAppUpdate {
  const AvailableAppUpdate({
    required this.versionName,
    required this.downloadUrl,
    required this.releaseUrl,
    required this.abi,
    required this.source,
    this.releaseNotes = '',
  });

  final String versionName;
  final Uri downloadUrl;
  final Uri releaseUrl;
  final String abi;
  final String source;
  final String releaseNotes;
}

class UpdateCheckException implements Exception {
  const UpdateCheckException(this.code, this.userMessage);

  final String code;
  final String userMessage;

  @override
  String toString() => userMessage;
}

typedef UpdateReleaseReader = Future<UpdateReleaseResponse> Function(Uri uri);

class UpdateReleaseResponse {
  const UpdateReleaseResponse({
    required this.statusCode,
    required this.body,
    this.headers = const {},
  });

  final int statusCode;
  final String body;
  final Map<String, String> headers;
}

const releaseResponseByteLimit = 2 * 1024 * 1024;
