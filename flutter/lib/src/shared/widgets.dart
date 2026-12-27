import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/app_icons.dart';
import '../app/app_tokens.dart';

class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    this.title,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.all(12),
    this.child,
  });

  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null || trailing != null) ...[
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (title != null)
                          Text(
                            title!,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (subtitle != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              subtitle!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  ?trailing,
                ],
              ),
              const SizedBox(height: 8),
            ],
            ?child,
          ],
        ),
      ),
    );
  }
}

class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      subtitle!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
    this.action,
    this.dense = false,
  });

  final IconData icon;
  final String title;
  final String? hint;
  final Widget? action;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final box = dense ? 34.0 : 48.0;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(dense ? 12 : 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: box,
              height: box,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: dense ? 18 : 24,
                color: theme.colorScheme.primary,
              ),
            ),
            SizedBox(height: dense ? 6 : 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: dense
                  ? theme.textTheme.titleSmall
                  : theme.textTheme.titleMedium,
            ),
            if (hint != null) ...[
              SizedBox(height: dense ? 2 : 4),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style:
                    (dense
                            ? theme.textTheme.labelSmall
                            : theme.textTheme.bodySmall)
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
            if (action != null) ...[SizedBox(height: dense ? 10 : 18), action!],
          ],
        ),
      ),
    );
  }
}

class LabeledField extends StatelessWidget {
  const LabeledField({
    super.key,
    required this.label,
    required this.child,
    this.hint,
  });

  final String label;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          child,
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                hint!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: .35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

IconData connectionIcon(String type) => AppIcons.connection(type);

Color connectionColor(BuildContext context, String type) {
  final scheme = Theme.of(context).colorScheme;
  final colors = AppColors.of(context);
  return switch (type) {
    'ssh' => colors.info,
    'serial' => colors.warning,
    'ble' => colors.ble,
    'local' => colors.success,
    _ => scheme.primary,
  };
}

String connectionSubtitle(dynamic c) {
  switch (c.connType) {
    case 'ssh':
      return '${c.sshUser ?? 'root'}@${c.sshHost ?? '?'}:${c.sshPort ?? 22}';
    case 'serial':
      return '${c.serialPort ?? '?'} @ ${c.serialBaud ?? 115200} baud';
    case 'ble':
      return '${c.bleDevice ?? '?'}';
    default:
      final shell = c.shell ?? 'default';
      final dir = c.workingDir ?? '~';
      return '$shell · $dir';
  }
}

String formatBytes(Object n) {
  final value = n is BigInt ? n.toDouble() : (n as num).toDouble();
  const kb = 1024;
  const mb = kb * 1024;
  const gb = mb * 1024;
  if (value >= gb) return '${(value / gb).toStringAsFixed(2)} GB';
  if (value >= mb) return '${(value / mb).toStringAsFixed(2)} MB';
  if (value >= kb) return '${(value / kb).toStringAsFixed(1)} KB';
  return '${value.toInt()} B';
}

String formatEpoch(int? seconds) {
  if (seconds == null) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

String formatUptime(int? seconds) {
  if (seconds == null) return '—';
  final d = Duration(seconds: seconds);
  if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h';
  if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
  return '${d.inMinutes}m';
}

String formatPercent(double ratio) =>
    '${(ratio.clamp(0, 1) * 100).toStringAsFixed(0)}%';

String formatRate(num bytesPerSecond) {
  final value = bytesPerSecond < 0 ? 0.0 : bytesPerSecond.toDouble();
  const kb = 1024.0;
  const mb = kb * 1024;
  const gb = mb * 1024;
  if (value >= gb) return '${(value / gb).toStringAsFixed(1)}G/s';
  if (value >= mb) return '${(value / mb).toStringAsFixed(1)}M/s';
  if (value >= kb) return '${(value / kb).toStringAsFixed(0)}K/s';
  return '${value.toStringAsFixed(0)}B/s';
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  String? confirmLabel,
  bool danger = false,
}) async {
  final l10n = AppScope.l10n(context);
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          style: danger
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                )
              : null,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel ?? l10n.t('confirm')),
        ),
      ],
    ),
  );
  return result ?? false;
}

Future<T?> showFormDialog<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  double maxWidth = 560,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: false,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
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
              const SizedBox(height: 8),
              Flexible(child: builder(context)),
            ],
          ),
        ),
      ),
    ),
  );
}

class ScrollableDialogBody extends StatelessWidget {
  const ScrollableDialogBody({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}
