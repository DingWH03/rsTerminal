import 'dart:convert';

import 'package:http/http.dart' as http;

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.releaseUrl,
    required this.title,
    this.notes = '',
  });

  final String version;
  final String releaseUrl;
  final String title;
  final String notes;
}

/// Lightweight semantic version helpers for update checks.
List<int>? parseVersion(String value) {
  final trimmed = value.trim().replaceFirst(RegExp(r'^[vV]'), '');
  final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)').firstMatch(trimmed);
  if (match == null) return null;
  return [
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
  ];
}

int compareVersions(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    final av = i < a.length ? a[i] : 0;
    final bv = i < b.length ? b[i] : 0;
    if (av != bv) return av.compareTo(bv);
  }
  return 0;
}

/// Decides whether the startup update check should run.
bool shouldAutoCheckForUpdates({
  required bool enabled,
  required bool alreadyStarted,
}) => enabled && !alreadyStarted;

/// Decides whether the first-run update-check prompt should be shown.
///
/// Existing installs that already enabled update checks are not prompted
/// again; fresh/opt-in configurations start with both flags false.
bool shouldPromptForUpdateConsent({
  required bool enabled,
  required bool prompted,
}) => !enabled && !prompted;

/// Checks the project's latest stable GitHub release.
class UpdateChecker {
  static const String latestReleaseApi =
      'https://api.github.com/repos/DingWH03/rsTerminal/releases/latest';
  static const int maxResponseBytes = 512 * 1024;

  static bool isTrustedReleaseUrl(String value) {
    final Uri uri;
    try {
      uri = Uri.parse(value);
    } catch (_) {
      return false;
    }
    if (uri.scheme != 'https' || uri.host.toLowerCase() != 'github.com') {
      return false;
    }
    if (uri.port != 443) return false;
    if (uri.userInfo.isNotEmpty) return false;
    final path = uri.path.toLowerCase();
    return path.startsWith('/dingwh03/rsterminal/releases/') &&
        path.length > '/dingwh03/rsterminal/releases/'.length;
  }

  static Future<UpdateInfo?> fetchLatest({
    required String currentVersion,
    http.Client? client,
    Duration timeout = const Duration(seconds: 8),
    bool throwOnError = false,
  }) async {
    final current = parseVersion(currentVersion);
    if (current == null) return null;
    final ownsClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final request = http.Request('GET', Uri.parse(latestReleaseApi));
      request.headers.addAll(const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'RsTerminal',
      });
      final response = await httpClient.send(request).timeout(timeout);
      if (response.statusCode != 200) {
        await response.stream.drain<void>();
        return null;
      }
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(timeout)) {
        if (bytes.length + chunk.length > maxResponseBytes) return null;
        bytes.addAll(chunk);
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) return null;
      if (decoded['draft'] == true || decoded['prerelease'] == true) {
        return null;
      }
      final tag = (decoded['tag_name'] as String? ?? '').trim();
      final latest = parseVersion(tag);
      final url = (decoded['html_url'] as String? ?? '').trim();
      if (latest == null || url.isEmpty || !isTrustedReleaseUrl(url)) {
        return null;
      }
      if (compareVersions(latest, current) <= 0) return null;
      final normalized = tag.replaceFirst(RegExp(r'^[vV]'), '');
      return UpdateInfo(
        version: normalized,
        releaseUrl: url,
        title: (decoded['name'] as String? ?? tag).trim(),
        notes: decoded['body'] as String? ?? '',
      );
    } catch (_) {
      if (throwOnError) rethrow;
      return null;
    } finally {
      if (ownsClient) httpClient.close();
    }
  }
}
