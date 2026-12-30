part of 'app_controller.dart';

/// Session lifecycle operations on [AppController].
extension AppControllerSessionsExtension on AppController {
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

  Future<String?> openFileManager(
    String? connectionId, {
    String? initialPath,
  }) async {
    if (connectionId != null) {
      final user = userById(connectionById(connectionId)?.authUserId);
      if (!await _ensureKeyReady(
        user?.sshKeyId,
        allowPasswordFallback: _userHasPassword(user?.id),
      )) {
        return null;
      }
    }
    final res = await bridge.openFileManager(
      connectionId: connectionId,
      initialPath: initialPath,
    );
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
    if (sessionById(id)?.kind != 'terminal') {
      terminalSearchVisible = false;
    }
    await bridge.focusSession(id);
    notifyChanged();
  }

  /// Reorder one session in the shared active-session/task-switcher order.
  /// The local projection updates immediately for drag animations; the engine
  /// remains authoritative and a failed move refreshes the list.
  Future<void> reorderSession(String id, int targetIndex) async {
    final oldIndex = sessions.indexWhere((s) => s.id == id);
    if (oldIndex < 0 || sessions.length < 2) return;
    final newIndex = targetIndex.clamp(0, sessions.length - 1);
    if (newIndex == oldIndex) return;
    final next = List<SessionInfo>.of(sessions);
    final item = next.removeAt(oldIndex);
    next.insert(newIndex, item);
    _pendingSessionOrder = [for (final s in next) s.id];
    sessions = List<SessionInfo>.unmodifiable(next);
    notifyChanged();
    try {
      final res = await bridge.reorderSession(id, newIndex);
      if (!res.ok) {
        _pendingSessionOrder = null;
        _fail(res.message ?? 'reorder session failed');
        await refreshSessions();
      }
    } catch (e) {
      _pendingSessionOrder = null;
      _fail('$e');
      await refreshSessions();
    }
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
      if (!await requestCloseDocumentsForSession(id)) return;
      final res = await bridge.closeSession(id);
      if (!res.ok && res.message != null) {
        _fail(res.message!);
        failed = true;
      }
    }
    if (!failed) await refreshSessions();
  }

  Future<void> _closeSessionInternal(String id) async {
    if (!await requestCloseDocumentsForSession(id)) return;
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
}
