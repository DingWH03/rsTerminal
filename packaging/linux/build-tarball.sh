#!/usr/bin/env bash
# Package a built Flutter Linux bundle as a portable .tar.gz.
#
#   flutter build linux --release
#   ./packaging/linux/build-tarball.sh [x64]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FLUTTER_ARCH="${1:-x64}"
BUNDLE="$ROOT/flutter/build/linux/$FLUTTER_ARCH/release/bundle"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

if [[ ! -x "$BUNDLE/rsterm" ]]; then
  echo "error: missing Flutter Linux release bundle at $BUNDLE" >&2
  exit 1
fi

mkdir -p "$STAGE/rsTerminal"
cp -a "$BUNDLE/." "$STAGE/rsTerminal/"
ln -s rsterm "$STAGE/rsTerminal/rsTerminal"
cat >"$STAGE/rsTerminal/rsTerminal-editor" <<'LAUNCH'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/rsterm" --editor "$@"
LAUNCH
chmod 0755 "$STAGE/rsTerminal/rsTerminal-editor"
install -m 0644 "$ROOT/packaging/common/rsTerminal.desktop" "$STAGE/rsTerminal/rsTerminal.desktop"
install -m 0644 "$ROOT/packaging/common/rsTerminal-editor.desktop" "$STAGE/rsTerminal/rsTerminal-editor.desktop"
install -m 0644 "$ROOT/packaging/common/rsTerminal.png" "$STAGE/rsTerminal/rsTerminal.png"
"$ROOT/scripts/copy-notices.sh" "$STAGE/rsTerminal"

mkdir -p "$ROOT/dist"
ARCH_NAME="$(uname -m)"
if [[ "$FLUTTER_ARCH" == "arm64" ]]; then
  ARCH_NAME="aarch64"
fi
OUT="$ROOT/dist/rsTerminal_${VERSION}_linux-${FLUTTER_ARCH}.tar.gz"
tar -C "$STAGE" -czf "$OUT" rsTerminal
echo "built $OUT (host arch: $ARCH_NAME)"
