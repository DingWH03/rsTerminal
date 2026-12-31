//! Shell integration hooks for OSC 7 (cwd) and OSC 133 (semantic prompts).
//!
//! The terminal parser already understands OSC 133 `A`/`B`/`C`/`D` markers.
//! These small scripts make bash and zsh emit them automatically so command
//! completion notifications and cwd tracking work without manual shell setup.

pub const BASH_INTEGRATION: &str = r#"# rsTerminal bash integration (OSC 7 + OSC 133)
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
"#;

pub const ZSH_INTEGRATION: &str = r#"# rsTerminal zsh integration (OSC 7 + OSC 133)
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
"#;

/// Startup files sourced before the integration hooks for an interactive,
/// non-login bash. Used both locally and for clean SSH shell bootstrap (so no
/// visible `. /tmp/...` command has to be typed into the PTY).
pub const BASH_STARTUP: &str = r#"[ -f /etc/profile ] && . /etc/profile
if [ -f "$HOME/.bash_profile" ]; then . "$HOME/.bash_profile"; elif [ -f "$HOME/.bash_login" ]; then . "$HOME/.bash_login"; elif [ -f "$HOME/.profile" ]; then . "$HOME/.profile"; fi
[ -f "$HOME/.bashrc" ] && . "$HOME/.bashrc"
"#;

pub fn bash_rcfile(integration: &str) -> String {
    format!("{BASH_STARTUP}{integration}")
}

fn shell_quote(value: &str) -> String {
    format!("'{}'", value.replace('\'', "'\\''"))
}

/// Shim `.zshenv` that sources the user's real `.zshenv`, preserves any
/// `ZDOTDIR` override, then keeps the shim directory only as a non-exported
/// shell variable for the next zsh startup file. Child processes never inherit
/// the temporary shim path.
pub fn zsh_env_rc(shim_dir: &str) -> String {
    let shim = shell_quote(shim_dir);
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

pub fn zsh_profile_rc(shim_dir: &str) -> String {
    let shim = shell_quote(shim_dir);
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

pub fn zsh_rc(integration: &str) -> String {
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
{integration}"#
    )
}

/// Integration script for a shell basename (`bash`, `zsh`, `/bin/bash`, ...).
pub fn script_for_shell(shell: &str) -> Option<&'static str> {
    let base = std::path::Path::new(shell)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or(shell)
        .to_ascii_lowercase();
    if base == "bash" || base.ends_with("-bash") {
        Some(BASH_INTEGRATION)
    } else if base == "zsh" || base.ends_with("-zsh") {
        Some(ZSH_INTEGRATION)
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_bash_and_zsh_paths() {
        assert_eq!(script_for_shell("/bin/bash"), Some(BASH_INTEGRATION));
        assert_eq!(script_for_shell("zsh"), Some(ZSH_INTEGRATION));
        assert_eq!(script_for_shell("/usr/bin/fish"), None);
        assert!(BASH_INTEGRATION.contains("__rs_osc133_ps0"));
        assert!(!BASH_INTEGRATION.contains("PS0=$'"));
        let rc = bash_rcfile(BASH_INTEGRATION);
        assert!(rc.contains("$HOME/.bash_profile"));
        assert!(rc.contains("__rs_osc133_ps0"));
        let zsh_shim = zsh_env_rc("/tmp/rsterm-shim");
        assert!(zsh_shim.contains("ZDOTDIR='/tmp/rsterm-shim'"));
        assert!(zsh_shim.contains("unset _RSTERM_USER_ZDOTDIR"));
        let zsh_profile = zsh_profile_rc("/tmp/rsterm-shim");
        assert!(zsh_profile.contains(".zprofile"));
        let rc = zsh_rc(ZSH_INTEGRATION);
        assert!(rc.contains(".zshrc"));
        assert!(rc.contains("unset __rs_user_zdotdir __rs_zdotdir_set"));
        assert!(rc.contains("__rs_osc133_precmd"));
    }
}
