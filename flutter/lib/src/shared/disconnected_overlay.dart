import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../rust/api/types.dart';

/// Terminal sessions in a terminal (non-busy) disconnected state.
bool isSessionDisconnected(SessionInfo session) =>
    session.kind == 'terminal' &&
    (session.state == 'lost' ||
        session.state == 'error' ||
        session.state == 'closed');

/// Semi-transparent reconnect/close overlay shared by the active-session
/// sidebar row, terminal workspace, and task-switcher card.
class DisconnectedSessionOverlay extends StatelessWidget {
  const DisconnectedSessionOverlay({
    super.key,
    required this.onReconnect,
    required this.onClose,
    this.message,
    this.compact = false,
    this.onSecondaryTapDown,
  });

  final VoidCallback onReconnect;
  final VoidCallback onClose;
  final String? message;
  final bool compact;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    final scheme = Theme.of(context).colorScheme;
    final background = scheme.surfaceContainerHighest.withValues(
      alpha: compact ? .78 : .78,
    );
    final reconnect = _ActionButton(
      keyLabel: 'R',
      label: l10n.t('reconnect'),
      icon: Icons.refresh,
      compact: compact,
      primary: true,
      onTap: onReconnect,
    );
    final close = _ActionButton(
      keyLabel: 'Enter',
      label: l10n.t('close'),
      icon: Icons.close,
      compact: compact,
      onTap: onClose,
    );
    final content = compact
        ? FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [reconnect, const SizedBox(width: 4), close],
            ),
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.link_off, size: 30, color: scheme.onSurfaceVariant),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  (message == null || message!.trim().isEmpty)
                      ? l10n.t('disconnected')
                      : message!.trim(),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [reconnect, close],
              ),
            ],
          );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      onSecondaryTapDown: onSecondaryTapDown,
      child: ColoredBox(
        color: background,
        child: Center(child: content),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.keyLabel,
    required this.label,
    required this.icon,
    required this.compact,
    required this.onTap,
    this.primary = false,
  });

  final String keyLabel;
  final String label;
  final IconData icon;
  final bool compact;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = primary
        ? scheme.primary.withValues(alpha: .14)
        : scheme.onSurface.withValues(alpha: .06);
    final fg = primary ? scheme.primary : scheme.onSurface;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(compact ? 5 : 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 5 : 9,
            vertical: compact ? 4 : 7,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 3 : 5,
                  vertical: compact ? 0.5 : 1.5,
                ),
                decoration: BoxDecoration(
                  color: scheme.surface.withValues(alpha: .72),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: .9),
                  ),
                ),
                child: Text(
                  keyLabel,
                  style: TextStyle(
                    fontSize: compact ? 8.5 : 10,
                    height: 1.1,
                    fontFamily: 'RsTerminalMono',
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              SizedBox(width: compact ? 3 : 5),
              Icon(icon, size: compact ? 12 : 15, color: fg),
              SizedBox(width: compact ? 2 : 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: compact ? 10 : 12,
                  fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
