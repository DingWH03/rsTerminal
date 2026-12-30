import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;

import 'app_controller.dart';
import 'app_log.dart';
import 'editor_ipc.dart';
import 'l10n.dart';
import '../shared/widgets.dart';
import 'shell.dart';
import 'theme.dart';
import 'window_chrome.dart';

export 'app_controller.dart';

class AppScope extends InheritedNotifier<AppController> {
  const AppScope({
    super.key,
    required AppController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope missing');
    return scope!.notifier!;
  }

  static L10n l10n(BuildContext context) => of(context).l10n;
}

/// Shared Material application shell for the main app and standalone editor.
///
/// Keeps theme, locale and localization delegates in one place so both
/// processes render identical Material 3 surfaces.
class RsTermMaterialApp extends StatelessWidget {
  const RsTermMaterialApp({
    super.key,
    required this.title,
    required this.themeMode,
    required this.isZh,
    required this.home,
    this.builder,
  });

  final String title;
  final ThemeMode themeMode;
  final bool isZh;
  final Widget home;
  final TransitionBuilder? builder;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: title,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(brightness: Brightness.light),
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      themeMode: themeMode,
      locale: isZh ? const Locale('zh') : const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('zh')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: home,
      builder: builder,
    );
  }
}

class RsTermApp extends StatefulWidget {
  const RsTermApp({super.key});

  @override
  State<RsTermApp> createState() => _RsTermAppState();
}

class _RsTermAppState extends State<RsTermApp> with WidgetsBindingObserver {
  AppLifecycleListener? _lifecycle;
  bool _didInitialBackgroundSync = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    desktopWindow.addListener(_onDesktopWindowChanged);
    _lifecycle = AppLifecycleListener(onExitRequested: _onExitRequested);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInitialBackgroundSync) {
      _didInitialBackgroundSync = true;
      _syncAppBackground();
    }
  }

  @override
  void dispose() {
    desktopWindow.removeListener(_onDesktopWindowChanged);
    WidgetsBinding.instance.removeObserver(this);
    _lifecycle?.dispose();
    super.dispose();
  }

  void _onDesktopWindowChanged() {
    if (mounted) _syncAppBackground();
  }

  void _syncAppBackground() {
    if (!mounted) return;
    final state = WidgetsBinding.instance.lifecycleState;
    final lifecycleBackground =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    final desktopBackground =
        desktopWindow.active && desktopWindow.isBackground;
    AppScope.of(context)
        .setAppBackground(lifecycleBackground || desktopBackground);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncAppBackground();
  }

  Future<AppExitResponse> _onExitRequested() async {
    final controller = AppScope.of(context);
    if (controller.sessions.isNotEmpty) {
      final l10n = controller.l10n;
      final ok = await confirm(
        context,
        title: l10n.t('quit_with_sessions_title'),
        message: l10n.t('quit_with_sessions_body', {
          'count': controller.sessions.length,
        }),
        confirmLabel: l10n.t('quit_with_sessions_confirm'),
        danger: true,
      );
      if (!ok) return AppExitResponse.cancel;
    }
    if (!await controller.requestCloseDocumentsForSession(null)) {
      AppLog.info('exit cancelled while closing editor documents', target: 'rsterm::window');
      return AppExitResponse.cancel;
    }
    try {
      await EditorIpcServer.instance.stop().timeout(const Duration(seconds: 2));
    } catch (e) {
      AppLog.warn('editor IPC stop failed during exit: $e', target: 'rsterm::editor');
    }
    return AppExitResponse.exit;
  }

  Widget _buildScaledApp(BuildContext context, Widget? child) {
    final media = MediaQuery.of(context);
    final clamped = media.copyWith(
      textScaler: media.textScaler.clamp(
        minScaleFactor: 0.8,
        maxScaleFactor: 2.0,
      ),
    );
    final content = child ?? const SizedBox.shrink();
    if (!desktopWindow.active) {
      return MediaQuery(data: clamped, child: content);
    }
    final actual = media.size;
    final scale = math.min(
      1.0,
      math.min(
        actual.width / kDesktopMinWidth,
        actual.height / kDesktopMinHeight,
      ),
    );
    if (scale >= 0.999) {
      return MediaQuery(data: clamped, child: content);
    }
    final logical = Size(actual.width / scale, actual.height / scale);
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: logical.width,
        maxWidth: logical.width,
        minHeight: logical.height,
        maxHeight: logical.height,
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.topLeft,
          child: MediaQuery(
            data: clamped.copyWith(size: logical),
            child: SizedBox(
              width: logical.width,
              height: logical.height,
              child: content,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    return RsTermMaterialApp(
      title: controller.l10n.t('app_title'),
      themeMode: controller.themeMode,
      isZh: controller.l10n.isZh,
      builder: _buildScaledApp,
      home: const RootShell(),
    );
  }
}
