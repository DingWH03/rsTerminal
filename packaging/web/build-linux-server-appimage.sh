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
(cd "$ROOT" && cargo build --release -p rsterm-server)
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
"$ROOT/scripts/copy-notices.sh" "$APPDIR/usr/share/doc/rsTerminal"

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/rsterm"
mkdir -p "$CACHE_DIR"
APPIMAGETOOL_VERSION="1.9.1"
APPIMAGETOOL_SHA256="ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0"
APPIMAGETOOL="${APPIMAGETOOL:-$CACHE_DIR/appimagetool-${APPIMAGETOOL_VERSION}-x86_64.AppImage}"
appimagetool_checksum_ok() {
  [[ -f "$APPIMAGETOOL" ]] &&
    printf '%s  %s\n' "$APPIMAGETOOL_SHA256" "$APPIMAGETOOL" |
    sha256sum --check --status
}
if ! appimagetool_checksum_ok; then
  tmp_tool="${APPIMAGETOOL}.download"
  rm -f "$tmp_tool"
  curl -fL --retry 3 --retry-delay 2 \
    -o "$tmp_tool" \
    "https://github.com/AppImage/appimagetool/releases/download/${APPIMAGETOOL_VERSION}/appimagetool-x86_64.AppImage"
  printf '%s  %s\n' "$APPIMAGETOOL_SHA256" "$tmp_tool" |
    sha256sum --check -
  chmod +x "$tmp_tool"
  mv -f "$tmp_tool" "$APPIMAGETOOL"
fi

APPIMAGE_RUNTIME_VERSION="20251108"
APPIMAGE_RUNTIME_SHA256="2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d"
APPIMAGE_RUNTIME="${APPIMAGE_RUNTIME:-$CACHE_DIR/runtime-${APPIMAGE_RUNTIME_VERSION}-x86_64}"
appimage_runtime_checksum_ok() {
  [[ -f "$APPIMAGE_RUNTIME" ]] &&
    printf '%s  %s\n' "$APPIMAGE_RUNTIME_SHA256" "$APPIMAGE_RUNTIME" |
    sha256sum --check --status
}
if ! appimage_runtime_checksum_ok; then
  tmp_runtime="${APPIMAGE_RUNTIME}.download"
  rm -f "$tmp_runtime"
  curl -fL --retry 3 --retry-delay 2 \
    -o "$tmp_runtime" \
    "https://github.com/AppImage/type2-runtime/releases/download/${APPIMAGE_RUNTIME_VERSION}/runtime-x86_64"
  printf '%s  %s\n' "$APPIMAGE_RUNTIME_SHA256" "$tmp_runtime" |
    sha256sum --check -
  chmod +x "$tmp_runtime"
  mv -f "$tmp_runtime" "$APPIMAGE_RUNTIME"
fi

mkdir -p "$ROOT/dist"
OUT="$ROOT/dist/rsTerminal-web-server_${VERSION}_linux-x86_64.AppImage"
rm -f "$OUT"
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL" \
  --runtime-file "$APPIMAGE_RUNTIME" "$APPDIR" "$OUT"
chmod +x "$OUT"
echo "built $OUT"
