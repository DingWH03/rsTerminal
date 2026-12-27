import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

bool _registered = false;

/// Registers bundled license/notice assets with Flutter's license registry so
/// Settings → About → Open-source licenses can show them offline.
void registerBundledLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    for (final entry in const [
      ('RsTerminal', 'assets/licenses/LICENSE'),
      (
        'RsTerminal third-party notices',
        'assets/licenses/THIRD_PARTY_NOTICES.md',
      ),
      ('DejaVu Sans Mono', 'assets/licenses/DejaVu-LICENSE.txt'),
      ('Noto Sans CJK SC (OFL 1.1)', 'assets/licenses/NotoSansCJK-OFL.txt'),
      ('7-Zip Extra (LGPL 2.1+)', 'assets/licenses/LGPL-2.1-or-later.txt'),
      ('7-Zip Extra distribution terms', 'assets/licenses/7zip-LICENSE.txt'),
      ('btleplug Android', 'assets/licenses/btleplug-LICENSE.md'),
    ]) {
      final text = await rootBundle.loadString(entry.$2);
      yield LicenseEntryWithLineBreaks([entry.$1], text);
    }
  });
}
