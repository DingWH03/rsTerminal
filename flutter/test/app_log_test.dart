import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/app_log.dart';

void main() {
  final originalLevel = AppLog.minLevel;

  tearDown(() {
    AppLog.configure(sink: null, level: originalLevel);
  });

  test('forwards records at or above the configured level', () {
    final entries = <String>[];
    AppLog.configure(
      level: AppLogLevel.info,
      sink: (level, target, message) {
        entries.add('${level.name}|$target|$message');
      },
    );
    AppLog.debug('hidden');
    AppLog.info('visible', target: 'rsterm::test');
    AppLog.warn('also visible');
    AppLog.error('failure');
    expect(entries, [
      'info|rsterm::test|visible',
      'warn|rsterm::ui|also visible',
      'error|rsterm::ui|failure',
    ]);
  });

  test('debug level enables debug records', () {
    final entries = <String>[];
    AppLog.configure(
      level: AppLogLevel.debug,
      sink: (level, target, message) {
        entries.add('${level.name}:$message');
      },
    );
    AppLog.debug('payload');
    expect(entries, ['debug:payload']);
  });
}
