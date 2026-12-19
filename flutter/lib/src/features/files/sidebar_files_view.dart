import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';

class SidebarFilesView extends StatefulWidget {
  const SidebarFilesView({super.key});

  @override
  State<SidebarFilesView> createState() => _SidebarFilesViewState();
}

class _SidebarFilesViewState extends State<SidebarFilesView> {
  Timer? _timer;
  String? _sessionId;
  int _revision = -1;
  SessionFilesData? _data;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _poll());
    WidgetsBinding.instance.addPostFrameCallback((_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _poll() {
    if (!mounted) return;
    final controller = AppScope.of(context);
    final id = controller.activeSessionId;
    if (id == null) {
      _revision = -1;
      if (_data != null) setState(() => _data = null);
      return;
    }
    if (_sessionId != id) {
      _sessionId = id;
      _data = null;
      _revision = -1;
    }
    try {
      final revision = controller.bridge.terminalFilesRevision(id);
      if (_data != null && revision == _revision) return;
      final data = controller.bridge.terminalFiles(id);
      if (!mounted || data == null) return;
      _revision = revision;
      final current = _data;
      if (current != null && _sameSessionFilesData(current, data)) return;
      setState(() => _data = data);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final session = controller.sessionById(controller.activeSessionId);
    if (session == null || session.kind != 'terminal') {
      return EmptyState(
        dense: true,
        icon: Icons.folder_outlined,
        title: l10n.t('sidebar_files_no_terminal'),
        hint: l10n.t('sidebar_files_no_terminal_hint'),
      );
    }
    if (session.connType == 'serial' || session.connType == 'ble') {
      return EmptyState(
        dense: true,
        icon: Icons.folder_off_outlined,
        title: l10n.t('sidebar_files_unsupported'),
        hint: l10n.t('sidebar_files_unsupported_hint'),
      );
    }
    final data = _data;
    if (data == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (data.waitingCwd) {
      return EmptyState(
        dense: true,
        icon: Icons.folder_outlined,
        title: l10n.t('sidebar_files_waiting_cwd'),
        hint: l10n.t('sidebar_files_waiting_cwd_hint'),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
          child: Row(
            children: [
              SizedBox(
                width: 30,
                height: 30,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  tooltip: l10n.t('parent_folder'),
                  onPressed: () async {
                    final id = controller.activeSessionId;
                    if (id != null) {
                      await controller.bridge.terminalFilesUp(id);
                      _poll();
                    }
                  },
                  icon: const Icon(Icons.arrow_upward, size: 16),
                ),
              ),
              Expanded(
                child: Text(
                  data.cwd ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'RsTerminalMono',
                    fontSize: 11.5,
                  ),
                ),
              ),
              SizedBox(
                width: 30,
                height: 30,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  tooltip: l10n.t('home_file_manager'),
                  onPressed: () async {
                    final sessionId = await controller.openFileManager(
                      session.savedConnectionId,
                    );
                    if (sessionId != null && context.mounted) {
                      Scaffold.maybeOf(context)?.closeDrawer();
                    }
                  },
                  icon: const Icon(Icons.open_in_new, size: 16),
                ),
              ),
              SizedBox(
                width: 30,
                height: 30,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  tooltip: l10n.t('refresh'),
                  onPressed: _poll,
                  icon: const Icon(Icons.refresh, size: 16),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: data.loading && data.entries.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : data.entries.isEmpty
              ? EmptyState(
                  dense: true,
                  icon: Icons.folder_open,
                  title: data.error ?? l10n.t('empty_folder'),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                  itemCount: data.entries.length,
                  itemBuilder: (context, index) {
                    final e = data.entries[index];
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        e.isDir
                            ? Icons.folder_outlined
                            : Icons.insert_drive_file_outlined,
                        size: 18,
                        color: e.isDir
                            ? const Color(0xFFD99A2B)
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      title: Text(
                        e.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      subtitle: e.isDir
                          ? null
                          : Text(
                              formatBytes(e.size),
                              style: const TextStyle(fontSize: 10.5),
                            ),
                      onTap: e.isDir
                          ? () async {
                              final id = controller.activeSessionId;
                              if (id != null) {
                                await controller.bridge.terminalFilesEnter(
                                  id,
                                  e.name,
                                );
                                _poll();
                              }
                            }
                          : null,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

bool _sameSessionFilesData(SessionFilesData a, SessionFilesData b) {
  if (a.cwd != b.cwd ||
      a.error != b.error ||
      a.loading != b.loading ||
      a.waitingCwd != b.waitingCwd ||
      a.entries.length != b.entries.length) {
    return false;
  }
  for (var i = 0; i < a.entries.length; i++) {
    if (a.entries[i] != b.entries[i]) return false;
  }
  return true;
}
