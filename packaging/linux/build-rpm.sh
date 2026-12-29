#!/usr/bin/env bash
# Package a built Flutter Linux release bundle as an RPM (openSUSE/Fedora/RHEL).
#
#   ./packaging/dev/build-flutter.sh linux release
#   ./packaging/linux/build-rpm.sh [x64] [x86_64|aarch64]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FLUTTER_ARCH="${1:-x64}"
ARCH="${2:-x86_64}"
BUNDLE="$ROOT/flutter/build/linux/$FLUTTER_ARCH/release/bundle"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
STAGE="$(mktemp -d)"
TOP="$STAGE/rpmbuild"
trap 'rm -rf "$STAGE"' EXIT

if [[ ! -x "$BUNDLE/rsterm" ]]; then
  echo "error: missing Flutter bundle at $BUNDLE" >&2
  exit 1
fi
if ! command -v rpmbuild >/dev/null 2>&1; then
  echo "error: rpmbuild is required (openSUSE: zypper install rpm-build; Debian/Ubuntu: apt install rpm)" >&2
  exit 1
fi

PAYLOAD="$STAGE/payload"
mkdir -p "$PAYLOAD/usr/bin" "$PAYLOAD/usr/lib/rsTerminal" \
  "$PAYLOAD/usr/share/applications" \
  "$PAYLOAD/usr/share/icons/hicolor/256x256/apps"
cp -a "$BUNDLE/." "$PAYLOAD/usr/lib/rsTerminal/"
ln -s ../lib/rsTerminal/rsterm "$PAYLOAD/usr/bin/rsTerminal"
cat > "$PAYLOAD/usr/bin/rsTerminal-editor" <<'LAUNCH'
#!/bin/sh
exec /usr/lib/rsTerminal/rsterm --editor "$@"
LAUNCH
chmod 0755 "$PAYLOAD/usr/bin/rsTerminal-editor"
install -m 0644 "$ROOT/packaging/common/rsTerminal.desktop" \
  "$PAYLOAD/usr/share/applications/rsTerminal.desktop"
install -m 0644 "$ROOT/packaging/common/rsTerminal-editor.desktop" \
  "$PAYLOAD/usr/share/applications/rsTerminal-editor.desktop"
install -m 0644 "$ROOT/packaging/common/rsTerminal.png" \
  "$PAYLOAD/usr/share/icons/hicolor/256x256/apps/rsTerminal.png"
"$ROOT/scripts/copy-notices.sh" "$PAYLOAD/usr/share/doc/rsterm"

mkdir -p "$TOP/BUILD" "$TOP/RPMS" "$TOP/SOURCES" "$TOP/SPECS" "$TOP/SRPMS"
tar -C "$PAYLOAD" -czf "$TOP/SOURCES/rsTerminal-$VERSION-payload.tar.gz" usr

cat > "$TOP/SPECS/rsterm.spec" <<SPEC
%global debug_package %{nil}
Name:           rsterm
Version:        $VERSION
Release:        1
Summary:        Multi-protocol terminal emulator and dual-pane file manager
License:        MIT
URL:            https://github.com/DingWH03/rsterm
Source0:        rsTerminal-$VERSION-payload.tar.gz
BuildArch:      $ARCH
AutoReqProv:    no
Requires:       gtk3
Requires:       glib2
Requires:       libstdc++
Requires:       libgcc
Requires:       libglvnd
Requires:       libxkbcommon
Requires:       alsa-lib
Requires:       systemd-libs
Requires:       dbus-libs
Requires:       libX11
Requires:       libXi

%description
Flutter desktop front-end with a Rust terminal, SSH, serial, BLE and SFTP core.

%prep
# Prebuilt payload, nothing to prepare.

%build
# Prebuilt payload, nothing to build.

%install
mkdir -p %{buildroot}
tar -xzf %{SOURCE0} -C %{buildroot}

%files
/usr/bin/rsTerminal
/usr/bin/rsTerminal-editor
/usr/lib/rsTerminal
/usr/share/applications/rsTerminal.desktop
/usr/share/applications/rsTerminal-editor.desktop
/usr/share/icons/hicolor/256x256/apps/rsTerminal.png
/usr/share/doc/rsterm
SPEC

rpmbuild --define "_topdir $TOP" -bb "$TOP/SPECS/rsterm.spec" >/dev/null
RPM_FILE="$(find "$TOP/RPMS" -type f -name '*.rpm' | head -n 1)"
if [[ -z "$RPM_FILE" ]]; then
  echo "error: rpmbuild produced no package" >&2
  exit 1
fi
mkdir -p "$ROOT/dist"
OUT="$ROOT/dist/rsterm-${VERSION}-1.${ARCH}.rpm"
cp "$RPM_FILE" "$OUT"
echo "built $OUT"
