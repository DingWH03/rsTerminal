//! Best-effort cmd.exe prompt integration for local Windows terminals.
//!
//! cmd.exe has no portable pre/post-command hooks, so only the prompt path
//! (OSC 7) and prompt-start marker (OSC 133;A) are injected through PROMPT.

use super::LocalLaunch;

pub(super) fn prepare_local() -> Option<LocalLaunch> {
    let original = std::env::var("PROMPT")
        .ok()
        .filter(|value| !value.is_empty())
        .unwrap_or_else(|| "$P$G".to_string());
    // `$E` is the ESC character in Windows 10+ cmd prompt strings; `$P` is
    // the current drive/path and expands on every prompt.
    let prompt = format!("$E]7;file:///$P$E\\$E]133;A$E\\{original}$E]133;B$E\\");
    Some(LocalLaunch {
        args: Vec::new(),
        env: vec![("PROMPT", prompt)],
        cleanup_paths: Vec::new(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cmd_prompt_preserves_original_prompt_suffix() {
        let plan = prepare_local().expect("cmd plan");
        let (_, prompt) = plan.env.iter().find(|(key, _)| *key == "PROMPT").unwrap();
        assert!(prompt.starts_with("$E]7;file:///$P$E\\$E]133;A$E\\"));
        assert!(prompt.ends_with("$E]133;B$E\\"));
    }
}
