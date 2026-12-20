import 'dart:async';
import 'dart:typed_data';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:material_ui/material_ui.dart';

import '../features/files/editor_state.dart';
import '../rust/api/types.dart';
import 'app_shortcuts.dart';
import 'bridge.dart';
import 'editor_window.dart';
import 'l10n.dart';
import 'platform_services.dart';

class AppController extends ChangeNotifier {
  AppController({
    required this.bridge,
    required this.bootstrap,
    required this.l10n,
    this.managesEditor = true,
    this.runtimeTicker = true,
  }) {
    prefs = bootstrap.prefs;
    profiles = List.of(bootstrap.profiles);
    connections = List.of(bootstrap.connections);
    commands = List.of(bootstrap.commands);
    users = List.of(bootstrap.users);
    sshKeys = List.of(bootstrap.sshKeys);
    capabilities = bootstrap.capabilities;
    homeDir = bootstrap.homeDir;
    configDir = bootstrap.configDir;
    defaultShell = bootstrap.defaultShell;
    appVersion = bootstrap.appVersion;
    _syncShortcuts();
    bridge.onUserInput = wakeRuntime;
    if (runtimeTicker) _scheduleTick();
  }

  final Bridge bridge;

  /// Whether this controller owns the text-editor tabs/jobs (main window on
  /// mobile, or the detached desktop editor window).
  final bool managesEditor;

  /// Whether this controller drives the Rust runtime `tick()` loop.
  final bool runtimeTicker;
  BootstrapData bootstrap;
  late L10n l10n;

  late PrefsData prefs;
  late List<ProfileData> profiles;
  late List<ConnectionData> connections;
  late List<CommandData> commands;
  late List<UserData> users;
  late List<SshKeyData> sshKeys;
  late AppCapabilities capabilities;
  late String homeDir;
  late String configDir;
  late String defaultShell;
  late String appVersion;

  List<SessionInfo> sessions = const [];

  /// Whether the touch/on-screen keyboard panel is visible for terminals.
  bool virtualKeyboardVisible = false;

  /// True while the task switcher is covering the workspace; hidden terminal
  /// surfaces skip frame updates until it closes.
  bool taskSwitcherOpen = false;

  /// UI hook for prompting an SSH key passphrase before connecting.
  /// Returning `true` means proceed (unlocked or use password fallback).
  Future<bool> Function(SshKeyData key, bool allowPasswordFallback)?
  onRequestSshKeyPassphrase;

  /// UI hook for showing external file-change dialogs.
  Future<void> Function(TextEditEventData event)? onTextEditEvent;

  /// Open text editor documents (keyed by Rust edit_id).
  final Map<String, EditorDocumentHandle> editorDocuments = {};

  /// Currently opening file jobs (one per session at most).
  final Map<String, FileOpenJobData> editorOpenJobs = {};

  /// Tab order, using `doc:<editId>` and `job:<jobId>` keys.
  final List<String> editorTabOrder = [];
  String? activeEditorTabKey;
  final Set<String> _finishingOpenJobs = {};
  final Set<String> _loadingEditorDocs = {};
  final List<TextEditEventData> _pendingTextEditEvents = [];
  WindowMethodChannel? _editorBridgeChannel;
  bool _editorSyncing = false;
  bool editorInitialized = false;
  int _editorMutationSeq = 0;
  Timer? _editorSyncTimer;

  bool get editorVisible => editorTabOrder.isNotEmpty;

  List<FileOpenJobData> openJobsForSession(String sessionId) => editorOpenJobs
      .values
      .where((job) => job.sessionId == sessionId)
      .toList(growable: false);

  /// Incremented whenever the runtime reports new terminal output.
  final Map<String, int> terminalRevisions = {};

  String? _focusedId;
  String? lastError;
  bool shuttingDown = false;
  bool _ticking = false;
  int _idleTicks = 0;
  bool _appBackground = false;
  bool _disposed = false;
  String _lastBackgroundSyncKey = '';
  Timer? _tickTimer;

  /// Notifies terminal surfaces that at least one terminal frame changed.
  ///
  /// Kept separate from [notifyListeners] so terminal output does not rebuild
  /// the whole shell on every backend tick.
  final ValueNotifier<int> terminalPulse = ValueNotifier<int>(0);

  String? get focusedId => _focusedId;
  String? get activeSessionId {
    final id = _focusedId;
    if (id != null && sessions.any((s) => s.id == id)) return id;
    return sessions.isEmpty ? null : sessions.first.id;
  }

  bool get canCloseSession => sessions.isNotEmpty;

  void toggleVirtualKeyboard() {
    virtualKeyboardVisible = !virtualKeyboardVisible;
    notifyListeners();
  }

  void hideVirtualKeyboard() {
    if (!virtualKeyboardVisible) return;
    virtualKeyboardVisible = false;
    notifyListeners();
  }

