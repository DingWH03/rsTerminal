import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../features/files/editor_state.dart';
import '../features/files/syntax/syntax_highlighter.dart';
import '../rust/api/types.dart';
import 'app_log.dart';
import 'app_shortcuts.dart';
import 'bridge.dart';
import 'editor_ipc.dart';
import 'l10n.dart';
import 'platform_services.dart';
import 'update_checker.dart';

export 'update_checker.dart';

part 'app_controller_sessions.dart';
part 'app_controller_prefs.dart';
part 'app_controller_editor.dart';
part 'app_controller_catalog.dart';
part 'app_controller_updates.dart';

/// UI state and action facade backed by the Rust engine (or web JSON-RPC bridge).
///
/// Business state lives in Rust; this controller caches DTO projections, drives
/// runtime polling and exposes flattened UI commands. Feature-specific methods
/// live in the part extensions under `app_controller_*.dart`.
class AppController extends ChangeNotifier {
  AppController({
    required this.bridge,
    required this.bootstrap,
    required this.l10n,
    this.editorUiHost = true,
    this.managesOpenJobs = true,
    this.runtimeTicker = true,
    Future<void> Function()? exitApp,
  }) : exitApp = exitApp ?? NativePlatform.instance.exitApp {
    prefs = bootstrap.prefs;
    profiles = List.of(bootstrap.profiles);
    connections = List.of(bootstrap.connections);
    commands = List.of(bootstrap.commands);
    users = List.of(bootstrap.users);
    sshKeys = List.of(bootstrap.sshKeys);
    capabilities = bootstrap.capabilities;
    syntaxPaletteDark = SyntaxPalette.fromData(bootstrap.syntaxPaletteDark);
    syntaxPaletteLight = SyntaxPalette.fromData(bootstrap.syntaxPaletteLight);
    homeDir = bootstrap.homeDir;
    configDir = bootstrap.configDir;
    defaultShell = bootstrap.defaultShell;
    appVersion = bootstrap.appVersion;
    _syncShortcuts();
    bridge.onUserInput = wakeRuntime;
    bridge.onTransportError = _fail;
    final remote = bridge.remoteClient;
    if (remote != null) {
      remote.onDocumentsChanged = _kickEditorSnapshot;
      remote.onFocusRequested = focusEditorDocument;
      remote.onTextEditEvent = (event) => unawaited(handleTextEditEvent(event));
      remote.onPrefsChanged = applyEditorPrefs;
      remote.onDisconnected = () => _fail(l10n.t('editor_main_disconnected'));
      remote.onShowSettings = () => settingsRequestPulse.value++;
    }
    if (runtimeTicker) {
      _wakeSubscription = bridge.runtimeWakeEvents?.listen(
        (_) => _onRuntimeWake(),
        onError: (_) {},
      );
      _lastStallCheckMs = DateTime.now().millisecondsSinceEpoch;
      _stallWatchdog = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _checkUiStall(),
      );
      _scheduleTick();
    }
  }

  final Bridge bridge;

  /// Platform exit hook, injectable for tests.
  final Future<void> Function() exitApp;

  /// Whether this controller renders editor tabs/documents (mobile main
  /// window or the standalone editor process).
  final bool editorUiHost;

  /// Whether this controller tracks and finishes asynchronous open jobs.
  final bool managesOpenJobs;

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
  late SyntaxPalette syntaxPaletteDark;
  late SyntaxPalette syntaxPaletteLight;
  late String homeDir;
  late String configDir;
  late String defaultShell;
  late String appVersion;

  List<SessionInfo> sessions = const [];
  List<String>? _pendingSessionOrder;

  /// Whether the touch/on-screen keyboard panel is visible for terminals.
  bool virtualKeyboardVisible = false;

  /// Whether the floating terminal search bar is visible for the focused terminal.
  bool terminalSearchVisible = false;

  /// True while the task switcher is covering the workspace; hidden terminal
  /// surfaces skip frame updates until it closes.
  bool taskSwitcherOpen = false;

  /// UI hook for prompting an SSH key passphrase before connecting.
  /// Returning `true` means proceed (unlocked or use password fallback).
  Future<bool> Function(SshKeyData key, bool allowPasswordFallback)?
  onRequestSshKeyPassphrase;

  /// UI hook for confirming a first-use SSH host key fingerprint.
  Future<bool> Function(HostKeyPromptData prompt)? onRequestHostKeyConfirm;

  final Set<String> _seenHostKeyPrompts = {};

  /// UI hook for showing external file-change dialogs.
  Future<void> Function(TextEditEventData event)? onTextEditEvent;

  /// Host hook used when a file should open in an external editor surface
  /// (standalone desktop process or a separate browser editor page).
  void Function(String? editId)? onOpenStandaloneEditor;

  /// Open text editor documents (keyed by Rust edit_id).
  final Map<String, EditorDocumentHandle> editorDocuments = {};

  /// Currently opening file jobs (one per session at most).
  final Map<String, FileOpenJobData> editorOpenJobs = {};

  /// Tab order using `doc:<editId>` keys.
  final List<String> editorTabOrder = [];
  String? activeEditorTabKey;
  final Set<String> _finishingOpenJobs = {};
  final Set<String> _loadingEditorDocs = {};
  final List<TextEditEventData> _pendingTextEditEvents = [];
  bool _editorSyncing = false;
  bool editorInitialized = false;
  int _editorMutationSeq = 0;
  Timer? _editorSyncTimer;
  String? _pendingFocusEditId;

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
  bool _tickPending = false;
  int _idleTicks = 0;
  int _inputWarmUntilMs = 0;
  StreamSubscription<void>? _wakeSubscription;
  bool _appBackground = false;
  bool _disposed = false;
  bool _exitingFromNotification = false;
  String _lastBackgroundSyncKey = '';
  Timer? _tickTimer;
  Timer? _stallWatchdog;
  int _lastStallCheckMs = 0;

  /// Editor settings dialog open requests pushed from the main app.
  final ValueNotifier<int> settingsRequestPulse = ValueNotifier<int>(0);

  final Set<String> _externalPromptKeys = <String>{};

  /// Prevents duplicate remote-file change dialogs across sidebar and pages.
  bool claimExternalPrompt(String key) => _externalPromptKeys.add(key);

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

  void toggleTerminalSearch() {
    if (focusedSession?.kind != 'terminal') return;
    terminalSearchVisible = !terminalSearchVisible;
    notifyListeners();
  }

  void setTerminalSearchVisible(bool visible) {
    if (focusedSession?.kind != 'terminal') visible = false;
    if (terminalSearchVisible == visible) return;
    terminalSearchVisible = visible;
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

  bool _userHasPassword(String? userId) {
    final user = userById(userId);
    if (user == null) return false;
    return user.hasPassword || (user.password ?? '').isNotEmpty;
  }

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
    if (shuttingDown || _exitingFromNotification || _disposed) return;
    _exitingFromNotification = true;
    try {
      // Protection for unsaved editor documents must run before marking the
      // controller as shutting down, otherwise cancelling keeps the UI dead.
      if (!await requestCloseDocumentsForSession(null)) return;
      if (shuttingDown || _disposed) return;
      shuttingDown = true;
      _tickTimer?.cancel();
      final ids = sessions.map((s) => s.id).toList(growable: false);
      for (final id in ids) {
        try {
          await bridge.closeSession(id).timeout(
            const Duration(seconds: 3),
            onTimeout: () {
              AppLog.warn(
                'closing session $id timed out during notification exit',
                target: 'rsterm::window',
              );
              return const OpResult(ok: false, message: 'close timed out');
            },
          );
        } catch (_) {}
      }
      sessions = const [];
      _syncBackgroundService();
      notifyListeners();
      await exitApp();
    } finally {
      _exitingFromNotification = false;
    }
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
      if (_idleTicks == 0 ||
          DateTime.now().millisecondsSinceEpoch < _inputWarmUntilMs) {
        return const Duration(milliseconds: 16);
      }
      if (_idleTicks < 3) return const Duration(milliseconds: 33);
      return const Duration(milliseconds: 500);
    }
    return const Duration(milliseconds: 100);
  }

  void _scheduleTick([Duration? delay]) {
    if (_disposed || shuttingDown) return;
    _tickTimer?.cancel();
    _tickTimer = Timer(delay ?? _nextTickDelay(), _tick);
  }

  /// Best-effort diagnostic for UI isolate stalls. Periodic timers cannot run
  /// while the isolate is blocked, so a large wall-clock gap between callbacks
  /// reveals a blocking call that previously left no trace in logs.
  void _checkUiStall() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final previous = _lastStallCheckMs;
    _lastStallCheckMs = now;
    if (previous == 0 || _appBackground) return;
    final gap = now - previous;
    if (gap >= 2000) {
      AppLog.warn(
        'UI isolate event loop stalled for ${gap}ms',
        target: 'rsterm::ui',
      );
    }
  }

  void _kickTick() {
    if (_disposed || shuttingDown) return;
    if (!runtimeTicker) {
      _kickEditorSnapshot();
      return;
    }
    if (_ticking) {
      _tickPending = true;
      return;
    }
    _tickTimer?.cancel();
    _tickTimer = Timer(Duration.zero, _tick);
  }

  /// Called when the user sends input to a terminal: reset the idle backoff
  /// and poll immediately so local/remote echo is not delayed.
  void wakeRuntime() {
    if (_disposed || shuttingDown || !runtimeTicker) return;
    _idleTicks = 0;
    _inputWarmUntilMs = DateTime.now().millisecondsSinceEpoch + 300;
    _kickTick();
  }

  void _onRuntimeWake() {
    if (_disposed || shuttingDown || !runtimeTicker) return;
    _kickTick();
  }

  Future<void> _tick() async {
    if (_disposed || shuttingDown || _ticking) return;
    _ticking = true;
    try {
      final delta = await bridge.tick(
        editorOnly: editorUiHost && !managesOpenJobs,
      );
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
      final focusedId = delta.focusedSessionId;
      if (focusedId != null &&
          focusedId != _focusedId &&
          sessionById(focusedId) != null) {
        _focusedId = focusedId;
        shouldNotify = true;
      }
      if (managesOpenJobs) {
        if (_applyOpenJobs(delta.fileOpenJobs)) {
          shouldNotify = true;
        }
      }
      for (final event in delta.textEditEvents) {
        if (editorUiHost) {
          unawaited(_dispatchTextEditEvent(event));
        } else {
          EditorIpcServer.instance.notifyTextEditEvent(event);
        }
      }
      for (final prompt in delta.hostKeyPrompts) {
        if (_seenHostKeyPrompts.add(prompt.id)) {
          unawaited(_resolveHostKeyPrompt(prompt));
        }
      }
      if (!editorUiHost &&
          (delta.sessionsChanged || delta.closedIds.isNotEmpty)) {
        EditorIpcServer.instance.notifyDocumentsChanged();
      }
      if (shouldNotify) notifyListeners();
    } catch (e) {
      _fail('$e');
    } finally {
      _ticking = false;
      if (!_disposed && !shuttingDown) {
        if (_tickPending) {
          _tickPending = false;
          _scheduleTick(Duration.zero);
        } else {
          _scheduleTick();
        }
      }
    }
  }

  Future<void> _resolveHostKeyPrompt(HostKeyPromptData prompt) async {
    var accept = false;
    final handler = onRequestHostKeyConfirm;
    if (handler != null) {
      try {
        accept = await handler(prompt);
      } catch (_) {
        accept = false;
      }
    }
    try {
      final res = await bridge.resolveHostKeyPrompt(prompt.id, accept);
      if (!res.ok && res.message != null) {
        AppLog.warn(
          'resolveHostKeyPrompt: ${res.message}',
          target: 'rsterm::ssh',
        );
      }
    } catch (e) {
      AppLog.warn('resolveHostKeyPrompt failed: $e', target: 'rsterm::ssh');
    } finally {
      _seenHostKeyPrompts.remove(prompt.id);
    }
  }

  void _applySessions(List<SessionInfo> next) {
    var ordered = next;
    final pending = _pendingSessionOrder;
    if (pending != null) {
      final byId = {for (final s in next) s.id: s};
      final pendingPresent = [
        for (final id in pending)
          if (byId.containsKey(id)) id,
      ];
      final pendingIds = pending.toSet();
      final rawPresent = [
        for (final s in next)
          if (pendingIds.contains(s.id)) s.id,
      ];
      var matches = pendingPresent.length == rawPresent.length;
      if (matches) {
        for (var i = 0; i < pendingPresent.length; i++) {
          if (pendingPresent[i] != rawPresent[i]) {
            matches = false;
            break;
          }
        }
      }
      if (matches) {
        _pendingSessionOrder = null;
      } else {
        final merged = <SessionInfo>[];
        final seen = <String>{};
        for (final id in pendingPresent) {
          final session = byId[id];
          if (session != null && seen.add(id)) merged.add(session);
        }
        for (final session in next) {
          if (seen.add(session.id)) merged.add(session);
        }
        ordered = List<SessionInfo>.unmodifiable(merged);
      }
    }
    sessions = ordered;
    final ids = ordered.map((s) => s.id).toSet();
    if (terminalSearchVisible && focusedSession?.kind != 'terminal') {
      terminalSearchVisible = false;
    }
    terminalRevisions.removeWhere((id, _) => !ids.contains(id));
    if (_focusedId == null || !ids.contains(_focusedId)) {
      _focusedId = ordered.isNotEmpty ? ordered.first.id : null;
    }
    if (ordered.isEmpty || ordered.every((s) => s.kind != 'terminal')) {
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

  void reportError(String message) => _fail(message);

  void _fail(String message) {
    AppLog.error(message, target: 'rsterm::controller');
    lastError = message;
    notifyListeners();
  }

  /// Notify UI listeners from controller part extensions.
  void notifyChanged() => notifyListeners();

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
    _stallWatchdog?.cancel();
    _stallWatchdog = null;
    _editorSyncTimer?.cancel();
    bridge.remoteClient?.dispose();
  }

  @override
  void dispose() {
    _disposed = true;
    _tickTimer?.cancel();
    _stallWatchdog?.cancel();
    _stallWatchdog = null;
    _wakeSubscription?.cancel();
    _wakeSubscription = null;
    _editorSyncTimer?.cancel();
    terminalPulse.dispose();
    settingsRequestPulse.dispose();
    super.dispose();
  }
}
