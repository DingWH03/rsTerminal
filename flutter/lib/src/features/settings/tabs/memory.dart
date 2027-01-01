part of '../settings_page.dart';

class _MemorySettings extends StatefulWidget {
  const _MemorySettings({required this.controller});
  final AppController controller;

  @override
  State<_MemorySettings> createState() => _MemorySettingsState();
}

class _MemorySettingsState extends State<_MemorySettings> {
  MemoryDiagnosticsData? _data;
  bool _loading = false;
  String? _error;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.controller.bridge.memoryDiagnostics();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    if (_data == null && _loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 10),
            Text(l10n.t('memory_loading')),
          ],
        ),
      );
    }
    if (_data == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppMessageBanner(
                message: l10n.t('memory_error'),
                icon: Icons.memory_outlined,
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(l10n.t('memory_retry')),
              ),
            ],
          ),
        ),
      );
    }
    final data = _data!;
    final int rss = data.processRssBytes.toInt();
    final int accounted = data.accountedBytes.toInt();
    final int engineAccounted = data.engineAccountedBytes.toInt();
    return ListView(
      key: const ValueKey('memory-diagnostics-scroll'),
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            l10n.t('memory_intro'),
            style: TextStyle(
              fontSize: 11.5,
              height: 1.35,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        if (_error != null) ...[
          AppMessageBanner(message: _error!, icon: Icons.warning_amber),
          appSectionGap,
        ],
        AppSection(
          title: l10n.t('memory_overview'),
          icon: Icons.dashboard_outlined,
          trailing: IconButton(
            tooltip: l10n.t('memory_refresh'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh, size: 19),
            visualDensity: VisualDensity.compact,
          ),
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: Column(
            children: [
              AppInfoRow(
                label: l10n.t('memory_sampled_at'),
                value: _formatTimestamp(data.capturedAtMs.toInt()),
              ),
              AppInfoRow(
                label: l10n.t('memory_process_rss'),
                value: data.rssAvailable && rss > 0
                    ? _formatBytes(rss)
                    : l10n.t('memory_rss_unavailable'),
              ),
              AppInfoRow(
                label: l10n.t('memory_accounted'),
                value: _formatBytes(accounted),
              ),
              AppInfoRow(
                label: l10n.t('memory_engine_accounted'),
                value: _formatBytes(engineAccounted),
              ),
              AppInfoRow(
                label: l10n.t('memory_sessions_label'),
                value: l10n.t('memory_sessions_breakdown', {
                  'total': data.sessions,
                  'terminals': data.terminalSessions,
                  'files': data.fileSessions,
                }),
              ),
              const SizedBox(height: 6),
              AppMessageBanner(
                message: l10n.t('memory_note_estimate'),
                error: false,
                icon: Icons.info_outline,
              ),
            ],
          ),
        ),
        appSectionGap,
        AppSection(
          title: l10n.t('memory_terminal'),
          icon: Icons.terminal_outlined,
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: Column(
            children: [
              AppInfoRow(
                label: l10n.t('memory_scrollback_lines'),
                value:
                    '${_formatCount(data.scrollbackLines.toInt())} ${l10n.t('memory_unit_lines')}',
              ),
              AppInfoRow(
                label: l10n.t('memory_scrollback_bytes'),
                value: _formatBytes(data.scrollbackBytes.toInt()),
              ),
              AppInfoRow(
                label: l10n.t('memory_image_bytes'),
                value: _formatBytes(data.imageBytes.toInt()),
              ),
              _MemoryBudgetRow(
                label: l10n.t('memory_image_budget'),
                used: data.imageBudgetUsed.toInt(),
                limit: data.imageBudgetLimit.toInt(),
                valueText:
                    '${_formatBytes(data.imageBudgetUsed.toInt())} / ${_formatBytes(data.imageBudgetLimit.toInt())}',
              ),
              AppInfoRow(
                label: l10n.t('memory_row_cache'),
                value:
                    '${_formatCount(data.rowCacheCells.toInt())} ${l10n.t('memory_unit_cells')} · ${_formatBytes(data.rowCacheBytes.toInt())}',
              ),
              AppInfoRow(
                label: l10n.t('memory_frame_cache'),
                value:
                    '${_formatCount(data.frameCacheCells.toInt())} ${l10n.t('memory_unit_cells')} · ${_formatBytes(data.frameCacheBytes.toInt())}',
              ),
              AppInfoRow(
                label: l10n.t('memory_frames'),
                value: '${data.cachedFrames} / ${data.publishedFrames}',
              ),
              const SizedBox(height: 6),
              AppMessageBanner(
                message: l10n.t('memory_terminal_note'),
                error: false,
                icon: Icons.history,
              ),
            ],
          ),
        ),
        appSectionGap,
        AppSection(
          title: l10n.t('memory_files_editor'),
          icon: Icons.folder_open_outlined,
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: Column(
            children: [
              AppInfoRow(
                label: l10n.t('memory_file_entries'),
                value:
                    '${_formatCount(data.fileListingEntries.toInt())} ${l10n.t('memory_unit_entries')} · ${_formatBytes(data.fileListingBytes.toInt())}',
              ),
              AppInfoRow(
                label: l10n.t('memory_autocomplete'),
                value:
                    '${_formatCount(data.pathAutocompleteEntries.toInt())} ${l10n.t('memory_unit_entries')} · ${_formatBytes(data.pathAutocompleteBytes.toInt())}',
              ),
              AppInfoRow(
                label: l10n.t('memory_text_docs'),
                value:
                    '${data.openTextDocuments} ${l10n.t('memory_unit_docs')} / ${data.textPages} ${l10n.t('memory_unit_pages')}',
              ),
              AppInfoRow(
                label: l10n.t('memory_text_content'),
                value: _formatBytes(data.textContentBytes.toInt()),
              ),
              AppInfoRow(
                label: l10n.t('memory_text_search'),
                value:
                    '${_formatCount(data.textSearchCacheMatches.toInt())} ${l10n.t('memory_unit_matches')} · ${_formatBytes(data.textSearchCacheBytes.toInt())}',
              ),
              const SizedBox(height: 6),
              AppMessageBanner(
                message: l10n.t('memory_files_note'),
                error: false,
                icon: Icons.edit_document,
              ),
            ],
          ),
        ),
        appSectionGap,
        AppSection(
          title: l10n.t('memory_connections'),
          icon: Icons.compare_arrows,
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: Column(
            children: [
              AppInfoRow(
                label: l10n.t('memory_connection_count'),
                value: '${data.activeConnections}',
              ),
              AppInfoRow(
                label: l10n.t('memory_queue_capacity'),
                value:
                    '${_formatCount(data.connectionQueueCapacity.toInt())} ${l10n.t('memory_unit_events')}',
              ),
              AppInfoRow(
                label: l10n.t('memory_queue_buffered'),
                value:
                    '${_formatCount(data.connectionQueuedEvents.toInt())} ${l10n.t('memory_unit_events')} · ${_formatBytes(data.connectionQueuedBytes.toInt())}',
              ),
              AppInfoRow(
                label: l10n.t('memory_queue_pending'),
                value:
                    '${_formatCount(data.connectionPendingEvents.toInt())} ${l10n.t('memory_unit_events')} · ${_formatBytes(data.connectionPendingBytes.toInt())}',
              ),
              const SizedBox(height: 6),
              AppMessageBanner(
                message: l10n.t('memory_connections_note'),
                error: false,
                icon: Icons.speed,
              ),
            ],
          ),
        ),
        if (data.webCacheAvailable) ...[
          appSectionGap,
          AppSection(
            title: l10n.t('memory_web_cache'),
            icon: Icons.dns_outlined,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Column(
              children: [
                AppInfoRow(
                  label: l10n.t('memory_web_frames'),
                  value:
                      '${data.webFrameCacheEntries} · ${_formatBytes(data.webFrameCacheBytes.toInt())}',
                ),
                _MemoryBudgetRow(
                  label: l10n.t('memory_web_frame_budget'),
                  used: data.webFrameCacheBytes.toInt(),
                  limit: data.webFrameCacheLimit.toInt(),
                  valueText:
                      '${_formatBytes(data.webFrameCacheBytes.toInt())} / ${_formatBytes(data.webFrameCacheLimit.toInt())}',
                ),
                AppInfoRow(
                  label: l10n.t('memory_web_projections'),
                  value:
                      '${data.webSessionEntries} / ${data.webTerminalFilesEntries} / ${data.webFilesFrameEntries} / ${data.webMonitorEntries}',
                ),
                AppInfoRow(
                  label: l10n.t('memory_web_clients'),
                  value: '${data.webClientCursors}',
                ),
                AppInfoRow(
                  label: l10n.t('memory_web_events'),
                  value: '${data.webCachedTextEvents}',
                ),
                const SizedBox(height: 6),
                AppMessageBanner(
                  message: l10n.t('memory_web_note'),
                  error: false,
                  icon: Icons.info_outline,
                ),
              ],
            ),
          ),
        ],
        appSectionGap,
        AppSection(
          title: l10n.t('memory_client_cache'),
          icon: Icons.devices_outlined,
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: Column(
            children: [
              _MemoryBudgetRow(
                label: l10n.t('memory_client_images'),
                used: TerminalImagePixelBudget.usedPixels,
                limit: TerminalImagePixelBudget.maxPixels,
                valueText:
                    '${_formatCount(TerminalImagePixelBudget.usedPixels)} / ${_formatCount(TerminalImagePixelBudget.maxPixels)} px · ${_formatBytes(TerminalImagePixelBudget.usedPixels * 4)}',
              ),
              _MemoryBudgetRow(
                label: l10n.t('memory_client_glyph'),
                used: ClientMemoryDiagnostics.glyphCacheWeight,
                limit: ClientMemoryDiagnostics.glyphCacheMaxWeight,
                valueText:
                    '${ClientMemoryDiagnostics.glyphCacheEntries} / ${ClientMemoryDiagnostics.glyphCacheMaxEntries} · ${_formatCount(ClientMemoryDiagnostics.glyphCacheWeight)} / ${_formatCount(ClientMemoryDiagnostics.glyphCacheMaxWeight)}',
              ),
              AppInfoRow(
                label: l10n.t('memory_client_task_switcher'),
                value:
                    '${ClientMemoryDiagnostics.taskSwitcherTerminalFrames} / ${ClientMemoryDiagnostics.taskSwitcherFileFrames} · ${ClientMemoryDiagnostics.taskSwitcherSnapshots} ${l10n.t('memory_unit_pages')}',
              ),
              AppInfoRow(
                label: l10n.t('memory_client_task_cells'),
                value:
                    '${_formatCount(ClientMemoryDiagnostics.taskSwitcherTerminalCells)} ${l10n.t('memory_unit_cells')} · ${_formatCount(ClientMemoryDiagnostics.taskSwitcherFileEntries)} ${l10n.t('memory_unit_entries')}',
              ),
              const SizedBox(height: 6),
              AppMessageBanner(
                message: l10n.t('memory_client_note'),
                error: false,
                icon: Icons.info_outline,
              ),
            ],
          ),
        ),
        appSectionGap,
        AppSection(
          title: l10n.t('memory_sessions'),
          icon: Icons.list_alt_outlined,
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 6),
          child: data.sessionDetails.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    l10n.t('memory_sessions_empty'),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (final session in data.sessionDetails)
                      _MemorySessionTile(
                        session: session,
                        l10n: l10n,
                        scheme: scheme,
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _MemoryBudgetRow extends StatelessWidget {
  const _MemoryBudgetRow({
    required this.label,
    required this.used,
    required this.limit,
    required this.valueText,
  });

  final String label;
  final int used;
  final int limit;
  final String valueText;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ratio = limit <= 0 ? 0.0 : (used / limit).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  valueText,
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontSize: 11.5, height: 1.25),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 5,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
        ],
      ),
    );
  }
}

