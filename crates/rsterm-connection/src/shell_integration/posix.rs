//! Best-effort POSIX sh / dash / ksh prompt integration via `$ENV`.
//!
//! These shells do not expose a portable preexec hook without debug traps, so
//! the startup file sources the user's original `$ENV` file and wraps `PS1`
//! with prompt-only OSC 7 / OSC 133 A+B (and D with `$?`) markers.

use super::{
    LocalLaunch, RemoteFile, RemoteLaunch, base64_encode, posix_quote, tmux, write_private_file,
};

pub(super) const INTEGRATION: &str = r#"# rsTerminal POSIX sh integration (OSC 7 + OSC 133, prompt hooks only)
if [ "${_RSTERM_USER_ENV_SET:-0}" = "1" ] && [ -n "${_RSTERM_USER_ENV:-}" ] && [ -r "${_RSTERM_USER_ENV}" ]; then
  . "$_RSTERM_USER_ENV"
fi
__RSTERM_HOST=$(uname -n 2>/dev/null)
__rs_osc133_pre() {
  printf '\033]133;D;%s\033\\\033]7;file://%s%s\033\\\033]133;A\033\\' "$1" "${__RSTERM_HOST:-}" "$PWD"
}
__rs_osc133_post() {
  printf '\033]133;B\033\\'
}
case "${PS1:-}" in
  *__rs_osc133_pre*) ;;
  *) PS1='$(__rs_osc133_pre "$?")'"${PS1:-}"'$(__rs_osc133_post)' ;;
esac
if [ "${_RSTERM_USER_ENV_SET:-0}" = "1" ]; then
  ENV="$_RSTERM_USER_ENV"
  export ENV
else
  unset ENV
fi
unset _RSTERM_USER_ENV _RSTERM_USER_ENV_SET
if [ -n "${__RSTERM_TMP_ENV:-}" ]; then
  rm -f -- "$__RSTERM_TMP_ENV"
  unset __RSTERM_TMP_ENV
fi
"#;

fn pane_inner_script(shell_path: &str) -> String {
    let b64 = base64_encode(INTEGRATION.as_bytes());
    format!(
        "rm -f -- \"$0\"\numask 077\nf=/tmp/rsterm-tmux-$$.rc\nprintf %s {b64} | base64 -d > \"$f\" 2>/dev/null || printf %s {b64} | base64 -D > \"$f\"\nif [ -n \"${{ENV+x}}\" ]; then __rs_u=\"$ENV\"; __rs_s=1; else __rs_u=\"\"; __rs_s=0; fi\nexport _RSTERM_USER_ENV=\"$__rs_u\" _RSTERM_USER_ENV_SET=\"$__rs_s\"\nunset __rs_u __rs_s\nENV=\"$f\"\nexport ENV __RSTERM_TMP_ENV=\"$f\"\nexec {} -l\n",
        posix_quote(shell_path)
    )
}

fn integration_content(shell_path: &str) -> String {
    let command = tmux::default_command(&pane_inner_script(shell_path));
    format!("{}{}", INTEGRATION, tmux::posix_function(&command))
}

pub(super) fn prepare_local(
    seq: u64,
    shell_path: &str,
    original_env_file: Option<&str>,
) -> Option<LocalLaunch> {
    let path = std::env::temp_dir().join(format!("rsterm-sh-{}-{seq}.rc", std::process::id()));
    write_private_file(&path, &integration_content(shell_path)).ok()?;
    let path_text = path.to_string_lossy().into_owned();
    let was_set = original_env_file.is_some();
    Some(LocalLaunch {
        args: vec!["-l".into()],
        env: vec![
            ("ENV", path_text),
            (
                "_RSTERM_USER_ENV",
                original_env_file.unwrap_or("").to_string(),
            ),
            (
                "_RSTERM_USER_ENV_SET",
                if was_set { "1" } else { "0" }.to_string(),
            ),
        ],
        cleanup_paths: vec![path],
    })
}

pub(super) fn prepare_remote(shell_path: &str, token: &str) -> RemoteLaunch {
    let dir = format!("/tmp/rsterm-integration-{token}");
    let path = format!("{dir}/shrc");
    let shell_exec = format!(
        "__rs_user_env=\"${{ENV:-}}\"; \
         if [ -n \"${{ENV+x}}\" ]; then __rs_env_set=1; else __rs_env_set=0; fi; \
         export _RSTERM_USER_ENV=\"$__rs_user_env\" _RSTERM_USER_ENV_SET=\"$__rs_env_set\"; \
         unset __rs_user_env __rs_env_set; \
         ENV={}; export ENV; exec {} -l",
        posix_quote(&path),
        posix_quote(shell_path)
    );
    RemoteLaunch {
        dir,
        files: vec![RemoteFile {
            path,
            content: integration_content(shell_path),
        }],
        shell_exec,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn integration_emits_prompt_markers_and_preserves_user_env() {
        assert!(INTEGRATION.contains("__rs_osc133_pre"));
        assert!(INTEGRATION.contains("__rs_osc133_post"));
        assert!(INTEGRATION.contains("]7;file://"));
        assert!(INTEGRATION.contains("_RSTERM_USER_ENV"));
        assert!(INTEGRATION.contains("133;A"));
        assert!(INTEGRATION.contains("133;B"));
        assert!(INTEGRATION.contains("133;D;"));
    }
}
