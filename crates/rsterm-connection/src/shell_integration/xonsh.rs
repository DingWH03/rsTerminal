//! Xonsh integration loaded with `--rc <temp>` while still sourcing the user's
//! default xonsh config files explicitly.

use super::{LocalLaunch, RemoteFile, RemoteLaunch, posix_quote, tmux, write_private_file};

pub(super) const INTEGRATION: &str = r#"# rsTerminal xonsh integration (OSC 7 + OSC 133)
import os as _rs_os
import socket as _rs_socket
import sys as _rs_sys
from xonsh.built_ins import XSH as _rs_XSH
from xonsh.events import events as _rs_events

try:
    from xonsh.environ import (
        default_xonshrc as _rs_default_rc,
        default_xonshrcdir as _rs_default_rcdir,
        xonshrc_context as _rs_rc_context,
    )
    _rs_rc_context(
        rcfiles=_rs_default_rc(_rs_XSH.env),
        rcdirs=_rs_default_rcdir(_rs_XSH.env),
        execer=_rs_XSH.execer,
        ctx=_rs_XSH.ctx,
        env=_rs_XSH.env,
        login=True,
    )
except Exception:
    pass


def _rs_write(text):
    _rs_sys.stdout.write(text)
    _rs_sys.stdout.flush()


_rs_last_status = 0
_rs_host = _rs_socket.gethostname()


@_rs_events.on_postcommand
def _rs_on_postcommand(rtn=0, **_):
    global _rs_last_status
    _rs_last_status = rtn


@_rs_events.on_pre_prompt
def _rs_on_pre_prompt(**_):
    _rs_write(
        "\x1b]133;D;" + str(_rs_last_status) + "\x1b\\"
        + "\x1b]7;file://" + _rs_host + _rs_os.getcwd() + "\x1b\\"
        + "\x1b]133;A\x1b\\"
    )


@_rs_events.on_precommand
def _rs_on_precommand(**_):
    _rs_write("\x1b]133;C\x1b\\")


try:
    _rs_prompt = _rs_XSH.env.get("PROMPT", "")
    _rs_XSH.env["PROMPT"] = str(_rs_prompt) + "\x1b]133;B\x1b\\"
except Exception:
    pass

"#;

fn pane_inner_script(shell_path: &str, rc_path: &str) -> String {
    format!(
        "exec {} --rc {} -i",
        tmux::double_quote(shell_path),
        tmux::double_quote(rc_path)
    )
}

fn integration_content(tmux_default: Option<&str>) -> String {
    let Some(default_command) = tmux_default else {
        return INTEGRATION.to_string();
    };
    format!(
        "{INTEGRATION}\ntry:\n    import shutil as _rs_shutil\n    import subprocess as _rs_sp\n    _rs_tmux_bin = _rs_shutil.which(\"tmux\")\n    _rs_tmux_default = {default_command:?}\n    if _rs_tmux_bin:\n        def _rs_tmux_alias(args, stdin=None, stdout=None, stderr=None):\n            argv = list(args)\n            prefix = [_rs_tmux_bin]\n            if len(argv) >= 2 and argv[0] in (\"-L\", \"-S\"):\n                prefix += argv[:2]\n                argv = argv[2:]\n            if argv and (argv[0] in (\"-V\", \"--version\", \"-h\", \"--help\", \"ls\", \"has-session\") or argv[0].startswith((\"list-\", \"show-\", \"kill-\"))):\n                return _rs_sp.call(prefix + argv, stdin=stdin, stdout=stdout, stderr=stderr)\n            call = prefix + [\"start-server\", \";\", \"set-option\", \"-g\", \"default-command\", _rs_tmux_default, \";\"] + (argv or [\"new-session\"])\n            return _rs_sp.call(call, stdin=stdin, stdout=stdout, stderr=stderr)\n        try:\n            _rs_XSH.aliases[\"tmux\"] = _rs_tmux_alias\n        except Exception:\n            pass\nexcept Exception:\n    pass\n"
    )
}

fn integration_content_for_fallback(shell_path: &str, rc_path: &str) -> String {
    let command = tmux::shell_command(&pane_inner_script(shell_path, rc_path));
    integration_content(Some(&command))
}

pub(super) fn stable_tmux_files(
    shell_path: &str,
    dir: &str,
    entry_path: &str,
) -> Vec<(String, String)> {
    let rc_path = format!("{dir}/xonshrc.py");
    let content = integration_content(Some(&tmux::run_script_with_fallback(
        entry_path, shell_path,
    )));
    let entry = format!(
        "#!/bin/sh\n__RSTERM_INTEGRITY_GUARD__\nif [ -r {rc} ]; then exec {shell} --rc {rc} -i; fi\nexec {shell} -l -i\n",
        rc = posix_quote(&rc_path),
        shell = posix_quote(shell_path)
    );
    vec![
        ("xonshrc.py".to_string(), content),
        ("entry.sh".to_string(), entry),
    ]
}

pub(super) fn prepare_local(
    seq: u64,
    _shell_path: &str,
    tmux_default: Option<&str>,
) -> Option<LocalLaunch> {
    let path = std::env::temp_dir().join(format!("rsterm-xonsh-{}-{seq}.py", std::process::id()));
    write_private_file(&path, &integration_content(tmux_default)).ok()?;
    Some(LocalLaunch {
        args: vec![
            "--rc".into(),
            path.to_string_lossy().into_owned(),
            "-i".into(),
        ],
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
    let path = format!("{dir}/xonshrc.py");
    let content = tmux_default
        .map(|default| integration_content(Some(default)))
        .unwrap_or_else(|| integration_content_for_fallback(shell_path, &path));
    let shell_exec = format!(
        "exec {} --rc {} -i",
        posix_quote(shell_path),
        posix_quote(&path)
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
    fn integration_loads_user_rcs_and_emits_semantic_markers() {
        assert!(INTEGRATION.contains("default_xonshrc"));
        assert!(INTEGRATION.contains("on_pre_prompt"));
        assert!(INTEGRATION.contains("on_postcommand"));
        assert!(INTEGRATION.contains("on_precommand"));
        assert!(INTEGRATION.contains("]133;A"));
        assert!(INTEGRATION.contains("]133;B"));
        assert!(INTEGRATION.contains("]133;C"));
        assert!(INTEGRATION.contains("]133;D;"));
        assert!(INTEGRATION.contains("]7;file://"));
    }

    #[test]
    fn local_plan_uses_temp_rc_file() {
        let plan =
            prepare_local(7, "xonsh", Some("/bin/sh '/tmp/entry.sh'")).expect("xonsh local plan");
        assert_eq!(plan.args[0], "--rc");
        assert!(plan.args[1].contains("rsterm-xonsh-"));
        for path in &plan.cleanup_paths {
            let _ = std::fs::remove_file(path);
        }
    }
}
