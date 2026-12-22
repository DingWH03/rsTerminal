import 'package:flutter/foundation.dart';

enum AppLogLevel { debug, info, warn, error }

typedef AppLogSink = void Function(
  AppLogLevel level,
  String target,
  String message,
);

/// Lightweight UI-side logging facade. Log lines are forwarded to the shared
/// Rust logger (persisted with rotation/cleanup) via the platform bridge.
class AppLog {
  AppLog._();

  static AppLogLevel minLevel = kReleaseMode
      ? AppLogLevel.info
      : AppLogLevel.debug;
  static AppLogSink? _sink;
  static bool _handlersInstalled = false;

  static void configure({AppLogSink? sink, AppLogLevel? level}) {
    _sink = sink;
    if (level != null) minLevel = level;
  }

  static bool _enabled(AppLogLevel level) => level.index >= minLevel.index;

  static void _write(AppLogLevel level, String target, String message) {
    if (!_enabled(level)) return;
    final sink = _sink;
    if (sink != null) {
      sink(level, target, message);
      return;
    }
    if (kDebugMode) {
      debugPrint('[${level.name}] $target: $message');
    }
  }

  static void debug(String message, {String target = 'rsterm::ui'}) =>
      _write(AppLogLevel.debug, target, message);
  static void info(String message, {String target = 'rsterm::ui'}) =>
      _write(AppLogLevel.info, target, message);
  static void warn(String message, {String target = 'rsterm::ui'}) =>
      _write(AppLogLevel.warn, target, message);
  static void error(String message, {String target = 'rsterm::ui'}) =>
      _write(AppLogLevel.error, target, message);

  static void installFlutterErrorHandlers() {
    if (_handlersInstalled) return;
    _handlersInstalled = true;
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      error(details.exceptionAsString(), target: 'rsterm::flutter');
      previous?.call(details);
    };
    PlatformDispatcher.instance.onError = (exception, stack) {
      error('$exception\n$stack', target: 'rsterm::flutter');
      return true;
    };
  }
}
