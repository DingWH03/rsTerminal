#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
OUT_DIR="$ROOT/dist/rsTerminal-web-${VERSION}-linux-x86_64"
WEB_BUILD="$ROOT/flutter/build/web"
mkdir -p "$ROOT/dist"
cd "$ROOT"

if command -v flutter >/dev/null 2>&1; then
  (cd "$ROOT/flutter" && flutter --no-version-check build web -t lib/main_web.dart --release --no-wasm-dry-run --no-web-resources-cdn)
elif [[ ! -f "$WEB_BUILD/index.html" ]]; then
  echo "error: Flutter web build missing. Run: (cd flutter && flutter build web -t lib/main_web.dart --release --no-wasm-dry-run --no-web-resources-cdn)" >&2
  exit 1
else
  echo "using existing Flutter web build at $WEB_BUILD"
fi

cargo build --release -p rsterm-server
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
cp target/release/rsterm-server "$OUT_DIR/rsterm-server"
cp -a "$WEB_BUILD" "$OUT_DIR/web"
cat > "$OUT_DIR/README.txt" <<README
rsTerminal Flutter web server ${VERSION}

Run:
  ./rsterm-server --bind 127.0.0.1:7337

Then open http://127.0.0.1:7337/ in a browser.
The browser loads the same Flutter UI as desktop; multiple tabs share all live sessions and state.
Use --token <secret> to require an access token (open the printed URL with ?token=...).
Use --web-dir <dir> to override the bundled Flutter web assets.

License and third-party notices: LICENSE and THIRD_PARTY_NOTICES.md.
README
"$ROOT/scripts/copy-notices.sh" "$OUT_DIR"
ARCHIVE="$ROOT/dist/rsTerminal-web_${VERSION}_linux-x64.tar.gz"
rm -f "$ARCHIVE"
tar -C "$ROOT/dist" -czf "$ARCHIVE" "$(basename "$OUT_DIR")"
echo "built $OUT_DIR/rsterm-server with Flutter web UI"
echo "packaged $ARCHIVE"