class _MemorySessionTile extends StatelessWidget {
  const _MemorySessionTile({
    required this.session,
    required this.l10n,
    required this.scheme,
  });

  final MemorySessionData session;
  final L10n l10n;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final parts = <String>[];
    final scrollback = session.scrollbackBytes.toInt();
    if (session.scrollbackLines.toInt() > 0) {
      parts.add(
        '${_formatCount(session.scrollbackLines.toInt())} ${l10n.t('memory_unit_lines')} · ${_formatBytes(scrollback)}',
      );
    }
    if (session.imageBytes.toInt() > 0) {
      parts.add(
        '${l10n.t('memory_session_image')} ${_formatBytes(session.imageBytes.toInt())}',
      );
    }
    final cacheBytes =
        session.rowCacheBytes.toInt() + session.frameCacheBytes.toInt();
    if (cacheBytes > 0 || session.publishedFrame) {
      parts.add(
        '${l10n.t('memory_session_cache')} ${_formatBytes(cacheBytes)}${session.publishedFrame ? ' · ${l10n.t('memory_session_published')}' : ''}',
      );
    }
    final queueBytes =
        session.connectionQueueBytes.toInt() +
        session.connectionPendingBytes.toInt();
    if (queueBytes > 0 ||
        session.connectionQueueEvents.toInt() > 0 ||
        session.connectionPendingEvents.toInt() > 0) {
      parts.add(
        '${l10n.t('memory_session_queue')} ${session.connectionQueueEvents.toInt() + session.connectionPendingEvents.toInt()} ${l10n.t('memory_unit_events')} · ${_formatBytes(queueBytes)}',
      );
    }
    if (session.fileListingBytes.toInt() > 0 ||
        session.pathAutocompleteBytes.toInt() > 0) {
      parts.add(
        '${l10n.t('memory_session_files')} ${_formatBytes(session.fileListingBytes.toInt() + session.pathAutocompleteBytes.toInt())}',
      );
    }
    final textBytes =
        session.textContentBytes.toInt() + session.textSearchCacheBytes.toInt();
    if (session.openTextDocuments > 0 || textBytes > 0) {
      parts.add(
        '${l10n.t('memory_session_text')} ${session.openTextDocuments} ${l10n.t('memory_unit_docs')} · ${_formatBytes(textBytes)}',
      );
    }
    if (parts.isEmpty) {
      parts.add('0 B');
    }
    return AppEntityTile(
      flat: true,
      leading: AppIconBadge(
        icon: session.kind == 'terminal'
            ? Icons.terminal_outlined
            : Icons.folder_outlined,
        color: session.kind == 'terminal' ? scheme.primary : scheme.tertiary,
        size: 28,
        iconSize: 15,
      ),
      title: session.name.isEmpty ? session.id : session.name,
      subtitle: parts.join(' · '),
      subtitleSize: 10,
      trailing: Text(
        _formatBytes(session.estimatedBytes.toInt()),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: scheme.onSurfaceVariant,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  if (unit == 0) return '$bytes B';
  return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
}

String _formatCount(int value) {
  final raw = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    if (i > 0 && (raw.length - i) % 3 == 0) buffer.write(',');
    buffer.write(raw[i]);
  }
  return '${value < 0 ? '-' : ''}$buffer';
}

String _formatTimestamp(int millis) {
  if (millis <= 0) return '—';
  final value = DateTime.fromMillisecondsSinceEpoch(millis);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)} '
      '${two(value.hour)}:${two(value.minute)}:${two(value.second)}';
}