  void setTaskSwitcherOpen(bool open) {
    if (taskSwitcherOpen == open) return;
    taskSwitcherOpen = open;
    if (!open) terminalPulse.value++;
  }

  SessionInfo? sessionById(String? id) {
    if (id == null) return null;
    for (final s in sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  SessionInfo? get focusedSession => sessionById(activeSessionId);

  ProfileData? profileById(String? id) {
    if (profiles.isEmpty) return null;
    if (id == null) {
      for (final p in profiles) {
        if (p.isDefault) return p;
      }
      return profiles.first;
    }
    for (final p in profiles) {
      if (p.id == id) return p;
    }
    return profiles.first;
  }

  ConnectionData? connectionById(String? id) {
    if (id == null) return null;
    for (final c in connections) {
      if (c.id == id) return c;
    }
    return null;
  }

  UserData? userById(String? id) {
    if (id == null) return null;
    for (final u in users) {
      if (u.id == id) return u;
    }
    return null;
  }

  SshKeyData? sshKeyById(String? id) {
    if (id == null) return null;
    for (final k in sshKeys) {
      if (k.id == id) return k;
    }
    return null;
  }

  /// Install-key command for the focused terminal session when it logged in
  /// via password fallback while a key was configured.
  String? get activeKeyInstallCommand {
    final session = focusedSession;
    if (session == null || session.kind != 'terminal') return null;
    return session.keyInstallCommand;
  }

  bool isSshKeyInUse(String keyId) =>
      users.any((user) => user.sshKeyId == keyId);

  bool get databaseEncrypted => bootstrap.dbEncrypted;

  bool _userHasPassword(String? userId) =>
      (userById(userId)?.password ?? '').isNotEmpty;

  Future<bool> _ensureKeyReady(
    String? keyId, {
    bool allowPasswordFallback = true,
  }) async {
    final key = sshKeyById(keyId);
    if (key == null || !key.encrypted || key.passphraseReady) return true;
    final handler = onRequestSshKeyPassphrase;
    if (handler == null) return false;
    return handler(key, allowPasswordFallback);
  }

  void setAppBackground(bool value) {
    if (_appBackground == value) return;
    _appBackground = value;
    _syncBackgroundService();
    if (!_ticking) _scheduleTick();
  }

  void _syncBackgroundService() {
    final count = sessions.length;
    final l10n = this.l10n;
    final title = l10n.t('background_notify_title');
    final body = l10n.t('background_notify_body', {'count': count});
    final exitLabel = l10n.t('background_notify_exit');
    final key =
        '$_appBackground|$count|${l10n.language}|$title|$body|$exitLabel';
    if (key == _lastBackgroundSyncKey) return;
    _lastBackgroundSyncKey = key;
    unawaited(
      NativePlatform.instance.syncBackground(
        background: _appBackground,
        sessionCount: count,
        title: title,
        body: body,
        exitLabel: exitLabel,
      ),
    );
  }

  Future<void> _notifyCommandComplete(CommandCompletion completion) async {
    final exit = completion.exitStatus;
    final label = completion.label.trim().isEmpty
        ? completion.connType
        : completion.label;
    final title = l10n.t('command_notify_title');
    final body = exit == null
        ? l10n.t('command_notify_body_unknown', {'label': label})
        : l10n.t('command_notify_body', {'label': label, 'code': '$exit'});
    await NativePlatform.instance.showCommandNotification(
      title: title,
      body: body,
    );
  }

  Future<void> exitFromNotification() async {
    if (shuttingDown) return;
    shuttingDown = true;
    _tickTimer?.cancel();
    final ids = sessions.map((s) => s.id).toList();
    for (final id in ids) {
      try {
        await bridge.closeSession(id);
      } catch (_) {}
    }
    sessions = const [];
    _syncBackgroundService();
    notifyListeners();
    await NativePlatform.instance.exitApp();
  }

  void _kickEditorSnapshot() {
    if (_disposed || shuttingDown || _editorSyncing) return;
    _editorSyncTimer?.cancel();
    _editorSyncTimer = Timer(
      Duration.zero,
      () => unawaited(refreshEditorSnapshot()),
    );
  }

  Duration _nextTickDelay() {
    if (editorOpenJobs.isNotEmpty) return const Duration(milliseconds: 33);
    if (sessions.isEmpty) return const Duration(milliseconds: 400);
    if (_appBackground) return const Duration(milliseconds: 250);
    var hasTerminal = false;
    for (final s in sessions) {
      if (s.kind == 'terminal') {
        hasTerminal = true;
        break;
      }
    }
    if (hasTerminal) {
      if (_idleTicks == 0) return const Duration(milliseconds: 16);
      if (_idleTicks < 3) return const Duration(milliseconds: 33);
      return const Duration(milliseconds: 80);
    }
    return const Duration(milliseconds: 100);
  }

  void _scheduleTick([Duration? delay]) {
    if (_disposed || shuttingDown) return;
    _tickTimer?.cancel();
    _tickTimer = Timer(delay ?? _nextTickDelay(), _tick);
  }

  void _kickTick() {
    if (_disposed || shuttingDown) return;
    if (!runtimeTicker) {
      _kickEditorSnapshot();
      return;
    }
    if (_ticking) return;
    _tickTimer?.cancel();
    _tickTimer = Timer(Duration.zero, _tick);
  }

  /// Called when the user sends input to a terminal: reset the idle backoff
  /// and poll immediately so local/remote echo is not delayed.
  void wakeRuntime() {
    if (_disposed || shuttingDown || !runtimeTicker) return;
    _idleTicks = 0;
    _kickTick();
  }

  Future<void> _tick() async {
    if (_disposed || shuttingDown || _ticking) return;
    _ticking = true;
    try {
      final delta = await bridge.tick();
      if (_disposed) return;
      final active =
          delta.changedIds.isNotEmpty ||
          delta.sessionsChanged ||
          delta.hasTransfers ||
          delta.fileOpenJobs.isNotEmpty ||
          editorOpenJobs.isNotEmpty ||
          delta.textEditEvents.isNotEmpty;
      _idleTicks = active ? 0 : _idleTicks + 1;
      for (final id in delta.changedIds) {
        terminalRevisions[id] = (terminalRevisions[id] ?? 0) + 1;
      }
      if (delta.changedIds.isNotEmpty) {
        terminalPulse.value++;
      }
      if (_appBackground && delta.commandCompletions.isNotEmpty) {
        for (final completion in delta.commandCompletions) {
          await _notifyCommandComplete(completion);
        }
      }
      var shouldNotify = false;
      if (delta.sessionsChanged) {
        _applySessions(delta.sessions);
        shouldNotify = true;
      }
      if (managesEditor) {
        if (_applyOpenJobs(delta.fileOpenJobs)) {
          shouldNotify = true;
        }
      } else if (_trackOpenJobs(delta.fileOpenJobs)) {
        shouldNotify = true;
      }
      for (final event in delta.textEditEvents) {
        if (managesEditor) {
          unawaited(_dispatchTextEditEvent(event));
        } else {
          unawaited(EditorWindowManager.instance.sendTextEditEvent(event));
        }
      }
      if (shouldNotify) notifyListeners();
    } catch (e) {
      _fail('$e');
    } finally {
      _ticking = false;
      if (!_disposed && !shuttingDown) _scheduleTick();
    }
  }

  void _applySessions(List<SessionInfo> next) {
    sessions = next;
    final ids = next.map((s) => s.id).toSet();
    terminalRevisions.removeWhere((id, _) => !ids.contains(id));
    if (_focusedId == null || !ids.contains(_focusedId)) {
      _focusedId = next.isNotEmpty ? next.first.id : null;
    }
    if (next.isEmpty || next.every((s) => s.kind != 'terminal')) {
      virtualKeyboardVisible = false;
    }
    _syncBackgroundService();
  }

  Future<void> refreshSessions() async {
    try {
      final list = await bridge.sessions();
      _applySessions(list);
      notifyListeners();
      _kickTick();
    } catch (e) {
      _fail('$e');
    }
  }

  Future<void> refreshCatalog() async {
    try {
      final data = await bridge.bootstrap();
      bootstrap = data;
      prefs = data.prefs;
      profiles = List.of(data.profiles);
      connections = List.of(data.connections);
      commands = List.of(data.commands);
      users = List.of(data.users);
      sshKeys = List.of(data.sshKeys);
      capabilities = data.capabilities;
      _syncShortcuts();
      notifyListeners();
    } catch (e) {
      _fail('$e');
    }
  }

  // ───────────────────────── sessions ─────────────────────────

  Future<String?> connect(String connectionId) async {
    final user = userById(connectionById(connectionId)?.authUserId);
    if (!await _ensureKeyReady(
      user?.sshKeyId,
      allowPasswordFallback: _userHasPassword(user?.id),
    )) {
      return null;
    }
    return _connectRaw(connectionId);
  }

  Future<String?> _connectRaw(String connectionId) async {
    final res = await bridge.connect(connectionId);
    if (!res.ok) {
      _fail(res.message ?? 'connect failed');
      return null;
    }
    await refreshSessions();
    final id = res.id;
    if (id != null) {
      await focusSession(id);
    }
    return id;
  }

  Future<String?> connectTemporary(ConnectionData data) async {
    final user = userById(data.authUserId);
    if (!await _ensureKeyReady(
      user?.sshKeyId,
      allowPasswordFallback: _userHasPassword(user?.id),
    )) {
      return null;
    }
    final res = await bridge.connectTemporary(data);
    if (!res.ok) {
      _fail(res.message ?? 'connect failed');
      return null;
    }
    await refreshSessions();
    final id = res.id;
    if (id != null) await focusSession(id);
    return id;
  }

  Future<String?> openLocalTerminal({String? shell, String? workingDir}) async {
    final res = await bridge.openLocalTerminal(
      shell: shell,
      workingDir: workingDir,
    );
    if (!res.ok) {
      _fail(res.message ?? 'local terminal failed');
      return null;
    }
    await refreshSessions();
    final id = res.id;
    if (id != null) await focusSession(id);
    return id;
  }

  Future<String?> openFileManager(String? connectionId) async {
    if (connectionId != null) {
      final user = userById(connectionById(connectionId)?.authUserId);
      if (!await _ensureKeyReady(
        user?.sshKeyId,
        allowPasswordFallback: _userHasPassword(user?.id),
      )) {
        return null;
      }
    }
    final res = await bridge.openFileManager(connectionId: connectionId);
    if (!res.ok) {
      _fail(res.message ?? 'file manager failed');
      return null;
    }
    await refreshSessions();
    final id = res.id;
    if (id != null) await focusSession(id);
    return id;
  }

  Future<void> focusSession(String id) async {
    if (_focusedId != id) {
      virtualKeyboardVisible = false;
    }
    _focusedId = id;
    await bridge.focusSession(id);
    notifyListeners();
  }

  Future<void> closeSession(String id) async {
    await _closeSessionInternal(id);
  }

  /// Close several sessions in one batch and refresh the session list once.
  Future<void> closeSessions(Iterable<String> ids) async {
    final targets = ids.toList(growable: false);
    if (targets.isEmpty) return;
    var failed = false;
    for (final id in targets) {
      final res = await bridge.closeSession(id);
      if (!res.ok && res.message != null) {
        _fail(res.message!);
        failed = true;
      }
    }
    if (!failed) await refreshSessions();
  }

  Future<void> _closeSessionInternal(String id) async {
    final res = await bridge.closeSession(id);
    if (!res.ok && res.message != null) _fail(res.message!);
    await refreshSessions();
  }

  Future<void> duplicateSession(String id) async {
    final connId = sessionById(id)?.savedConnectionId;
    final user = userById(connectionById(connId)?.authUserId);
    if (!await _ensureKeyReady(
      user?.sshKeyId,
      allowPasswordFallback: _userHasPassword(user?.id),
    )) {
      return;
    }
    final res = await bridge.duplicateSession(id);
    if (!res.ok) {
      _fail(res.message ?? 'duplicate failed');
      return;
    }
    await refreshSessions();
    final newId = res.id;
    if (newId != null) await focusSession(newId);
  }

  Future<void> reconnect(String id) async {
    final info = sessionById(id);
    final connId = info?.savedConnectionId;
    if (connId == null) {
      _fail('${l10n.t('reconnect')}: ${l10n.t('sidebar_files_no_saved_conn')}');
      return;
    }
    final user = userById(connectionById(connId)?.authUserId);
    if (!await _ensureKeyReady(
      user?.sshKeyId,
      allowPasswordFallback: _userHasPassword(user?.id),
    )) {
      return;
    }
    await _closeSessionInternal(id);
    await _connectRaw(connId);
  }

  // ───────────────────────── prefs / catalog ─────────────────────────

  Future<void> savePrefs(PrefsData next) async {
    final res = await bridge.savePrefs(next);
    if (!res.ok) {
      _fail(res.message ?? 'save prefs failed');
      return;
    }
    prefs = next;
    l10n = l10n.withLanguage(next.language);
    _syncShortcuts();
    _syncBackgroundService();
    notifyListeners();
    if (!managesEditor) {
      unawaited(
        EditorWindowManager.instance.syncPrefs(next.language, next.uiTheme),
      );
    }
  }

  void _syncShortcuts() {
    AppShortcutRegistry.instance.applyOverrides({
      for (final item in prefs.shortcuts) item.action: item.chord,
    });
  }

  Future<void> setShortcut(String action, String chord) async {
    final next = [
      ...prefs.shortcuts.where((item) => item.action != action),
      ShortcutData(action: action, chord: chord),
    ];
    await savePrefs(_copyPrefs(shortcuts: next));
  }

  Future<void> resetShortcut(String action) async {
    final next = prefs.shortcuts
        .where((item) => item.action != action)
        .toList(growable: false);
    await savePrefs(_copyPrefs(shortcuts: next));
  }

  Future<void> resetAllShortcuts() async {
    await savePrefs(_copyPrefs(shortcuts: const []));
  }

  Future<void> setLanguage(String code) =>
      savePrefs(_copyPrefs(language: code));
  Future<void> setUiTheme(String theme) =>
      savePrefs(_copyPrefs(uiTheme: theme));
  Future<void> setInputMode(String mode) =>
      savePrefs(_copyPrefs(inputMode: mode));
  Future<void> setFileViewMode(String mode) =>
      savePrefs(_copyPrefs(fileViewMode: mode));
  Future<void> setFilePaneLayout(String mode) =>
      savePrefs(_copyPrefs(filePaneLayout: mode));
  Future<void> setShowHidden(bool value) =>
      savePrefs(_copyPrefs(fileShowHidden: value));
  Future<void> setTerminalStatusBar(bool value) =>
      savePrefs(_copyPrefs(terminalStatusBar: value));
  Future<void> setFileDragMode(String mode) =>
      savePrefs(_copyPrefs(fileDragMode: mode));
  Future<void> setMonitorRemoteFiles(bool value) =>
      savePrefs(_copyPrefs(monitorRemoteFiles: value));

  /// Keep the detached editor window's language/theme in sync with the main
  /// window.
  void updateEditorChrome({required String language, String? uiTheme}) {
    final nextTheme = uiTheme ?? prefs.uiTheme;
    if (prefs.language == language && prefs.uiTheme == nextTheme) return;
    prefs = _copyPrefs(language: language, uiTheme: nextTheme);
    l10n = l10n.withLanguage(language);
    notifyListeners();
  }

  PrefsData _copyPrefs({
    String? language,
    String? uiTheme,
    String? inputMode,
    bool? monitorRemoteFiles,
    String? fileViewMode,
    String? filePaneLayout,
    bool? fileShowHidden,
    bool? terminalStatusBar,
    String? fileDragMode,
    Uint32List? paneAccentColors,
    double? functionPaneWidth,
    List<ShortcutData>? shortcuts,
  }) {
    return PrefsData(
      language: language ?? prefs.language,
      uiTheme: uiTheme ?? prefs.uiTheme,
      inputMode: inputMode ?? prefs.inputMode,
      monitorRemoteFiles: monitorRemoteFiles ?? prefs.monitorRemoteFiles,
      fileViewMode: fileViewMode ?? prefs.fileViewMode,
      filePaneLayout: filePaneLayout ?? prefs.filePaneLayout,
      fileShowHidden: fileShowHidden ?? prefs.fileShowHidden,
      terminalStatusBar: terminalStatusBar ?? prefs.terminalStatusBar,
      fileDragMode: fileDragMode ?? prefs.fileDragMode,
      paneAccentColors: paneAccentColors ?? prefs.paneAccentColors,

      functionPaneWidth: functionPaneWidth ?? prefs.functionPaneWidth,
      configDir: prefs.configDir,
      shortcuts: shortcuts ?? prefs.shortcuts,
    );
  }

  ThemeMode get themeMode {
    switch (prefs.uiTheme) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  // ───────────────────────── editor window ─────────────────────────

  String _docTabKey(String editId) => 'doc:$editId';
  String _jobTabKey(String jobId) => 'job:$jobId';

  Future<void> openTerminalFile(
    String sessionId,
    String name, {
    bool withChooser = false,
  }) async {
    try {
      final res = await bridge.beginTerminalFileOpen(
        sessionId,
        name,
        withChooser: withChooser,
      );
      await _handleOpenStart(res);
    } catch (e) {
      _fail('$e');
    }
  }

  Future<void> openFilesEntry(
    String sessionId,
    String pane,
    String name, {
    bool withChooser = false,
  }) async {
    try {
      final res = await bridge.beginFilesOpen(
        sessionId,
        pane,
        name,
        withChooser: withChooser,
      );
      await _handleOpenStart(res);
    } catch (e) {
      _fail('$e');
    }
  }

  Future<void> _handleOpenStart(FileOpenStartData res) async {
    if (managesEditor) {
      _applyOpenStart(res);
      return;
    }
    if (res.status == 'error') {
      _fail(res.message ?? l10n.t('file_open_failed'));
      return;
    }
    final job = res.job;
    if (job != null && editorOpenJobs[job.jobId] != job) {
      editorOpenJobs[job.jobId] = job;
      notifyListeners();
    }
    _kickTick();
    await EditorWindowManager.instance.ensureAndFocus(refresh: true);
  }

  /// Install the main-window handler used by the detached editor window.
  Future<void> initEditorWindowBridge() async {
    if (managesEditor) return;
    final channel = WindowMethodChannel(
      kEditorBridgeChannel,
      mode: ChannelMode.unidirectional,
    );
    _editorBridgeChannel = channel;
    await channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'getPrefs':
          return {'language': prefs.language, 'uiTheme': prefs.uiTheme};
        case 'drainEvents':
          return EditorWindowManager.instance.drainPendingEvents();
        case 'editorReady':
          return true;
      }
      return null;
    });
  }

