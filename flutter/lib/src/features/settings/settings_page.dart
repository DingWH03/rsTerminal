import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_tokens.dart';
import '../../app/l10n.dart';
import '../../app/client_memory_stats.dart';
import '../../app/diagnostics.dart';
import '../../app/licenses.dart';
import '../../rust/api/types.dart';
import '../../app/app_shortcuts.dart';
import '../../app/editor_ipc.dart';
import '../../app/platform_info.dart';
import '../../app/platform_services.dart';
import '../../app/window_chrome.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/ui.dart';
import '../../shared/widgets.dart';
import '../terminal/terminal_image_budget.dart';
import 'permissions_page.dart';
import 'profile_editor.dart';
import 'database_encryption.dart';
import 'ssh_key_manager.dart';
import 'user_editor.dart';

part 'tabs/general.dart';
part 'tabs/appearance.dart';
part 'tabs/shortcuts.dart';
part 'tabs/terminal.dart';
part 'tabs/users.dart';
part 'tabs/about.dart';
part 'tabs/editor.dart';
part 'tabs/memory.dart';

enum SettingsTab { general, appearance, shortcuts, terminal, users, about }

enum _SettingsSubpage { memory }

enum SettingsHost { main, editor }

Future<void> openSettings(
  BuildContext context, {
  SettingsTab tab = SettingsTab.general,
}) async {
  await showDialog<void>(
    context: context,
    builder: (context) => _SettingsDialog(initialTab: tab),
  );
}

Future<void> openEditorSettings(
  BuildContext context, {
  SettingsTab tab = SettingsTab.general,
}) async {
  await showDialog<void>(
    context: context,
    builder: (context) =>
        _SettingsDialog(initialTab: tab, host: SettingsHost.editor),
  );
}

Future<void> _openEditorSubprogramSettings(BuildContext context) async {
  if (desktopWindow.platformSupported) {
    await EditorIpcServer.instance.showSettings();
  } else if (context.mounted) {
    await openEditorSettings(context);
  }
}

