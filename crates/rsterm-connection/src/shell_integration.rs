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
}
case ";${PROMPT_COMMAND:-};" in
  *";__rs_osc133_prompt;"*) ;;
  *) PROMPT_COMMAND="__rs_osc133_prompt${PROMPT_COMMAND:+;$PROMPT_COMMAND}" ;;
esac
case "${PS0:-}" in
  *$'\033]133;C') ;;
  *) PS0=$'\033]133;C\033\\'"${PS0:-}" ;;
esac
"#;

pub const ZSH_INTEGRATION: &str = r#"# rsTerminal zsh integration (OSC 7 + OSC 133)
__rs_osc133_precmd() {
  local __rs_status=$?
  printf '\033]133;D;%s\033\\' "$__rs_status"
  printf '\033]7;file://%s%s\033\\' "${HOSTNAME:-}" "$PWD"
  printf '\033]133;A\033\\'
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
    }
}
