import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Bridge to Android foreground service, notification and permission APIs.
/// Linux uses `notify-send` as a best-effort system notification backend.
class NativePlatform {
  NativePlatform._();

  static final NativePlatform instance = NativePlatform._();
  static const MethodChannel _channel = MethodChannel(
    'com.dingvero.rsterminal/platform',
  );

  bool _initialized = false;
  VoidCallback? onNotificationExit;

  bool get isAndroid => Platform.isAndroid;
  bool get isLinux => Platform.isLinux;

  void init() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNotificationExit') {
        onNotificationExit?.call();
      }
      return null;
    });
  }

  Future<Map<String, bool>> getPermissionStatuses() async {
    if (!isAndroid) return const {};
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getPermissionStatuses',
      );
      if (raw == null) return const {};
      return {for (final entry in raw.entries) entry.key: entry.value == true};
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, bool>> requestPermission(String type) async {
    if (!isAndroid) return const {};
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'requestPermission',
      {'type': type},
    );
    if (raw == null) return const {};
    return {for (final entry in raw.entries) entry.key: entry.value == true};
  }

  Future<void> openExternalUrl(String url) async {
    if (!isAndroid) throw UnsupportedError('Only available on Android');
    await _channel.invokeMethod<void>('openExternalUrl', {'url': url});
  }

  Future<void> shareDiagnosticsFile(String path) async {
    if (!isAndroid) throw UnsupportedError('Only available on Android');
    await _channel.invokeMethod<void>('shareDiagnosticsFile', {'path': path});
  }

  Future<void> syncBackground({
    required bool background,
    required int sessionCount,
    required String title,
    required String body,
    required String exitLabel,
  }) async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod('syncBackground', {
        'background': background,
        'sessionCount': sessionCount,
        'title': title,
        'body': body,
        'exitLabel': exitLabel,
      });
    } catch (_) {}
  }

  Future<void> showCommandNotification({
    required String title,
    required String body,
  }) async {
    if (isAndroid) {
      try {
        await _channel.invokeMethod('showCommandNotification', {
          'title': title,
          'body': body,
        });
      } catch (_) {}
      return;
    }
    if (isLinux) {
      try {
        await Process.run('notify-send', [
          '--app-name=RsTerminal',
          title,
          body,
        ]);
      } catch (_) {
        // notify-send is optional; ignore on minimal desktop systems.
      }
    }
  }

  Future<void> exitApp() async {
    if (isAndroid) {
      try {
        await _channel.invokeMethod('exitApp');
        return;
      } catch (_) {}
    }
    exit(0);
  }
}
