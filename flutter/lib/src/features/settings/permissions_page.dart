import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_tokens.dart';
import '../../app/platform_services.dart';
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
    final statuses = await NativePlatform.instance.requestPermission(type);
    if (!mounted) return;
    setState(() {
      if (statuses.isNotEmpty) _statuses = statuses;
      _busyType = null;
    });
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
      ),
      _PermissionItem(
        type: 'background',
        icon: Icons.battery_saver_outlined,
        title: l10n.t('permissions_background'),
        reason: l10n.t('permissions_background_reason'),
      ),
      _PermissionItem(
        type: 'storage',
        icon: Icons.folder_open_outlined,
        title: l10n.t('permissions_storage'),
        reason: l10n.t('permissions_storage_reason'),
      ),
      _PermissionItem(
        type: 'bluetooth',
        icon: Icons.bluetooth_outlined,
        title: l10n.t('permissions_bluetooth'),
        reason: l10n.t('permissions_bluetooth_reason'),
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
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Card(
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        leading: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: scheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            item.icon,
                            size: 19,
                            color: scheme.onSecondaryContainer,
                          ),
                        ),
                        title: Text(
                          item.title,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            item.reason,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: scheme.onSurfaceVariant,
                            ),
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
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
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
                                  const SizedBox(height: 3),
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
                    ),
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
  });

  final String type;
  final IconData icon;
  final String title;
  final String reason;
}
