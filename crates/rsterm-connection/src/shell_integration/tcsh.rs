//! C shell / tcsh integration through a temporary HOME `.tcshrc` shim.
//!
//! Both `.tcshrc` and `.cshrc` are written so tcsh and csh both source the
//! shim. The shim restores the real HOME before sourcing the user config and
//! installing precmd/postcmd/cwdcmd aliases.

use super::{LocalLaunch, RemoteFile, RemoteLaunch, create_private_dir, write_private_file};

fn tcsh_quote(value: &str) -> String {
    format!("\"{}\"", value.replace('\\', "\\\\").replace('"', "\\\""))
}

fn tcshrc_shim() -> String {
    r#"# rsTerminal tcsh/csh integration shim
if ( $?_RSTERM_USER_HOME ) then
  setenv HOME "$_RSTERM_USER_HOME"
  unsetenv _RSTERM_USER_HOME
endif
if ( -r "$HOME/.tcshrc" ) then
  source "$HOME/.tcshrc"
else if ( -r "$HOME/.cshrc" ) then
  source "$HOME/.cshrc"
endif
# rsTerminal tcsh integration (OSC 7 + OSC 133)
setenv RSTERM_HOST `uname -n 2>/dev/null`
alias precmd 'printf "\033]133;D;%s\033\\\033]7;file://%s%s\033\\\033]133;A\033\\\033]133;B\033\\" "$status" "$RSTERM_HOST" "$cwd"'
alias postcmd 'printf "\033]133;C\033\\"'
alias cwdcmd 'printf "\033]7;file://%s%s\033\\" "$RSTERM_HOST" "$cwd"'
"#
    .to_string()
}

pub(super) fn prepare_local(seq: u64, _user_home: &str) -> Option<LocalLaunch> {
    let dir = std::env::temp_dir().join(format!("rsterm-tcsh-{}-{seq}", std::process::id()));
    create_private_dir(&dir).ok()?;
    let shim = tcshrc_shim();
    for name in [".tcshrc", ".cshrc"] {
        if write_private_file(&dir.join(name), &shim).is_err() {
            let _ = std::fs::remove_dir_all(&dir);
            return None;
        }
    }
    let home = _user_home.to_string();
    Some(LocalLaunch {
        args: vec!["-l".into()],
        env: vec![
            ("HOME", dir.to_string_lossy().into_owned()),
            ("_RSTERM_USER_HOME", home),
        ],
        cleanup_paths: vec![dir],
    })
}

pub(super) fn prepare_remote(shell_path: &str, token: &str) -> RemoteLaunch {
    let dir = format!("/tmp/rsterm-integration-{token}");
    let shim = tcshrc_shim();
    let shell_exec = format!(
        "setenv _RSTERM_USER_HOME \"$HOME\"; setenv HOME {}; exec {} -l",
        tcsh_quote(&dir),
        tcsh_quote(shell_path)
    );
    RemoteLaunch {
        dir,
        files: vec![
            RemoteFile {
                path: format!("/tmp/rsterm-integration-{token}/.tcshrc"),
                content: shim.clone(),
            },
            RemoteFile {
                path: format!("/tmp/rsterm-integration-{token}/.cshrc"),
                content: shim,
            },
        ],
        shell_exec,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shim_restores_home_and_sources_user_config() {
        let shim = tcshrc_shim();
        assert!(shim.contains("setenv HOME"));
        assert!(shim.contains("$HOME/.tcshrc"));
        assert!(shim.contains("$HOME/.cshrc"));
        assert!(shim.contains("alias precmd"));
        assert!(shim.contains("alias postcmd"));
        assert!(shim.contains("]133;A"));
        assert!(shim.contains("]133;B"));
        assert!(shim.contains("]7;file://"));
    }
}