  bool _trackOpenJobs(List<FileOpenJobData> jobs) {
    final byId = {for (final job in jobs) job.jobId: job};
    var changed = byId.length != editorOpenJobs.length;
    if (!changed) {
      for (final job in jobs) {
        if (editorOpenJobs[job.jobId] != job) {
          changed = true;
          break;
        }
      }
    }
    if (!changed) return false;
    editorOpenJobs
      ..clear()
      ..addAll(byId);
    return true;
  }

  void _applyOpenStart(FileOpenStartData res) {
    switch (res.status) {
      case 'existing':
        final data = res.data;
        if (data != null && data.kind == 'text') {
          _addDocument(data);
        }
      case 'started':
        final job = res.job;
        if (job != null) {
          editorOpenJobs[job.jobId] = job;
          final key = _jobTabKey(job.jobId);
          if (!editorTabOrder.contains(key)) editorTabOrder.add(key);
          activeEditorTabKey = key;
          notifyListeners();
          _kickTick();
        }
      case 'busy':
        final jobId = res.jobId;
        if (jobId.isNotEmpty && editorOpenJobs.containsKey(jobId)) {
          final key = _jobTabKey(jobId);
          if (editorTabOrder.contains(key) && activeEditorTabKey != key) {
            activeEditorTabKey = key;
            notifyListeners();
          }
        }
      case 'error':
        _fail(res.message ?? l10n.t('file_open_failed'));
    }
  }

