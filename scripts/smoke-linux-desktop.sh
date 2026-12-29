#!/usr/bin/env bash
# Run the desktop first-frame smoke test against a built bundle or packaged
# Linux release artifact.
# Usage: ./scripts/smoke-linux-desktop.sh {bundle|tarball|deb|appimage} <path>
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 {bundle|tarball|deb|appimage} <path>" >&2
  exit 2
fi
kind="$1"
artifact="$2"
if [[ ! -e "$artifact" ]]; then
  echo "error: smoke artifact not found: $artifact" >&2
  exit 1
fi
artifact="$(cd "$(dirname "$artifact")" && pwd)/$(basename "$artifact")"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
export XDG_CONFIG_HOME="$TMP/config"
export XDG_CACHE_HOME="$TMP/cache"
export LIBGL_ALWAYS_SOFTWARE=1
export GALLIUM_DRIVER=llvmpipe
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"

run_smoke() {
  local label="$1"
  shift
  local output status=0
  set +e
  output="$(timeout 60s xvfb-run -a "$@" --smoke-test 2>&1)"
  status=$?
  set -e
  printf '%s\n' "$output"
  if [[ $status -ne 0 ]]; then
    echo "error: $label smoke test failed (exit $status)" >&2
    exit 1
  fi
  if ! grep -qx 'RSTERM_SMOKE_OK' <<<"$output"; then
    echo "error: $label smoke test did not emit RSTERM_SMOKE_OK" >&2
    exit 1
  fi
}

case "$kind" in
  bundle)
    run_smoke "Linux bundle" "$artifact"
    ;;
  tarball)
    mkdir -p "$TMP/tarball"
    tar -xzf "$artifact" -C "$TMP/tarball"
    root="$TMP/tarball/rsTerminal"
    [[ -L "$root/rsTerminal" ]] || {
      echo "error: Linux tarball missing rsTerminal symlink" >&2
      exit 1
    }
    [[ -x "$root/rsTerminal" ]] || {
      echo "error: Linux tarball launcher is not executable" >&2
      exit 1
    }
    run_smoke "Linux tarball" "$root/rsTerminal"
    ;;
  deb)
    mkdir -p "$TMP/deb"
    dpkg-deb -x "$artifact" "$TMP/deb"
    launcher="$TMP/deb/usr/lib/rsTerminal/rsterm"
    [[ -x "$launcher" ]] || {
      echo "error: .deb missing executable usr/lib/rsTerminal/rsterm" >&2
      exit 1
    }
    entry="$TMP/deb/usr/bin/rsTerminal"
    [[ -x "$entry" ]] || {
      echo "error: .deb missing/executable usr/bin/rsTerminal" >&2
      exit 1
    }
    grep -q 'exec /usr/lib/rsTerminal/rsterm "\$@"' "$entry" || {
      echo "error: .deb usr/bin/rsTerminal launcher has unexpected target" >&2
      exit 1
    }
    desktop="$TMP/deb/usr/share/applications/rsTerminal.desktop"
    [[ -s "$desktop" ]] && grep -q '^Exec=rsTerminal$' "$desktop" || {
      echo "error: .deb missing or invalid rsTerminal.desktop entry" >&2
      exit 1
    }
    run_smoke "Linux deb" "$launcher"
    ;;
  appimage)
    chmod +x "$artifact"
    run_smoke "Linux AppImage" env APPIMAGE_EXTRACT_AND_RUN=1 "$artifact"
    ;;
  *)
    echo "error: unknown smoke kind: $kind" >&2
    exit 2
    ;;
esac
echo "Linux desktop smoke OK ($kind): $artifact"
