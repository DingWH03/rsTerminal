//! OSC 7 cwd and OSC 133 semantic shell prompt state.

use super::*;

impl Screen {
    /// OSC 133 — FinalTerm semantic prompts (`A`/`B`/`C`/`D`/`P`).
    pub(super) fn handle_osc133(&mut self, rest: &str) {
        let mut parts = rest.split(';');
        let Some(code) = parts.next() else {
            return;
        };
        match code {
            "A" => {
                // Prompt start (optionally followed by aid / extra fields).
                self.semantic.command_running = false;
                self.semantic.bump_mark(Osc133Kind::PromptStart);
            }
            "B" => {
                // Prompt end: the user is now editing a command line; no
                // command is executing yet.
                self.semantic.command_running = false;
                self.semantic.last_kind = Some(Osc133Kind::PromptEnd);
            }
            "C" => {
                // Command output/execution start.
                self.semantic.command_running = true;
                self.semantic.last_kind = Some(Osc133Kind::CommandStarted);
            }
            "D" => {
                let had_command = self.semantic.command_running;
                self.semantic.last_exit_status = parts.next().and_then(|s| s.parse().ok());
                self.semantic.command_running = false;
                if had_command {
                    self.semantic.command_finish_seq =
                        self.semantic.command_finish_seq.wrapping_add(1);
                }
                self.semantic.bump_mark(Osc133Kind::CommandFinished);
            }
            "P" => {
                // Property bag (WezTerm/Kitty): e.g. `P;k=i` initial prompt.
                let mut is_initial = false;
                for property in parts {
                    if property == "k=i" || property.starts_with("k=i") {
                        is_initial = true;
                    }
                    if let Some(cwd) = property.strip_prefix("Cwd=")
                        && !cwd.is_empty()
                    {
                        self.cwd = Some(parse_osc7_cwd(cwd).unwrap_or_else(|| cwd.to_string()));
                    }
                }
                self.semantic.last_kind = Some(Osc133Kind::PromptProperty);
                if is_initial {
                    self.semantic.command_running = false;
                    self.semantic.bump_mark(Osc133Kind::PromptProperty);
                }
            }
            _ => {}
        }
    }
}

impl Screen {
    /// VS Code shell integration (`OSC 633`) maps onto the same semantic
    /// prompt lifecycle as FinalTerm/Kitty `OSC 133`.
    pub(super) fn handle_osc633(&mut self, rest: &str) {
        let mut parts = rest.split(';');
        let Some(code) = parts.next() else {
            return;
        };
        match code {
            "A" => self.handle_osc133("A"),
            "B" => self.handle_osc133("B"),
            "C" => self.handle_osc133("C"),
            "D" => {
                let exit = parts.next().unwrap_or("");
                if exit.is_empty() {
                    self.handle_osc133("D");
                } else {
                    self.handle_osc133(&format!("D;{exit}"));
                }
            }
            "P" => {
                for property in parts {
                    if let Some(cwd) = property.strip_prefix("Cwd=")
                        && !cwd.is_empty()
                    {
                        self.cwd = Some(parse_osc7_cwd(cwd).unwrap_or_else(|| cwd.to_string()));
                    }
                }
            }
            _ => {}
        }
    }
}

/// Kind of the last OSC 133 sequence consumed by the screen.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Osc133Kind {
    PromptStart,
    PromptEnd,
    CommandStarted,
    OutputStart,
    CommandFinished,
    PromptProperty,
}

/// Shell-integration state derived from OSC 133 (and used with OSC 7 cwd).
#[derive(Debug, Clone, Default)]
pub struct SemanticShell {
    /// Bumps when a prompt begins (`A` / `P;k=i`) or a command finishes (`D`).
    /// UI can watch this to refresh (e.g. sidebar file listing) without injecting hooks.
    pub mark_seq: u64,
    /// True between command execution start (`C`) and command end (`D`).
    pub command_running: bool,
    /// Exit status from the last `OSC 133;D;<n>`, if provided.
    pub last_exit_status: Option<i32>,
    /// Monotonic counter bumped when a command finishes (`OSC 133;D`).
    pub command_finish_seq: u64,
    pub last_kind: Option<Osc133Kind>,
}

impl SemanticShell {
    fn bump_mark(&mut self, kind: Osc133Kind) {
        self.mark_seq = self.mark_seq.wrapping_add(1);
        self.last_kind = Some(kind);
    }
}

