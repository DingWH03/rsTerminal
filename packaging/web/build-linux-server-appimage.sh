#!/usr/bin/env bash
# Build an AppImage for the Linux headless web server.
#
#   ./packaging/web/build-linux-server.sh
#   ./packaging/web/build-linux-server-appimage.sh [x64]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FLUTTER_ARCH="${1:-x64}"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

if [[ "$FLUTTER_ARCH" != "x64" ]]; then
  echo "error: server AppImage packaging currently supports x64 only (got $FLUTTER_ARCH)" >&2
  exit 1
fi

SERVER_BIN="$ROOT/target/release/rsterm-server"
if [[ ! -x "$SERVER_BIN" ]]; then
  (cd "$ROOT" && cargo build --release -p rsterm-server)
fi
if [[ ! -x "$SERVER_BIN" ]]; then
  echo "error: missing $SERVER_BIN" >&2
  exit 1
fi

WEB_BUILD="$ROOT/flutter/build/web"
if [[ ! -f "$WEB_BUILD/index.html" ]]; then
  echo "error: Flutter web build missing at $WEB_BUILD" >&2
  exit 1
fi
APPDIR="$STAGE/rsTerminalServer.AppDir"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/share/rsterm-server/web" \
  "$APPDIR/usr/share/applications" \
  "$APPDIR/usr/share/icons/hicolor/256x256/apps"
cp "$SERVER_BIN" "$APPDIR/usr/bin/rsterm-server"
chmod 0755 "$APPDIR/usr/bin/rsterm-server"
cp -a "$WEB_BUILD/." "$APPDIR/usr/share/rsterm-server/web/"

cat > "$APPDIR/AppRun" <<'APPRUN'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/bin/rsterm-server" "$@"
APPRUN
chmod 0755 "$APPDIR/AppRun"

cat > "$APPDIR/rsTerminal-server.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=RsTerminal Web Server
Comment=Serve the RsTerminal shared browser session backend
Exec=rsterm-server
Terminal=true
Icon=rsTerminal
Categories=Network;TerminalEmulator;
DESKTOP
install -m 0644 "$APPDIR/rsTerminal-server.desktop" \
  "$APPDIR/usr/share/applications/rsTerminal-server.desktop"
install -m 0644 "$ROOT/packaging/common/rsTerminal.png" "$APPDIR/rsTerminal.png"
ln -s rsTerminal.png "$APPDIR/.DirIcon"
install -m 0644 "$ROOT/packaging/common/rsTerminal.png" \
  "$APPDIR/usr/share/icons/hicolor/256x256/apps/rsTerminal.png"

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/rsterm"
mkdir -p "$CACHE_DIR"
APPIMAGETOOL="${APPIMAGETOOL:-$CACHE_DIR/appimagetool-x86_64.AppImage}"
if [[ ! -x "$APPIMAGETOOL" ]]; then
  curl -fL --retry 3 --retry-delay 2 \
    -o "$APPIMAGETOOL" \
    "https://github.com/AppImage/AppImageKit/releases/download/continuous/appimagetool-x86_64.AppImage"
  chmod +x "$APPIMAGETOOL"
fi

mkdir -p "$ROOT/dist"
OUT="$ROOT/dist/rsTerminal-web-server_${VERSION}_linux-x86_64.AppImage"
rm -f "$OUT"
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL" "$APPDIR" "$OUT"
chmod +x "$OUT"
echo "built $OUT"
