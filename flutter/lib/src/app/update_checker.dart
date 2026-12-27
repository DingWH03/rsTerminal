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

/// Checks the project's latest stable GitHub release.
class UpdateChecker {
  static const String latestReleaseApi =
      'https://api.github.com/repos/DingWH03/rsTerminal/releases/latest';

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
      final response = await httpClient
          .get(
            Uri.parse(latestReleaseApi),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'RsTerminal',
            },
          )
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;
      if (decoded['draft'] == true || decoded['prerelease'] == true) {
        return null;
      }
      final tag = (decoded['tag_name'] as String? ?? '').trim();
      final latest = parseVersion(tag);
      final url = (decoded['html_url'] as String? ?? '').trim();
      if (latest == null || url.isEmpty) return null;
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
