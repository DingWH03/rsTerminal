import 'package:material_ui/material_ui.dart';

/// Shared semantic icon set.
///
/// Navigation uses a consistent rounded family across desktop, mobile and web;
/// `active` selects the filled variant for selected navigation items.
class AppIcons {
  AppIcons._();

  static IconData get home => Icons.home_outlined;
  static IconData get homeActive => Icons.home_rounded;

  static IconData get sessions => Icons.terminal_outlined;
  static IconData get sessionsActive => Icons.terminal_rounded;

  static IconData get connections => Icons.hub_outlined;
  static IconData get connectionsActive => Icons.hub_rounded;

  static IconData get commands => Icons.playlist_play_outlined;
  static IconData get commandsActive => Icons.playlist_play_rounded;

  static IconData get files => Icons.folder_outlined;
  static IconData get filesActive => Icons.folder_rounded;

  static IconData get monitor => Icons.monitor_heart_outlined;
  static IconData get monitorActive => Icons.monitor_heart_rounded;

  static IconData get layersActive => Icons.layers_rounded;

  static IconData connection(String type, {bool active = false}) =>
      switch (type) {
        'ssh' => active ? Icons.dns_rounded : Icons.dns_outlined,
        'serial' =>
          active
              ? Icons.settings_input_component_rounded
              : Icons.settings_input_component_outlined,
        'ble' => active ? Icons.bluetooth_rounded : Icons.bluetooth_outlined,
        'local' => active ? Icons.terminal_rounded : Icons.terminal_outlined,
        _ => active ? Icons.folder_rounded : Icons.folder_outlined,
      };
}
