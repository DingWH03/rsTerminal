//! Conversions between runtime domain types and Flutter-facing DTOs.

use super::*;
use crate::api::types::PortForwardData;
use rsterm_data::persist::types::SavedPortForward;

// ───────────────────────────── DTO mapping ─────────────────────────────

pub(super) fn ok_result() -> OpResult {
    OpResult {
        ok: true,
        message: None,
        id: None,
    }
}

pub(super) fn err_result(message: impl Into<String>) -> OpResult {
    OpResult {
        ok: false,
        message: Some(message.into()),
        id: None,
    }
}

pub(super) fn resolve_profile_or_default(
    profiles: &[TerminalProfile],
    id: Option<&str>,
) -> TerminalProfile {
    if profiles.is_empty() {
        return TerminalProfile::default();
    }
    resolve_profile(profiles, id).clone()
}

pub(super) fn prefs_to_data(p: &rsterm_data::prefs::Prefs) -> PrefsData {
    PrefsData {
        language: match p.general.language {
            Language::System => "system",
            Language::ZhCN => "zh_cn",
            Language::En => "en",
        }
        .into(),
        ui_theme: match p.appearance.ui_theme {
            UiTheme::System => "system",
            UiTheme::Light => "light",
            UiTheme::Dark => "dark",
        }
        .into(),
        input_mode: match p.general.input_mode {
            InputInteractionMode::Pointer => "pointer",
            InputInteractionMode::Touch => "touch",
        }
        .into(),
        monitor_remote_files: p.general.monitor_remote_files,
        check_updates: p.general.check_updates,
        update_check_prompted: p.general.update_check_prompted,
        text_open_mode: match p.general.text_open_mode {
            TextOpenMode::Internal => "internal",
            TextOpenMode::External => "external",
        }
        .into(),
        editor_font_size: p.general.editor_font_size as f64,
        editor_show_search: p.general.editor_show_search,
        editor_word_wrap: p.general.editor_word_wrap,
        editor_search_width: p.general.editor_search_width as f64,
        file_view_mode: match p.file_manager.view_mode {
            PrefsFileViewMode::List => "list",
            PrefsFileViewMode::Details => "details",
            PrefsFileViewMode::Grid
            | PrefsFileViewMode::IconsSmall
            | PrefsFileViewMode::IconsLarge => "grid",
        }
        .into(),
        file_pane_layout: match p.file_manager.pane_layout {
            PrefsFilePaneLayout::Single => "single",
            PrefsFilePaneLayout::Dual => "dual",
        }
        .into(),
        file_show_hidden: p.file_manager.show_hidden,
        terminal_status_bar: p.chrome.terminal_status_bar,
        terminal_auto_highlight: p.general.terminal_auto_highlight,
        terminal_confirm_copy: p.general.terminal_confirm_copy,
        terminal_confirm_paste: p.general.terminal_confirm_paste,
        file_drag_mode: match p.file_manager.drag_mode {
            PrefsFileDragMode::Copy => "copy",
            PrefsFileDragMode::Move => "move",
        }
        .into(),
        pane_accent_colors: p
            .appearance
            .pane_accent_colors
            .iter()
            .map(|c| 0xFF00_0000 | ((c[0] as u32) << 16) | ((c[1] as u32) << 8) | c[2] as u32)
            .collect(),
        function_pane_width: p.chrome.function_pane_width.map(|v| v as f64),
        config_dir: rsterm_data::config_dir()
            .map(|p| p.display().to_string())
            .unwrap_or_default(),
        shortcuts: p
            .shortcuts
            .overrides
            .iter()
            .map(|(action, chord)| ShortcutData {
                action: action.clone(),
                chord: chord.clone(),
            })
            .collect(),
    }
}