/// Parse OSC 7 payload (`file://hostname/path` or plain path) into a filesystem path string.
pub(super) fn parse_osc7_cwd(payload: &str) -> Option<String> {
    let payload = payload.trim();
    if payload.is_empty() {
        return None;
    }
    if let Some(rest) = payload.strip_prefix("file://") {
        // file://hostname/path or file:///path
        let path_part = if let Some(idx) = rest.find('/') {
            &rest[idx..]
        } else {
            rest
        };
        // Percent-decode common escapes
        let decoded = percent_decode(path_part);
        if decoded.is_empty() {
            None
        } else {
            Some(decoded)
        }
    } else if payload.starts_with('/') {
        Some(payload.to_string())
    } else {
        // Windows-style or host-relative — keep as-is
        Some(payload.to_string())
    }
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let h = hex_nibble(bytes[i + 1]);
            let l = hex_nibble(bytes[i + 2]);
            if let (Some(h), Some(l)) = (h, l) {
                out.push((h << 4) | l);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_nibble(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

#[cfg(test)]
mod osc7_tests {
    use super::parse_osc7_cwd;

    #[test]
    fn osc7_file_uri() {
        assert_eq!(
            parse_osc7_cwd("file://hostname/home/user/proj"),
            Some("/home/user/proj".into())
        );
        assert_eq!(
            parse_osc7_cwd("file:///tmp/foo%20bar"),
            Some("/tmp/foo bar".into())
        );
    }

    #[test]
    fn osc7_plain_path() {
        assert_eq!(parse_osc7_cwd("/var/log"), Some("/var/log".into()));
    }
}

#[cfg(test)]
mod osc133_tests {
    use super::Osc133Kind;
    use crate::parser::TermHandler;
    use crate::screen::Screen;

    #[test]
    fn osc133_prompt_and_command_lifecycle() {
        let mut screen = Screen::new(2, 40);
        screen.osc_dispatch("133;A");
        assert_eq!(screen.semantic.mark_seq, 1);
        assert!(!screen.semantic.command_running);
        assert_eq!(screen.semantic.last_kind, Some(Osc133Kind::PromptStart));

        screen.osc_dispatch("133;B");
        assert!(!screen.semantic.command_running);
        assert_eq!(screen.semantic.mark_seq, 1);
        assert_eq!(screen.semantic.last_kind, Some(Osc133Kind::PromptEnd));

        screen.osc_dispatch("133;C");
        assert!(screen.semantic.command_running);
        assert_eq!(screen.semantic.last_kind, Some(Osc133Kind::CommandStarted));

        screen.osc_dispatch("133;D;0");
        assert!(!screen.semantic.command_running);
        assert_eq!(screen.semantic.last_exit_status, Some(0));
        assert_eq!(screen.semantic.mark_seq, 2);
        assert_eq!(screen.semantic.command_finish_seq, 1);
        assert_eq!(screen.semantic.last_kind, Some(Osc133Kind::CommandFinished));
    }

    #[test]
    fn osc133_initial_prompt_does_not_count_as_command_finish() {
        let mut screen = Screen::new(24, 80);
        screen.osc_dispatch("133;D;0");
        assert_eq!(screen.semantic.command_finish_seq, 0);
        screen.osc_dispatch("133;A");
        screen.osc_dispatch("133;C");
        screen.osc_dispatch("133;D;7");
        assert_eq!(screen.semantic.command_finish_seq, 1);
        assert_eq!(screen.semantic.last_exit_status, Some(7));
    }

    #[test]
    fn osc133_property_initial_prompt_bumps_mark() {
        let mut screen = Screen::new(2, 40);
        screen.osc_dispatch("133;P;k=i;Cwd=/tmp/rsterm");
        assert_eq!(screen.semantic.mark_seq, 1);
        assert_eq!(screen.semantic.last_kind, Some(Osc133Kind::PromptProperty));
        assert_eq!(screen.cwd.as_deref(), Some("/tmp/rsterm"));
    }

    #[test]
    fn osc7_then_133_updates_cwd_and_mark() {
        let mut screen = Screen::new(2, 40);
        screen.osc_dispatch("7;file://host/home/u/proj");
        screen.osc_dispatch("133;A");
        assert_eq!(screen.cwd.as_deref(), Some("/home/u/proj"));
        assert_eq!(screen.semantic.mark_seq, 1);
    }
}
