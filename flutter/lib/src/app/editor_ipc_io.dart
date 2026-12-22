import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../rust/api/types.dart';
import 'app_controller.dart';

const String _ipcFile = 'editor-ipc.json';

String editorEndpointPath(String configDir) {
  if (configDir.isEmpty) return _ipcFile;
  final sep = Platform.pathSeparator;
  return configDir.endsWith(sep)
      ? '$configDir$_ipcFile'
      : '$configDir$sep$_ipcFile';
}

Map<String, dynamic> prefsToJson(PrefsData p) => {
  'language': p.language,
  'uiTheme': p.uiTheme,
  'inputMode': p.inputMode,
  'monitorRemoteFiles': p.monitorRemoteFiles,
  'textOpenMode': p.textOpenMode,
  'editorFontSize': p.editorFontSize,
  'editorShowSearch': p.editorShowSearch,
  'editorWordWrap': p.editorWordWrap,
  'editorSearchWidth': p.editorSearchWidth,
  'fileViewMode': p.fileViewMode,
  'filePaneLayout': p.filePaneLayout,
  'fileShowHidden': p.fileShowHidden,
  'terminalStatusBar': p.terminalStatusBar,
  'fileDragMode': p.fileDragMode,
  'paneAccentColors': p.paneAccentColors.toList(growable: false),
  'functionPaneWidth': p.functionPaneWidth,
  'configDir': p.configDir,
  'shortcuts': [
    for (final s in p.shortcuts) {'action': s.action, 'chord': s.chord},
  ],
};

PrefsData prefsFromJson(Map<dynamic, dynamic> m) {
  final colors = (m['paneAccentColors'] as List? ?? const [])
      .map((e) => (e as num).toInt())
      .toList(growable: false);
  return PrefsData(
    language: m['language'] as String? ?? 'system',
    uiTheme: m['uiTheme'] as String? ?? 'system',
    inputMode: m['inputMode'] as String? ?? 'pointer',
    monitorRemoteFiles: m['monitorRemoteFiles'] as bool? ?? true,
    textOpenMode: m['textOpenMode'] as String? ?? 'internal',
    editorFontSize: (m['editorFontSize'] as num?)?.toDouble() ?? 12.0,
    editorShowSearch: m['editorShowSearch'] as bool? ?? false,
    editorWordWrap: m['editorWordWrap'] as bool? ?? false,
    editorSearchWidth: (m['editorSearchWidth'] as num?)?.toDouble() ?? 246.0,
    fileViewMode: m['fileViewMode'] as String? ?? 'list',
    filePaneLayout: m['filePaneLayout'] as String? ?? 'dual',
    fileShowHidden: m['fileShowHidden'] as bool? ?? false,
    terminalStatusBar: m['terminalStatusBar'] as bool? ?? true,
    fileDragMode: m['fileDragMode'] as String? ?? 'copy',
    paneAccentColors: Uint32List.fromList(colors),
    functionPaneWidth: (m['functionPaneWidth'] as num?)?.toDouble(),
    configDir: m['configDir'] as String? ?? '',
    shortcuts: [
      for (final raw in (m['shortcuts'] as List? ?? const []))
        ShortcutData(
          action: (raw as Map)['action'] as String? ?? '',
          chord: raw['chord'] as String? ?? '',
        ),
    ],
  );
}

Map<String, dynamic> fileOpenToJson(FileOpenData d) => {
  'kind': d.kind,
  'sessionId': d.sessionId,
  'pane': d.pane,
  'name': d.name,
  'localPath': d.localPath,
  'content': d.content,
  'size': d.size.toString(),
  'modified': d.modified,
  'remote': d.remote,
  'openId': d.openId,
  'editId': d.editId,
  'pageCount': d.pageCount,
  'pageSize': d.pageSize,
  'message': d.message,
};

FileOpenData fileOpenFromJson(Map<dynamic, dynamic> m) => FileOpenData(
  kind: m['kind'] as String? ?? '',
  sessionId: m['sessionId'] as String? ?? '',
  pane: m['pane'] as String? ?? '',
  name: m['name'] as String? ?? '',
  localPath: m['localPath'] as String? ?? '',
  content: m['content'] as String? ?? '',
  size: BigInt.parse(m['size'] as String? ?? '0'),
  modified: m['modified'] as String? ?? '',
  remote: m['remote'] as bool? ?? false,
  openId: m['openId'] as String? ?? '',
  editId: m['editId'] as String? ?? '',
  pageCount: (m['pageCount'] as num?)?.toInt() ?? 0,
  pageSize: (m['pageSize'] as num?)?.toInt() ?? 0,
  message: m['message'] as String?,
);

