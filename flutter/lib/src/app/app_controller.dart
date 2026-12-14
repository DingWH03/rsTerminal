import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../rust/api/types.dart';
import 'bridge.dart';
import 'l10n.dart';
import 'platform_services.dart';

/// One visual workspace pane. The split layout itself is UI state and lives
/// only in Flutter; Rust sessions are shared by every pane.
class WorkspacePane {
  WorkspacePane({this.sessionId});
  String? sessionId;
}

enum SplitDirection { horizontal, vertical }

class AppController extends ChangeNotifier {
  AppController({
    required this.bridge,
    required this.bootstrap,
    required this.l10n,
  }) {
    prefs = bootstrap.prefs;
    profiles = List.of(bootstrap.profiles);
    connections = List.of(bootstrap.connections);
    commands = List.of(bootstrap.commands);
    users = List.of(bootstrap.users);
    capabilities = bootstrap.capabilities;
    homeDir = bootstrap.homeDir;
    configDir = bootstrap.configDir;
    defaultShell = bootstrap.defaultShell;
    appVersion = bootstrap.appVersion;
    panes = [WorkspacePane()];
    _timer = Timer.periodic(const Duration(milliseconds: 120), (_) => _tick());
  }

  final Bridge bridge;
  BootstrapData bootstrap;
  late L10n l10n;

  late PrefsData prefs;
  late List<ProfileData> profiles;
  late List<ConnectionData> connections;
  late List<CommandData> commands;
  late List<UserData> users;
  late AppCapabilities capabilities;
  late String homeDir;
  late String configDir;
  late String defaultShell;
  late String appVersion;

  List<SessionInfo> sessions = const [];
  List<WorkspacePane> panes = [];
  int activePane = 0;
  SplitDirection? splitDirection;
  int? maximizedPane;

  static const maxWorkspacePanes = 4;

  /// Accent color for a workspace pane (matches the Rust pane color concept).
  Color paneColor(int index) {
    final colors = prefs.paneAccentColors;
    if (colors.isNotEmpty) {
      return Color(colors[index % colors.length]);
    }
    const fallback = [
      Color(0xFF3B8EEA),
      Color(0xFFFF9540),
      Color(0xFF58D68D),
      Color(0xFFFF6B81),
      Color(0xFFA78BFA),
      Color(0xFFFFD666),
    ];
    return fallback[index % fallback.length];
  }

  /// Incremented whenever the runtime reports new terminal output.
  final Map<String, int> terminalRevisions = {};

  String? _focusedId;
  String? lastError;
  bool shuttingDown = false;
  bool _ticking = false;
  bool _appBackground = false;
  String _lastBackgroundSyncKey = '';
  Timer? _timer;
  String _sessionSignature = '';

  String? get focusedId => _focusedId;
  String? get activeSessionId => _paneSession(activePane) ?? _focusedId;