  bool _applyOpenJobs(List<FileOpenJobData> jobs) {
    var changed = false;
    final byId = {for (final job in jobs) job.jobId: job};
    for (final job in jobs) {
      final key = _jobTabKey(job.jobId);
      if (!editorOpenJobs.containsKey(job.jobId)) {
        if (!editorTabOrder.contains(key)) editorTabOrder.add(key);
        activeEditorTabKey ??= key;
        changed = true;
      }
      final old = editorOpenJobs[job.jobId];
      if (old == null ||
          old.stage != job.stage ||
          old.bytesDone != job.bytesDone ||
          old.totalBytes != job.totalBytes ||
          old.done != job.done) {
        changed = true;
      }
    }
    for (final id in editorOpenJobs.keys.toList()) {
      if (_finishingOpenJobs.contains(id)) continue;
      if (!byId.containsKey(id)) {
        editorOpenJobs.remove(id);
        _removeTabKey(_jobTabKey(id), notify: false);
        changed = true;
      }
    }
    editorOpenJobs
      ..removeWhere((id, _) => !_finishingOpenJobs.contains(id))
      ..addAll(byId);
    for (final job in jobs) {
      if (job.done && !_finishingOpenJobs.contains(job.jobId)) {
        _finishingOpenJobs.add(job.jobId);
        unawaited(_finishOpenJob(job.jobId));
      }
    }
    return changed;
  }

