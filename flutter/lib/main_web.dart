import 'package:material_ui/material_ui.dart';

import 'src/app/app.dart';
import 'src/app/app_controller.dart';
import 'src/app/bridge.dart';
import 'src/app/l10n.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _WebBootGate());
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
      final bootstrap = await bridge.bootstrap();
      final l10n = await L10n.load(bootstrap.prefs.language);
      final controller = AppController(
        bridge: bridge,
        bootstrap: bootstrap,
        l10n: l10n,
        editorUiHost: true,
        managesOpenJobs: true,
        runtimeTicker: true,
      );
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
      return AppScope(controller: controller, child: const RsTermApp());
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
