#!/usr/bin/env bash
# Package a built Flutter Linux bundle as a portable .tar.gz.
#
#   flutter build linux --release
#   ./packaging/build-flutter-linux-tarball.sh [x64]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FLUTTER_ARCH="${1:-x64}"
BUNDLE="$ROOT/flutter/build/linux/$FLUTTER_ARCH/release/bundle"
VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT/Cargo.toml" | head -1)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

if [[ ! -x "$BUNDLE/rsterm" ]]; then
  echo "error: missing Flutter Linux release bundle at $BUNDLE" >&2
  exit 1
fi

mkdir -p "$STAGE/rsTerminal"
cp -a "$BUNDLE/." "$STAGE/rsTerminal/"
install -m 0644 "$ROOT/packaging/rsTerminal.desktop" "$STAGE/rsTerminal/rsTerminal.desktop"
install -m 0644 "$ROOT/packaging/rsTerminal.png" "$STAGE/rsTerminal/rsTerminal.png"

mkdir -p "$ROOT/dist"
ARCH_NAME="$(uname -m)"
if [[ "$FLUTTER_ARCH" == "arm64" ]]; then
  ARCH_NAME="aarch64"
fi
OUT="$ROOT/dist/rsTerminal_${VERSION}_linux-${FLUTTER_ARCH}.tar.gz"
tar -C "$STAGE" -czf "$OUT" rsTerminal
echo "built $OUT (host arch: $ARCH_NAME)"
