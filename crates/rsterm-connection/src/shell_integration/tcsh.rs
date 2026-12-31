//! C shell / tcsh integration through a temporary HOME `.tcshrc` shim.
//!
//! `tcsh -l` loads `$HOME/.tcshrc`, so the shim restores the real HOME before
//! sourcing the user's `.tcshrc`/`.cshrc` and installing precmd/postcmd aliases.
//! The user's `.login` is then loaded normally from the restored HOME.

use super::{LocalLaunch, RemoteFile, RemoteLaunch, create_private_dir, write_private_file};

fn tcsh_quote(value: &str) -> String {
    format!("\"{}\"", value.replace('\\', "\\\\").replace('"', "\\\""))
}

fn tcshrc_shim(user_home: &str, real_home: &str) -> String {
    let mut content = String::from("# rsTerminal tcsh integration shim\n");
    content.push_str(&format!(
        "if ( $?_RSTERM_USER_HOME ) then\n  setenv HOME \"$_RSTERM_USER_HOME\"\nelse\n  setenv HOME {}\nendif\nunsetenv _RSTERM_USER_HOME\n",
        tcsh_quote(real_home)
    ));
    content.push_str(
        "if ( -r \"$HOME/.tcshrc\" ) then\n  source \"$HOME/.tcshrc\"\nelse if ( -r \"$HOME/.cshrc\" ) then\n  source \"$HOME/.cshrc\"\nendif\n",
    );
    content.push_str(
        r#"# rsTerminal tcsh integration (OSC 7 + OSC 133)
setenv RSTERM_HOST `uname -n 2>/dev/null`
alias precmd 'printf "\033]133;D;%s\033\\\033]7;file://%s%s\033\\\033]133;A\033\\" "$status" "$RSTERM_HOST" "$cwd"'
alias postcmd 'printf "\033]133;C\033\\"'
alias cwdcmd 'printf "\033]7;file://%s%s\033\\" "$RSTERM_HOST" "$cwd"'
"#,
    );
    let _ = user_home;
    content
}

pub(super) fn prepare_local(seq: u64, user_home: &str) -> Option<LocalLaunch> {
    let dir = std::env::temp_dir().join(format!("rsterm-tcsh-{}-{seq}", std::process::id()));
    create_private_dir(&dir).ok()?;
    if write_private_file(&dir.join(".tcshrc"), &tcshrc_shim(user_home, user_home)).is_err() {
        let _ = std::fs::remove_dir_all(&dir);
        return None;
    }
    Some(LocalLaunch {
        args: vec!["-l".into()],
        env: vec![
            ("HOME", dir.to_string_lossy().into_owned()),
            ("_RSTERM_USER_HOME", user_home.to_string()),
        ],
        cleanup_paths: vec![dir],
    })
}

pub(super) fn prepare_remote(shell_path: &str, token: &str) -> RemoteLaunch {
    let dir = format!("/tmp/rsterm-integration-{token}");
    let path = format!("{dir}/.tcshrc");
    let shell_exec = format!(
        "setenv _RSTERM_USER_HOME \"$HOME\"; setenv HOME '{}'; exec '{}' -l",
        dir, shell_path
    );
    RemoteLaunch {
        dir,
        files: vec![RemoteFile {
            path,
            content: tcshrc_shim("", ""),
        }],
        shell_exec,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shim_restores_home_and_sources_user_config() {
        let shim = tcshrc_shim("/home/u", "/home/u");
        assert!(shim.contains("setenv HOME"));
        assert!(shim.contains("$HOME/.tcshrc"));
        assert!(shim.contains("$HOME/.cshrc"));
        assert!(shim.contains("alias precmd"));
        assert!(shim.contains("alias postcmd"));
        assert!(shim.contains("]133;A"));
        assert!(shim.contains("]7;file://"));
    }
}
