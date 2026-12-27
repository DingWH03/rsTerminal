import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rsterm/src/app/update_checker.dart';

void main() {
  test('compares semantic versions numerically', () {
    expect(parseVersion('v1.2.7'), [1, 2, 7]);
    expect(parseVersion('1.10.0+3'), [1, 10, 0]);
    expect(parseVersion('dev'), isNull);
    expect(compareVersions([1, 2, 8], [1, 2, 7]), greaterThan(0));
    expect(compareVersions([1, 2, 7], [1, 2, 7]), 0);
    expect(compareVersions([1, 2, 6], [1, 2, 7]), lessThan(0));
  });

  test('startup check respects the preference and runs once', () {
    expect(
      shouldAutoCheckForUpdates(enabled: true, alreadyStarted: false),
      isTrue,
    );
    expect(
      shouldAutoCheckForUpdates(enabled: false, alreadyStarted: false),
      isFalse,
    );
    expect(
      shouldAutoCheckForUpdates(enabled: true, alreadyStarted: true),
      isFalse,
    );
  });

  test('first-run update consent is asked until answered', () {
    expect(
      shouldPromptForUpdateConsent(enabled: false, prompted: false),
      isTrue,
    );
    expect(
      shouldPromptForUpdateConsent(enabled: true, prompted: false),
      isFalse,
    );
    expect(
      shouldPromptForUpdateConsent(enabled: false, prompted: true),
      isFalse,
    );
    expect(
      shouldPromptForUpdateConsent(enabled: true, prompted: true),
      isFalse,
    );
  });

  test('returns newer stable GitHub releases', () async {
    final client = MockClient((request) async {
      expect(request.url.toString(), UpdateChecker.latestReleaseApi);
      return http.Response(
        jsonEncode({
          'tag_name': 'v1.2.8',
          'name': 'v1.2.8',
          'html_url':
              'https://github.com/DingWH03/rsTerminal/releases/tag/v1.2.8',
          'draft': false,
          'prerelease': false,
          'body': 'notes',
        }),
        200,
      );
    });

    final update = await UpdateChecker.fetchLatest(
      currentVersion: '1.2.7',
      client: client,
    );
    expect(update, isNotNull);
    expect(update!.version, '1.2.8');
    expect(update.releaseUrl, contains('/v1.2.8'));
  });

  test(
    'ignores current, older, draft, prerelease and error responses',
    () async {
      Future<UpdateInfo?> check(Map<String, dynamic> payload, int status) {
        final client = MockClient(
          (_) async => http.Response(jsonEncode(payload), status),
        );
        return UpdateChecker.fetchLatest(
          currentVersion: '1.2.7',
          client: client,
        );
      }

      expect(
        await check({
          'tag_name': 'v1.2.7',
          'html_url': 'https://example.test',
          'draft': false,
          'prerelease': false,
        }, 200),
        isNull,
      );
      expect(
        await check({
          'tag_name': 'v1.2.8',
          'html_url': 'https://example.test',
          'draft': false,
          'prerelease': true,
        }, 200),
        isNull,
      );
      expect(
        await check({
          'tag_name': 'v1.2.8',
          'html_url': 'https://example.test',
          'draft': false,
          'prerelease': false,
        }, 500),
        isNull,
      );
    },
  );

  test('only trusts GitHub release urls for the project', () async {
    expect(
      UpdateChecker.isTrustedReleaseUrl(
        'https://github.com/DingWH03/rsTerminal/releases/tag/v1.2.8',
      ),
      isTrue,
    );
    for (final url in [
      'http://github.com/DingWH03/rsTerminal/releases/tag/v1.2.8',
      'https://evil.example/DingWH03/rsTerminal/releases/tag/v1.2.8',
      'https://github.com.evil.example/DingWH03/rsTerminal/releases/tag/v1.2.8',
      'https://github.com/DingWH03/rsTerminal/releases',
      'javascript:alert(1)',
    ]) {
      expect(UpdateChecker.isTrustedReleaseUrl(url), isFalse, reason: url);
    }
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'tag_name': 'v1.2.8',
          'html_url': 'https://evil.example/release',
          'draft': false,
          'prerelease': false,
        }),
        200,
      ),
    );
    expect(
      await UpdateChecker.fetchLatest(currentVersion: '1.2.7', client: client),
      isNull,
    );
  });

  test('rejects oversized release responses', () async {
    final pad = 'x' * (UpdateChecker.maxResponseBytes + 1);
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'tag_name': 'v1.2.8',
          'html_url':
              'https://github.com/DingWH03/rsTerminal/releases/tag/v1.2.8',
          'draft': false,
          'prerelease': false,
          'body': pad,
        }),
        200,
      ),
    );
    expect(
      await UpdateChecker.fetchLatest(currentVersion: '1.2.7', client: client),
      isNull,
    );
  });
}
