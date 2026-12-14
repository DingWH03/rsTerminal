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
├── assets/locales/         # copied from ../../locales
└── flutter_rust_bridge.yaml
```

## Build

From the repository root inside the Flutter/Rust container, with this repo
mounted at `/work`:

```bash
cd /work/flutter
flutter pub get
flutter run -d linux
flutter build linux --release
flutter build apk --release --split-per-abi
```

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
