import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'src/app/app.dart';
import 'src/app/app_log.dart';
import 'src/app/bridge.dart';
import 'src/app/editor_page.dart';
import 'src/app/editor_route.dart';
import 'src/app/standalone_editor_page.dart';
import 'src/app/l10n.dart';
import 'src/app/licenses.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerBundledLicenses();
  await _loadBundledCjkFont();
  runApp(const _WebBootGate());
}

Future<void> _loadBundledCjkFont() async {
  try {
    final response = await http.get(
      Uri.base.resolve('/fonts/RsCjkFallback.ttf'),
    );
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) return;
    final bytes = ByteData.sublistView(response.bodyBytes);
    await (FontLoader('RsCjkFallback')..addFont(Future.value(bytes))).load();
  } catch (_) {
    // Fall back to the engine's built-in font fallback service.
  }
}

class _WebBootGate extends StatefulWidget {
  const _WebBootGate();

  @override
  State<_WebBootGate> createState() => _WebBootGateState();
}

class _WebBootGateState extends State<_WebBootGate> {
  AppController? _controller;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _connect();
  }

  Future<void> _connect() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bridge = Bridge();
      AppLog.configure(
        sink: (level, target, message) {
          bridge.logMessage(
            level: level.name,
            target: target,
            message: message,
          );
        },
      );
      AppLog.installFlutterErrorHandlers();
      AppLog.info('web application starting');
      await bridge.authenticate();
      final bootstrap = await bridge.bootstrap();
      final l10n = await L10n.load(bootstrap.prefs.language);
      final editorPage = isEditorPageRoute(Uri.base);
      final controller = AppController(
        bridge: bridge,
        bootstrap: bootstrap,
        l10n: l10n,
        editorUiHost: editorPage,
        managesOpenJobs: !editorPage,
        runtimeTicker: true,
      );
      if (editorPage) {
        final initialFocus =
            Uri.base.queryParameters['edit'] ?? takeStandaloneEditorFocus();
        if (initialFocus != null) {
          controller.focusEditorDocument(initialFocus);
          clearStandaloneEditorFocus(initialFocus);
        }
        controller.startEditorWindowSync();
        registerStandaloneEditorLifecycle(
          onFocus: (editId) {
            controller.focusEditorDocument(editId);
            clearStandaloneEditorFocus(editId);
          },
          onPageHide: () => controller.closeEditorDocumentsBestEffort(),
        );
      } else {
        controller.onOpenStandaloneEditor = (editId) {
          if (!openStandaloneEditorPage(editId: editId)) {
            controller.reportError(controller.l10n.t('editor_popup_blocked'));
          }
        };
      }
      if (!mounted) {
        controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller != null) {
      final editorPage = isEditorPageRoute(Uri.base);
      final app = editorPage
          ? RsTermMaterialApp(
              title: controller.l10n.t('editor_window_title'),
              themeMode: controller.themeMode,
              isZh: controller.l10n.isZh,
              home: const WebEditorPage(),
            )
          : const RsTermApp();
      return AppScope(controller: controller, child: app);
    }
    return RsTermMaterialApp(
      title: 'RsTerminal',
      themeMode: ThemeMode.dark,
      isZh: false,
      home: Scaffold(
        body: Center(
          child: _loading
              ? const CircularProgressIndicator()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.cloud_off_outlined, size: 36),
                    const SizedBox(height: 10),
                    const Text('Could not connect to RsTerminal server'),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: Text(
                        '$_error',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _connect,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