pub(super) fn apply_prefs_data(p: &mut rsterm_data::prefs::Prefs, d: &PrefsData) {
    p.general.language = match d.language.as_str() {
        "zh_cn" => Language::ZhCN,
        "en" => Language::En,
        _ => Language::System,
    };
    p.appearance.ui_theme = match d.ui_theme.as_str() {
        "light" => UiTheme::Light,
        "dark" => UiTheme::Dark,
        _ => UiTheme::System,
    };
    p.general.input_mode = if d.input_mode == "touch" {
        InputInteractionMode::Touch
    } else {
        InputInteractionMode::Pointer
    };
    p.general.monitor_remote_files = d.monitor_remote_files;
    p.general.check_updates = d.check_updates;
    p.general.update_check_prompted = d.update_check_prompted;
    p.general.text_open_mode = if d.text_open_mode == "external" {
        TextOpenMode::External
    } else {
        TextOpenMode::Internal
    };
    p.general.editor_font_size = d.editor_font_size.clamp(8.0, 32.0) as f32;
    p.general.editor_show_search = d.editor_show_search;
    p.general.editor_word_wrap = d.editor_word_wrap;
    p.general.editor_search_width = d.editor_search_width.clamp(160.0, 720.0) as f32;
    p.file_manager = FileManagerPrefs {
        view_mode: match d.file_view_mode.as_str() {
            "grid" | "icons_small" | "icons_large" => PrefsFileViewMode::Grid,
            "details" => PrefsFileViewMode::Details,
            _ => PrefsFileViewMode::List,
        },
        pane_layout: if d.file_pane_layout == "single" {
            PrefsFilePaneLayout::Single
        } else {
            PrefsFilePaneLayout::Dual
        },
        show_hidden: d.file_show_hidden,
        drag_mode: if d.file_drag_mode == "move" {
            PrefsFileDragMode::Move
        } else {
            PrefsFileDragMode::Copy
        },
    };
    p.appearance.pane_accent_colors = d
        .pane_accent_colors
        .iter()
        .map(|v| {
            [
                ((v >> 16) & 0xFF) as u8,
                ((v >> 8) & 0xFF) as u8,
                (v & 0xFF) as u8,
            ]
        })
        .collect();
    p.chrome.function_pane_width = d.function_pane_width.map(|v| v as f32);
    p.chrome.terminal_status_bar = d.terminal_status_bar;
    p.general.terminal_auto_highlight = d.terminal_auto_highlight;
    p.general.terminal_confirm_copy = d.terminal_confirm_copy;
    p.general.terminal_confirm_paste = d.terminal_confirm_paste;
    p.shortcuts.overrides = d
        .shortcuts
        .iter()
        .map(|s| (s.action.clone(), s.chord.clone()))
        .collect();
}

pub(super) fn connection_to_data(c: &SavedConnection) -> ConnectionData {
    let mut env_vars: Vec<EnvVarData> = c
        .env_vars
        .iter()
        .map(|(k, v)| EnvVarData {
            key: k.clone(),
            value: v.clone(),
        })
        .collect();
    env_vars.sort_by(|a, b| a.key.cmp(&b.key));
    ConnectionData {
        id: c.id.clone(),
        name: c.name.clone(),
        conn_type: c.conn_type.as_str().to_string(),
        favorite: c.favorite,
        last_connected: c.last_connected.clone(),
        shell: c.shell.clone(),
        working_dir: c.working_dir.clone(),
        ssh_host: c.ssh_host.clone(),
        ssh_port: c.ssh_port.map(|p| p as u32),
        ssh_user: c.ssh_user.clone(),
        proxy_jump: c.proxy_jump.clone(),
        port_forwards: c
            .port_forwards
            .iter()
            .map(|forward| PortForwardData {
                kind: forward.kind.clone(),
                bind_host: forward.bind_host.clone(),
                bind_port: forward.bind_port as u32,
                target_host: forward.target_host.clone(),
                target_port: forward.target_port as u32,
            })
            .collect(),
        ssh_password: None,
        has_ssh_password: c
            .ssh_password
            .as_deref()
            .is_some_and(|password| !password.is_empty()),
        auth_user_id: c.auth_user_id.clone(),
        profile_id: c.profile_id.clone(),
        env_vars,
        serial_port: c.serial_port.clone(),
        serial_baud: c.serial_baud,
        ble_device: c.ble_device.clone(),
    }
}