Map<String, dynamic> opResultToJson(OpResult r) => {
  'ok': r.ok,
  'message': r.message,
  'id': r.id,
};

OpResult opResultFromJson(Map<dynamic, dynamic> m) => OpResult(
  ok: m['ok'] as bool? ?? false,
  message: m['message'] as String?,
  id: m['id'] as String?,
);

Map<String, dynamic> textPageToJson(TextPageData p) => {
  'index': p.index,
  'pageCount': p.pageCount,
  'content': p.content,
  'size': p.size.toString(),
  'modified': p.modified,
  'error': p.error,
};

TextPageData textPageFromJson(Map<dynamic, dynamic> m) => TextPageData(
  index: (m['index'] as num?)?.toInt() ?? 0,
  pageCount: (m['pageCount'] as num?)?.toInt() ?? 0,
  content: m['content'] as String? ?? '',
  size: BigInt.parse(m['size'] as String? ?? '0'),
  modified: m['modified'] as String? ?? '',
  error: m['error'] as String?,
);

Map<String, dynamic> saveResultToJson(FileSaveResultData r) => {
  'ok': r.ok,
  'conflict': r.conflict,
  'message': r.message,
  'size': r.size.toString(),
  'modified': r.modified,
};

FileSaveResultData saveResultFromJson(Map<dynamic, dynamic> m) =>
    FileSaveResultData(
      ok: m['ok'] as bool? ?? false,
      conflict: m['conflict'] as bool? ?? false,
      message: m['message'] as String?,
      size: BigInt.parse(m['size'] as String? ?? '0'),
      modified: m['modified'] as String? ?? '',
    );

Map<String, dynamic> searchResultToJson(TextSearchResultData r) => {
  'matches': [
    for (final m in r.matches)
      {
        'pageIndex': m.pageIndex,
        'offset': m.offset,
        'length': m.length,
        'preview': m.preview,
      },
  ],
  'total': r.total,
  'offset': r.offset,
  'limit': r.limit,
  'truncated': r.truncated,
  'error': r.error,
};

TextSearchResultData searchResultFromJson(Map<dynamic, dynamic> m) =>
    TextSearchResultData(
      matches: [
        for (final raw in (m['matches'] as List? ?? const []))
          TextSearchMatchData(
            pageIndex: ((raw as Map)['pageIndex'] as num?)?.toInt() ?? 0,
            offset: (raw['offset'] as num?)?.toInt() ?? 0,
            length: (raw['length'] as num?)?.toInt() ?? 0,
            preview: raw['preview'] as String? ?? '',
          ),
      ],
      total: (m['total'] as num?)?.toInt() ?? 0,
      offset: (m['offset'] as num?)?.toInt() ?? 0,
      limit: (m['limit'] as num?)?.toInt() ?? 100,
      truncated: m['truncated'] as bool? ?? false,
      error: m['error'] as String?,
    );

Map<String, dynamic> textEditEventToMap(TextEditEventData event) => {
  'sessionId': event.sessionId,
  'editId': event.editId,
  'name': event.name,
  'kind': event.kind,
  'message': event.message,
};

TextEditEventData? textEditEventFromMap(Object? raw) {
  if (raw is! Map) return null;
  final sessionId = raw['sessionId'];
  final editId = raw['editId'];
  final name = raw['name'];
  final kind = raw['kind'];
  if (sessionId is! String ||
      editId is! String ||
      name is! String ||
      kind is! String) {
    return null;
  }
  final message = raw['message'];
  return TextEditEventData(
    sessionId: sessionId,
    editId: editId,
    name: name,
    kind: kind,
    message: message is String ? message : null,
  );
}

/// Client used by the standalone editor process to talk to the main app.
class RemoteEditorClient {
  RemoteEditorClient(this.endpointPath)
    : _stdioInput = null,
      _stdioOutput = null,
      _stdioToken = null;

