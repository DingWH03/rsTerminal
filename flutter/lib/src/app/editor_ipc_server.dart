part of 'editor_ipc_io.dart';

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

bool _constantTimeEquals(String left, String right) {
  final a = left.codeUnits;
  final b = right.codeUnits;
  final max = a.length > b.length ? a.length : b.length;
  var diff = a.length ^ b.length;
  for (var i = 0; i < max; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    diff |= x ^ y;
  }
  return diff == 0;
}

class _PendingClientClose {
  _PendingClientClose(Iterable<_EditorConnection> clients)
    : clients = Set.of(clients);
  final Set<_EditorConnection> clients;
  bool allowed = true;
  final Completer<bool> completer = Completer<bool>();

  void completeIfDone() {
    if (clients.isEmpty && !completer.isCompleted) {
      completer.complete(allowed);
    }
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
  int _nextRequestId = 0;
  final Map<int, _PendingClientClose> _pendingClientCloses = {};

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
    if (dir.isEmpty) {
      throw StateError('configDir is required for editor IPC');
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
    _broadcast({'event': 'main_closed', 'params': const {}});
    for (final client in _clients.toList()) {
      client.close();
    }
    for (final pending in _pendingClientCloses.values) {
      if (!pending.completer.isCompleted) pending.completer.complete(false);
    }
    _pendingClientCloses.clear();
    _clients.clear();
    try {
      await _server?.close().timeout(const Duration(seconds: 2));
    } catch (e) {
      AppLog.warn('editor IPC server close failed: $e', target: 'rsterm::editor');
    }
    _server = null;
    final path = _endpointPath;
    _endpointPath = null;
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists().timeout(const Duration(seconds: 1))) {
          await file.delete().timeout(const Duration(seconds: 1));
        }
      } catch (e) {
        AppLog.warn('editor IPC endpoint cleanup failed: $e', target: 'rsterm::editor');
      }
    }
  }

  /// Ask every connected editor process to close documents for [sessionId]
  /// (or all documents when null), waiting for explicit user confirmation.
  /// Returns false on cancellation or timeout so callers must abort closing.
  Future<bool> requestCloseDocuments({
    String? sessionId,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final targets = _clients.where((client) => !client.closed).toList();
    if (targets.isEmpty) return true;
    final requestId = ++_nextRequestId;
    final pending = _PendingClientClose(targets);
    _pendingClientCloses[requestId] = pending;
    for (final client in targets) {
      client.send({
        'event': 'close_documents_request',
        'params': {'requestId': requestId, 'sessionId': sessionId},
      });
    }
    pending.completeIfDone();
    try {
      return await pending.completer.future.timeout(
        timeout,
        onTimeout: () {
          AppLog.warn(
            'editor close handshake timed out after ${timeout.inMilliseconds}ms '
            '(session=${sessionId ?? 'all'})',
            target: 'rsterm::editor',
          );
          return false;
        },
      );
    } finally {
      _pendingClientCloses.remove(requestId);
    }
  }

  void _handleClientCloseResult(
    _EditorConnection conn,
    Map<dynamic, dynamic> params,
  ) {
    final requestId = (params['requestId'] as num?)?.toInt();
    final pending = requestId == null ? null : _pendingClientCloses[requestId];
    if (pending == null || !pending.clients.remove(conn)) return;
    if (params['ok'] != true) pending.allowed = false;
    pending.completeIfDone();
  }

  void _accept(Socket socket) {
    if (!socket.remoteAddress.isLoopback) {
      socket.destroy();
      return;
    }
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
    for (final pending in _pendingClientCloses.values) {
      if (pending.clients.remove(conn)) {
        pending.allowed = false;
        pending.completeIfDone();
      }
    }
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
      if (conn.authenticated && method == 'close_documents_result') {
        _handleClientCloseResult(conn, params);
        return;
      }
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
      final supplied = params['token'];
      if (method != 'hello' ||
          supplied is! String ||
          _token == null ||
          !_constantTimeEquals(supplied, _token!)) {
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
          'result': {
            ...prefsToJson(controller.prefs),
            'syntaxPaletteDark': syntaxPaletteToJson(
              controller.bootstrap.syntaxPaletteDark,
            ),
            'syntaxPaletteLight': syntaxPaletteToJson(
              controller.bootstrap.syntaxPaletteLight,
            ),
          },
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
      case 'diagnostics_log_path':
        return await bridge.diagnosticsLogPath();
      case 'diagnostics_log_tail':
        return await bridge.diagnosticsLogTail(
          maxLines: (params['maxLines'] as num?)?.toInt() ?? 160,
          maxBytes: (params['maxBytes'] as num?)?.toInt() ?? 16384,
        );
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
      case 'apply_edit':
        final expectedRevision = parseExpectedRevision(
          params['expectedRevision'],
        );
        final res = await bridge.filesTextApplyEdit(
          params['id'] as String,
          params['editId'] as String,
          (params['pageIndex'] as num).toInt(),
          (params['start'] as num).toInt(),
          (params['end'] as num).toInt(),
          params['replacement'] as String,
          expectedRevision: expectedRevision,
        );
        return textEditApplyResultToJson(res);
      case 'apply_edits':
        final expectedRevision = parseExpectedRevision(
          params['expectedRevision'],
        );
        final edits = textEditOperationsFromJson(params['edits']);
        final res = await bridge.filesTextApplyEdits(
          params['id'] as String,
          params['editId'] as String,
          (params['pageIndex'] as num).toInt(),
          edits,
          expectedRevision: expectedRevision,
        );
        return textEditApplyResultToJson(res);
      case 'search_highlights':
        final spans = await bridge.filesTextSearchHighlights(
          params['id'] as String,
          params['editId'] as String,
          (params['pageIndex'] as num).toInt(),
          params['query'] as String? ?? '',
          caseSensitive: params['caseSensitive'] as bool? ?? false,
          wholeWord: params['wholeWord'] as bool? ?? false,
          useRegex: params['useRegex'] as bool? ?? false,
          rangeStart: (params['rangeStart'] as num?)?.toInt() ?? 0,
          rangeEnd: (params['rangeEnd'] as num?)?.toInt() ?? 0x7fffffff,
          limit: (params['limit'] as num?)?.toInt() ?? 4000,
        );
        return [for (final span in spans) textHighlightSpanToJson(span)];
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
      case 'layout':
        return await bridge.filesTextLayout(
          params['id'] as String,
          params['editId'] as String,
        );
      case 'highlight':
        final res = await bridge.filesTextHighlight(
          params['id'] as String,
          params['editId'] as String,
          (params['pageIndex'] as num?)?.toInt() ?? 0,
          (params['rangeStart'] as num?)?.toInt() ?? 0,
          (params['rangeEnd'] as num?)?.toInt() ?? 0x7fffffff,
        );
        return textHighlightToJson(res);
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
