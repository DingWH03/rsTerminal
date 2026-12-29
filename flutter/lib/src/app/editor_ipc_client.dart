part of 'editor_ipc_io.dart';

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
  SyntaxPaletteData? _syntaxPaletteDark;
  SyntaxPaletteData? _syntaxPaletteLight;
  String? _pendingFocusId;

  void Function()? onDocumentsChanged;
  void Function(String? editId)? onFocusRequested;
  void Function(TextEditEventData event)? onTextEditEvent;
  void Function(PrefsData prefs)? onPrefsChanged;
  void Function()? onDisconnected;
  Future<bool> Function(String? sessionId)? onCloseDocumentsRequested;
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
  SyntaxPaletteData? get initialSyntaxPaletteDark => _syntaxPaletteDark;
  SyntaxPaletteData? get initialSyntaxPaletteLight => _syntaxPaletteLight;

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
    final map = Map<dynamic, dynamic>.from(result as Map);
    _prefs = prefsFromJson(map);
    final dark = map['syntaxPaletteDark'];
    final light = map['syntaxPaletteLight'];
    if (dark is! Map || light is! Map) {
      throw StateError('Editor handshake missing syntax palette');
    }
    _syntaxPaletteDark = syntaxPaletteFromJson(dark);
    _syntaxPaletteLight = syntaxPaletteFromJson(light);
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
      case 'close_documents_request':
        final requestId = map['requestId'];
        final sessionId = map['sessionId'] as String?;
        unawaited(() async {
          var ok = false;
          try {
            final callback = onCloseDocumentsRequested;
            ok = callback == null ? true : await callback(sessionId);
          } catch (_) {
            ok = false;
          }
          try {
            _send({
              'method': 'close_documents_result',
              'params': {'requestId': requestId, 'ok': ok},
            });
          } catch (_) {}
        }());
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

  Future<String?> diagnosticsLogPath() async {
    final result = await _request('diagnostics_log_path');
    return result as String?;
  }

  Future<String?> diagnosticsLogTail({
    int maxLines = 160,
    int maxBytes = 16384,
  }) async {
    final result = await _request('diagnostics_log_tail', {
      'maxLines': maxLines,
      'maxBytes': maxBytes,
    });
    return result as String?;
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

  Future<TextEditApplyResultData> applyEdit(
    String id,
    String editId,
    int pageIndex,
    int start,
    int end,
    String replacement, {
    BigInt? expectedRevision,
  }) async {
    final result = await _request('apply_edit', {
      'id': id,
      'editId': editId,
      'pageIndex': pageIndex,
      'start': start,
      'end': end,
      'replacement': replacement,
      'expectedRevision': (expectedRevision ?? BigInt.zero).toString(),
    });
    final m = Map<dynamic, dynamic>.from(result as Map);
    return TextEditApplyResultData(
      ok: m['ok'] as bool? ?? false,
      revision: BigInt.parse('${m['revision'] ?? 0}'),
      lineCount: (m['lineCount'] as num?)?.toInt() ?? 0,
      newlines: (m['newlines'] as num?)?.toInt() ?? 0,
      maxColumns: (m['maxColumns'] as num?)?.toInt() ?? 0,
      error: m['error'] as String?,
    );
  }

  Future<List<TextHighlightSpanData>> searchHighlights(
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
  }) async {
    final result = await _request('search_highlights', {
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
    });
    return [
      for (final raw in (result as List? ?? const []))
        textHighlightSpanFromJson(Map<dynamic, dynamic>.from(raw as Map)),
    ];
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

  Future<List<int>> layout(String id, String editId) async {
    final result = await _request('layout', {'id': id, 'editId': editId});
    return ((result as List?) ?? const [])
        .map((e) => (e as num).toInt())
        .toList(growable: false);
  }

  Future<TextHighlightData> highlight(
    String id,
    String editId, {
    required int pageIndex,
    required int rangeStart,
    required int rangeEnd,
  }) async {
    final result = await _request('highlight', {
      'id': id,
      'editId': editId,
      'pageIndex': pageIndex,
      'rangeStart': rangeStart,
      'rangeEnd': rangeEnd,
    });
    return textHighlightFromJson(Map<dynamic, dynamic>.from(result as Map));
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
