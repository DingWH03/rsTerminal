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
OUT="$ROOT/dist/rsTerminal_${VERSION}_linux-x86_64.AppImage"
rm -f "$OUT"
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL" \
  --runtime-file "$APPIMAGE_RUNTIME" "$APPDIR" "$OUT"
chmod +x "$OUT"
echo "built $OUT"
