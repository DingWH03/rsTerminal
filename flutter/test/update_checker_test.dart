import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rsterm/src/app/update_checker.dart';

http.Response _releaseResponse({
  String tag = 'v1.2.8',
  String url = 'https://github.com/DingWH03/rsTerminal/releases/tag/v1.2.8',
  bool draft = false,
  bool prerelease = false,
  int status = 200,
  String? body,
}) => http.Response(
  jsonEncode({
    'tag_name': tag,
    'name': tag,
    'html_url': url,
    'draft': draft,
    'prerelease': prerelease,
    'body': body ?? 'notes',
  }),
  status,
);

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
      return _releaseResponse();
    });

    final result = await UpdateChecker.check(
      currentVersion: '1.2.7',
      client: client,
    );
    expect(result.status, UpdateCheckStatus.available);
    expect(result.isAvailable, isTrue);
    expect(result.info!.version, '1.2.8');
    expect(result.info!.releaseUrl, contains('/v1.2.8'));
  });

  test('reports up-to-date for current, older, draft and prerelease', () async {
    Future<UpdateCheckResult> check(
      http.Response response, {
      String current = '1.2.7',
    }) => UpdateChecker.check(
      currentVersion: current,
      client: MockClient((_) async => response),
    );

    expect(
      (await check(_releaseResponse(tag: 'v1.2.7'))).status,
      UpdateCheckStatus.upToDate,
    );
    expect(
      (await check(_releaseResponse(tag: 'v1.2.6'))).status,
      UpdateCheckStatus.upToDate,
    );
    expect(
      (await check(_releaseResponse(draft: true))).status,
      UpdateCheckStatus.upToDate,
    );
    expect(
      (await check(_releaseResponse(prerelease: true))).status,
      UpdateCheckStatus.upToDate,
    );
  });

  test('reports HTTP, protocol and malformed responses as failures', () async {
    Future<UpdateCheckResult> checkResponse(http.Response response) =>
        UpdateChecker.check(
          currentVersion: '1.2.7',
          client: MockClient((_) async => response),
        );

    expect(
      (await checkResponse(_releaseResponse(status: 500))).status,
      UpdateCheckStatus.failed,
    );
    expect(
      (await checkResponse(_releaseResponse(status: 403))).status,
      UpdateCheckStatus.failed,
    );
    expect(
      (await checkResponse(
        _releaseResponse(url: 'https://evil.example/release'),
      )).status,
      UpdateCheckStatus.failed,
    );
    expect(
      (await checkResponse(_releaseResponse(tag: 'not-a-version'))).status,
      UpdateCheckStatus.failed,
    );
    expect(
      (await checkResponse(http.Response('not-json', 200))).status,
      UpdateCheckStatus.failed,
    );
    expect(
      (await checkResponse(http.Response('[]', 200))).status,
      UpdateCheckStatus.failed,
    );
    final failedNetwork = await UpdateChecker.check(
      currentVersion: '1.2.7',
      client: MockClient((_) async => throw StateError('offline')),
    );
    expect(failedNetwork.status, UpdateCheckStatus.failed);
    expect(failedNetwork.message, isNotNull);
    final invalidCurrent = await UpdateChecker.check(
      currentVersion: 'dev',
      client: MockClient((_) async => _releaseResponse()),
    );
    expect(invalidCurrent.status, UpdateCheckStatus.failed);
  });

  test('only trusts GitHub release urls for the project', () {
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
  });

  test('rejects oversized release responses', () async {
    final pad = 'x' * (UpdateChecker.maxResponseBytes + 1);
    final client = MockClient((_) async => _releaseResponse(body: pad));
    final result = await UpdateChecker.check(
      currentVersion: '1.2.7',
      client: client,
    );
    expect(result.status, UpdateCheckStatus.failed);
    expect(result.message, contains('too large'));
  });
}
