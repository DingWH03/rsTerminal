#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
OUT_DIR="$ROOT/dist/rsTerminal-web-${VERSION}-linux-x86_64"
mkdir -p "$ROOT/dist"
cd "$ROOT"
cargo build --release -p rsterm-server
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
cp target/release/rsterm-server "$OUT_DIR/rsterm-server"
cp -r crates/rsterm-server/web "$OUT_DIR/web"
cat > "$OUT_DIR/README.txt" <<README
rsTerminal web server ${VERSION}

Run:
  ./rsterm-server --bind 127.0.0.1:7337

Then open http://127.0.0.1:7337/ in a browser.
Multiple browser tabs share the same live sessions.
Use --token <secret> to require an access token, or --web-dir <dir> to serve unembedded assets.
README
echo "built $OUT_DIR/rsterm-server"
