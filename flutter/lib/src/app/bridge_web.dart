import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import '../rust/api/types.dart';
import 'app_log.dart';
import 'bridge_contract.dart';
import 'external_url.dart';
import 'terminal_frame_wire.dart';
import 'web_json_codec.dart';

/// Flutter web bridge: all UI code reuses the desktop widgets and talks to the
/// Linux server through the same JSON RPC contract as the native bridge.
class Bridge extends BridgeContract {
  Bridge([dynamic engine]);

  Bridge.remote(dynamic remote);

  @override
  dynamic get remoteClient => null;
  @override
  bool get isRemote => false;

  @override
  void Function()? onUserInput;

  final String _clientId =
      'web-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(0x7fffffff)}';

  final Map<String, TerminalFrame> _frames = {};
  final Map<String, int> _terminalFilesRevisions = {};
  final Map<String, SessionFilesData> _terminalFilesData = {};
  final Map<String, int> _filesRevisions = {};
  final Map<String, FileManagerFrame> _filesFramesData = {};
  final Map<String, int> _monitorRevisions = {};
  final Map<String, MonitorData> _monitorData = {};

  Uri get _endpoint => Uri.base.resolve('/api/rpc');
  final http.Client _httpClient = http.Client();

  String? _sessionToken;
  final Map<String, Future<void>> _fireQueues = {};

  String? get _token {
    final stored = _sessionToken;
    if (stored != null && stored.isNotEmpty) return stored;
    final value = Uri.base.queryParameters['token'];
    return value == null || value.isEmpty ? null : value;
  }

  /// Exchanges a URL token for an HttpOnly SameSite=Strict cookie and removes
  /// the token from the address bar. Reloads then authenticate with the cookie.
  @override
  Future<void> authenticate() async {
    final token = _token;
    if (token == null) return;
    _sessionToken = token;
    final response = await _httpClient
        .post(
          Uri.base.resolve('/api/login'),
          headers: {
            'Content-Type': 'application/json',
            'X-Rsterm-Token': token,
          },
          body: '{}',
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw StateError(
        'Web authentication failed (HTTP ${response.statusCode})',
      );
    }
    try {
      final uri = Uri.base;
      final params = Map<String, String>.from(uri.queryParameters)
        ..remove('token');
      final clean = uri.replace(
        queryParameters: params.isEmpty ? null : params,
      );
      web.window.history.replaceState(null, '', clean.toString());
    } catch (_) {
      // Address-bar cleanup is best effort; the session cookie is already set.
    }
  }