  RemoteEditorClient.stdio({
    required Stream<List<int>> input,
    required IOSink output,
    required String token,
  }) : endpointPath = '',
       _stdioInput = input,
       _stdioOutput = output,
       _stdioToken = token;

  final String endpointPath;
  final Stream<List<int>>? _stdioInput;
  final IOSink? _stdioOutput;
  final String? _stdioToken;
  StreamSubscription<String>? _stdioSubscription;
  Socket? _socket;
  int _nextId = 0;
  final Map<int, Completer<dynamic>> _pending = {};
  bool _connected = false;
  PrefsData? _prefs;
  String? _pendingFocusId;

  void Function()? onDocumentsChanged;
  void Function(String? editId)? onFocusRequested;
  void Function(TextEditEventData event)? onTextEditEvent;
  void Function(PrefsData prefs)? onPrefsChanged;
  void Function()? onDisconnected;
  void Function()? _onShowSettings;
  bool _pendingShowSettings = false;

  void Function()? get onShowSettings => _onShowSettings;
  set onShowSettings(void Function()? callback) {
    _onShowSettings = callback;
    if (callback != null && _pendingShowSettings) {
      _pendingShowSettings = false;
      callback();
    }
  }

  bool get connected => _connected;
  PrefsData? get initialPrefs => _prefs;

  String? takePendingFocus() {
    final id = _pendingFocusId;
    _pendingFocusId = null;
    return id;
  }