  Future<void> _finishOpenJob(String jobId) async {
    try {
      final data = await bridge.takeFileOpenResult(jobId);
      final jobKey = _jobTabKey(jobId);
      editorOpenJobs.remove(jobId);
      if (data.kind == 'text') {
        _addDocument(data, replaceJobKey: jobKey);
      } else {
        _removeTabKey(jobKey, notify: false);
        if (data.kind == 'error') {
          _fail(data.message ?? l10n.t('file_open_failed'));
        } else if (data.message != null && data.message!.isNotEmpty) {
          _fail(data.message!);
        }
      }
    } catch (e) {
      editorOpenJobs.remove(jobId);
      _removeTabKey(_jobTabKey(jobId), notify: false);
      _fail('$e');
    } finally {
      _finishingOpenJobs.remove(jobId);
      notifyListeners();
      _kickTick();
    }
  }

  void _addDocument(
    FileOpenData data, {
    String? replaceJobKey,
    bool activate = true,
    bool notify = true,
  }) {
    _editorMutationSeq++;
    final editId = data.editId;
    final docKey = _docTabKey(editId);
    if (replaceJobKey != null) {
      final jobIndex = editorTabOrder.indexOf(replaceJobKey);
      if (jobIndex >= 0) {
        editorTabOrder[jobIndex] = docKey;
      } else if (!editorTabOrder.contains(docKey)) {
        editorTabOrder.add(docKey);
      }
    } else if (!editorTabOrder.contains(docKey)) {
      editorTabOrder.add(docKey);
    }
    editorDocuments.putIfAbsent(editId, () => EditorDocumentHandle(data));
    if (activate || activeEditorTabKey == null) activeEditorTabKey = docKey;
    if (notify) notifyListeners();
  }

