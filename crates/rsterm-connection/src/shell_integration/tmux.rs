//! Self-contained tmux default-command wrapper for integrated shells.
//!
//! The outer shell defines a `tmux` function that sets tmux's global
//! `default-command` before creating/attaching. New panes then decode an
//! embedded POSIX script that writes temporary shell integration files and
//! execs the real shell. No persistent files or changes to user dotfiles are
//! required.

use super::{base64_encode, fish_quote, posix_quote};

pub(super) fn default_command(inner_script: &str) -> String {
    let b64 = base64_encode(inner_script.as_bytes());
    let decode = "base64 -d 2>/dev/null || base64 -D";
    format!(
        "/bin/sh -c 'b64() {{ {decode}; }}; umask 077; f=/tmp/rsterm-tmux-$$.sh; printf %s {b64} | b64 > \"$f\"; exec /bin/sh \"$f\"'"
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
