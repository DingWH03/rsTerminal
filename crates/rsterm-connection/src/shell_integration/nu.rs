//! Nushell integration through an extra `--config` that loads the user's
//! config and installs prompt/execution hooks.

use super::{LocalLaunch, RemoteFile, RemoteLaunch, posix_quote, write_private_file};

pub(super) const INTEGRATION: &str = r#"# rsTerminal nushell integration (best-effort OSC 7 + OSC 133)
let __rs_user_env = ($env._RSTERM_USER_NU_ENV? | default "")
if not ($__rs_user_env | is-empty) and ($__rs_user_env | path exists) {
    try { source $__rs_user_env } catch {}
}
let __rs_user_config = ($env._RSTERM_USER_NU_CONFIG? | default "")
if not ($__rs_user_config | is-empty) and ($__rs_user_config | path exists) {
    try { source $__rs_user_config } catch {}
}
$env.config = ($env.config | default {})
$env.config.hooks = ($env.config.hooks | default {})
let __rs_esc = (char esc)
let __rs_st = $__rs_esc + "\\"
let __rs_pre_prompt = {||
    let __rs_host = (sys host | get hostname)
    let __rs_code = ($env.LAST_EXIT_CODE? | default 0)
    let __rs_msg = $__rs_esc + "]133;D;" + ($__rs_code | into string) + $__rs_st + $__rs_esc + "]7;file://" + $__rs_host + $env.PWD + $__rs_st + $__rs_esc + "]133;A" + $__rs_st
    print -n $__rs_msg
}
$env.config.hooks.pre_prompt = (($env.config.hooks.pre_prompt? | default []) | append $__rs_pre_prompt)
let __rs_pre_execution = {||
    let __rs_msg = $__rs_esc + "]133;C" + $__rs_st
    print -n $__rs_msg
}
$env.config.hooks.pre_execution = (($env.config.hooks.pre_execution? | default []) | append $__rs_pre_execution)
try {
    if (($env.PROMPT_COMMAND? | describe) == "closure") {
        let __rs_old_prompt = $env.PROMPT_COMMAND
        $env.PROMPT_COMMAND = {|| (do $__rs_old_prompt) + $__rs_esc + "]133;B" + $__rs_st }
    }
} catch {}
"#;

pub(super) fn prepare_local(seq: u64, user_config: Option<&str>) -> Option<LocalLaunch> {
    let path = std::env::temp_dir().join(format!("rsterm-nu-{}-{seq}.nu", std::process::id()));
    write_private_file(&path, INTEGRATION).ok()?;
    let env = vec![
        (
            "_RSTERM_USER_NU_CONFIG",
            user_config.unwrap_or("").to_string(),
        ),
        (
            "_RSTERM_USER_NU_ENV",
            user_config
                .map(|path| path.replace("config.nu", "env.nu"))
                .unwrap_or_default(),
        ),
    ];
    Some(LocalLaunch {
        args: vec![
            "--config".into(),
            path.to_string_lossy().into_owned(),
            "-l".into(),
        ],
        env,
        cleanup_paths: vec![path],
    })
}

pub(super) fn prepare_remote(shell_path: &str, token: &str) -> RemoteLaunch {
    let dir = format!("/tmp/rsterm-integration-{token}");
    let path = format!("{dir}/config.nu");
    let shell_exec = format!(
        "^{} --config {} -l",
        posix_quote(shell_path),
        posix_quote(&path)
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
    fn integration_installs_hooks_and_loads_user_config() {
        assert!(INTEGRATION.contains("_RSTERM_USER_NU_CONFIG"));
        assert!(INTEGRATION.contains("pre_prompt"));
        assert!(INTEGRATION.contains("pre_execution"));
        assert!(INTEGRATION.contains("]133;A"));
        assert!(INTEGRATION.contains("]133;C"));
        assert!(INTEGRATION.contains("]7;file://"));
    }
}