  void _removeTabKey(String key, {bool notify = true}) {
    final index = editorTabOrder.indexOf(key);
    if (index >= 0) editorTabOrder.removeAt(index);
    if (activeEditorTabKey == key) {
      if (editorTabOrder.isEmpty) {
        activeEditorTabKey = null;
      } else {
        final next = index.clamp(0, editorTabOrder.length - 1);
        activeEditorTabKey = editorTabOrder[next];
      }
    }
    if (notify) notifyListeners();
  }

  void setActiveEditorTab(String key) {
    if (activeEditorTabKey == key || !editorTabOrder.contains(key)) return;
    activeEditorTabKey = key;
    notifyListeners();
  }

  void removeEditorDocument(String editId) {
    _editorMutationSeq++;
    final handle = editorDocuments.remove(editId);
    _removeTabKey(_docTabKey(editId));
    if (handle != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        handle.disposeNotifiers();
      });
    }
  }

  void cancelOpenJob(String jobId) {
    editorOpenJobs.remove(jobId);
    _removeTabKey(_jobTabKey(jobId));
    unawaited(bridge.cancelFileOpen(jobId));
  }

  /// Close every open editor tab, prompting for unsaved documents. Returns
  /// true when everything was closed.
  Future<bool> closeAllEditorDocuments() async {
    for (final jobId in editorOpenJobs.keys.toList()) {
      cancelOpenJob(jobId);
    }
    for (final handle in editorDocuments.values.toList()) {
      if (_disposed) return false;
      if (!editorDocuments.containsKey(handle.editId)) continue;
      final future = handle.requestClose?.call();
      if (future != null) {
        await future;
      } else {
        bridge.filesTextClose(handle.data.sessionId, handle.editId);
        removeEditorDocument(handle.editId);
      }
      if (editorDocuments.containsKey(handle.editId)) return false;
    }
    return editorDocuments.isEmpty && editorOpenJobs.isEmpty;
  }

  /// Poll the shared Rust editor state (documents + open jobs) from the
  /// detached editor window.
  void startEditorWindowSync() {
    if (!managesEditor || _disposed) return;
    _scheduleEditorSnapshot(Duration.zero);
  }

  void _scheduleEditorSnapshot([Duration? delay]) {
    if (_disposed || shuttingDown || !managesEditor) return;
    _editorSyncTimer?.cancel();
    _editorSyncTimer = Timer(
      delay ??
          (editorOpenJobs.isNotEmpty
              ? const Duration(milliseconds: 80)
              : const Duration(milliseconds: 240)),
      () => unawaited(refreshEditorSnapshot()),
    );
  }

  Future<void> refreshEditorSnapshot() async {
    if (_disposed || shuttingDown || !managesEditor || _editorSyncing) return;
    _editorSyncing = true;
    try {
      final seq = _editorMutationSeq;
      final snapshot = bridge.editorSnapshot();
      if (_disposed) return;
      var changed = _applyOpenJobs(snapshot.jobs);
      final presentIds = <String>{};
      for (final meta in snapshot.documents) {
        presentIds.add(meta.editId);
        if (editorDocuments.containsKey(meta.editId) ||
            _loadingEditorDocs.contains(meta.editId)) {
          continue;
        }
        _loadingEditorDocs.add(meta.editId);
        try {
          final page = await bridge.filesTextPage(
            meta.sessionId,
            meta.editId,
            0,
          );
          if (_disposed) return;
          if (page.error != null || editorDocuments.containsKey(meta.editId)) {
            continue;
          }
          final data = FileOpenData(
            kind: 'text',
            sessionId: meta.sessionId,
            pane: meta.pane,
            name: meta.name,
            localPath: meta.localPath,
            content: page.content,
            size: page.size,
            modified: page.modified,
            remote: meta.remote,
            openId: '',
            editId: meta.editId,
            pageCount: page.pageCount,
            pageSize: meta.pageSize,
            message: null,
          );
          _addDocument(
            data,
            activate: activeEditorTabKey == null,
            notify: false,
          );
          changed = true;
        } finally {
          _loadingEditorDocs.remove(meta.editId);
        }
      }
      if (seq == _editorMutationSeq) {
        for (final id in editorDocuments.keys.toList()) {
          if (presentIds.contains(id)) continue;
          _editorMutationSeq++;
          final handle = editorDocuments.remove(id);
          _removeTabKey(_docTabKey(id), notify: false);
          if (handle != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              handle.disposeNotifiers();
            });
          }
          changed = true;
        }
      }
      if (!editorInitialized) {
        editorInitialized = true;
        changed = true;
      }
      if (changed) notifyListeners();
    } catch (e) {
      _fail('$e');
    } finally {
      _editorSyncing = false;
      _scheduleEditorSnapshot();
    }
  }

  Future<void> handleTextEditEvent(TextEditEventData event) async {
    final handler = onTextEditEvent;
    if (handler == null) {
      _pendingTextEditEvents.add(event);
      return;
    }
    await handler(event);
  }

  void attachTextEditEventHandler(
    Future<void> Function(TextEditEventData event) handler,
  ) {
    onTextEditEvent = handler;
    if (_pendingTextEditEvents.isEmpty) return;
    final pending = List<TextEditEventData>.of(_pendingTextEditEvents);
    _pendingTextEditEvents.clear();
    for (final event in pending) {
      unawaited(handler(event));
    }
  }

  void detachTextEditEventHandler(
    Future<void> Function(TextEditEventData event) handler,
  ) {
    if (onTextEditEvent == handler) onTextEditEvent = null;
  }

  Future<void> _dispatchTextEditEvent(TextEditEventData event) =>
      handleTextEditEvent(event);

  // convenience CRUD

  Future<bool> saveConnection(ConnectionData data) =>
      _op(bridge.saveConnection(data), refreshCatalog);
  Future<bool> deleteConnection(String id) =>
      _op(bridge.deleteConnection(id), refreshCatalog);
  Future<bool> toggleFavorite(String id) =>
      _op(bridge.toggleConnectionFavorite(id), refreshCatalog);
  Future<bool> saveProfile(ProfileData data) =>
      _op(bridge.saveProfile(data), refreshCatalog);
  Future<bool> deleteProfile(String id) =>
      _op(bridge.deleteProfile(id), refreshCatalog);
  Future<bool> setDefaultProfile(String id) =>
      _op(bridge.setDefaultProfile(id), refreshCatalog);
  Future<bool> saveUser(UserData data) =>
      _op(bridge.saveUser(data), refreshCatalog);
  Future<bool> deleteUser(String id) =>
      _op(bridge.deleteUser(id), refreshCatalog);
  Future<bool> generateSshKey({
    required String name,
    required String algorithm,
    String? passphrase,
    bool savePassphrase = false,
  }) => _op(
    bridge.generateSshKey(
      name: name,
      algorithm: algorithm,
      passphrase: passphrase,
      savePassphrase: savePassphrase,
    ),
    refreshCatalog,
  );
  Future<bool> importSshKey({
    required String name,
    required String path,
    String? passphrase,
    bool savePassphrase = false,
  }) => _op(
    bridge.importSshKey(
      name: name,
      path: path,
      passphrase: passphrase,
      savePassphrase: savePassphrase,
    ),
    refreshCatalog,
  );
  Future<bool> unlockSshKey(
    String id,
    String passphrase, {
    required bool save,
  }) => _op(bridge.unlockSshKey(id, passphrase, save: save), refreshCatalog);
  Future<bool> clearSshKeyPassphrase(String id) =>
      _op(bridge.clearSshKeyPassphrase(id), refreshCatalog);
  Future<List<SystemSshKeyData>> listSystemSshKeys() =>
      bridge.listSystemSshKeys();
  Future<bool> renameSshKey(String id, String name) =>
      _op(bridge.renameSshKey(id, name), refreshCatalog);
  Future<bool> deleteSshKey(String id) =>
      _op(bridge.deleteSshKey(id), refreshCatalog);
  Future<OpResult> exportSshKey(
    String id,
    String path, {
    bool overwrite = false,
  }) => bridge.exportSshKey(id: id, path: path, overwrite: overwrite);
  Future<OpResult> exportSshKeyToSystem(
    String id,
    String filename, {
    bool overwrite = false,
  }) => bridge.exportSshKeyToSystem(
    id: id,
    filename: filename,
    overwrite: overwrite,
  );
  Future<bool> enableDatabaseEncryption(String password) =>
      _op(bridge.enableDatabaseEncryption(password), refreshCatalog);
  Future<bool> changeDatabasePassword(
    String currentPassword,
    String newPassword,
  ) => _op(
    bridge.changeDatabasePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    ),
    refreshCatalog,
  );
  Future<bool> disableDatabaseEncryption(String password) =>
      _op(bridge.disableDatabaseEncryption(password), refreshCatalog);
  Future<bool> saveCommand(CommandData data) =>
      _op(bridge.saveCommand(data), refreshCatalog);
  Future<bool> deleteCommand(String id) =>
      _op(bridge.deleteCommand(id), refreshCatalog);

  Future<bool> _op(
    Future<OpResult> future,
    Future<void> Function() after,
  ) async {
    final res = await future;
    if (!res.ok) {
      _fail(res.message ?? 'operation failed');
      return false;
    }
    await after();
    return true;
  }

  void _fail(String message) {
    lastError = message;
    notifyListeners();
  }

  void clearError() {
    lastError = null;
    notifyListeners();
  }

  Future<void> runCommand(CommandData cmd) async {
    final id = activeSessionId;
    if (id == null) {
      _fail(l10n.t('no_active_terminal'));
      return;
    }
    bridge.sendText(id, cmd.command);
    if (cmd.autoExecute) {
      bridge.sendBytes(id, Uint8List.fromList(const [13]));
    }
  }

  /// Run the built-in install-key command in the focused terminal.
  Future<void> runActiveKeyInstallCommand() async {
    final command = activeKeyInstallCommand;
    final id = activeSessionId;
    if (command == null || id == null) return;
    bridge.sendText(id, command);
    bridge.sendBytes(id, Uint8List.fromList(const [13]));
  }

  Future<void> shutdown() async {
    shuttingDown = true;
    _tickTimer?.cancel();
    _editorSyncTimer?.cancel();
    final channel = _editorBridgeChannel;
    _editorBridgeChannel = null;
    if (channel != null) {
      try {
        await channel.setMethodCallHandler(null);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _tickTimer?.cancel();
    _editorSyncTimer?.cancel();
    final channel = _editorBridgeChannel;
    _editorBridgeChannel = null;
    if (channel != null) {
      unawaited(channel.setMethodCallHandler(null).catchError((_) {}));
    }
    terminalPulse.dispose();
    super.dispose();
  }
}