  String? _paneSession(int index) {
    if (index < 0 || index >= panes.length) return null;
    final id = panes[index].sessionId;
    if (id != null && sessions.any((s) => s.id == id)) return id;
    return null;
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

  void setAppBackground(bool value) {
    if (_appBackground == value) return;
    _appBackground = value;
    _syncBackgroundService();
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
    _timer?.cancel();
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

  Future<void> _tick() async {
    if (shuttingDown || _ticking) return;
    _ticking = true;
    try {
      final delta = await bridge.tick();
      for (final id in delta.changedIds) {
        terminalRevisions[id] = (terminalRevisions[id] ?? 0) + 1;
      }
      if (_appBackground && delta.commandCompletions.isNotEmpty) {
        for (final completion in delta.commandCompletions) {
          await _notifyCommandComplete(completion);
        }
      }
      final signature = delta.sessions
          .map(
            (s) => '${s.id}:${s.label}:${s.state}:${s.unread}:${s.activePort}',
          )
          .join('|');
      if (signature != _sessionSignature) {
        _sessionSignature = signature;
        _applySessions(delta.sessions);
        notifyListeners();
      } else if (delta.changedIds.isNotEmpty) {
        notifyListeners();
      }
    } catch (e) {
      _fail('$e');
    } finally {
      _ticking = false;
    }
  }

  void _applySessions(List<SessionInfo> next) {
    sessions = next;
    final ids = next.map((s) => s.id).toSet();
    for (final pane in panes) {
      if (pane.sessionId != null && !ids.contains(pane.sessionId)) {
        pane.sessionId = null;
      }
    }
    if (_focusedId == null || !ids.contains(_focusedId)) {
      _focusedId = next.isNotEmpty ? next.first.id : null;
    }
    if (panes.isEmpty) panes = [WorkspacePane()];
    if (activePane >= panes.length) activePane = panes.length - 1;
    if (panes[activePane].sessionId == null && _focusedId != null) {
      panes[activePane].sessionId = _focusedId;
    }
    _syncBackgroundService();
  }

  Future<void> refreshSessions() async {
    try {
      final list = await bridge.sessions();
      _applySessions(list);
      _sessionSignature = list
          .map(
            (s) => '${s.id}:${s.label}:${s.state}:${s.unread}:${s.activePort}',
          )
          .join('|');
      notifyListeners();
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
      capabilities = data.capabilities;
      notifyListeners();
    } catch (e) {
      _fail('$e');
    }
  }

  // ───────────────────────── sessions ─────────────────────────

  Future<String?> connect(String connectionId) async {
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
    _focusedId = id;
    await bridge.focusSession(id);
    final pane = _paneForSession(id);
    if (pane != null) {
      activePane = pane;
    } else {
      panes[activePane].sessionId = id;
    }
    notifyListeners();
  }

  int? _paneForSession(String id) {
    for (var i = 0; i < panes.length; i++) {
      if (panes[i].sessionId == id) return i;
    }
    return null;
  }

  void selectPane(int index) {
    if (index < 0 || index >= panes.length) return;
    activePane = index;
    final id = panes[index].sessionId;
    if (id != null) {
      _focusedId = id;
      bridge.focusSession(id);
    }
    notifyListeners();
  }

  Future<void> closeSession(String id) async {
    final res = await bridge.closeSession(id);
    if (!res.ok && res.message != null) _fail(res.message!);
    await refreshSessions();
  }

  Future<void> duplicateSession(String id) async {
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
    await closeSession(id);
    await connect(connId);
  }

  // ───────────────────────── workspace ─────────────────────────

  void splitActivePane(SplitDirection direction) {
    if (panes.length >= maxWorkspacePanes) {
      _fail(l10n.t('open_terminal_hint'));
      return;
    }
    final used = panes.map((p) => p.sessionId).toSet();
    SessionInfo? other;
    for (final s in sessions) {
      if (!used.contains(s.id)) {
        other = s;
        break;
      }
    }
    if (other == null) {
      _fail(l10n.t('open_terminal_hint'));
      return;
    }
    panes.add(WorkspacePane(sessionId: other.id));
    activePane = panes.length - 1;
    splitDirection ??= direction;
    _focusedId = other.id;
    bridge.focusSession(other.id);
    notifyListeners();
  }

  /// Add (or focus) a session in the workspace. Used by sidebar/tab drag-drop.
  void addSessionPane(String id) {
    final existing = _paneForSession(id);
    if (existing != null) {
      activePane = existing;
      _focusedId = id;
      bridge.focusSession(id);
      notifyListeners();
      return;
    }
    if (panes.length >= maxWorkspacePanes) {
      _fail(l10n.t('open_terminal_hint'));
      return;
    }
    final empty = panes.indexWhere((p) => p.sessionId == null);
    if (empty >= 0) {
      panes[empty].sessionId = id;
      activePane = empty;
    } else {
      panes.add(WorkspacePane(sessionId: id));
      activePane = panes.length - 1;
      splitDirection ??= SplitDirection.horizontal;
    }
    _focusedId = id;
    bridge.focusSession(id);
    notifyListeners();
  }

  void toggleMaximizePane(int index) {
    if (maximizedPane == index) {
      maximizedPane = null;
    } else {
      maximizedPane = index;
      activePane = index;
      final id = panes[index].sessionId;
      if (id != null) {
        _focusedId = id;
        bridge.focusSession(id);
      }
    }
    notifyListeners();
  }

  void closeActivePane() {
    if (panes.length <= 1) return;
    if (maximizedPane == activePane) maximizedPane = null;
    panes.removeAt(activePane);
    activePane = activePane.clamp(0, panes.length - 1);
    if (panes.length == 1) splitDirection = null;
    if (maximizedPane != null && maximizedPane! >= panes.length) {
      maximizedPane = null;
    }
    final id = panes[activePane].sessionId;
    if (id != null) {
      _focusedId = id;
      bridge.focusSession(id);
    }
    notifyListeners();
  }

  void assignSessionToActivePane(String id) {
    panes[activePane].sessionId = id;
    _focusedId = id;
    bridge.focusSession(id);
    notifyListeners();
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
    _syncBackgroundService();
    notifyListeners();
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

  PrefsData _copyPrefs({
    String? language,
    String? uiTheme,
    String? inputMode,
    String? fileViewMode,
    String? filePaneLayout,
    bool? fileShowHidden,
    Uint32List? paneAccentColors,
    double? functionPaneWidth,
  }) {
    return PrefsData(
      language: language ?? prefs.language,
      uiTheme: uiTheme ?? prefs.uiTheme,
      inputMode: inputMode ?? prefs.inputMode,
      fileViewMode: fileViewMode ?? prefs.fileViewMode,
      filePaneLayout: filePaneLayout ?? prefs.filePaneLayout,
      fileShowHidden: fileShowHidden ?? prefs.fileShowHidden,
      paneAccentColors: paneAccentColors ?? prefs.paneAccentColors,

      functionPaneWidth: functionPaneWidth ?? prefs.functionPaneWidth,
      configDir: prefs.configDir,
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

  Future<void> shutdown() async {
    shuttingDown = true;
    _timer?.cancel();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
