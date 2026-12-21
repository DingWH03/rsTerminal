import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';

/// Compact chooser for the remembered text file open target.
Future<String?> chooseTextOpenMode(
  BuildContext context,
  AppController controller,
  String name,
) async {
  final l10n = controller.l10n;
  final current = controller.prefs.textOpenMode;
  final base = name.split(RegExp(r'[/\\]')).last;
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      Widget option(String mode, IconData icon, String title, String subtitle) {
        final selected = current == mode;
        return ListTile(
          dense: true,
          leading: Icon(icon, size: 19, color: scheme.primary),
          title: Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
          subtitle: Text(subtitle, style: const TextStyle(fontSize: 10.5)),
          trailing: selected
              ? Icon(Icons.check, size: 17, color: scheme.primary)
              : null,
          onTap: () => Navigator.pop(ctx, mode),
        );
      }

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                child: Text(
                  '${l10n.t('open_with')} · $base',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              option(
                'internal',
                Icons.edit_document,
                l10n.t('open_internal_editor'),
                l10n.t('open_internal_editor_desc'),
              ),
              option(
                'external',
                Icons.open_in_new,
                l10n.t('open_external_app'),
                l10n.t('open_external_app_desc'),
              ),
            ],
          ),
        ),
      );
    },
  );
}