  Future<PrefsData> connect() async {
    if (_connected) return _prefs!;
    String token;
    if (_stdioInput != null) {
      _stdioSubscription = _stdioInput
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            _onLine,
            onDone: _handleDisconnect,
            onError: (_) => _handleDisconnect(),
            cancelOnError: true,
          );
      token = _stdioToken ?? '';
    } else {
      final raw = jsonDecode(await File(endpointPath).readAsString());
      if (raw is! Map) throw StateError('Invalid editor endpoint');
      final port = (raw['port'] as num).toInt();
      token = raw['token'] as String? ?? '';
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(seconds: 2),
      );
      _socket = socket;
      socket.setOption(SocketOption.tcpNoDelay, true);
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            _onLine,
            onDone: _handleDisconnect,
            onError: (_) => _handleDisconnect(),
            cancelOnError: true,
          );
    }
    final result = await _request('hello', {'token': token});
    _prefs = prefsFromJson(Map<dynamic, dynamic>.from(result as Map));
    _connected = true;
    return _prefs!;
  }

  void _handleDisconnect() {
    final wasConnected = _connected;
    _connected = false;
    _socket = null;
    _stdioSubscription?.cancel();
    _stdioSubscription = null;
    for (final pending in _pending.values) {
      if (!pending.isCompleted) {
        pending.completeError(StateError('Editor connection closed'));
      }
    }
    _pending.clear();
    if (wasConnected) onDisconnected?.call();
  }

  void dispose() {
    _connected = false;
    _stdioSubscription?.cancel();
    _stdioSubscription = null;
    _socket?.destroy();
    _socket = null;
  }

  void _send(Map<String, dynamic> message) {
    final stdio = _stdioOutput;
    if (stdio != null) {
      stdio.writeln(jsonEncode(message));
      return;
    }
    final socket = _socket;
    if (socket == null) throw StateError('Editor IPC disconnected');
    socket.writeln(jsonEncode(message));
  }

  void _onLine(String line) {
    if (line.isEmpty) return;
    dynamic decoded;
    try {
      decoded = jsonDecode(line);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final id = decoded['id'];
    if (id is num) {
      final pending = _pending.remove(id.toInt());
      if (pending == null || pending.isCompleted) return;
      if (decoded['ok'] == true) {
        pending.complete(decoded['result']);
      } else {
        pending.completeError(
          StateError(decoded['error'] as String? ?? 'IPC error'),
        );
      }
      return;
    }
    final event = decoded['event'];
    final params = decoded['params'];
    if (event is! String) return;
    final map = params is Map
        ? Map<dynamic, dynamic>.from(params)
        : <dynamic, dynamic>{};
    switch (event) {
      case 'documents_changed':
        onDocumentsChanged?.call();
      case 'focus':
        final editId = map['editId'] as String?;
        if (onFocusRequested != null) {
          onFocusRequested!(editId);
        } else {
          _pendingFocusId = editId;
        }
      case 'text_edit_event':
        final parsed = textEditEventFromMap(map);
        if (parsed != null) onTextEditEvent?.call(parsed);
      case 'prefs':
        try {
          final parsed = prefsFromJson(map);
          _prefs = parsed;
          onPrefsChanged?.call(parsed);
        } catch (_) {}
      case 'show_settings':
        final callback = _onShowSettings;
        if (callback != null) {
          callback();
        } else {
          _pendingShowSettings = true;
        }
      case 'main_closed':
        _handleDisconnect();
    }
  }

  /// Forward an editor-process log line to the main process logger.
  void logMessage({
    required String level,
    required String target,
    required String message,
  }) {
    try {
      _send({
        'method': 'log_message',
        'params': {'level': level, 'target': target, 'message': message},
      });
    } catch (_) {
      // Logging must never disrupt the editor IPC session.
    }
  }

  Future<dynamic> _request(
    String method, [
    Map<String, dynamic>? params,
  ]) async {
    if (_socket == null && _stdioOutput == null) {
      throw StateError('Editor IPC disconnected');
    }
    final id = ++_nextId;
    final completer = Completer<dynamic>();
    _pending[id] = completer;
    _send({'id': id, 'method': method, 'params': params ?? const {}});
    return completer.future.timeout(
      const Duration(seconds: 120),
      onTimeout: () {
        _pending.remove(id);
        throw TimeoutException('Editor IPC request timed out: $method');
      },
    );
  }

  Future<EditorSnapshotData> snapshot() async {
    final result = await _request('snapshot');
    final map = Map<dynamic, dynamic>.from(result as Map);
    final docs = [
      for (final raw in (map['documents'] as List? ?? const []))
        fileOpenFromJson(Map<dynamic, dynamic>.from(raw as Map)),
    ];
    return EditorSnapshotData(documents: docs, jobs: const []);
  }

  Future<TextPageData> page(String id, String editId, int pageIndex) async {
    final result = await _request('text_page', {
      'id': id,
      'editId': editId,
      'pageIndex': pageIndex,
    });
    return textPageFromJson(Map<dynamic, dynamic>.from(result as Map));
  }

  Future<OpResult> updatePage(
    String id,
    String editId,
    int pageIndex,
    String content,
  ) async {
    final result = await _request('update_page', {
      'id': id,
      'editId': editId,
      'pageIndex': pageIndex,
      'content': content,
    });
    final map = Map<dynamic, dynamic>.from(result as Map);
    return OpResult(
      ok: map['ok'] as bool? ?? false,
      message: map['message'] as String?,
      id: map['id'] as String?,
    );
  }

  Future<FileSaveResultData> save(
    String id,
    String editId, {
    required BigInt expectedSize,
    required String expectedModified,
    required bool force,
  }) async {
    final result = await _request('save', {
      'id': id,
      'editId': editId,
      'expectedSize': expectedSize.toString(),
      'expectedModified': expectedModified,
      'force': force,
    });
    return saveResultFromJson(Map<dynamic, dynamic>.from(result as Map));
  }

  Future<TextSearchResultData> search(
    String id,
    String editId, {
    required String query,
    required bool caseSensitive,
    required bool wholeWord,
    required bool useRegex,
    required bool allPages,
    required int pageIndex,
    int offset = 0,
    int limit = 100,
  }) async {
    final result = await _request('search', {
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
    });
    return searchResultFromJson(Map<dynamic, dynamic>.from(result as Map));
  }

  Future<FileOpenData> reload(String id, String editId) async {
    final result = await _request('reload', {'id': id, 'editId': editId});
    return fileOpenFromJson(Map<dynamic, dynamic>.from(result as Map));
  }

  Future<void> close(String id, String editId) async {
    await _request('close', {'id': id, 'editId': editId});
  }

  Future<OpResult> savePrefs(PrefsData prefs) async {
    final result = await _request('save_prefs', prefsToJson(prefs));
    return opResultFromJson(Map<dynamic, dynamic>.from(result as Map));
  }

  Future<OpResult> muteMonitor(String sessionId, String editId) async {
    final result = await _request('mute_monitor', {
      'sessionId': sessionId,
      'editId': editId,
    });
    final map = Map<dynamic, dynamic>.from(result as Map);
    return OpResult(
      ok: map['ok'] as bool? ?? false,
      message: map['message'] as String?,
      id: map['id'] as String?,
    );
  }
}

