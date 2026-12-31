//! Bash startup integration for OSC 7 and OSC 133.

use super::{
    LocalLaunch, RemoteFile, RemoteLaunch, base64_encode, posix_quote, tmux, write_private_file,
};

pub(super) const INTEGRATION: &str = r#"# rsTerminal bash integration (OSC 7 + OSC 133)
__rs_osc133_prompt() {
  local __rs_status=$?
  printf '\033]133;D;%s\033\\' "$__rs_status"
  printf '\033]7;file://%s%s\033\\' "${HOSTNAME:-}" "$PWD"
  printf '\033]133;A\033\\'
  return "$__rs_status"
}
# PS0 is expanded by bash's prompt machinery. Use a command substitution
# instead of embedding raw ESC+backslash: a trailing backslash would escape a
# following command substitution (e.g. systemd's OSC 3008 PS0 hook) and break
# the string terminator.
__rs_osc133_ps0() {
  printf '\033]133;C\033\\'
}
if [[ "$(declare -p PROMPT_COMMAND 2>/dev/null)" == "declare -a"* ]]; then
  case " ${PROMPT_COMMAND[*]} " in
    *" __rs_osc133_prompt "*) ;;
    *) PROMPT_COMMAND=(__rs_osc133_prompt "${PROMPT_COMMAND[@]}") ;;
  esac
else
  case ";${PROMPT_COMMAND:-};" in
    *";__rs_osc133_prompt;"*) ;;
    *) PROMPT_COMMAND="__rs_osc133_prompt${PROMPT_COMMAND:+;$PROMPT_COMMAND}" ;;
  esac
fi
case "${PS0:-}" in
  *__rs_osc133_ps0*) ;;
  *) PS0='$(__rs_osc133_ps0)'"${PS0:-}" ;;
esac
# Mark prompt end after the user's prompt text so command_running stays false
# while editing a command line.
case "${PS1:-}" in
  *"133;B"*) ;;
  *) PS1="${PS1-}\[\e]133;B\e\\\]" ;;
esac
if [ -n "${__RSTERM_TMP_RC:-}" ]; then
  rm -f -- "$__RSTERM_TMP_RC"
  unset __RSTERM_TMP_RC
fi
"#;

/// Startup files sourced before the integration hooks for an interactive,
/// non-login bash. Used both locally and for clean SSH shell bootstrap (so no
/// visible `. /tmp/...` command has to be typed into the PTY).
const STARTUP: &str = r#"[ -f /etc/profile ] && . /etc/profile
if [ -f "$HOME/.bash_profile" ]; then . "$HOME/.bash_profile"; elif [ -f "$HOME/.bash_login" ]; then . "$HOME/.bash_login"; elif [ -f "$HOME/.profile" ]; then . "$HOME/.profile"; fi
[ -f "$HOME/.bashrc" ] && . "$HOME/.bashrc"
"#;

fn base_rcfile_content() -> String {
    format!("{STARTUP}{INTEGRATION}")
}

fn pane_inner_script(shell_path: &str) -> String {
    let b64 = base64_encode(base_rcfile_content().as_bytes());
    format!(
        "rm -f -- \"$0\"\numask 077\nf=/tmp/rsterm-tmux-$$.rc\nprintf %s {b64} | base64 -d > \"$f\" 2>/dev/null || printf %s {b64} | base64 -D > \"$f\"\nexport __RSTERM_TMP_RC=\"$f\"\nexec {} --rcfile \"$f\" -i\n",
        posix_quote(shell_path)
    )
}

#[cfg(test)]
pub(super) fn rcfile_content() -> String {
    let command = tmux::default_command(&pane_inner_script("bash"));
    format!(
        "{}{}",
        base_rcfile_content(),
        tmux::posix_function(&command)
    )
}

fn rcfile_content_for(shell_path: &str) -> String {
    let command = tmux::default_command(&pane_inner_script(shell_path));
    format!(
        "{}{}",
        base_rcfile_content(),
        tmux::posix_function(&command)
    )
}

pub(super) fn prepare_local(seq: u64, shell_path: &str) -> Option<LocalLaunch> {
    let path = std::env::temp_dir().join(format!("rsterm-bash-{}-{seq}.rc", std::process::id()));
    let content = rcfile_content_for(shell_path);
    write_private_file(&path, &content).ok()?;
    Some(LocalLaunch {
        args: vec![
            "--rcfile".into(),
            path.to_string_lossy().into_owned(),
            "-i".into(),
        ],
        env: Vec::new(),
        cleanup_paths: vec![path],
    })
}

pub(super) fn prepare_remote(shell_path: &str, token: &str) -> RemoteLaunch {
    let dir = format!("/tmp/rsterm-integration-{token}");
    let path = format!("{dir}/bashrc");
    let shell_exec = format!(
        "exec {} --rcfile {} -i",
        posix_quote(shell_path),
        posix_quote(&path)
    );
    RemoteLaunch {
        dir,
        files: vec![RemoteFile {
            path,
            content: rcfile_content_for(shell_path),
        }],
        shell_exec,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rcfile_sources_profile_and_installs_hooks() {
        let rc = rcfile_content();
        assert!(rc.contains("$HOME/.bash_profile"));
        assert!(rc.contains("__rs_osc133_ps0"));
        assert!(rc.contains("__rs_osc133_prompt"));
        assert!(rc.contains("133;B"));
    }
}
