import 'package:flutter/foundation.dart';

class NativePlatform {
  NativePlatform._();

  static final NativePlatform instance = NativePlatform._();

  bool get isAndroid => false;
  bool get isLinux => false;
  VoidCallback? onNotificationExit;

  void init() {}

  Future<Map<String, bool>> getPermissionStatuses() async => const {};
  Future<Map<String, bool>> requestPermission(String type) async => const {};
  Future<void> openExternalUrl(String url) async =>
      throw UnsupportedError('Not available on web');
  Future<void> shareDiagnosticsFile(String path) async =>
      throw UnsupportedError('Not available on web');

  Future<void> syncBackground({
    required bool background,
    required int sessionCount,
    required String title,
    required String body,
    required String exitLabel,
  }) async {}

  Future<void> showCommandNotification({
    required String title,
    required String body,
  }) async {}

  Future<void> exitApp() async {}
}
