//! Fish startup integration loaded through `fish -C/--init-command`.
//!
//! Unlike zsh's ZDOTDIR shim, fish can load an extra script after its normal
//! configuration files, so its config location is never moved or exposed to
//! child processes.

use super::{LocalLaunch, RemoteFile, RemoteLaunch, fish_quote, posix_quote, write_private_file};

pub(super) const INTEGRATION: &str = r#"# rsTerminal fish integration (OSC 7 + OSC 133)
if functions -q fish_prompt; and not functions -q __rs_original_fish_prompt
    functions -c fish_prompt __rs_original_fish_prompt
end
function __rs_osc133_preexec --on-event fish_preexec
    printf '\033]133;C\033\\'
end
function fish_prompt
    set -l __rs_status $status
    set -l __rs_host $hostname
    if test -z "$__rs_host"
        set __rs_host (uname -n 2>/dev/null)
    end
    printf '\033]133;D;%s\033\\' $__rs_status
    printf '\033]7;file://%s%s\033\\' $__rs_host $PWD
    printf '\033]133;A\033\\'
    if functions -q __rs_original_fish_prompt
        __rs_original_fish_prompt
    end
    set -l __rs_prompt_status $status
    printf '\033]133;B\033\\'
    return $__rs_prompt_status
end
"#;

pub(super) fn prepare_local(seq: u64) -> Option<LocalLaunch> {
    let path = std::env::temp_dir().join(format!("rsterm-fish-{}-{seq}.fish", std::process::id()));
    write_private_file(&path, INTEGRATION).ok()?;
    let path_text = path.to_string_lossy().into_owned();
    let source_cmd = format!("source {}", fish_quote(&path_text));
    Some(LocalLaunch {
        args: vec!["-l".into(), "-C".into(), source_cmd],
        env: Vec::new(),
        cleanup_paths: vec![path],
    })
}

pub(super) fn prepare_remote(shell_path: &str, token: &str) -> RemoteLaunch {
    let dir = format!("/tmp/rsterm-integration-{token}");
    let path = format!("{dir}/integration.fish");
    let source_cmd = format!("source {}", fish_quote(&path));
    let shell_exec = format!(
        "exec {} -l -C {}",
        posix_quote(shell_path),
        posix_quote(&source_cmd)
    );
    RemoteLaunch {
        dir,
        files: vec![RemoteFile {
            path,
            content: INTEGRATION.to_string(),
        }],
        shell_exec,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn integration_defines_fish_events_without_zdotdir_hijack() {
        assert!(INTEGRATION.contains("fish_preexec"));
        assert!(INTEGRATION.contains("function fish_prompt"));
        assert!(INTEGRATION.contains("__rs_original_fish_prompt"));
        assert!(INTEGRATION.contains("133;B"));
        assert!(INTEGRATION.contains("133;C"));
        assert!(INTEGRATION.contains("133;D"));
        assert!(INTEGRATION.contains("]7;file://"));
        assert!(!INTEGRATION.contains("ZDOTDIR"));
        assert!(!INTEGRATION.contains("XDG_CONFIG_HOME"));
    }
}