fn saved_port_forward_from_data(forward: &PortForwardData) -> SavedPortForward {
    SavedPortForward {
        kind: forward.kind.trim().to_ascii_lowercase(),
        bind_host: forward.bind_host.trim().to_string(),
        bind_port: forward.bind_port.min(u16::MAX as u32) as u16,
        target_host: forward.target_host.trim().to_string(),
        target_port: forward.target_port.min(u16::MAX as u32) as u16,
    }
}

pub(super) fn connection_from_data(d: &ConnectionData) -> SavedConnection {
    let conn_type = match d.conn_type.as_str() {
        "ssh" => ConnectionType::Ssh,
        "serial" => ConnectionType::Serial,
        "ble" => ConnectionType::Ble,
        _ => ConnectionType::Local,
    };
    SavedConnection {
        id: d.id.clone(),
        name: d.name.clone(),
        conn_type,
        favorite: d.favorite,
        last_connected: d.last_connected.clone(),
        shell: d.shell.clone(),
        working_dir: d.working_dir.clone(),
        ssh_host: d.ssh_host.clone(),
        ssh_port: d.ssh_port.map(|p| p.min(u16::MAX as u32) as u16),
        ssh_user: d.ssh_user.clone(),
        proxy_jump: d
            .proxy_jump
            .clone()
            .map(|value| value.trim().to_string())
            .filter(|value| !value.is_empty()),
        port_forwards: d
            .port_forwards
            .iter()
            .map(saved_port_forward_from_data)
            .collect(),
        ssh_password: d
            .ssh_password
            .clone()
            .filter(|password| !password.is_empty()),
        auth_user_id: d.auth_user_id.clone(),
        profile_id: d.profile_id.clone(),
        env_vars: d
            .env_vars
            .iter()
            .filter(|e| !e.key.trim().is_empty())
            .map(|e| (e.key.clone(), e.value.clone()))
            .collect::<HashMap<_, _>>(),
        serial_port: d.serial_port.clone(),
        serial_baud: d.serial_baud,
        ble_device: d.ble_device.clone(),
    }
}

pub(super) fn theme_to_data(t: &TerminalTheme) -> ThemeColors {
    ThemeColors {
        bg: rgba_to_argb(t.bg),
        fg: rgba_to_argb(t.fg),
        cursor: rgba_to_argb(t.cursor),
        selection: rgba_to_argb(t.selection),
        scrollbar_thumb: rgba_to_argb(t.scrollbar_thumb),
        scrollbar_thumb_hover: rgba_to_argb(t.scrollbar_thumb_hover),
        black: rgba_to_argb(t.black),
        red: rgba_to_argb(t.red),
        green: rgba_to_argb(t.green),
        yellow: rgba_to_argb(t.yellow),
        blue: rgba_to_argb(t.blue),
        magenta: rgba_to_argb(t.magenta),
        cyan: rgba_to_argb(t.cyan),
        white: rgba_to_argb(t.white),
        bright_black: rgba_to_argb(t.bright_black),
        bright_red: rgba_to_argb(t.bright_red),
        bright_green: rgba_to_argb(t.bright_green),
        bright_yellow: rgba_to_argb(t.bright_yellow),
        bright_blue: rgba_to_argb(t.bright_blue),
        bright_magenta: rgba_to_argb(t.bright_magenta),
        bright_cyan: rgba_to_argb(t.bright_cyan),
        bright_white: rgba_to_argb(t.bright_white),
    }
}

