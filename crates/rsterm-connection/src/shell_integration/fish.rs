//! Fish startup integration loaded through `fish -C/--init-command`.
//!
//! Unlike zsh's ZDOTDIR shim, fish can load an extra script after its normal
//! configuration files, so its config location is never moved or exposed to
//! child processes.

use super::{
    LocalLaunch, RemoteFile, RemoteLaunch, fish_quote, posix_quote, tmux, write_private_file,
};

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

fn supports_init_command(shell_path: &str) -> bool {
    let output = std::process::Command::new(shell_path)
        .arg("--version")
        .output();
    let Ok(output) = output else {
        return true;
    };
    let text = String::from_utf8_lossy(&output.stdout);
    let version = text.split_whitespace().last().unwrap_or("");
    let mut parts = version.split('.');
    let major = parts.next().and_then(|v| v.parse::<u32>().ok());
    let minor = parts.next().and_then(|v| v.parse::<u32>().ok());
    match (major, minor) {
        (Some(major), Some(minor)) => major > 2 || (major == 2 && minor >= 6),
        _ => true,
    }
}

fn pane_inner_script(shell_path: &str, rc_path: &str) -> String {
    format!(
        "exec {} -l -C {}",
        tmux::double_quote(shell_path),
        tmux::double_quote(&format!("source {}", tmux::double_quote(rc_path)))
    )
}

fn integration_content(tmux_default: Option<&str>) -> String {
    let mut content = INTEGRATION.to_string();
    if let Some(default_command) = tmux_default {
        content.push_str(&tmux::fish_function(default_command));
    }
    content
}

pub(super) fn stable_tmux_files(
    shell_path: &str,
    dir: &str,
    entry_path: &str,
) -> Vec<(String, String)> {
    let shell = posix_quote(shell_path);
    if supports_init_command(shell_path) {
        let file = format!("{dir}/integration.fish");
        let content = integration_content(Some(&tmux::run_script_with_fallback(
            entry_path, shell_path,
        )));
        let source_cmd = format!("source {}", fish_quote(&file));
        let entry = format!(
            "#!/bin/sh\n__RSTERM_INTEGRITY_GUARD__\nif [ -r {file_q} ]; then exec {shell} -l -C {cmd}; fi\nexec {shell} -l\n",
            file_q = posix_quote(&file),
            shell = shell,
            cmd = posix_quote(&source_cmd)
        );
        vec![
            ("integration.fish".to_string(), content),
            ("entry.sh".to_string(), entry),
        ]
    } else {
        vec![(
            "entry.sh".to_string(),
            format!("#!/bin/sh\n__RSTERM_INTEGRITY_GUARD__\nexec {} -l\n", shell),
        )]
    }
}

fn integration_content_for_fallback(shell_path: &str, rc_path: &str) -> String {
    let command = tmux::shell_command(&pane_inner_script(shell_path, rc_path));
    integration_content(Some(&command))
}

pub(super) fn prepare_local(
    seq: u64,
    shell_path: &str,
    tmux_default: Option<&str>,
) -> Option<LocalLaunch> {
    // Fish before 2.6 has no --init-command/-C: fall back to a plain shell.
    if !supports_init_command(shell_path) {
        return None;
    }
    let path = std::env::temp_dir().join(format!("rsterm-fish-{}-{seq}.fish", std::process::id()));
    let path_text = path.to_string_lossy().into_owned();
    write_private_file(&path, &integration_content(tmux_default)).ok()?;
    let source_cmd = format!("source {}", fish_quote(&path_text));
    Some(LocalLaunch {
        args: vec!["-l".into(), "-C".into(), source_cmd],
        env: Vec::new(),
        cleanup_paths: vec![path],
    })
}

pub(super) fn prepare_remote(
    shell_path: &str,
    token: &str,
    tmux_default: Option<&str>,
) -> RemoteLaunch {
    let dir = format!("/tmp/rsterm-integration-{token}");
    let path = format!("{dir}/integration.fish");
    let content = tmux_default
        .map(|default| integration_content(Some(default)))
        .unwrap_or_else(|| integration_content_for_fallback(shell_path, &path));
    let source_cmd = format!("source {}", fish_quote(&path));
    let shell_exec = format!(
        "exec {} -l -C {}",
        posix_quote(shell_path),
        posix_quote(&source_cmd)
    );
    RemoteLaunch {
        dir,
        files: vec![RemoteFile { content, path }],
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
