# Third-Party Notices

RsTerminal itself is licensed under the MIT License (see [LICENSE](LICENSE)).
This file lists third-party components and assets that are redistributed in
source form or in release packages, together with their licenses.

## Bundled fonts and web assets

| Component | Location | License | License text |
|-----------|----------|---------|--------------|
| DejaVu Sans Mono (Regular, Bold, Oblique, BoldOblique) | `flutter/assets/fonts/DejaVuSansMono*.ttf` | Bitstream Vera License / DejaVu changes in public domain | [third_party/licenses/DejaVu-LICENSE.txt](third_party/licenses/DejaVu-LICENSE.txt) |
| Noto Sans CJK SC (bundled as `RsCjkFallback.ttf`) | `flutter/web/fonts/RsCjkFallback.ttf` | SIL Open Font License 1.1 | [third_party/licenses/NotoSansCJK-OFL.txt](third_party/licenses/NotoSansCJK-OFL.txt) |

## Packaging and platform components

| Component | Location | License | License text |
|-----------|----------|---------|--------------|
| 7-Zip Extra 9.20 SFX module (`7zS.sfx`) | `third_party/7zip-sfx/7zS.sfx` | GNU LGPL 2.1 or later; copyright/distribution terms in `License.txt` | [third_party/7zip-sfx/License.txt](third_party/7zip-sfx/License.txt), [third_party/licenses/LGPL-2.1-or-later.txt](third_party/licenses/LGPL-2.1-or-later.txt) |
| btleplug Android Java sources (v0.13.7) | `third_party/btleplug-android/` | BSD-3-Clause; forked Rumble parts under MIT/Apache-2.0 | [third_party/btleplug-android/LICENSE.md](third_party/btleplug-android/LICENSE.md) |

The 7-Zip SFX module source is available from
<https://www.7-zip.org/a/7z920_extra.7z> (verified in
`third_party/7zip-sfx/README.md`). btleplug upstream is at
<https://github.com/deviceplug/btleplug>.

## Rust crates and Flutter/Dart packages

Rust crate dependencies are resolved in `Cargo.lock`; their license metadata is
checked in CI by `cargo-deny` (see `deny.toml`). Flutter and Dart package
licenses are recorded in the generated Flutter `NOTICES` asset included in the
application bundle. Run `cargo metadata` or `flutter pub deps` for the exact
dependency versions in a given build.

## Updating this file

When adding or replacing a bundled non-Cargo asset:

1. Add the license text under `third_party/licenses/` (or beside the component,
   as with `third_party/7zip-sfx/License.txt`).
2. Update the tables above.
3. Copy `LICENSE` and the license texts to `flutter/assets/licenses/`; update
   `flutter/assets/licenses/THIRD_PARTY_NOTICES.md` with flat links to the
   bundled asset names (the About → Open-source licenses dialog reads those
   assets).
4. Run `./scripts/check-third-party-notices.sh` before committing.