abstract class _EditorConnection {
  bool get authenticated;
  set authenticated(bool value);
  bool get closed;
  set closed(bool value);

  void send(Map<String, dynamic> message);

  void close();
}

class _EditorClientConnection implements _EditorConnection {
  _EditorClientConnection(this.socket);

  final Socket socket;
  @override
  bool authenticated = false;
  @override
  bool closed = false;

  @override
  void send(Map<String, dynamic> message) {
    if (closed) return;
    try {
      socket.writeln(jsonEncode(message));
    } catch (_) {
      closed = true;
    }
  }

  @override
  void close() {
    closed = true;
    try {
      socket.destroy();
    } catch (_) {}
  }
}

/// Windows editor process connected over inheritable stdin/stdout pipes.
/// Using pipes avoids opening a loopback TCP listener (and the Windows
/// firewall prompt that comes with it).
class _ProcessEditorConnection implements _EditorConnection {
  _ProcessEditorConnection(this.process);

  final Process process;
  @override
  bool authenticated = false;
  @override
  bool closed = false;

  @override
  void send(Map<String, dynamic> message) {
    if (closed) return;
    try {
      process.stdin.writeln(jsonEncode(message));
    } catch (_) {
      closed = true;
    }
  }

  @override
  void close() {
    closed = true;
    try {
      process.stdin.close();
    } catch (_) {}
    try {
      process.kill();
    } catch (_) {}
  }
}

/// Local loopback JSON-lines server run by the main app for the standalone
/// editor process.
class EditorIpcServer {
  EditorIpcServer._();

  static final EditorIpcServer instance = EditorIpcServer._();

  AppController? _controller;
  ServerSocket? _server;
  String? _endpointPath;
  String? _token;
  final Set<_EditorConnection> _clients = {};
  final Set<String> _clientDocumentIds = {};
  bool _spawning = false;
  DateTime? _lastSpawnAt;
  String? _pendingFocusEditId;
  bool _pendingShowSettings = false;
  Timer? _cleanupTimer;

  String? get endpointPath => _endpointPath;
  bool get hasClients => _clients.isNotEmpty;

