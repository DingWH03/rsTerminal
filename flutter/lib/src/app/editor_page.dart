import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../features/files/text_editor_workspace.dart';
import '../features/settings/settings_page.dart';
import 'app.dart';
import 'editor_chrome.dart';

/// Full-page web companion for the standalone desktop editor window.
class WebEditorPage extends StatelessWidget {
  const WebEditorPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    void openSettings() => unawaited(openEditorSettings(context));
    final workspace = Stack(
      fit: StackFit.expand,
      children: [
        const TextEditorWorkspace(),
        if (!controller.editorVisible)
          ColoredBox(
            color: scheme.surface,
            child: Center(
              child: controller.editorInitialized
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.description_outlined,
                          size: 36,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          l10n.t('editor_empty_title'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          l10n.t('editor_empty_hint'),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    )
                  : const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
            ),
          ),
      ],
    );
    return Scaffold(
      body: SafeArea(
        child: EditorShortcutLayer(
          controller: controller,
          onOpenSettings: openSettings,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              EditorTitleBar(
                controller: controller,
                l10n: l10n,
                onOpenSettings: (tab) =>
                    unawaited(openEditorSettings(context, tab: tab)),
              ),
              Expanded(child: workspace),
            ],
          ),
        ),
      ),
    );
  }
}