Future<void> showAbout(BuildContext context) async {
  await openSettings(context, tab: SettingsTab.about);
}

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog({
    required this.initialTab,
    this.host = SettingsHost.main,
  });
  final SettingsTab initialTab;
  final SettingsHost host;

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  late SettingsTab _tab = widget.initialTab;
  _SettingsSubpage? _subpage;

  void _selectTab(SettingsTab tab) {
    setState(() {
      _tab = tab;
      _subpage = null;
    });
  }

  void _openSubpage(_SettingsSubpage subpage) {
    setState(() => _subpage = subpage);
  }

  void _closeSubpage() {
    setState(() => _subpage = null);
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final editorHost = widget.host == SettingsHost.editor;
    final items = editorHost
        ? [
            (
              SettingsTab.general,
              Icons.edit_document,
              l10n.t('settings_tab_editor'),
            ),
            (
              SettingsTab.shortcuts,
              Icons.keyboard_outlined,
              l10n.t('settings_tab_shortcuts'),
            ),
            (SettingsTab.about, Icons.info_outline, l10n.t('menu_about')),
          ]
        : [
            (SettingsTab.general, Icons.tune, l10n.t('settings_tab_general')),
            (
              SettingsTab.appearance,
              Icons.palette_outlined,
              l10n.t('settings_tab_appearance'),
            ),
            (
              SettingsTab.shortcuts,
              Icons.keyboard_outlined,
              l10n.t('settings_tab_shortcuts'),
            ),
            (
              SettingsTab.terminal,
              Icons.terminal_outlined,
              l10n.t('settings_tab_terminal'),
            ),
            (
              SettingsTab.users,
              Icons.people_outline,
              l10n.t('settings_tab_users'),
            ),
            (SettingsTab.about, Icons.info_outline, l10n.t('menu_about')),
          ];
    final screen = MediaQuery.sizeOf(context);
    final selectedIndex = items.indexWhere((e) => e.$1 == _tab);
    final subpageTitle = switch (_subpage) {
      _SettingsSubpage.memory => l10n.t('memory_diagnostics_title'),
      null => null,
    };
    final header = Container(
      padding: EdgeInsets.fromLTRB(_subpage == null ? 14 : 4, 6, 6, 6),
      child: Row(
        children: [
          if (_subpage != null)
            IconButton(
              key: const ValueKey('settings-subpage-back'),
              tooltip: l10n.t('back'),
              onPressed: _closeSubpage,
              icon: const Icon(Icons.arrow_back),
            ),
          Expanded(
            child: Text(
              subpageTitle ?? items[selectedIndex].$3,
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: _body(context, controller, _tab, widget.host),
    );

    final scheme = Theme.of(context).colorScheme;
    if (screen.width < 640) {
      return Dialog(
        insetPadding: const EdgeInsets.all(8),
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.large),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .7)),
        ),
        child: SizedBox(
          width: screen.width - 16,
          height: math.min(720, screen.height - 16),
          child: Column(
            children: [
              header,
              const Divider(height: 1),
              Expanded(child: content),
              if (_subpage == null) ...[
                const Divider(height: 1),
                SafeArea(
                  top: false,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    child: Row(
                      children: [
                        for (final item in items)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 1,
                              ),
                              child: _SettingsNavItem(
                                icon: item.$2,
                                label: item.$3,
                                selected: item.$1 == _tab,
                                compact: true,
                                onTap: () => _selectTab(item.$1),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.large),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .7)),
      ),
      child: SizedBox(
        width: math.min(820, screen.width - 24),
        height: math.min(620, screen.height - 24),
        child: Row(
          children: [
            Container(
              width: 96,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
                children: [
                  for (final item in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: _SettingsNavItem(
                        icon: item.$2,
                        label: item.$3,
                        selected: item.$1 == _tab && _subpage == null,
                        onTap: () => _selectTab(item.$1),
                      ),
                    ),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  header,
                  const Divider(height: 1),
                  Expanded(child: content),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AppController controller,
    SettingsTab tab,
    SettingsHost host,
  ) {
    switch (_subpage) {
      case _SettingsSubpage.memory:
        return _MemorySettings(controller: controller);
      case null:
        break;
    }
    if (host == SettingsHost.editor) {
      switch (tab) {
        case SettingsTab.general:
          return _EditorSettingsTab(controller: controller);
        case SettingsTab.shortcuts:
          return _ShortcutsSettings(
            controller: controller,
            scopes: const [ShortcutScope.editor],
          );
        case SettingsTab.about:
          return _AboutSettings(controller: controller);
        case SettingsTab.appearance:
        case SettingsTab.terminal:
        case SettingsTab.users:
          return const SizedBox.shrink();
      }
    }
    switch (tab) {
      case SettingsTab.general:
        return _GeneralSettings(controller: controller);
      case SettingsTab.appearance:
        return _AppearanceSettings(controller: controller);
      case SettingsTab.shortcuts:
        return _ShortcutsSettings(
          controller: controller,
          scopes: const [
            ShortcutScope.global,
            ShortcutScope.terminal,
            ShortcutScope.files,
          ],
        );
      case SettingsTab.terminal:
        return _TerminalSettings(controller: controller);
      case SettingsTab.users:
        return _UsersSettings(controller: controller);
      case SettingsTab.about:
        return _AboutSettings(
          controller: controller,
          onOpenMemory: () => _openSubpage(_SettingsSubpage.memory),
        );
    }
  }
}

class _SettingsNavItem extends StatelessWidget {
  const _SettingsNavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Material(
          color: selected ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 3,
                vertical: compact ? 5 : 8,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: compact ? 19 : 21, color: foreground),
                  SizedBox(height: compact ? 2 : 4),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: compact ? 9.5 : 11,
                      height: 1.1,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: foreground,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
