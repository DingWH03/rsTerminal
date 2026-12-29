#!/usr/bin/env bash
# Package a built Flutter Linux bundle as a .deb.
#
#   flutter build linux --release
#   ./packaging/linux/build-deb.sh amd64 x64
#   ./packaging/linux/build-deb.sh arm64 arm64
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ARCH="${1:-amd64}"
FLUTTER_ARCH="${2:-x64}"
BUNDLE="$ROOT/flutter/build/linux/$FLUTTER_ARCH/release/bundle"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

if [[ ! -x "$BUNDLE/rsterm" ]]; then
  echo "error: missing Flutter bundle at $BUNDLE" >&2
  exit 1
fi

mkdir -p "$STAGE/DEBIAN" "$STAGE/usr/bin" "$STAGE/usr/lib/rsTerminal" \
  "$STAGE/usr/share/applications" \
  "$STAGE/usr/share/icons/hicolor/256x256/apps"
cp -a "$BUNDLE/." "$STAGE/usr/lib/rsTerminal/"
cat >"$STAGE/usr/bin/rsTerminal" <<'LAUNCH'
#!/bin/sh
exec /usr/lib/rsTerminal/rsterm "$@"
LAUNCH
cat >"$STAGE/usr/bin/rsTerminal-editor" <<'LAUNCH'
#!/bin/sh
exec /usr/lib/rsTerminal/rsterm --editor "$@"
LAUNCH
chmod 0755 "$STAGE/usr/bin/rsTerminal" "$STAGE/usr/bin/rsTerminal-editor"
cp "$ROOT/packaging/common/rsTerminal.desktop" "$STAGE/usr/share/applications/"
cp "$ROOT/packaging/common/rsTerminal-editor.desktop" "$STAGE/usr/share/applications/"
install -m 0644 "$ROOT/packaging/common/rsTerminal.png" \
  "$STAGE/usr/share/icons/hicolor/256x256/apps/rsTerminal.png"
"$ROOT/scripts/copy-notices.sh" "$STAGE/usr/share/doc/rsterm"

cat >"$STAGE/DEBIAN/control" <<CONTROL
Package: rsterm
Version: $VERSION
Section: utils
Priority: optional
Architecture: $ARCH
Maintainer: rsTerminal DingVero <dingvero@outlook.com>
Homepage: https://github.com/DingWH03/rsterm
Depends: libc6 (>= 2.31), libstdc++6, libgcc-s1, libgtk-3-0, libglib2.0-0, libegl1, libgles2, libasound2, libudev1, libxkbcommon0, libdbus-1-3
Description: Multi-protocol terminal emulator and dual-pane file manager
 Flutter desktop front-end with a Rust terminal / SSH / serial / BLE and SFTP core.
CONTROL

mkdir -p "$ROOT/dist"
OUT="$ROOT/dist/rsTerminal_${VERSION}-1_${ARCH}.deb"
dpkg-deb --build --root-owner-group "$STAGE" "$OUT"
echo "built $OUT"
