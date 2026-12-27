# rsTerminal Flutter shell

Flutter front-end for the Rust rsTerminal core. The Rust runtime owns terminal
emulation, SSH/serial/BLE transports, SFTP, SQLite persistence and file
transfers. Flutter owns all layout, theming and material interaction.

## Layout

```
flutter/
├── lib/
│   ├── main.dart
│   └── src/
│       ├── app/            # controller, bridge facade, shell, theme, i18n
│       ├── features/       # terminal / files / connections / settings / …
│       ├── rust/           # generated flutter_rust_bridge bindings
│       └── shared/         # reusable Material widgets
├── rust/                   # rsterm_bridge crate (FRB API)
├── rust_builder/           # cargokit integration for desktop + mobile
├── assets/locales/         # en.yml / zh-CN.yml (loaded by lib/src/app/l10n.dart)
├── assets/licenses/        # bundled LICENSE/THIRD_PARTY_NOTICES for About licenses
└── flutter_rust_bridge.yaml
```

## Build

From the repository root (inside the Flutter/Rust container or with Flutter
installed locally):

```bash
cd flutter
flutter --no-version-check pub get
flutter --no-version-check run -d linux
flutter --no-version-check build linux --release
flutter --no-version-check build apk --debug --split-per-abi
# Release APK requires signing configuration (fail-closed); see docs/release-process.md:
# flutter --no-version-check build apk --release --split-per-abi
```

Rust uses the rolling latest `stable` toolchain (not version-pinned); keep it
updated with `rustup update stable`. Flutter CI uses 3.50.3.

The repository-helpers in `packaging/dev/build-flutter.sh` accept
`FLUTTER_RUST_ENV` to point at the shared container environment instead of a
user-specific absolute path.

Regenerate bindings only after changing `rust/src/api/*.rs` (requires
`cargo install cargo-expand` in the container):

```bash
cargo install cargo-expand   # once
flutter_rust_bridge_codegen generate
```

The Rust crate is built by cargokit and is part of the root Cargo workspace, so
`cargo check --workspace`, clippy and tests cover both the core and the bridge.

## Regenerating bindings

Edit `rust/src/api/*.rs`, then:

```bash
flutter_rust_bridge_codegen generate
```

Generated Dart lives in `lib/src/rust/` and must not be edited by hand.
