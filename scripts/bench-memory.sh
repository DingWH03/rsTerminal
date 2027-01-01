#!/usr/bin/env bash
# Reproducible local memory/latency smoke benchmark for terminal history.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== Rust wrapped-history scroll/search smoke (debug) =="
cargo test -p rust_lib_rsterm --lib long_wrapped_history_scroll_and_search_smoke -- --nocapture

echo "== Rust 8 x 5000 dense history benchmark (release) =="
cargo test -p rust_lib_rsterm --release --lib bench_eight_session_histories -- --ignored --nocapture

if command -v flutter >/dev/null 2>&1; then
  echo "== Flutter memory cache tests =="
  (cd flutter && flutter --no-version-check test \
    test/terminal_lru_cache_test.dart \
    test/terminal_image_budget_test.dart \
    test/settings_ui_test.dart)
else
  echo "flutter not found; skipping Flutter memory cache tests"
fi

echo "== Notes =="
echo "Record the printed device/host/mode with results; debug/release timings are trend indicators, not hardware promises."
