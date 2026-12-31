//! Zsh startup integration with ZDOTDIR shims that never leak to children.

use std::path::PathBuf;

use super::{
    LocalLaunch, RemoteFile, RemoteLaunch, base64_encode, create_private_dir, posix_quote, tmux,
    write_private_file,
};

pub(super) const INTEGRATION: &str = r#"# rsTerminal zsh integration (OSC 7 + OSC 133)
__rs_osc133_precmd() {
  local __rs_status=$?
  printf '\033]133;D;%s\033\\' "$__rs_status"
  printf '\033]7;file://%s%s\033\\' "${HOSTNAME:-}" "$PWD"
  printf '\033]133;A\033\\'
  return "$__rs_status"
}
__rs_osc133_preexec() {
  printf '\033]133;C\033\\'
}
autoload -Uz add-zsh-hook 2>/dev/null
if type add-zsh-hook >/dev/null 2>&1; then
  add-zsh-hook -d precmd __rs_osc133_precmd 2>/dev/null
  add-zsh-hook -d preexec __rs_osc133_preexec 2>/dev/null
  add-zsh-hook precmd __rs_osc133_precmd
  add-zsh-hook preexec __rs_osc133_preexec
else
  precmd_functions+=(__rs_osc133_precmd)
  preexec_functions+=(__rs_osc133_preexec)
fi
case "${PROMPT:-}" in
  *"133;B"*) ;;
  *) PROMPT="${PROMPT:-}"$'%{\e]133;B\e\\%}' ;;
esac
if [[ -n "${__RSTERM_TMP_ZSH_DIR:-}" ]]; then
  rm -rf -- "$__RSTERM_TMP_ZSH_DIR"
  unset __RSTERM_TMP_ZSH_DIR
fi
"#;

fn zsh_env_rc(shim_dir: &str) -> String {
    zsh_env_rc_expr(&posix_quote(shim_dir))
}

fn zsh_env_rc_expr(shim_expr: &str) -> String {
    let shim = shim_expr;
    format!(
        r#"# rsTerminal zsh integration shim (preserve user ZDOTDIR for children)
__rs_user_zdotdir="${{_RSTERM_USER_ZDOTDIR:-$HOME}}"
__rs_zdotdir_set="${{_RSTERM_ZDOTDIR_WAS_SET:-0}}"
unset _RSTERM_USER_ZDOTDIR _RSTERM_ZDOTDIR_WAS_SET
if [[ "$__rs_zdotdir_set" == 1 ]]; then
  ZDOTDIR="$__rs_user_zdotdir"
  export ZDOTDIR
else
  unset ZDOTDIR
fi
[[ -f "$__rs_user_zdotdir/.zshenv" ]] && . "$__rs_user_zdotdir/.zshenv"
if [[ -n "${{ZDOTDIR:-}}" ]]; then
  __rs_user_zdotdir="$ZDOTDIR"
  __rs_zdotdir_set=1
else
  __rs_user_zdotdir="$HOME"
  __rs_zdotdir_set=0
fi
unset ZDOTDIR
ZDOTDIR={shim}
"#
    )
}

fn zsh_profile_rc(shim_dir: &str) -> String {
    zsh_profile_rc_expr(&posix_quote(shim_dir))
}

fn zsh_profile_rc_expr(shim_expr: &str) -> String {
    let shim = shim_expr;
    format!(
        r#"if [[ "${{__rs_zdotdir_set:-0}}" == 1 ]]; then
  ZDOTDIR="${{__rs_user_zdotdir:-$HOME}}"
  export ZDOTDIR
else
  unset ZDOTDIR
fi
[[ -f "${{__rs_user_zdotdir:-$HOME}}/.zprofile" ]] && . "${{__rs_user_zdotdir:-$HOME}}/.zprofile"
if [[ -n "${{ZDOTDIR:-}}" ]]; then
  __rs_user_zdotdir="$ZDOTDIR"
  __rs_zdotdir_set=1
else
  __rs_user_zdotdir="$HOME"
  __rs_zdotdir_set=0
fi
unset ZDOTDIR
ZDOTDIR={shim}
"#
    )
}

fn zsh_rc_base() -> String {
    format!(
        r#"if [[ "${{__rs_zdotdir_set:-0}}" == 1 ]]; then
  ZDOTDIR="${{__rs_user_zdotdir:-$HOME}}"
  export ZDOTDIR
else
  unset ZDOTDIR
fi
[[ -f "${{__rs_user_zdotdir:-$HOME}}/.zshrc" ]] && . "${{__rs_user_zdotdir:-$HOME}}/.zshrc"
if [[ -n "${{ZDOTDIR:-}}" ]]; then
  __rs_user_zdotdir="$ZDOTDIR"
  __rs_zdotdir_set=1
else
  __rs_user_zdotdir="$HOME"
  __rs_zdotdir_set=0
fi
if [[ "$__rs_zdotdir_set" == 1 ]]; then
  ZDOTDIR="$__rs_user_zdotdir"
  export ZDOTDIR
else
  unset ZDOTDIR
fi
unset __rs_user_zdotdir __rs_zdotdir_set
{INTEGRATION}"#
    )
}

