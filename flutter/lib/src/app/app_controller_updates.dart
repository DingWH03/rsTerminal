part of 'app_controller.dart';

/// GitHub release update checks for the main application.
extension AppControllerUpdatesExtension on AppController {
  Future<UpdateCheckResult> checkForUpdates() {
    if (appVersion.trim().isEmpty) {
      return Future.value(
        const UpdateCheckResult.failed('Invalid current version'),
      );
    }
    return UpdateChecker.check(currentVersion: appVersion);
  }
}
