import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_tokens.dart';
import '../../app/platform_services.dart';
import '../../shared/ui.dart';
import '../../shared/widgets.dart';

class PermissionsPage extends StatefulWidget {
  const PermissionsPage({super.key});

  @override
  State<PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<PermissionsPage>
    with WidgetsBindingObserver {
  Map<String, bool> _statuses = const {};
  bool _loading = true;
  String? _busyType;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    if (!NativePlatform.instance.isAndroid) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final statuses = await NativePlatform.instance.getPermissionStatuses();
    if (!mounted) return;
    setState(() {
      _statuses = statuses;
      _loading = false;
    });
  }

  Future<void> _request(String type) async {
    if (_busyType != null) return;
    setState(() => _busyType = type);
    try {
      final statuses = await NativePlatform.instance.requestPermission(type);
      if (!mounted) return;
      setState(() {
        if (statuses.isNotEmpty) _statuses = statuses;
      });
    } catch (_) {
      if (!mounted) return;
      showAppToast(
        context,
        AppScope.l10n(context).t('permissions_open_settings_failed'),
        kind: AppToastKind.error,
      );
    } finally {
      if (mounted) setState(() => _busyType = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final items = <_PermissionItem>[
      _PermissionItem(
        type: 'notification',
        icon: Icons.notifications_outlined,
        title: l10n.t('permissions_notification'),
        reason: l10n.t('permissions_notification_reason'),
        impact: l10n.t('permissions_notification_impact'),
      ),
      _PermissionItem(
        type: 'background',
        icon: Icons.battery_saver_outlined,
        title: l10n.t('permissions_background'),
        reason: l10n.t('permissions_background_reason'),
        impact: l10n.t('permissions_background_impact'),
      ),
      _PermissionItem(
        type: 'storage',
        icon: Icons.folder_open_outlined,
        title: l10n.t('permissions_storage'),
        reason: l10n.t('permissions_storage_reason'),
        impact: l10n.t('permissions_storage_impact'),
      ),
      _PermissionItem(
        type: 'bluetooth',
        icon: Icons.bluetooth_outlined,
        title: l10n.t('permissions_bluetooth'),
        reason: l10n.t('permissions_bluetooth_reason'),
        impact: l10n.t('permissions_bluetooth_impact'),
      ),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.t('permissions_title')),
        actions: [
          IconButton(
            tooltip: l10n.t('permissions_refresh'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: !NativePlatform.instance.isAndroid
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  l10n.t('permissions_android_only'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                  child: Text(
                    l10n.t('permissions_intro'),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                AppSection(
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    children: [
                      for (final item in items)
                        AppEntityTile(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 7,
                          ),
                          leading: AppIconBadge(
                            icon: item.icon,
                            color: scheme.primary,
                            size: 30,
                            iconSize: 17,
                          ),
                          title: item.title,
                          subtitleWidget: Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.reason,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    height: 1.35,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  item.impact,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    height: 1.35,
                                    color: scheme.onSurfaceVariant.withValues(
                                      alpha: .82,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          trailing: _busyType == item.type
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    StatusPill(
                                      label: _loading
                                          ? l10n.t('loading')
                                          : (_statuses[item.type] == true
                                                ? l10n.t('permissions_granted')
                                                : l10n.t(
                                                    'permissions_not_granted',
                                                  )),
                                      color: _statuses[item.type] == true
                                          ? AppColors.of(context).success
                                          : scheme.error,
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 18,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                          onTap: _loading || _busyType != null
                              ? null
                              : () => _request(item.type),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                AppMessageBanner(
                  message: l10n.t('permissions_footer_note'),
                  error: false,
                  icon: Icons.privacy_tip_outlined,
                ),
              ],
            ),
    );
  }
}

class _PermissionItem {
  const _PermissionItem({
    required this.type,
    required this.icon,
    required this.title,
    required this.reason,
    required this.impact,
  });

  final String type;
  final IconData icon;
  final String title;
  final String reason;
  final String impact;
}
