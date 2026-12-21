#!/usr/bin/env bash
# Build an AppImage from a Flutter Linux release bundle.
#
#   flutter build linux --release
#   ./packaging/linux/build-appimage.sh [x64]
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

if [[ "$FLUTTER_ARCH" != "x64" ]]; then
  echo "error: AppImage packaging currently supports x64 bundles only (got $FLUTTER_ARCH)" >&2
  exit 1
fi

APPDIR="$STAGE/rsTerminal.AppDir"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/lib/rsTerminal" \
  "$APPDIR/usr/share/applications" \
  "$APPDIR/usr/share/icons/hicolor/256x256/apps"

cp -a "$BUNDLE/." "$APPDIR/usr/lib/rsTerminal/"
ln -s ../lib/rsTerminal/rsterm "$APPDIR/usr/bin/rsTerminal"
cat > "$APPDIR/usr/bin/rsTerminal-editor" <<'EDITOR_LAUNCH'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
export LD_LIBRARY_PATH="$HERE/../lib/rsTerminal/lib:${LD_LIBRARY_PATH:-}"
export XDG_DATA_DIRS="$HERE/../share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
exec "$HERE/../lib/rsTerminal/rsterm" --editor "$@"
EDITOR_LAUNCH
chmod 0755 "$APPDIR/usr/bin/rsTerminal-editor"

cat > "$APPDIR/AppRun" <<'APPRUN'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
export LD_LIBRARY_PATH="$HERE/usr/lib/rsTerminal/lib:${LD_LIBRARY_PATH:-}"
export XDG_DATA_DIRS="$HERE/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
exec "$HERE/usr/lib/rsTerminal/rsterm" "$@"
APPRUN
chmod 0755 "$APPDIR/AppRun"

install -m 0644 "$ROOT/packaging/common/rsTerminal.desktop" "$APPDIR/rsTerminal.desktop"
install -m 0644 "$ROOT/packaging/common/rsTerminal.desktop" "$APPDIR/usr/share/applications/rsTerminal.desktop"
install -m 0644 "$ROOT/packaging/common/rsTerminal-editor.desktop" "$APPDIR/usr/share/applications/rsTerminal-editor.desktop"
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
OUT="$ROOT/dist/rsTerminal_${VERSION}_linux-x86_64.AppImage"
rm -f "$OUT"
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL" "$APPDIR" "$OUT"
chmod +x "$OUT"
echo "built $OUT"
