import '../../domain/updates/release.dart';
import '../../platform/native_gateway.dart';

/// Joins overlapping manual and launch checks into a single request. Only
/// launch results can outlive the settings screen.
class UpdateCoordinator {
  UpdateCoordinator({
    required this.native,
    required this.findUpdate,
    required this.inSettings,
    required this.publish,
    required this.inform,
  });

  final NativeGateway native;
  final Future<AvailableAppUpdate?> Function(InstalledAppVersion) findUpdate;
  final bool Function() inSettings;
  final void Function() publish;
  final void Function(String) inform;
  bool _disposed = false;
  bool _checkingUpdate = false, _openingUpdate = false;
  bool _launchUpdate = false, _manualUpdateFeedback = false;
  AvailableAppUpdate? _availableUpdate;

  bool get checking => _checkingUpdate && _manualUpdateFeedback;
  bool get opening => _openingUpdate;
  AvailableAppUpdate? get available => _availableUpdate;

  void dismiss() => _availableUpdate = null;

  void leaveSettings() {
    _manualUpdateFeedback = false;
    if (!_launchUpdate) dismiss();
  }

  void dispose() => _disposed = true;

  Future<void> check({bool onLaunch = false}) async {
    if (!onLaunch && !inSettings()) {
      throw const FormatException('请在设置页检查更新');
    }
    if (_openingUpdate || _availableUpdate != null) return;
    if (_checkingUpdate) {
      if (onLaunch) {
        _launchUpdate = true;
      } else {
        _manualUpdateFeedback = true;
      }
      return;
    }
    _checkingUpdate = true;
    _launchUpdate = onLaunch;
    _manualUpdateFeedback = !onLaunch;
    publish();
    try {
      final raw = await native.request(NativeOperation.appUpdateInfo);
      if (_disposed) return;
      if (raw == null) throw const FormatException('无法读取当前安装版本');
      final update = await findUpdate(InstalledAppVersion.fromNative(raw));
      if (_disposed) return;
      final showManualResult = _manualUpdateFeedback && inSettings();
      if (update != null && (_launchUpdate || showManualResult)) {
        _availableUpdate = update;
      } else if (update == null && showManualResult) {
        inform('已是最新版本');
      }
    } catch (error) {
      if (!_disposed && _manualUpdateFeedback && inSettings()) {
        inform(
          error is UpdateCheckException ? error.userMessage : '检查更新失败，请稍后重试',
        );
      }
    } finally {
      if (!_disposed) {
        _checkingUpdate = false;
        _manualUpdateFeedback = false;
        publish();
      }
    }
  }

  Future<void> open() async {
    if (_openingUpdate) return;
    final update = _availableUpdate;
    if (update == null) {
      throw const FormatException('请先检查更新');
    }
    _openingUpdate = true;
    publish();
    try {
      // Only the release selected by the checker can reach the downloader.
      await native.request(NativeOperation.appOpenUpdate, {
        'url': update.downloadUrl.toString(),
        'versionName': update.versionName,
      });
      if (!_disposed && identical(_availableUpdate, update)) {
        _availableUpdate = null;
      }
    } finally {
      if (!_disposed) {
        _openingUpdate = false;
        publish();
      }
    }
  }
}
