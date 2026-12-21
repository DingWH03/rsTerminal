part of '../settings_page.dart';

class _ShortcutsSettings extends StatelessWidget {
  const _ShortcutsSettings({
    required this.controller,
    required this.scopes,
  });

  final AppController controller;
  final List<ShortcutScope> scopes;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final registry = AppShortcutRegistry.instance;
    return ListView(
      children: [
        SectionCard(
          title: l10n.t('shortcut_section'),
          subtitle: l10n.t('shortcut_section_hint'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final scope in scopes) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                  child: Text(
                    l10n.t('shortcut_group_${scope.name}'),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                for (final definition in AppShortcutRegistry.definitions.where(
                  (d) => d.scope == scope,
                ))
                  _ShortcutRow(
                    label: l10n.t(definition.labelKey),
                    value: registry.currentLabel(definition.action),
                    customized: registry.isCustomized(definition.action),
                    disabledLabel: l10n.t('shortcut_disabled'),
                    onTap: () => _editShortcut(context, definition),
                  ),
              ],
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => unawaited(controller.resetAllShortcuts()),
                  icon: const Icon(Icons.restart_alt, size: 16),
                  label: Text(l10n.t('shortcut_reset_all')),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _editShortcut(
    BuildContext context,
    ShortcutActionDefinition definition,
  ) async {
    ShortcutChord? captured;
    String? conflictLabelKey;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          final l10n = controller.l10n;
          final registry = AppShortcutRegistry.instance;
          final current = registry.currentLabel(definition.action);
          final shown =
              captured?.format() ??
              (current.isEmpty ? l10n.t('shortcut_disabled') : current);
          return AlertDialog(
            title: Text(
              l10n.t('shortcut_edit_title', {
                'name': l10n.t(definition.labelKey),
              }),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.t('shortcut_record_hint'),
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Focus(
                  autofocus: true,
                  onKeyEvent: (node, event) {
                    if (event is! KeyDownEvent) return KeyEventResult.ignored;
                    if (ShortcutChord.isModifierOnly(event.logicalKey)) {
                      return KeyEventResult.handled;
                    }
                    final chord = ShortcutChord.capture(
                      event.logicalKey,
                      HardwareKeyboard.instance,
                    );
                    final formatted = chord.format();
                    final conflict = AppShortcutRegistry.definitions
                        .where(
                          (other) =>
                              other.action != definition.action &&
                              (other.scope == definition.scope ||
                                  other.scope == ShortcutScope.global ||
                                  definition.scope == ShortcutScope.global) &&
                              registry
                                  .currentChords(other.action)
                                  .any((c) => c.format() == formatted),
                        )
                        .firstOrNull;
                    setState(() {
                      captured = chord;
                      conflictLabelKey = conflict?.labelKey;
                    });
                    return KeyEventResult.handled;
                  },
                  child: Container(
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest
                          .withValues(alpha: .55),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: conflictLabelKey != null
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    child: Text(
                      captured == null && current.isNotEmpty
                          ? '${l10n.t('shortcut_press_keys')}  ·  $shown'
                          : shown,
                      style: const TextStyle(
                        fontFamily: 'RsTerminalMono',
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ),
                if (conflictLabelKey != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      l10n.t('shortcut_conflict', {
                        'name': l10n.t(conflictLabelKey!),
                      }),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.t('cancel')),
              ),
              TextButton(
                onPressed: () {
                  unawaited(controller.resetShortcut(definition.action));
                  Navigator.pop(context);
                },
                child: Text(l10n.t('shortcut_reset_default')),
              ),
              TextButton(
                onPressed: () {
                  unawaited(controller.setShortcut(definition.action, ''));
                  Navigator.pop(context);
                },
                child: Text(l10n.t('shortcut_disable')),
              ),
              FilledButton(
                onPressed: captured == null || conflictLabelKey != null
                    ? null
                    : () {
                        unawaited(
                          controller.setShortcut(
                            definition.action,
                            captured!.format(),
                          ),
                        );
                        Navigator.pop(context);
                      },
                child: Text(l10n.t('save')),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    required this.label,
    required this.value,
    required this.customized,
    required this.disabledLabel,
    required this.onTap,
  });

  final String label;
  final String value;
  final bool customized;
  final String disabledLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                value.isEmpty ? disabledLabel : value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 11.5,
                  fontFamily: 'RsTerminalMono',
                  color: value.isEmpty
                      ? scheme.onSurfaceVariant
                      : customized
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                  fontWeight: customized ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.edit_outlined, size: 15, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
