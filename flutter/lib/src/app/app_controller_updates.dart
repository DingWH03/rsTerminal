part of 'app_controller.dart';

/// GitHub release update checks for the main application.
extension AppControllerUpdatesExtension on AppController {
  Future<UpdateInfo?> checkForUpdates({bool throwOnError = false}) {
    if (appVersion.trim().isEmpty) return Future.value(null);
    return UpdateChecker.fetchLatest(
      currentVersion: appVersion,
      throwOnError: throwOnError,
    );
  }
}
