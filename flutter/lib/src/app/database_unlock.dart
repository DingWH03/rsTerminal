import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';

import '../rust/api/engine.dart';
import 'l10n.dart';
import 'platform_services.dart';
import 'theme.dart';

/// Minimal pre-engine screen shown when the encrypted database needs the
/// user's password (for example after the system key file is unavailable).
class DatabaseUnlockApp extends StatelessWidget {
  const DatabaseUnlockApp({
    super.key,
    required this.l10n,
    required this.onUnlocked,
  });

  final L10n l10n;
  final VoidCallback onUnlocked;

  @override
  Widget build(BuildContext context) {
    final brightness = PlatformDispatcher.instance.platformBrightness;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(brightness: Brightness.light),
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      themeMode: ThemeMode.system,
      home: _DatabaseUnlockPage(
        key: ValueKey(brightness),
        l10n: l10n,
        onUnlocked: onUnlocked,
      ),
    );
  }
}

class _DatabaseUnlockPage extends StatefulWidget {
  const _DatabaseUnlockPage({
    super.key,
    required this.l10n,
    required this.onUnlocked,
  });

  final L10n l10n;
  final VoidCallback onUnlocked;

  @override
  State<_DatabaseUnlockPage> createState() => _DatabaseUnlockPageState();
}

class _DatabaseUnlockPageState extends State<_DatabaseUnlockPage> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_password.text.isEmpty) {
      setState(() => _error = widget.l10n.t('settings_db_password_required'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await unlockDatabase(password: _password.text);
    if (!mounted) return;
    if (result.ok) {
      widget.onUnlocked();
    } else {
      setState(() {
        _busy = false;
        _error = widget.l10n.t('db_unlock_failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.lock_outline, color: scheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.t('db_unlock_title'),
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l10n.t('db_unlock_hint'),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _password,
                    autofocus: true,
                    obscureText: true,
                    enabled: !_busy,
                    onSubmitted: (_) {
                      if (!_busy) _unlock();
                    },
                    decoration: InputDecoration(
                      labelText: l10n.t('settings_db_password_title'),
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _error!,
                        style: TextStyle(color: scheme.error, fontSize: 12),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => NativePlatform.instance.exitApp(),
                        child: Text(l10n.t('db_unlock_quit')),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: _busy ? null : _unlock,
                        child: _busy
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(l10n.t('db_unlock_button')),
                      ),
                    ],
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