pub(super) fn theme_from_data(t: &ThemeColors) -> TerminalTheme {
    TerminalTheme {
        bg: argb_to_rgba(t.bg),
        fg: argb_to_rgba(t.fg),
        cursor: argb_to_rgba(t.cursor),
        selection: argb_to_rgba(t.selection),
        scrollbar_thumb: argb_to_rgba(t.scrollbar_thumb),
        scrollbar_thumb_hover: argb_to_rgba(t.scrollbar_thumb_hover),
        black: argb_to_rgba(t.black),
        red: argb_to_rgba(t.red),
        green: argb_to_rgba(t.green),
        yellow: argb_to_rgba(t.yellow),
        blue: argb_to_rgba(t.blue),
        magenta: argb_to_rgba(t.magenta),
        cyan: argb_to_rgba(t.cyan),
        white: argb_to_rgba(t.white),
        bright_black: argb_to_rgba(t.bright_black),
        bright_red: argb_to_rgba(t.bright_red),
        bright_green: argb_to_rgba(t.bright_green),
        bright_yellow: argb_to_rgba(t.bright_yellow),
        bright_blue: argb_to_rgba(t.bright_blue),
        bright_magenta: argb_to_rgba(t.bright_magenta),
        bright_cyan: argb_to_rgba(t.bright_cyan),
        bright_white: argb_to_rgba(t.bright_white),
    }
}

pub(super) fn profile_to_data(p: &TerminalProfile) -> ProfileData {
    ProfileData {
        id: p.id.clone(),
        name: p.name.clone(),
        description: p.description.clone(),
        terminal_font: p.terminal_font.clone(),
        font_size: p.font_size as f64,
        line_spacing: p.line_spacing as f64,
        cell_width_scale: p.cell_width_scale as f64,
        theme: theme_to_data(&p.theme),
        cursor_style: cursor_style_str(p.cursor_style).into(),
        bold_is_bright: p.bold_is_bright,
        scrollback_lines: p.scrollback_lines as u32,
        terminal_type: terminal_type_str(p.terminal_type).into(),
        bell: bell_str(p.bell).into(),
        enable_bracketed_paste: p.enable_bracketed_paste,
        enable_sgr_mouse: p.enable_sgr_mouse,
        auto_wrap: p.auto_wrap,
        word_separators: p.word_separators.clone(),
        keyboard_mode: match p.keyboard_mode {
            KeyboardMode::Full => "full",
            KeyboardMode::Special => "special",
        }
        .into(),
        is_default: p.is_default,
    }
}

pub(super) fn profile_from_data(d: &ProfileData) -> TerminalProfile {
    TerminalProfile {
        id: d.id.clone(),
        name: d.name.clone(),
        description: d.description.clone(),
        terminal_font: d.terminal_font.clone(),
        font_size: d.font_size as f32,
        line_spacing: d.line_spacing as f32,
        cell_width_scale: d.cell_width_scale as f32,
        theme: theme_from_data(&d.theme),
        cursor_style: cursor_style_from_str(&d.cursor_style),
        bold_is_bright: d.bold_is_bright,
        scrollback_lines: d.scrollback_lines as usize,
        terminal_type: terminal_type_from_str(&d.terminal_type),
        bell: bell_from_str(&d.bell),
        enable_bracketed_paste: d.enable_bracketed_paste,
        enable_sgr_mouse: d.enable_sgr_mouse,
        auto_wrap: d.auto_wrap,
        word_separators: d.word_separators.clone(),
        keyboard_mode: if d.keyboard_mode == "special" {
            KeyboardMode::Special
        } else {
            KeyboardMode::Full
        },
        is_default: d.is_default,
    }
}

pub(super) fn now_secs() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

pub(super) fn ssh_key_to_data(key: &SshKey) -> SshKeyData {
    SshKeyData {
        id: key.id.clone(),
        name: key.name.clone(),
        algorithm: key.algorithm.clone(),
        fingerprint: key.fingerprint.clone(),
        public_key: key.public_key.clone(),
        encrypted: key.encrypted,
        passphrase_saved: key.passphrase_saved,
        passphrase_ready: !key.encrypted || key.passphrase.is_some(),
    }
}

