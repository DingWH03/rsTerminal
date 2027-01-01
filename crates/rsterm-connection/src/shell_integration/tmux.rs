//! Self-contained tmux default-command wrapper for integrated shells.
//!
//! The outer shell defines a `tmux` function that sets tmux's global
//! `default-command` before creating/attaching. New panes then decode an
//! embedded POSIX script that writes temporary shell integration files and
//! execs the real shell. No persistent files or changes to user dotfiles are
//! required.

use super::{fish_quote, posix_quote};

pub(super) fn double_quote(value: &str) -> String {
    let mut out = String::from("\"");
    for ch in value.chars() {
        if matches!(ch, '\\' | '"' | '$' | '`') {
            out.push('\\');
        }
        out.push(ch);
    }
    out.push('"');
    out
}

/// Wrap an inner shell script so it runs through /bin/sh regardless of the
/// default shell tmux uses to parse `default-command`.
pub(super) fn shell_command(inner_script: &str) -> String {
    format!("/bin/sh -c {}", posix_quote(inner_script))
}

/// Short stable command used by tmux `default-command` for runtime helpers.
/// If the helper file was removed/corrupted, fall back to a plain login shell
/// so a new tmux pane never fails to start.
pub(super) fn run_script_with_fallback(path: &str, shell_path: &str) -> String {
    let check = r#"if [ -r "$1" ]; then exec /bin/sh "$1"; else exec "$2" -l; fi"#;
    format!(
        "/bin/sh -c {} sh {} {}",
        posix_quote(check),
        posix_quote(path),
        posix_quote(shell_path)
    )
}

pub(super) fn posix_function(command: &str) -> String {
    let command = posix_quote(command);
    format!(
        r#"
if command -v tmux >/dev/null 2>&1; then
  tmux() {{
    case "${{1:-}}" in
      -V|--version|-h|--help|ls|list-*|show-*|kill-*|has-session)
        command tmux "$@"
        return $?
        ;;
    esac
    if [ "${{1:-}}" = "-L" ] || [ "${{1:-}}" = "-S" ]; then
      __rs_so="$1"
      __rs_sv="$2"
      shift 2
      if [ "$#" -eq 0 ]; then
        command tmux "$__rs_so" "$__rs_sv" start-server ';' set-option -g default-command {command} ';' new-session
      else
        command tmux "$__rs_so" "$__rs_sv" start-server ';' set-option -g default-command {command} ';' "$@"
      fi
    else
      if [ "$#" -eq 0 ]; then
        command tmux start-server ';' set-option -g default-command {command} ';' new-session
      else
        command tmux start-server ';' set-option -g default-command {command} ';' "$@"
      fi
    fi
  }}
fi
"#
    )
}

pub(super) fn fish_function(command: &str) -> String {
    let command = fish_quote(command);
    format!(
        r#"
if command -sq tmux
  function tmux
    switch "$argv[1]"
      case -V --version -h --help ls 'list-*' 'show-*' 'kill-*' has-session
        command tmux $argv
        return $status
    end
    set -l __rs_sock
    if test "$argv[1]" = "-L"; or test "$argv[1]" = "-S"
      set __rs_sock $argv[1] $argv[2]
      set -e argv[1..2]
    end
    if test (count $argv) -eq 0
      command tmux $__rs_sock start-server ';' set-option -g default-command {command} ';' new-session
    else
      command tmux $__rs_sock start-server ';' set-option -g default-command {command} ';' $argv
    end
  end
end
"#
    )
}
