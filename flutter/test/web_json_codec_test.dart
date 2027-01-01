import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/web_json_codec.dart';
import 'package:rsterm/src/rust/api/types.dart';

void main() {
  test('prefs DTO round-trips through camelCase JSON', () {
    final prefs = PrefsData(
      language: 'zh_cn',
      uiTheme: 'dark',
      inputMode: 'pointer',
      monitorRemoteFiles: true,
      checkUpdates: true,
      updateCheckPrompted: true,
      textOpenMode: 'internal',
      editorFontSize: 13.5,
      editorShowSearch: true,
      editorWordWrap: true,
      editorSearchWidth: 280,
      fileViewMode: 'details',
      filePaneLayout: 'dual',
      fileShowHidden: true,
      terminalStatusBar: false,
      terminalAutoHighlight: true,
      terminalConfirmCopy: false,
      terminalConfirmPaste: true,
      fileDragMode: 'move',
      paneAccentColors: Uint32List.fromList([0xff112233, 0xff445566]),
      functionPaneWidth: 320,
      configDir: '/home/user/.config/rsterm',
      shortcuts: const [ShortcutData(action: 'copy', chord: 'Ctrl+C')],
    );
    final json = encodePrefsData(prefs);
    expect(json['editorWordWrap'], isTrue);
    expect(json['checkUpdates'], isTrue);
    expect(json['updateCheckPrompted'], isTrue);
    expect(json['paneAccentColors'], [0xff112233, 0xff445566]);
    expect(json.containsKey('editor_word_wrap'), isFalse);
    final decoded = decodePrefsData(json);
    expect(decoded.language, prefs.language);
    expect(decoded.uiTheme, prefs.uiTheme);
    expect(decoded.editorFontSize, 13.5);
    expect(decoded.editorShowSearch, isTrue);
    expect(decoded.editorWordWrap, isTrue);
    expect(decoded.checkUpdates, isTrue);
    expect(decoded.updateCheckPrompted, isTrue);
    expect(decoded.editorSearchWidth, 280);
    expect(decoded.terminalStatusBar, isFalse);
    expect(decoded.terminalAutoHighlight, isTrue);
    expect(decoded.terminalConfirmCopy, isFalse);
    expect(decoded.terminalConfirmPaste, isTrue);
    expect(decoded.fileDragMode, 'move');
    expect(decoded.paneAccentColors.toList(), [0xff112233, 0xff445566]);
    expect(decoded.functionPaneWidth, 320);
    expect(decoded.shortcuts.single.action, 'copy');
    expect(decoded.shortcuts.single.chord, 'Ctrl+C');
  });

  test('runtime delta decodes server extra maps and typed fields', () {
    final json = <String, dynamic>{
      'sessionsChanged': true,
      'sessions': [
        {
          'id': 's1',
          'kind': 'terminal',
          'title': 'Local',
          'label': 'bash',
          'state': 'running',
          'connType': 'local',
          'focused': true,
        },
      ],
      'closedIds': ['old'],
      'changedIds': ['s1'],
      'hasTransfers': false,
      'commandCompletions': [],
      'fileOpenJobs': [],
      'textEditEvents': [],
      'hostKeyPrompts': [
        {
          'id': 'p1',
          'host': 'example.com',
          'port': 2222,
          'keyType': 'ssh-ed25519',
          'fingerprint': 'SHA256:abc',
        },
      ],
    };
    final delta = decodeRuntimeDelta(json);
    expect(delta.sessionsChanged, isTrue);
    expect(delta.sessions.single.id, 's1');
    expect(delta.closedIds, ['old']);
    expect(delta.changedIds, ['s1']);
    expect(delta.hostKeyPrompts.single.host, 'example.com');
    expect(encodeRuntimeDelta(delta)['hostKeyPrompts'], hasLength(1));
  });

  test('text highlight DTOs round-trip offsets, kind and revision', () {
    final highlight = TextHighlightData(
      pageIndex: 2,
      revision: BigInt.from(7),
      spans: const [TextHighlightSpanData(start: 1, end: 4, kind: 'keyword')],
      complete: false,
      truncated: true,
      error: null,
    );
    final decoded = decodeTextHighlightData(encodeTextHighlightData(highlight));
    expect(decoded.pageIndex, 2);
    expect(decoded.revision, BigInt.from(7));
    expect(decoded.complete, isFalse);
    expect(decoded.truncated, isTrue);
    expect(decoded.spans.single.start, 1);
    expect(decoded.spans.single.end, 4);
    expect(decoded.spans.single.kind, 'keyword');
  });

  test('file open and text page DTOs preserve 64-bit sizes', () {
    final open = FileOpenData(
      kind: 'text',
      sessionId: 's1',
      pane: 'left',
      name: 'a.log',
      localPath: '/tmp/a.log',
      content: 'hello',
      size: BigInt.parse('1234567890123'),
      modified: '1700000000',
      remote: true,
      openId: 'o1',
      editId: 'e1',
      pageCount: 4,
      pageSize: 131072,
      pageRevision: BigInt.from(5),
      message: null,
    );
    expect(decodeFileOpenData(encodeFileOpenData(open)), open);
    final page = TextPageData(
      index: 2,
      pageCount: 4,
      content: 'line 1\nline 2\n',
      revision: BigInt.from(5),
      size: BigInt.parse('1234567890123'),
      modified: '1700000000',
      error: null,
    );
    final pageJson = encodeTextPageData(page);
    expect(pageJson['size'], '1234567890123');
    expect(decodeTextPageData(pageJson), page);
  });

  test(
    'credential DTOs expose only has-password flags and stay legacy-compatible',
    () {
      final connection = ConnectionData(
        id: 'c1',
        name: 'ssh',
        connType: 'ssh',
        favorite: false,
        sshHost: 'example.com',
        sshPort: 22,
        sshUser: 'alice',
        proxyJump: 'bastion',
        portForwards: const [
          PortForwardData(
            kind: 'local',
            bindHost: '127.0.0.1',
            bindPort: 8080,
            targetHost: 'localhost',
            targetPort: 80,
          ),
        ],
        sshPassword: null,
        hasSshPassword: true,
        envVars: const [],
      );
      final connectionJson = encodeConnectionData(connection);
      expect(connectionJson['sshPassword'], isNull);
      expect(connectionJson['hasSshPassword'], isTrue);
      expect(connectionJson['proxyJump'], 'bastion');
      expect(connectionJson['portForwards'], hasLength(1));
      expect(decodeConnectionData(connectionJson).hasSshPassword, isTrue);

      final legacyConnection = decodeConnectionData(
        {...connectionJson, 'sshPassword': 'legacy-secret'}
          ..remove('hasSshPassword'),
      );
      expect(legacyConnection.hasSshPassword, isTrue);

      final user = const UserData(
        id: 'u1',
        name: 'Alice',
        username: 'alice',
        password: null,
        hasPassword: true,
        sshKeyId: null,
      );
      final userJson = encodeUserData(user);
      expect(userJson['password'], isNull);
      expect(userJson['hasPassword'], isTrue);
      expect(decodeUserData(userJson).hasPassword, isTrue);
    },
  );

  test('every generated DTO has a complete camelCase codec', () {
    final types = File('lib/src/rust/api/types.dart').readAsStringSync();
    final codec = File('lib/src/app/web_json_codec.dart').readAsStringSync();
    final classPattern = RegExp(
      r'^class (\w+) \{([\s\S]*?)^\}',
      multiLine: true,
    );
    var checked = 0;
    for (final match in classPattern.allMatches(types)) {
      final name = match.group(1)!;
      final body = match.group(2)!;
      expect(
        codec.contains('decode$name(Object? raw)'),
        isTrue,
        reason: '$name is missing decode$name',
      );
      final encodeMatch = RegExp(
        'Map<String, dynamic> encode$name\\(\\s*$name value,?\\s*\\) =>\\s*\\{([\\s\\S]*?)\\};',
      ).firstMatch(codec);
      expect(encodeMatch, isNotNull, reason: '$name is missing encode$name');
      final fields = RegExp(
        r'^  final [^;]+? (\w+);',
        multiLine: true,
      ).allMatches(body).map((m) => m.group(1)!).toSet();
      final keys = RegExp(r"'(\w+)':")
          .allMatches(encodeMatch!.group(1)!)
          .map((m) => m.group(1)!)
          .toSet();
      expect(keys, fields, reason: '$name codec keys drifted from DTO fields');
      checked++;
    }
    expect(checked, 63);
  });
  test('file drag DTO round-trips Windows shell id list bytes', () {
    final drag = FileDragData(
      paths: const [r'C:\Users\demo\file.txt'],
      tempDir: null,
      shellIdList: Uint8List.fromList([1, 2, 3, 4]),
      virtualFiles: [
        FileDragStreamData(
          streamId: 'stream-1',
          name: 'remote.bin',
          size: BigInt.from(12),
        ),
      ],
      error: null,
    );
    final decoded = decodeFileDragData(encodeFileDragData(drag));
    expect(decoded.paths, drag.paths);
    expect(decoded.shellIdList, [1, 2, 3, 4]);
    expect(decoded.virtualFiles.single.streamId, 'stream-1');
    expect(decoded.virtualFiles.single.name, 'remote.bin');
    expect(decoded.virtualFiles.single.size, BigInt.from(12));
  });
  test('memory diagnostics DTO preserves 64-bit counters and session rows', () {
    final decoded = decodeMemoryDiagnosticsData({
      'capturedAtMs': 1700000000000,
      'processRssBytes': 123456789012,
      'rssAvailable': true,
      'accountedBytes': 42000000000,
      'engineAccountedBytes': 30000000000,
      'sessions': 1,
      'terminalSessions': 1,
      'scrollbackBytes': 17000000000,
      'webCacheAvailable': true,
      'webFrameCacheBytes': 4096,
      'webFrameCacheLimit': 33554432,
      'sessionDetails': [
        {
          'id': 's1',
          'name': 'Local',
          'kind': 'terminal',
          'estimatedBytes': 24000000000,
          'scrollbackLines': 5000,
          'publishedFrame': true,
        },
      ],
    });
    expect(decoded.processRssBytes, BigInt.from(123456789012));
    expect(decoded.scrollbackBytes, BigInt.from(17000000000));
    expect(decoded.webCacheAvailable, isTrue);
    expect(
      decoded.sessionDetails.single.estimatedBytes,
      BigInt.from(24000000000),
    );
    final roundTrip = decodeMemoryDiagnosticsData(
      encodeMemoryDiagnosticsData(decoded),
    );
    expect(roundTrip.webFrameCacheLimit, BigInt.from(33554432));
    expect(roundTrip.sessionDetails.single.scrollbackLines, BigInt.from(5000));
  });
}