pub(super) fn sort_ssh_keys(keys: &mut [SshKey]) {
    keys.sort_by(|a, b| {
        a.name
            .to_lowercase()
            .cmp(&b.name.to_lowercase())
            .then_with(|| a.created_at.cmp(&b.created_at))
    });
}

pub(super) fn migrate_legacy_auth_users(persist: &Persist) {
    let mut migrated = Vec::new();
    for legacy in persist.list_legacy_auth_user_keys() {
        let name = format!("{} key", legacy.user_name.trim());
        let material = match ssh_keys::import_key_material(
            &legacy.private_key,
            None,
            legacy.key_passphrase.as_deref(),
            &name,
        ) {
            Ok(material) => material,
            Err(e) => {
                log::warn!(
                    "legacy SSH key migration failed for user {}: {e}",
                    legacy.user_name
                );
                continue;
            }
        };
        let encrypted = material.passphrase.is_some();
        let key = SshKey::new(
            &name,
            &material.algorithm,
            &material.public_key,
            &material.private_key,
            material.passphrase.as_deref(),
            encrypted,
            &material.fingerprint,
        );
        migrated.push((legacy.user_id.clone(), legacy.user_name.clone(), key));
    }
    if migrated.is_empty() {
        return;
    }
    if let Err(e) = persist.batch(|batch| {
        for (user_id, _, key) in &migrated {
            batch.link_legacy_auth_user_key(user_id, key)?;
        }
        Ok(())
    }) {
        log::warn!("legacy SSH key migration persist failed: {e}");
    }
}

pub(super) fn user_to_data(u: &AuthUser) -> UserData {
    UserData {
        id: u.id.clone(),
        name: u.name.clone(),
        username: u.username.clone(),
        password: None,
        has_password: u
            .password
            .as_deref()
            .is_some_and(|password| !password.is_empty()),
        ssh_key_id: u.ssh_key_id.clone(),
    }
}

pub(super) fn user_from_data(d: &UserData) -> AuthUser {
    AuthUser {
        id: d.id.clone(),
        name: d.name.trim().to_string(),
        username: d.username.trim().to_string(),
        password: d.password.clone().filter(|password| !password.is_empty()),
        ssh_key_id: d
            .ssh_key_id
            .clone()
            .filter(|key_id| !key_id.trim().is_empty()),
    }
}

pub(super) fn command_to_data(c: &FavoriteCommand) -> CommandData {
    CommandData {
        id: c.id.clone(),
        name: c.name.clone(),
        command: c.command.clone(),
        auto_execute: c.auto_execute,
        sort_order: c.sort_order,
    }
}

pub(super) fn command_from_data(d: &CommandData) -> FavoriteCommand {
    FavoriteCommand {
        id: d.id.clone(),
        name: d.name.clone(),
        command: d.command.clone(),
        auto_execute: d.auto_execute,
        sort_order: d.sort_order,
    }
}

pub(super) fn cursor_style_str(s: CursorStyle) -> &'static str {
    match s {
        CursorStyle::Bar => "bar",
        CursorStyle::Block => "block",
        CursorStyle::Underline => "underline",
        CursorStyle::BarBlink => "bar_blink",
        CursorStyle::BlockBlink => "block_blink",
        CursorStyle::UnderlineBlink => "underline_blink",
    }
}

pub(super) fn cursor_style_from_str(s: &str) -> CursorStyle {
    match s {
        "block" => CursorStyle::Block,
        "underline" => CursorStyle::Underline,
        "bar_blink" => CursorStyle::BarBlink,
        "block_blink" => CursorStyle::BlockBlink,
        "underline_blink" => CursorStyle::UnderlineBlink,
        _ => CursorStyle::Bar,
    }
}

pub(super) fn terminal_type_str(t: TerminalType) -> &'static str {
    match t {
        TerminalType::Xterm256 => "xterm256",
        TerminalType::Xterm => "xterm",
        TerminalType::Screen256 => "screen256",
        TerminalType::Screen => "screen",
        TerminalType::Tmux256 => "tmux256",
        TerminalType::Tmux => "tmux",
    }
}

