# Third-Party Notices

RsTerminal itself is licensed under the MIT License (see [LICENSE](LICENSE)).
This file lists third-party components and assets that are redistributed in
source form or in release packages, together with their licenses. The links
below point to the license assets bundled beside this notice in
`assets/licenses/`.

## Bundled fonts and web assets

| Component | Location | License | License text |
|-----------|----------|---------|--------------|
| DejaVu Sans Mono (Regular, Bold, Oblique, BoldOblique) | `assets/fonts/DejaVuSansMono*.ttf` | Bitstream Vera License / DejaVu changes in public domain | [DejaVu-LICENSE.txt](DejaVu-LICENSE.txt) |
| Noto Sans CJK SC (bundled as `RsCjkFallback.ttf`) | `flutter/web/fonts/RsCjkFallback.ttf` | SIL Open Font License 1.1 | [NotoSansCJK-OFL.txt](NotoSansCJK-OFL.txt) |

## Packaging and platform components

| Component | Location | License | License text |
|-----------|----------|---------|--------------|
| 7-Zip Extra 9.20 SFX module (`7zS.sfx`) | `third_party/7zip-sfx/7zS.sfx` | GNU LGPL 2.1 or later; copyright/distribution terms in `License.txt` | [7zip-LICENSE.txt](7zip-LICENSE.txt), [LGPL-2.1-or-later.txt](LGPL-2.1-or-later.txt) |
| btleplug Android Java sources (v0.13.7) | `third_party/btleplug-android/` | BSD-3-Clause; forked Rumble parts under MIT/Apache-2.0 | [btleplug-LICENSE.md](btleplug-LICENSE.md) |

The 7-Zip SFX module source is available from
<https://www.7-zip.org/a/7z920_extra.7z>. btleplug upstream is at
<https://github.com/deviceplug/btleplug>.

## Rust crates and Flutter/Dart packages

Rust crate dependencies are resolved in `Cargo.lock`; their license metadata is
checked in CI by `cargo-deny` (see `deny.toml`). Flutter and Dart package
licenses are recorded in the generated Flutter `NOTICES` asset included in the
application bundle. Run `cargo metadata` or `flutter pub deps` for the exact
dependency versions in a given build.