  Future<void> start(AppController controller) async {
    if (Platform.isAndroid || Platform.isIOS) return;
    _controller = controller;
    final dir = controller.configDir;
    if (dir.isNotEmpty) {
      try {
        await Directory(dir).create(recursive: true);
      } catch (_) {}
    }
    _token = base64UrlEncode(
      Uint8List.fromList(
        List<int>.generate(32, (_) => Random.secure().nextInt(256)),
      ),
    );
    if (Platform.isWindows) {
      // Windows uses inherited pipes to the editor process so rsTerminal never
      // opens a TCP listener (avoids firewall prompts).
      _endpointPath = null;
      return;
    }
    _endpointPath = editorEndpointPath(dir);
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final info = jsonEncode({
      'port': _server!.port,
      'token': _token,
      'pid': pid,
    });
    final file = File(_endpointPath!);
    await file.writeAsString(info, flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', _endpointPath!]);
      } catch (_) {}
    }
    _server!.listen(_accept);
  }

  Future<void> stop() async {
    _cleanupTimer?.cancel();
    _cleanupTimer = null;
    for (final client in _clients.toList()) {
      client.close();
    }
    _clients.clear();
    await _server?.close();
    _server = null;
    final path = _endpointPath;
    _endpointPath = null;
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  void _accept(Socket socket) {
    socket.setOption(SocketOption.tcpNoDelay, true);
    final conn = _EditorClientConnection(socket);
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) => _onLine(conn, line),
          onDone: () => _onClosed(conn),
          onError: (_) => _onClosed(conn),
          cancelOnError: true,
        );
  }

  void _onClosed(_EditorConnection conn) {
    conn.closed = true;
    final wasRegistered = _clients.remove(conn);
    if (wasRegistered && _clients.isEmpty) {
      _scheduleOrphanCleanup();
    }
  }

  void _scheduleOrphanCleanup() {
    _cleanupTimer?.cancel();
    final pending = Set<String>.of(_clientDocumentIds);
    _clientDocumentIds.clear();
    if (pending.isEmpty) return;
    _cleanupTimer = Timer(const Duration(milliseconds: 600), () async {
      if (_clients.isNotEmpty) return;
      final controller = _controller;
      if (controller == null) return;
      for (final key in pending) {
        final split = key.indexOf('\u0000');
        if (split <= 0) continue;
        final sessionId = key.substring(0, split);
        final editId = key.substring(split + 1);
        try {
          await controller.bridge.filesTextClose(sessionId, editId);
        } catch (_) {}
      }
    });
  }

  Future<void> _onLine(_EditorConnection conn, String line) async {
    if (line.isEmpty) return;
    dynamic decoded;
    try {
      decoded = jsonDecode(line);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final id = (decoded['id'] as num?)?.toInt();
    final method = decoded['method'] as String? ?? '';
    final rawParams = decoded['params'];
    final params = rawParams is Map
        ? Map<dynamic, dynamic>.from(rawParams)
        : <dynamic, dynamic>{};
    if (id == null) {
      if (conn.authenticated && method == 'log_message') {
        final controller = _controller;
        if (controller != null) {
          unawaited(
            controller.bridge
                .logMessage(
                  level: params['level'] as String? ?? 'info',
                  target: params['target'] as String? ?? 'rsterm::editor',
                  message: params['message'] as String? ?? '',
                )
                .catchError((_) {}),
          );
        }
      }
      return;
    }
    if (!conn.authenticated) {
      if (method != 'hello' || params['token'] != _token) {
        conn.send({'id': id, 'ok': false, 'error': 'Unauthorized'});
        conn.close();
        return;
      }
      conn.authenticated = true;
      _clients.add(conn);
      _lastSpawnAt = null;
      _cleanupTimer?.cancel();
      final controller = _controller;
      if (controller != null) {
        conn.send({
          'id': id,
          'ok': true,
          'result': prefsToJson(controller.prefs),
        });
        final focus = _pendingFocusEditId;
        if (focus != null) {
          _pendingFocusEditId = null;
          conn.send({
            'event': 'focus',
            'params': {'editId': focus},
          });
        }
        if (_pendingShowSettings) {
          _pendingShowSettings = false;
          conn.send({'event': 'show_settings', 'params': const {}});
        }
      } else {
        conn.send({'id': id, 'ok': false, 'error': 'Main not ready'});
      }
      return;
    }
    try {
      final result = await _dispatch(method, params);
      conn.send({'id': id, 'ok': true, 'result': result});
    } catch (e) {
      conn.send({'id': id, 'ok': false, 'error': '$e'});
    }
  }

  Future<dynamic> _dispatch(String method, Map<dynamic, dynamic> params) async {
    final controller = _controller;
    if (controller == null) throw StateError('Main not ready');
    final bridge = controller.bridge;
    switch (method) {
      case 'snapshot':
        final snap = await bridge.editorSnapshot();
        final docs = [for (final doc in snap.documents) fileOpenToJson(doc)];
        return {'documents': docs};
      case 'text_page':
        final page = await bridge.filesTextPage(
          params['id'] as String,
          params['editId'] as String,
          (params['pageIndex'] as num).toInt(),
        );
        return textPageToJson(page);
      case 'update_page':
        final res = await bridge.filesTextUpdatePage(
          params['id'] as String,
          params['editId'] as String,
          (params['pageIndex'] as num).toInt(),
          params['content'] as String,
        );
        return opResultToJson(res);
      case 'save':
        final res = await bridge.filesTextSave(
          params['id'] as String,
          params['editId'] as String,
          expectedSize: BigInt.parse(params['expectedSize'] as String),
          expectedModified: params['expectedModified'] as String,
          force: params['force'] as bool? ?? false,
        );
        return saveResultToJson(res);
      case 'search':
        final res = await bridge.filesTextSearch(
          params['id'] as String,
          params['editId'] as String,
          query: params['query'] as String? ?? '',
          caseSensitive: params['caseSensitive'] as bool? ?? false,
          wholeWord: params['wholeWord'] as bool? ?? false,
          useRegex: params['useRegex'] as bool? ?? false,
          allPages: params['allPages'] as bool? ?? false,
          pageIndex: (params['pageIndex'] as num?)?.toInt() ?? 0,
          offset: (params['offset'] as num?)?.toInt() ?? 0,
          limit: (params['limit'] as num?)?.toInt() ?? 100,
        );
        return searchResultToJson(res);
      case 'reload':
        final res = await bridge.filesTextReload(
          params['id'] as String,
          params['editId'] as String,
        );
        return fileOpenToJson(res);
      case 'close':
        final id = params['id'] as String;
        final editId = params['editId'] as String;
        await bridge.filesTextClose(id, editId);
        _clientDocumentIds.remove('$id\u0000$editId');
        notifyDocumentsChanged();
        return opResultToJson(
          const OpResult(ok: true, message: null, id: null),
        );
      case 'mute_monitor':
        final res = await bridge.muteTextEditMonitor(
          params['sessionId'] as String,
          params['editId'] as String,
        );
        return opResultToJson(res);
      case 'save_prefs':
        await controller.savePrefs(prefsFromJson(params));
        return opResultToJson(
          const OpResult(ok: true, message: null, id: null),
        );
    }
    throw UnsupportedError('Unknown editor IPC method: $method');
  }

  void _broadcast(Map<String, dynamic> message) {
    for (final client in _clients) {
      client.send(message);
    }
  }

  void notifyDocumentsChanged({String? focusEditId}) {
    _broadcast({
      'event': 'documents_changed',
      'params': {'focusEditId': focusEditId},
    });
  }

  void notifyFocus(String? editId) {
    if (_clients.isEmpty) {
      _pendingFocusEditId = editId;
      return;
    }
    _broadcast({
      'event': 'focus',
      'params': {'editId': editId},
    });
  }

  void notifyPrefs(PrefsData prefs) {
    _broadcast({'event': 'prefs', 'params': prefsToJson(prefs)});
  }

  void notifyTextEditEvent(TextEditEventData event) {
    _broadcast({
      'event': 'text_edit_event',
      'params': textEditEventToMap(event),
    });
  }

  void rememberOpenDocument(String sessionId, String editId) {
    _clientDocumentIds.add('$sessionId\u0000$editId');
  }

  /// Open the editor's Preferences/Settings dialog (spawning the editor if needed).
  Future<void> showSettings() async {
    if (_controller == null) return;
    _cleanupTimer?.cancel();
    if (_clients.isNotEmpty) {
      _broadcast({'event': 'show_settings', 'params': const {}});
      return;
    }
    _pendingShowSettings = true;
    await ensureEditor();
  }

  /// Spawn the standalone editor process if needed, then focus it and tell it
  /// to reload its document snapshot.
  Future<void> ensureEditor({String? focusEditId}) async {
    final controller = _controller;
    if (controller == null) return;
    _cleanupTimer?.cancel();
    if (_clients.isNotEmpty) {
      notifyDocumentsChanged(focusEditId: focusEditId);
      notifyFocus(focusEditId);
      return;
    }
    _pendingFocusEditId = focusEditId ?? _pendingFocusEditId;
    if (_spawning) return;
    final now = DateTime.now();
    if (_lastSpawnAt != null &&
        now.difference(_lastSpawnAt!) < const Duration(seconds: 2)) {
      return;
    }
    _spawning = true;
    _lastSpawnAt = now;
    try {
      final exe = Platform.environment['RSTERM_EDITOR_EXECUTABLE']?.trim();
      final executable = (exe != null && exe.isNotEmpty)
          ? exe
          : Platform.resolvedExecutable;
      if (Platform.isWindows) {
        final process = await Process.start(executable, [
          '--editor',
          '--editor-stdio',
          _token ?? '',
        ]);
        final conn = _ProcessEditorConnection(process);
        process.stdout
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
              (line) => _onLine(conn, line),
              onDone: () => _onClosed(conn),
              onError: (_) => _onClosed(conn),
              cancelOnError: true,
            );
        unawaited(process.stderr.drain<void>());
        unawaited(process.exitCode.then((_) => _onClosed(conn)));
        return;
      }
      final args = <String>['--editor'];
      final endpoint = _endpointPath;
      if (endpoint != null && endpoint.isNotEmpty) args.add(endpoint);
      await Process.start(executable, args, mode: ProcessStartMode.detached);
    } catch (_) {
      // The editor can also be started manually; the IPC server stays ready.
    } finally {
      _spawning = false;
    }
  }
}