pub(super) fn terminal_type_from_str(s: &str) -> TerminalType {
    match s {
        "xterm" => TerminalType::Xterm,
        "screen256" => TerminalType::Screen256,
        "screen" => TerminalType::Screen,
        "tmux256" => TerminalType::Tmux256,
        "tmux" => TerminalType::Tmux,
        _ => TerminalType::Xterm256,
    }
}

pub(super) fn bell_str(b: BellStyle) -> &'static str {
    match b {
        BellStyle::Off => "off",
        BellStyle::Visual => "visual",
        BellStyle::Audible => "audible",
        BellStyle::Both => "both",
    }
}

pub(super) fn bell_from_str(s: &str) -> BellStyle {
    match s {
        "off" => BellStyle::Off,
        "audible" => BellStyle::Audible,
        "both" => BellStyle::Both,
        _ => BellStyle::Visual,
    }
}

pub(super) fn status_to_data(s: &RemoteStatus) -> RemoteStatusData {
    let first_disk = s.disk.first();
    RemoteStatusData {
        hostname: s.hostname.clone(),
        cwd: s.cwd.clone(),
        cpu_load1: s.cpu.as_ref().map(|c| c.load1).unwrap_or(0.0),
        cpu_load5: s.cpu.as_ref().map(|c| c.load5).unwrap_or(0.0),
        cpu_load15: s.cpu.as_ref().map(|c| c.load15).unwrap_or(0.0),
        cpu_usage_percent: s.cpu.as_ref().and_then(|c| c.usage_percent),
        mem_total: s.mem.as_ref().map(|m| m.total).unwrap_or(0),
        mem_used: s.mem.as_ref().map(|m| m.used).unwrap_or(0),
        mem_avail: s.mem.as_ref().map(|m| m.avail).unwrap_or(0),
        disk_mount: first_disk.map(|d| d.mount.clone()),
        disk_total: first_disk.map(|d| d.total).unwrap_or(0),
        disk_avail: first_disk.map(|d| d.avail).unwrap_or(0),
        disks: s
            .disk
            .iter()
            .map(|d| DiskStatusData {
                mount: d.mount.clone(),
                total: d.total,
                avail: d.avail,
            })
            .collect(),
        net_rx_bps: s.net.as_ref().map(|n| n.rx_bps).unwrap_or(0),
        net_tx_bps: s.net.as_ref().map(|n| n.tx_bps).unwrap_or(0),
        uptime_secs: s.uptime_secs,
    }
}

pub(super) fn syntax_palette_to_data(p: &SyntaxPalette) -> SyntaxPaletteData {
    SyntaxPaletteData {
        keyword: p.keyword,
        type_name: p.type_name,
        string: p.string,
        comment: p.comment,
        number: p.number,
        operator_color: p.operator,
        bracket: p.bracket,
        key: p.key,
        log_error: p.log_error,
        log_warning: p.log_warning,
        log_info: p.log_info,
        log_success: p.log_success,
        log_debug: p.log_debug,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mapped_dtos_omit_plaintext_passwords() {
        let mut connection = SavedConnection::new_local("box", None);
        connection.ssh_password = Some("conn-secret-value".into());
        let data = connection_to_data(&connection);
        assert!(data.ssh_password.is_none());
        assert!(data.has_ssh_password);
        let json = serde_json::to_string(&data).unwrap();
        assert!(!json.contains("conn-secret-value"));
        assert!(json.contains("hasSshPassword"));

        let user = AuthUser::new("alice", "alice", Some("user-secret-value"), None);
        let user_data = user_to_data(&user);
        assert!(user_data.password.is_none());
        assert!(user_data.has_password);
        let json = serde_json::to_string(&user_data).unwrap();
        assert!(!json.contains("user-secret-value"));
        assert!(json.contains("hasPassword"));
    }
}
