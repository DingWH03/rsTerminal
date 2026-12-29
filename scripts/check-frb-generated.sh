#!/usr/bin/env bash
# Guard against generated FRB bindings losing their dynamic library name or
# disagreeing with the Rust bridge/codegen version/hash.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DART="$ROOT/flutter/lib/src/rust/frb_generated.dart"
RUST="$ROOT/flutter/rust/src/frb_generated.rs"
PUBSPEC="$ROOT/flutter/pubspec.yaml"
fail() {
  echo "error: $*" >&2
  exit 1
}
[[ -f "$DART" && -f "$RUST" ]] || fail "FRB generated files are missing"
grep -Fq "stem: 'rust_lib_rsterm'" "$DART" || fail "FRB loader stem is not rust_lib_rsterm"
grep -Fq "ioDirectory: 'rust/target/release/'" "$DART" || fail "FRB loader ioDirectory changed"
if grep -Eq "UNKNOWN" "$DART"; then
  fail "FRB generated Dart still contains UNKNOWN fallback"
fi

pub_version="$(awk '/^  flutter_rust_bridge:/ {print $2; exit}' "$PUBSPEC" | tr -d '"')"
dart_version="$(awk -F"'" '/String get codegenVersion =>/ {print $2; exit}' "$DART")"
rust_version="$(awk -F'"' '/FLUTTER_RUST_BRIDGE_CODEGEN_VERSION: &str =/ {print $2; exit}' "$RUST")"
dart_hash="$(sed -n 's/.*int get rustContentHash => \(-\?[0-9]*\).*/\1/p' "$DART" | head -1)"
rust_hash="$(sed -n 's/.*FLUTTER_RUST_BRIDGE_CODEGEN_CONTENT_HASH: i32 = \(-\?[0-9]*\).*/\1/p' "$RUST" | head -1)"
[[ -n "$pub_version" && "$pub_version" == "$dart_version" ]] || fail "flutter_rust_bridge dependency ($pub_version) != Dart codegen ($dart_version)"
[[ "$dart_version" == "$rust_version" ]] || fail "Dart codegen ($dart_version) != Rust codegen ($rust_version)"
[[ -n "$dart_hash" && "$dart_hash" == "$rust_hash" ]] || fail "Dart content hash ($dart_hash) != Rust content hash ($rust_hash)"
echo "FRB generated binding check OK (v$dart_version hash $dart_hash)"