fn pane_inner_script(shell_path: &str) -> String {
    let env = base64_encode(zsh_env_rc_expr("\"$__RSTERM_TMP_ZSH_DIR\"").as_bytes());
    let profile = base64_encode(zsh_profile_rc_expr("\"$__RSTERM_TMP_ZSH_DIR\"").as_bytes());
    let rc = base64_encode(zsh_rc_base().as_bytes());
    format!(
        "rm -f -- \"$0\"\numask 077\nd=/tmp/rsterm-tmux-$$.zsh\nmkdir -p \"$d\"\nprintf %s {env} | base64 -d > \"$d/.zshenv\" 2>/dev/null || printf %s {env} | base64 -D > \"$d/.zshenv\"\nprintf %s {profile} | base64 -d > \"$d/.zprofile\" 2>/dev/null || printf %s {profile} | base64 -D > \"$d/.zprofile\"\nprintf %s {rc} | base64 -d > \"$d/.zshrc\" 2>/dev/null || printf %s {rc} | base64 -D > \"$d/.zshrc\"\nif [ -n \"${{ZDOTDIR+x}}\" ]; then __rs_u=\"$ZDOTDIR\"; __rs_s=1; else __rs_u=\"$HOME\"; __rs_s=0; fi\nexport _RSTERM_USER_ZDOTDIR=\"$__rs_u\" _RSTERM_ZDOTDIR_WAS_SET=\"$__rs_s\"\nunset __rs_u __rs_s\nZDOTDIR=\"$d\"\nexport ZDOTDIR __RSTERM_TMP_ZSH_DIR=\"$d\"\nexec {} -l\n",
        posix_quote(shell_path)
    )
}

#[cfg(test)]
fn zsh_rc() -> String {
    zsh_rc_for("zsh")
}

fn zsh_rc_for(shell_path: &str) -> String {
    let command = tmux::default_command(&pane_inner_script(shell_path));
    format!("{}{}", zsh_rc_base(), tmux::posix_function(&command))
}

fn location_env(original_zdotdir: Option<&str>, home: &str) -> Vec<(&'static str, String)> {
    let original = original_zdotdir.filter(|value| !value.is_empty());
    let user_zdotdir = original.unwrap_or(home).to_string();
    let was_set = if original.is_some() { "1" } else { "0" };
    vec![
        ("_RSTERM_USER_ZDOTDIR", user_zdotdir),
        ("_RSTERM_ZDOTDIR_WAS_SET", was_set.to_string()),
    ]
}

pub(super) fn prepare_local(
    seq: u64,
    shell_path: &str,
    original_zdotdir: Option<&str>,
    home: &str,
) -> Option<LocalLaunch> {
    let dir: PathBuf =
        std::env::temp_dir().join(format!("rsterm-zsh-{}-{seq}", std::process::id()));
    let dir_text = dir.to_string_lossy().into_owned();
    let files = [
        (".zshenv", zsh_env_rc(&dir_text)),
        (".zprofile", zsh_profile_rc(&dir_text)),
        (".zshrc", zsh_rc_for(shell_path)),
    ];
    if create_private_dir(&dir).is_err() {
        return None;
    }
    for (name, content) in &files {
        if write_private_file(&dir.join(name), content).is_err() {
            let _ = std::fs::remove_dir_all(&dir);
            return None;
        }
    }
    let mut env = location_env(original_zdotdir, home);
    env.push(("ZDOTDIR", dir_text));
    Some(LocalLaunch {
        args: vec!["-l".into()],
        env,
        cleanup_paths: vec![dir],
    })
}

pub(super) fn prepare_remote(shell_path: &str, token: &str) -> RemoteLaunch {
    let dir = format!("/tmp/rsterm-integration-{token}");
    let files = vec![
        RemoteFile {
            path: format!("{dir}/.zshenv"),
            content: zsh_env_rc(&dir),
        },
        RemoteFile {
            path: format!("{dir}/.zprofile"),
            content: zsh_profile_rc(&dir),
        },
        RemoteFile {
            path: format!("{dir}/.zshrc"),
            content: zsh_rc_for(shell_path),
        },
    ];
    let shell_exec = format!(
        "__rs_user_zdotdir=\"${{ZDOTDIR:-$HOME}}\"; \
         if [ -n \"${{ZDOTDIR+x}}\" ]; then __rs_zdotdir_set=1; else __rs_zdotdir_set=0; fi; \
         export _RSTERM_USER_ZDOTDIR=\"$__rs_user_zdotdir\" _RSTERM_ZDOTDIR_WAS_SET=\"$__rs_zdotdir_set\"; \
         unset __rs_user_zdotdir __rs_zdotdir_set; \
         export ZDOTDIR={}; exec {} -l",
        posix_quote(&dir),
        posix_quote(shell_path)
    );
    RemoteLaunch {
        dir,
        files,
        shell_exec,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shims_restore_user_zdotdir() {
        let shim = "/tmp/rsterm-shim";
        let env = zsh_env_rc(shim);
        assert!(env.contains("ZDOTDIR='/tmp/rsterm-shim'"));
        assert!(env.contains("unset _RSTERM_USER_ZDOTDIR"));
        let profile = zsh_profile_rc(shim);
        assert!(profile.contains(".zprofile"));
        let rc = zsh_rc();
        assert!(rc.contains(".zshrc"));
        assert!(rc.contains("unset __rs_user_zdotdir __rs_zdotdir_set"));
        assert!(rc.contains("__rs_osc133_precmd"));
        assert!(rc.contains("133;B"));
    }
}