  Future<dynamic> _rpc(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    final token = _token;
    if (token != null) headers['X-Rsterm-Token'] = token;
    // Do not impose a total timeout on the RPC: slow but progressing remote
    // file saves/reloads can run longer than a fixed client deadline, and an
    // actual connection/server failure still surfaces as an HTTP error.
    final response = await _httpClient.post(
      _endpoint,
      headers: headers,
      body: jsonEncode({'method': method, 'params': params}),
    );
    if (response.statusCode != 200) {
      throw StateError('RPC $method failed: HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map || decoded['ok'] != true) {
      throw StateError(
        '$method: ${decoded is Map ? decoded['error'] : 'RPC failed'}',
      );
    }
    return decoded['result'];
  }

  void _fire(String method, Map<String, dynamic> params) {
    if (method == 'logMessage') {
      unawaited(
        _rpc(method, params).then<void>(
          (_) {},
          onError: (Object error) {
            AppLog.warn(
              'web RPC $method failed: $error',
              target: 'rsterm::web_bridge',
            );
          },
        ),
      );
      return;
    }
    onUserInput?.call();
    final key = params['id'] as String? ?? 'global';
    final previous = _fireQueues[key] ?? Future<void>.value();
    late final Future<void> task;
    task = previous.then((_) async {
      try {
        await _rpc(method, params);
      } catch (error) {
        AppLog.warn(
          'web RPC $method failed: $error',
          target: 'rsterm::web_bridge',
        );
        onTransportError?.call('Web request $method failed: $error');
      }
    });
    _fireQueues[key] = task;
    unawaited(
      task.whenComplete(() {
        if (identical(_fireQueues[key], task)) _fireQueues.remove(key);
      }),
    );
  }

  @override
  Future<BootstrapData> bootstrap() async =>
      decodeBootstrapData(await _rpc('bootstrap'));

  @override
  Future<String?> diagnosticsLogPath() async {
    final raw = await _rpc('diagnosticsLogPath');
    return raw as String?;
  }

  @override
  Future<String?> diagnosticsLogTail({
    int maxLines = 160,
    int maxBytes = 16384,
  }) async {
    final raw = await _rpc('diagnosticsLogTail', {
      'maxLines': maxLines,
      'maxBytes': maxBytes,
    });
    return raw as String?;
  }

  @override
  Future<MemoryDiagnosticsData> memoryDiagnostics() async =>
      decodeMemoryDiagnosticsData(await _rpc('memoryDiagnostics'));

  @override
  Future<OpResult> savePrefs(PrefsData prefs) async => decodeOpResult(
    await _rpc('savePrefs', {'prefs': encodePrefsData(prefs)}),
  );

  @override
  Future<OpResult> saveConnection(ConnectionData data) async => decodeOpResult(
    await _rpc('saveConnection', {'data': encodeConnectionData(data)}),
  );
  @override
  Future<OpResult> importSshConfig() async =>
      decodeOpResult(await _rpc('importSshConfig'));
  @override
  Future<OpResult> openExternalUrl(String url) async {
    final error = validateExternalUrl(url);
    if (error != null) return OpResult(ok: false, message: error);
    // With `noopener` the browser returns null even on success, so do not
    // treat a null handle as a popup-blocked failure.
    web.window.open(
      normalizedExternalUrl(url),
      '_blank',
      'noopener,noreferrer',
    );
    return const OpResult(ok: true);
  }

  @override
  Future<ImportedThemeData> readTerminalTheme(String path) async =>
      decodeImportedThemeData(await _rpc('readTerminalTheme', {'path': path}));
  @override
  Future<OpResult> importTerminalFont(String path) async =>
      decodeOpResult(await _rpc('importTerminalFont', {'path': path}));
  @override
  Future<OpResult> setConnectionPassword(String id, String password) async =>
      decodeOpResult(
        await _rpc('setConnectionPassword', {'id': id, 'password': password}),
      );
  @override
  Future<OpResult> deleteConnection(String id) async =>
      decodeOpResult(await _rpc('deleteConnection', {'id': id}));
  @override
  Future<OpResult> toggleConnectionFavorite(String id) async =>
      decodeOpResult(await _rpc('toggleConnectionFavorite', {'id': id}));
  @override
  Future<OpResult> saveProfile(ProfileData data) async => decodeOpResult(
    await _rpc('saveProfile', {'data': encodeProfileData(data)}),
  );
  @override
  Future<OpResult> deleteProfile(String id) async =>
      decodeOpResult(await _rpc('deleteProfile', {'id': id}));
  @override
  Future<OpResult> setDefaultProfile(String id) async =>
      decodeOpResult(await _rpc('setDefaultProfile', {'id': id}));
  @override
  Future<OpResult> saveUser(UserData data) async =>
      decodeOpResult(await _rpc('saveUser', {'data': encodeUserData(data)}));
  @override
  Future<OpResult> setUserPassword(String id, String password) async =>
      decodeOpResult(
        await _rpc('setUserPassword', {'id': id, 'password': password}),
      );
  @override
  Future<OpResult> deleteUser(String id) async =>
      decodeOpResult(await _rpc('deleteUser', {'id': id}));

  @override
  Future<OpResult> enableDatabaseEncryption(String password) async =>
      decodeOpResult(
        await _rpc('enableDatabaseEncryption', {'password': password}),
      );
  @override
  Future<OpResult> changeDatabasePassword({
    required String currentPassword,
    required String newPassword,
  }) async => decodeOpResult(
    await _rpc('changeDatabasePassword', {
      'currentPassword': currentPassword,
      'newPassword': newPassword,
    }),
  );
  @override
  Future<OpResult> disableDatabaseEncryption(String password) async =>
      decodeOpResult(
        await _rpc('disableDatabaseEncryption', {'password': password}),
      );

  @override
  Future<OpResult> generateSshKey({
    required String name,
    required String algorithm,
    String? passphrase,
    bool savePassphrase = false,
  }) async => decodeOpResult(
    await _rpc('generateSshKey', {
      'name': name,
      'algorithm': algorithm,
      'passphrase': passphrase,
      'savePassphrase': savePassphrase,
    }),
  );

  @override
  Future<OpResult> importSshKey({
    required String name,
    required String path,
    String? passphrase,
    bool savePassphrase = false,
  }) async => decodeOpResult(
    await _rpc('importSshKey', {
      'name': name,
      'path': path,
      'passphrase': passphrase,
      'savePassphrase': savePassphrase,
    }),
  );

  @override
  Future<OpResult> unlockSshKey(
    String id,
    String passphrase, {
    required bool save,
  }) async => decodeOpResult(
    await _rpc('unlockSshKey', {
      'id': id,
      'passphrase': passphrase,
      'save': save,
    }),
  );
  @override
  Future<OpResult> clearSshKeyPassphrase(String id) async =>
      decodeOpResult(await _rpc('clearSshKeyPassphrase', {'id': id}));
  @override
  Future<List<SystemSshKeyData>> listSystemSshKeys() async =>
      ((await _rpc('listSystemSshKeys')) as List? ?? const [])
          .map((e) => decodeSystemSshKeyData(e))
          .toList(growable: false);
  @override
  Future<OpResult> renameSshKey(String id, String name) async =>
      decodeOpResult(await _rpc('renameSshKey', {'id': id, 'name': name}));
  @override
  Future<OpResult> deleteSshKey(String id) async =>
      decodeOpResult(await _rpc('deleteSshKey', {'id': id}));
  @override
  Future<OpResult> exportSshKey({
    required String id,
    required String path,
    bool overwrite = false,
  }) async => decodeOpResult(
    await _rpc('exportSshKey', {
      'id': id,
      'path': path,
      'overwrite': overwrite,
    }),
  );
  @override
  Future<OpResult> exportSshKeyToSystem({
    required String id,
    required String filename,
    bool overwrite = false,
  }) async => decodeOpResult(
    await _rpc('exportSshKeyToSystem', {
      'id': id,
      'filename': filename,
      'overwrite': overwrite,
    }),
  );

  @override
  Future<OpResult> saveCommand(CommandData data) async => decodeOpResult(
    await _rpc('saveCommand', {'data': encodeCommandData(data)}),
  );
  @override
  Future<OpResult> deleteCommand(String id) async =>
      decodeOpResult(await _rpc('deleteCommand', {'id': id}));

  @override
  Future<OpResult> connect(String connectionId) async =>
      decodeOpResult(await _rpc('connect', {'connectionId': connectionId}));
  @override
  Future<OpResult> connectTemporary(ConnectionData data) async =>
      decodeOpResult(
        await _rpc('connectTemporary', {'data': encodeConnectionData(data)}),
      );
  @override
  Future<OpResult> resolveHostKeyPrompt(String id, bool accept) async =>
      decodeOpResult(
        await _rpc('resolveHostKeyPrompt', {'id': id, 'accept': accept}),
      );
  @override
  Future<OpResult> openLocalTerminal({
    String? shell,
    String? workingDir,
  }) async => decodeOpResult(
    await _rpc('openLocalTerminal', {'shell': shell, 'workingDir': workingDir}),
  );
  @override
  Future<List<SessionInfo>> sessions() async =>
      ((await _rpc('sessions')) as List? ?? const [])
          .map((e) => decodeSessionInfo(e))
          .toList(growable: false);
  @override
  Future<void> focusSession(String id) async {
    await _rpc('focusSession', {'id': id});
  }

  @override
  Future<OpResult> reorderSession(String id, int index) async =>
      decodeOpResult(await _rpc('reorderSession', {'id': id, 'index': index}));

  @override
  Future<OpResult> closeSession(String id) async =>
      decodeOpResult(await _rpc('closeSession', {'id': id}));
  @override
  Future<OpResult> duplicateSession(String id) async =>
      decodeOpResult(await _rpc('duplicateSession', {'id': id}));

  @override
  Future<RuntimeDelta> tick({bool editorOnly = false}) async {
    final raw = await _rpc('webPoll', {
      'clientId': _clientId,
      if (editorOnly) 'editorOnly': true,
      // Long poll: the server responds immediately on changes, otherwise holds
      // the request open until data changes or the timeout elapses.
      'waitMs': 25000,
    });
    final map = Map<String, dynamic>.from(raw as Map);
    final delta = decodeRuntimeDelta(map);
    final frames = map['frames'];
    if (frames is Map) {
      for (final entry in frames.entries) {
        _frames[entry.key as String] = decodeWebTerminalFrame(entry.value);
      }
    }
    final terminalFiles = map['terminalFiles'];
    if (terminalFiles is Map) {
      for (final entry in terminalFiles.entries) {
        final value = Map<String, dynamic>.from(entry.value as Map);
        final id = entry.key as String;
        _terminalFilesRevisions[id] = (value['revision'] as num?)?.toInt() ?? 0;
        _terminalFilesData[id] = decodeSessionFilesData(value['data']);
      }
    }
    final filesFrames = map['filesFrames'];
    if (filesFrames is Map) {
      for (final entry in filesFrames.entries) {
        final value = Map<String, dynamic>.from(entry.value as Map);
        final id = entry.key as String;
        _filesRevisions[id] = (value['revision'] as num?)?.toInt() ?? 0;
        _filesFramesData[id] = decodeFileManagerFrame(value['frame']);
      }
    }
    final monitors = map['monitors'];
    if (monitors is Map) {
      for (final entry in monitors.entries) {
        final value = Map<String, dynamic>.from(entry.value as Map);
        final id = entry.key as String;
        _monitorRevisions[id] = (value['revision'] as num?)?.toInt() ?? 0;
        _monitorData[id] = decodeMonitorData(value['data']);
      }
    }
    final activeIds = delta.sessions.map((s) => s.id).toSet();
    if (delta.sessionsChanged) {
      _frames.removeWhere((id, _) => !activeIds.contains(id));
      _terminalFilesRevisions.removeWhere((id, _) => !activeIds.contains(id));
      _terminalFilesData.removeWhere((id, _) => !activeIds.contains(id));
      _filesRevisions.removeWhere((id, _) => !activeIds.contains(id));
      _filesFramesData.removeWhere((id, _) => !activeIds.contains(id));
      _monitorRevisions.removeWhere((id, _) => !activeIds.contains(id));
      _monitorData.removeWhere((id, _) => !activeIds.contains(id));
    }
    return delta;
  }

  @override
  Future<TerminalFrame?> terminalFrameAsync(String id) async => _frames[id];
  @override
  Future<Uint8List?> terminalImageAsync(String id, int imageId) async {
    final uri = Uri.base
        .resolve('/api/terminal-image')
        .replace(queryParameters: {'id': id, 'imageId': '$imageId'});
    final headers = <String, String>{};
    final token = _token;
    if (token != null && token.isNotEmpty) {
      headers['X-Rsterm-Token'] = token;
    }
    try {
      final response = await _httpClient.get(uri, headers: headers);
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        return null;
      }
      return response.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<int> terminalFilesRevision(String id) async =>
      _terminalFilesRevisions[id] ?? 0;

  @override
  void sendBytes(String id, Uint8List bytes) =>
      _fire('sendBytes', {'id': id, 'bytes': bytes.toList(growable: false)});
  @override
  void sendText(String id, String text) =>
      _fire('sendText', {'id': id, 'text': text});
  @override
  Future<void> paste(String id, String text) async =>
      _fire('paste', {'id': id, 'text': text});
  @override
  Future<void> resize(String id, int rows, int cols) async =>
      _fire('resize', {'id': id, 'rows': rows, 'cols': cols});

  @override
  Future<void> setTerminalCellPixels(String id, int width, int height) async =>
      _fire('setTerminalCellPixels', {
        'id': id,
        'width': width,
        'height': height,
      });
  @override
  int scroll(String id, int offset) {
    _fire('scroll', {'id': id, 'offset': offset});
    return offset;
  }

  @override
  Future<void> switchPort(String id, int port) async =>
      _fire('switchPort', {'id': id, 'port': port});

  @override
  Future<String> selectionText(
    String id,
    int startLine,
    int startCol,
    int endLine,
    int endCol, {
    bool rectangular = false,
  }) async {
    final result = await _rpc('selectionText', {
      'id': id,
      'startLine': startLine,
      'startCol': startCol,
      'endLine': endLine,
      'endCol': endCol,
      'rectangular': rectangular,
    });
    return result as String? ?? '';
  }

  @override
  Future<List<TextSearchMatchData>> terminalSearch(
    String id,
    String query,
    bool caseSensitive, {
    bool regex = false,
  }) async =>
      ((await _rpc('terminalSearch', {
            'id': id,
            'query': query,
            'caseSensitive': caseSensitive,
            'regex': regex,
          })) as List?)
          ?.map((e) => decodeTextSearchMatchData(e))
          .toList(growable: false) ??
      const [];

  @override
  void sendMouse(
    String id,
    int button,
    int col,
    int row,
    bool release,
    bool motion,
    int pixelX,
    int pixelY,
  ) => _fire('sendMouse', {
    'id': id,
    'button': button,
    'col': col,
    'row': row,
    'release': release,
    'motion': motion,
    'pixelX': pixelX,
    'pixelY': pixelY,
  });

  @override
  void sendWheel(String id, int delta) =>
      _fire('sendWheel', {'id': id, 'delta': delta});

  @override
  Future<SessionFilesData?> terminalFiles(String id) async =>
      _terminalFilesData[id];
  @override
  Future<OpResult> terminalFilesEnter(String id, String name) async =>
      decodeOpResult(
        await _rpc('terminalFilesEnter', {'id': id, 'name': name}),
      );
  @override
  Future<OpResult> terminalFilesUp(String id) async =>
      decodeOpResult(await _rpc('terminalFilesUp', {'id': id}));
  @override
  Future<OpResult> terminalFilesNavigate(String id, String path) async =>
      decodeOpResult(
        await _rpc('terminalFilesNavigate', {'id': id, 'path': path}),
      );
  @override
  Future<OpResult> terminalFilesRename(
    String id,
    String oldName,
    String newName,
  ) async => decodeOpResult(
    await _rpc('terminalFilesRename', {
      'id': id,
      'oldName': oldName,
      'newName': newName,
    }),
  );
  @override
  Future<OpResult> terminalFilesDelete(String id, List<String> names) async =>
      decodeOpResult(
        await _rpc('terminalFilesDelete', {'id': id, 'names': names}),
      );
  @override
  Future<EntryInfoData?> terminalFilesInfo(String id, String name) async {
    final raw = await _rpc('terminalFilesInfo', {'id': id, 'name': name});
    return raw == null ? null : decodeEntryInfoData(raw);
  }

  @override
  Future<BigInt> terminalFilesDirSize(String id, String name) async =>
      BigInt.parse(
        '${await _rpc('terminalFilesDirSize', {'id': id, 'name': name})}',
      );
  @override
  Future<FileDragData> terminalFilesPrepareDrag(
    String id,
    List<String> names,
  ) async => decodeFileDragData(
    await _rpc('terminalFilesPrepareDrag', {'id': id, 'names': names}),
  );
  @override
  Future<FileDragChunkData> filesDragStreamRead(
    String streamId,
    int maxBytes,
  ) async => decodeFileDragChunkData(
    await _rpc('filesDragStreamRead', {
      'streamId': streamId,
      'maxBytes': maxBytes,
    }),
  );
  @override
  void filesDragStreamClose(String streamId) =>
      _fire('filesDragStreamClose', {'streamId': streamId});
  @override
  Future<OpResult> terminalFilesImportExternal(
    String id,
    String destDir,
    List<String> paths, {
    bool cut = false,
    String conflict = 'rename',
  }) async => decodeOpResult(
    await _rpc('terminalFilesImportExternal', {
      'id': id,
      'destDir': destDir,
      'paths': paths,
      'cut': cut,
      'conflict': conflict,
    }),
  );
  @override
  Future<OpResult> terminalFilesMoveCopy(
    String id,
    List<String> names,
    String destDir, {
    bool cut = false,
    String conflict = 'rename',
  }) async => decodeOpResult(
    await _rpc('terminalFilesMoveCopy', {
      'id': id,
      'names': names,
      'destDir': destDir,
      'cut': cut,
      'conflict': conflict,
    }),
  );
  @override
  Future<OpResult> terminalFilesSetPermissions(
    String id,
    String name,
    int mode,
  ) async => decodeOpResult(
    await _rpc('terminalFilesSetPermissions', {
      'id': id,
      'name': name,
      'mode': mode,
    }),
  );
  @override
  Future<OpResult> terminalFilesSetOwner(
    String id,
    String name,
    String owner,
    String group,
  ) async => decodeOpResult(
    await _rpc('terminalFilesSetOwner', {
      'id': id,
      'name': name,
      'owner': owner,
      'group': group,
    }),
  );

  @override
  Future<OpResult> openFileManager({
    String? connectionId,
    String? initialPath,
  }) async => decodeOpResult(
    await _rpc('openFileManager', {
      'connectionId': connectionId,
      'initialPath': initialPath,
    }),
  );
  @override
  Future<FileManagerFrame?> filesFrame(String id) async => _filesFramesData[id];
  @override
  Future<int> filesRevision(String id) async => _filesRevisions[id] ?? 0;
  @override
  Future<TransferData?> filesTransfer(String id) async {
    final raw = await _rpc('filesTransfer', {'id': id});
    return raw == null ? null : decodeTransferData(raw);
  }
  @override
  Future<OpResult> filesNavigate(String id, String pane, String path) async =>
      decodeOpResult(
        await _rpc('filesNavigate', {'id': id, 'pane': pane, 'path': path}),
      );
  @override
  Future<OpResult> filesRefresh(String id) async =>
      decodeOpResult(await _rpc('filesRefresh', {'id': id}));
  @override
  Future<FileOpenData> terminalFilesOpen(
    String id,
    String name, {
    bool withChooser = false,
  }) async => decodeFileOpenData(
    await _rpc('terminalFilesOpen', {
      'id': id,
      'name': name,
      'withChooser': withChooser,
    }),
  );
  @override
  Future<FileOpenStartData> beginTerminalFileOpen(
    String id,
    String name, {
    String openMode = 'default',
  }) async => decodeFileOpenStartData(
    await _rpc('beginTerminalFileOpen', {
      'id': id,
      'name': name,
      'openMode': openMode,
    }),
  );
  @override
  Future<FileOpenStartData> beginFilesOpen(
    String id,
    String pane,
    String name, {
    String openMode = 'default',
  }) async => decodeFileOpenStartData(
    await _rpc('beginFilesOpen', {
      'id': id,
      'pane': pane,
      'name': name,
      'openMode': openMode,
    }),
  );
  @override
  Future<FileOpenData> takeFileOpenResult(
    String jobId, {
    bool includeContent = true,
  }) async => decodeFileOpenData(
    await _rpc('takeFileOpenResult', {
      'jobId': jobId,
      'includeContent': includeContent,
    }),
  );
  @override
  Future<OpResult> cancelFileOpen(String jobId) async =>
      decodeOpResult(await _rpc('cancelFileOpen', {'jobId': jobId}));
  @override
  Future<EditorSnapshotData> editorSnapshot() async =>
      decodeEditorSnapshotData(await _rpc('editorSnapshot'));
  @override
  Future<OpResult> muteTextEditMonitor(String sessionId, String editId) async =>
      decodeOpResult(
        await _rpc('muteTextEditMonitor', {
          'sessionId': sessionId,
          'editId': editId,
        }),
      );

  @override
  Future<List<String>> filesAutocomplete(
    String id,
    String pane,
    String input,
  ) async =>
      ((await _rpc('filesAutocomplete', {
                'id': id,
                'pane': pane,
                'input': input,
              })) as List? ??
              const [])
          .map((e) => '$e')
          .toList(growable: false);
  @override
  Future<List<FileSearchResultData>> filesSearch(
    String id,
    String pane, {
    required String query,
    required bool regex,
    required bool caseSensitive,
    required bool showHidden,
    bool recursive = true,
  }) async =>
      ((await _rpc('filesSearch', {
                'id': id,
                'pane': pane,
                'query': query,
                'regex': regex,
                'caseSensitive': caseSensitive,
                'showHidden': showHidden,
                'recursive': recursive,
              })) as List? ??
              const [])
          .map((e) => decodeFileSearchResultData(e))
          .toList(growable: false);
  @override
  Future<OpResult> filesSearchCancel(String id) async =>
      decodeOpResult(await _rpc('filesSearchCancel', {'id': id}));
  @override
  Future<List<FileEntryData>> filesListChildren(
    String id,
    String pane,
    String path,
  ) async =>
      ((await _rpc('filesListChildren', {'id': id, 'pane': pane, 'path': path}))
                  as List? ??
              const [])
          .map((e) => decodeFileEntryData(e))
          .toList(growable: false);
  @override
  Future<List<DirectoryPreviewData>> filesPreviewChildren(
    String id,
    String pane,
    List<String> paths, {
    int limit = 4,
  }) async =>
      ((await _rpc('filesPreviewChildren', {
                'id': id,
                'pane': pane,
                'paths': paths,
                'limit': limit,
              })) as List? ??
              const [])
          .map((e) => decodeDirectoryPreviewData(e))
          .toList(growable: false);
  @override
  Future<List<String>> filesCheckConflicts(
    String id,
    String targetPane,
    String destDir,
    List<String> names,
  ) async =>
      ((await _rpc('filesCheckConflicts', {
                'id': id,
                'targetPane': targetPane,
                'destDir': destDir,
                'names': names,
              })) as List? ??
              const [])
          .map((e) => '$e')
          .toList(growable: false);
  @override
  Future<List<String>> filesCheckClipboardConflicts(
    String id,
    String targetPane,
    String destDir,
  ) async =>
      ((await _rpc('filesCheckClipboardConflicts', {
                'id': id,
                'targetPane': targetPane,
                'destDir': destDir,
              })) as List? ??
              const [])
          .map((e) => '$e')
          .toList(growable: false);
  @override
  Future<FileDragData> filesPrepareDrag(
    String id,
    String pane,
    List<String> names,
  ) async => decodeFileDragData(
    await _rpc('filesPrepareDrag', {'id': id, 'pane': pane, 'names': names}),
  );
  @override
  @override
  Future<OpResult> filesImportExternal(
    String id,
    String pane,
    String destDir,
    List<String> paths, {
    bool cut = false,
    String conflict = 'rename',
  }) async => decodeOpResult(
    await _rpc('filesImportExternal', {
      'id': id,
      'pane': pane,
      'destDir': destDir,
      'paths': paths,
      'cut': cut,
      'conflict': conflict,
    }),
  );
  @override
  Future<OpResult> filesSetOptions(
    String id,
    String pane, {
    required String sortKey,
    required bool sortAsc,
    required bool showHidden,
    required String filter,
  }) async => decodeOpResult(
    await _rpc('filesSetOptions', {
      'id': id,
      'pane': pane,
      'sortKey': sortKey,
      'sortAsc': sortAsc,
      'showHidden': showHidden,
      'filter': filter,
    }),
  );
  @override
  Future<OpResult> filesCreateDir(String id, String pane, String name) async =>
      decodeOpResult(
        await _rpc('filesCreateDir', {'id': id, 'pane': pane, 'name': name}),
      );
  @override
  Future<OpResult> filesRename(
    String id,
    String pane,
    String oldName,
    String newName,
  ) async => decodeOpResult(
    await _rpc('filesRename', {
      'id': id,
      'pane': pane,
      'oldName': oldName,
      'newName': newName,
    }),
  );
  @override
  Future<OpResult> filesDelete(
    String id,
    String pane,
    List<String> names,
  ) async => decodeOpResult(
    await _rpc('filesDelete', {'id': id, 'pane': pane, 'names': names}),
  );
  @override
  Future<OpResult> filesSetClipboard(
    String id,
    String pane,
    List<String> names,
    bool cut,
  ) async => decodeOpResult(
    await _rpc('filesSetClipboard', {
      'id': id,
      'pane': pane,
      'names': names,
      'cut': cut,
    }),
  );
  @override
  Future<OpResult> filesPaste(
    String id,
    String pane, {
    String conflict = 'rename',
  }) async => decodeOpResult(
    await _rpc('filesPaste', {'id': id, 'pane': pane, 'conflict': conflict}),
  );
  @override
  Future<OpResult> filesPasteInto(
    String id,
    String sourcePane,
    List<String> names,
    String targetPane,
    String destDir,
    bool cut, {
    String conflict = 'rename',
  }) async => decodeOpResult(
    await _rpc('filesPasteInto', {
      'id': id,
      'sourcePane': sourcePane,
      'names': names,
      'targetPane': targetPane,
      'destDir': destDir,
      'cut': cut,
      'conflict': conflict,
    }),
  );
  @override
  Future<EntryInfoData?> filesInfo(String id, String pane, String name) async {
    final raw = await _rpc('filesInfo', {'id': id, 'pane': pane, 'name': name});
    return raw == null ? null : decodeEntryInfoData(raw);
  }

  @override
  Future<BigInt> filesDirSize(String id, String pane, String name) async =>
      BigInt.parse(
        '${await _rpc('filesDirSize', {'id': id, 'pane': pane, 'name': name})}',
      );
  @override
  Future<OpResult> filesSetPermissions(
    String id,
    String pane,
    String name,
    int mode,
  ) async => decodeOpResult(
    await _rpc('filesSetPermissions', {
      'id': id,
      'pane': pane,
      'name': name,
      'mode': mode,
    }),
  );
  @override
  Future<OpResult> filesSetOwner(
    String id,
    String pane,
    String name,
    String owner,
    String group,
  ) async => decodeOpResult(
    await _rpc('filesSetOwner', {
      'id': id,
      'pane': pane,
      'name': name,
      'owner': owner,
      'group': group,
    }),
  );
  @override
  Future<FileOpenData> filesOpen(
    String id,
    String pane,
    String name, {
    bool withChooser = false,
  }) async => decodeFileOpenData(
    await _rpc('filesOpen', {
      'id': id,
      'pane': pane,
      'name': name,
      'withChooser': withChooser,
    }),
  );
  @override
  Future<FileSaveResultData> filesSaveText(
    String id,
    String pane,
    String name, {
    required String content,
    required BigInt expectedSize,
    required String expectedModified,
    bool force = false,
  }) async => decodeFileSaveResultData(
    await _rpc('filesSaveText', {
      'id': id,
      'pane': pane,
      'name': name,
      'content': content,
      'expectedSize': expectedSize.toString(),
      'expectedModified': expectedModified,
      'force': force,
    }),
  );
  @override
  Future<List<ExternalOpenData>> filesPollExternal(String id) async =>
      ((await _rpc('filesPollExternal', {'id': id})) as List? ?? const [])
          .map((e) => decodeExternalOpenData(e))
          .toList(growable: false);
  @override
  Future<TextPageData> filesTextPage(
    String id,
    String editId,
    int pageIndex,
  ) async => decodeTextPageData(
    await _rpc('filesTextPage', {
      'id': id,
      'editId': editId,
      'pageIndex': pageIndex,
    }),
  );
  @override
  Future<TextEditApplyResultData> filesTextApplyEdit(
    String id,
    String editId,
    int pageIndex,
    int start,
    int end,
    String replacement, {
    BigInt? expectedRevision,
  }) async {
    final expected = requireExpectedRevision(expectedRevision);
    return decodeTextEditApplyResultData(
      await _rpc('filesTextApplyEdit', {
        'id': id,
        'editId': editId,
        'pageIndex': pageIndex,
        'start': start,
        'end': end,
        'replacement': replacement,
        'expectedRevision': expected.toString(),
      }),
    );
  }

  @override
  Future<TextEditApplyResultData> filesTextApplyEdits(
    String id,
    String editId,
    int pageIndex,
    List<TextEditOperationData> edits, {
    BigInt? expectedRevision,
  }) async {
    final expected = requireExpectedRevision(expectedRevision);
    return decodeTextEditApplyResultData(
      await _rpc('filesTextApplyEdits', {
        'id': id,
        'editId': editId,
        'pageIndex': pageIndex,
        'edits': [for (final edit in edits) encodeTextEditOperationData(edit)],
        'expectedRevision': expected.toString(),
      }),
    );
  }

  @override
  Future<List<TextHighlightSpanData>> filesTextSearchHighlights(
    String id,
    String editId,
    int pageIndex,
    String query, {
    required bool caseSensitive,
    required bool wholeWord,
    required bool useRegex,
    required int rangeStart,
    required int rangeEnd,
    int limit = 4000,
  }) async =>
      ((await _rpc('filesTextSearchHighlights', {
                'id': id,
                'editId': editId,
                'pageIndex': pageIndex,
                'query': query,
                'caseSensitive': caseSensitive,
                'wholeWord': wholeWord,
                'useRegex': useRegex,
                'rangeStart': rangeStart,
                'rangeEnd': rangeEnd,
                'limit': limit,
              })) as List? ??
              const [])
          .map((e) => decodeTextHighlightSpanData(e))
          .toList(growable: false);
  @override
  Future<FileOpenData> filesTextReload(String id, String editId) async =>
      decodeFileOpenData(
        await _rpc('filesTextReload', {'id': id, 'editId': editId}),
      );
  @override
  Future<FileSaveResultData> filesTextSave(
    String id,
    String editId, {
    required BigInt expectedSize,
    required String expectedModified,
    bool force = false,
  }) async => decodeFileSaveResultData(
    await _rpc('filesTextSave', {
      'id': id,
      'editId': editId,
      'expectedSize': expectedSize.toString(),
      'expectedModified': expectedModified,
      'force': force,
    }),
  );
  @override
  Future<TextSearchResultData> filesTextSearch(
    String id,
    String editId, {
    required String query,
    required bool caseSensitive,
    bool wholeWord = false,
    bool useRegex = false,
    required bool allPages,
    required int pageIndex,
    int offset = 0,
    int limit = 100,
  }) async => decodeTextSearchResultData(
    await _rpc('filesTextSearch', {
      'id': id,
      'editId': editId,
      'query': query,
      'caseSensitive': caseSensitive,
      'wholeWord': wholeWord,
      'useRegex': useRegex,
      'allPages': allPages,
      'pageIndex': pageIndex,
      'offset': offset,
      'limit': limit,
    }),
  );
  @override
  Future<TextHighlightData> filesTextHighlight(
    String id,
    String editId,
    int pageIndex,
    int rangeStart,
    int rangeEnd,
  ) async => decodeTextHighlightData(
    await _rpc('filesTextHighlight', {
      'id': id,
      'editId': editId,
      'pageIndex': pageIndex,
      'rangeStart': rangeStart,
      'rangeEnd': rangeEnd,
    }),
  );
  @override
  Future<List<int>> filesTextLayout(String id, String editId) async {
    final raw = await _rpc('filesTextLayout', {'id': id, 'editId': editId});
    return ((raw as List?) ?? const [])
        .map((e) => (e as num).toInt())
        .toList(growable: false);
  }

  @override
  Future<OpResult> filesTextClose(String id, String editId) async =>
      decodeOpResult(
        await _rpc('filesTextClose', {'id': id, 'editId': editId}),
      );
  @override
  Future<FileSaveResultData> filesCommitExternal(
    String id,
    String openId, {
    bool force = false,
  }) async => decodeFileSaveResultData(
    await _rpc('filesCommitExternal', {
      'id': id,
      'openId': openId,
      'force': force,
    }),
  );
  @override
  Future<OpResult> filesTransferCancel(String id) async =>
      decodeOpResult(await _rpc('filesTransferCancel', {'id': id}));
  @override
  Future<OpResult> filesTransferClear(String id) async =>
      decodeOpResult(await _rpc('filesTransferClear', {'id': id}));
  @override
  Future<OpResult> filesTransferRetry(String id) async =>
      decodeOpResult(await _rpc('filesTransferRetry', {'id': id}));

  @override
  Future<MonitorData> monitor(String id) async =>
      _monitorData[id] ?? const MonitorData(available: false, history: []);
  @override
  Future<int> monitorRevision(String id) async => _monitorRevisions[id] ?? 0;
  @override
  Future<List<SerialPortData>> serialPorts() async =>
      ((await _rpc('serialPorts')) as List? ?? const [])
          .map((e) => decodeSerialPortData(e))
          .toList(growable: false);
  @override
  Future<List<String>> scanBle() async =>
      ((await _rpc('scanBle')) as List? ?? const [])
          .map((e) => '$e')
          .toList(growable: false);

  @override
  Future<void> logMessage({
    required String level,
    required String target,
    required String message,
  }) async {
    _fire('logMessage', {'level': level, 'target': target, 'message': message});
  }
}
