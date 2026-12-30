#!/usr/bin/env bash
# Guard the extracted headless boundaries against regressions.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

fail=0
if grep -REn 'use .*flutter_rust_bridge|frb_generated' crates/rsterm-engine/src >/dev/null 2>&1 \
  || grep -En 'flutter_rust_bridge|rust_lib_rsterm' crates/rsterm-engine/Cargo.toml >/dev/null 2>&1; then
  echo "error: rsterm-engine must stay independent from Flutter/FRB glue" >&2
  fail=1
fi
if grep -REn 'struct FrameRowCache|fn compute_row_auto_colors|fn take_dirty_auto_(rows|jobs)' \
  flutter/rust/src/api --include='*.rs' >/dev/null 2>&1; then
  echo "error: terminal frame/auto-color logic must live in rsterm-terminal" >&2
  fail=1
fi
if grep -REn 'fn (refresh_file_panes|split_text_pages|build_text_search_cache|open_terminal|build_active_session|resolve_terminal_file_source|run_local_open_job|apply_monitor_result|describe_file_error|log_file_error)\b|struct (FileOpenJob|EditMonitor)|enum FileSource' \
  flutter/rust/src/api/engine --include='*.rs' >/dev/null 2>&1; then
  echo "error: extracted file/text/session/job helpers must stay in rsterm-engine" >&2
  fail=1
fi

exit "$fail"
