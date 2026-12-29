//! Import terminal color themes from iTerm2 `.itermcolors` and Windows
//! Terminal JSON scheme files.

use std::path::Path;

use serde_json::Value;

use crate::{Rgba, TerminalTheme};

/// Result of importing a theme file.
#[derive(Debug, Clone)]
pub struct ImportedTerminalTheme {
    pub name: String,
    pub theme: TerminalTheme,
}

/// Read and parse a theme file based on its contents/extension.
pub fn import_theme_file(path: &Path) -> Result<ImportedTerminalTheme, String> {
    let metadata =
        std::fs::metadata(path).map_err(|e| format!("Failed to read theme file: {e}"))?;
    if metadata.len() > 2 * 1024 * 1024 {
        return Err("Theme file is too large".to_string());
    }
    let text =
        std::fs::read_to_string(path).map_err(|e| format!("Failed to read theme file: {e}"))?;
    let fallback_name = path
        .file_stem()
        .map(|name| name.to_string_lossy().to_string())
        .filter(|name| !name.trim().is_empty())
        .unwrap_or_else(|| "Imported Theme".to_string());
    import_theme_text(&text, &fallback_name)
}

/// Parse theme text, choosing the format from its shape.
pub fn import_theme_text(text: &str, fallback_name: &str) -> Result<ImportedTerminalTheme, String> {
    let trimmed = text.trim_start();
    if trimmed.starts_with('{') || trimmed.starts_with('[') {
        return parse_windows_terminal_theme(text, fallback_name);
    }
    if trimmed.contains("<plist") || trimmed.contains("<dict") || trimmed.contains("<key>") {
        return parse_itermcolors_theme(text, fallback_name);
    }
    if let Ok(theme) = parse_windows_terminal_theme(text, fallback_name) {
        return Ok(theme);
    }
    parse_itermcolors_theme(text, fallback_name)
}

fn rgba_from_hex(raw: &str, default_alpha: u8) -> Option<Rgba> {
    let hex = raw.trim().trim_start_matches('#');
    if !hex.is_ascii() || !hex.bytes().all(|byte| byte.is_ascii_hexdigit()) {
        return None;
    }
    let parse = |slice: &str| u8::from_str_radix(slice, 16).ok();
    match hex.len() {
        6 => Some(Rgba::from_rgb(
            parse(&hex[0..2])?,
            parse(&hex[2..4])?,
            parse(&hex[4..6])?,
        )),
        8 => Some(Rgba::from_rgba_premultiplied(
            parse(&hex[0..2])?,
            parse(&hex[2..4])?,
            parse(&hex[4..6])?,
            parse(&hex[6..8])?.max(default_alpha),
        )),
        3 => {
            let expand = |c: &str| -> Option<u8> {
                let v = parse(c)?;
                Some(v * 17)
            };
            Some(Rgba::from_rgb(
                expand(&hex[0..1])?,
                expand(&hex[1..2])?,
                expand(&hex[2..3])?,
            ))
        }
        _ => None,
    }
}

fn set_theme_color(theme: &mut TerminalTheme, keys: &[&str], value: Option<&Value>) -> bool {
    let Some(text) = value.and_then(Value::as_str) else {
        return false;
    };
    let Some(color) = rgba_from_hex(text, 200) else {
        return false;
    };
    for key in keys {
        match *key {
            "background" => theme.bg = color,
            "foreground" => theme.fg = color,
            "cursorColor" => theme.cursor = color,
            "selectionBackground" => {
                theme.selection = Rgba::from_rgba_premultiplied(color.r, color.g, color.b, 128)
            }
            "black" => theme.black = color,
            "red" => theme.red = color,
            "green" => theme.green = color,
            "yellow" => theme.yellow = color,
            "blue" => theme.blue = color,
            "purple" | "magenta" => theme.magenta = color,
            "cyan" => theme.cyan = color,
            "white" => theme.white = color,
            "brightBlack" => theme.bright_black = color,
            "brightRed" => theme.bright_red = color,
            "brightGreen" => theme.bright_green = color,
            "brightYellow" => theme.bright_yellow = color,
            "brightBlue" => theme.bright_blue = color,
            "brightPurple" | "brightMagenta" => theme.bright_magenta = color,
            "brightCyan" => theme.bright_cyan = color,
            "brightWhite" => theme.bright_white = color,
            _ => {}
        }
    }
    true
}

fn find_scheme_object(value: &Value) -> Option<&serde_json::Map<String, Value>> {
    let obj = value.as_object()?;
    if obj.contains_key("name") && obj.get("background").and_then(Value::as_str).is_some() {
        return Some(obj);
    }
    if let Some(schemes) = obj.get("schemes").and_then(Value::as_array) {
        for scheme in schemes {
            if let Some(found) = find_scheme_object(scheme) {
                return Some(found);
            }
        }
    }
    for child in obj.values() {
        if child.is_object()
            && let Some(found) = find_scheme_object(child)
        {
            return Some(found);
        }
    }
    None
}

fn parse_windows_terminal_theme(
    text: &str,
    fallback_name: &str,
) -> Result<ImportedTerminalTheme, String> {
    let value: Value = serde_json::from_str(text)
        .map_err(|e| format!("Invalid Windows Terminal theme JSON: {e}"))?;
    let scheme = find_scheme_object(&value)
        .ok_or_else(|| "No color scheme object found in JSON theme".to_string())?;
    let mut theme = TerminalTheme::default();
    let mut applied = false;
    let color_keys: [(&str, &[&str]); 20] = [
        ("background", &["background"]),
        ("foreground", &["foreground"]),
        ("cursorColor", &["cursorColor"]),
        ("selectionBackground", &["selectionBackground"]),
        ("black", &["black"]),
        ("red", &["red"]),
        ("green", &["green"]),
        ("yellow", &["yellow"]),
        ("blue", &["blue"]),
        ("purple", &["purple", "magenta"]),
        ("cyan", &["cyan"]),
        ("white", &["white"]),
        ("brightBlack", &["brightBlack"]),
        ("brightRed", &["brightRed"]),
        ("brightGreen", &["brightGreen"]),
        ("brightYellow", &["brightYellow"]),
        ("brightBlue", &["brightBlue"]),
        ("brightPurple", &["brightPurple", "brightMagenta"]),
        ("brightCyan", &["brightCyan"]),
        ("brightWhite", &["brightWhite"]),
    ];
    for (primary, aliases) in color_keys {
        let value = scheme.get(primary).or_else(|| {
            if primary == "purple" {
                scheme.get("magenta")
            } else if primary == "brightPurple" {
                scheme.get("brightMagenta")
            } else {
                None
            }
        });
        if set_theme_color(&mut theme, aliases, value) {
            applied = true;
        }
    }
    if !applied {
        return Err("No supported color keys found in JSON theme".to_string());
    }
    let name = scheme
        .get("name")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|name| !name.is_empty())
        .unwrap_or(fallback_name)
        .to_string();
    Ok(ImportedTerminalTheme { name, theme })
}

fn extract_tag<'a>(text: &'a str, tag: &str) -> Option<(&'a str, &'a str)> {
    let open = format!("<{tag}>");
    let close = format!("</{tag}>");
    let start = text.find(&open)?;
    let after = &text[start + open.len()..];
    let end = after.find(&close)?;
    let inner = &after[..end];
    let rest = &after[end + close.len()..];
    Some((inner, rest))
}

fn find_value_after_key<'a>(text: &'a str, key: &str) -> Option<&'a str> {
    let needle = format!("<key>{key}</key>");
    let idx = text.find(&needle)?;
    let rest = text[idx + needle.len()..].trim_start();
    if let Some((value, _)) = extract_tag(rest, "string") {
        Some(value)
    } else if let Some((value, _)) = extract_tag(rest, "real") {
        Some(value)
    } else if let Some((value, _)) = extract_tag(rest, "integer") {
        Some(value)
    } else {
        None
    }
}

fn parse_component(text: &str, key: &str) -> Option<f64> {
    find_value_after_key(text, key)?.trim().parse::<f64>().ok()
}

fn parse_iterm_color_dict(dict: &str) -> Option<(Rgba, Option<f64>)> {
    let r = parse_component(dict, "Red Component")?;
    let g = parse_component(dict, "Green Component")?;
    let b = parse_component(dict, "Blue Component")?;
    let alpha = parse_component(dict, "Alpha Component");
    let to_u8 = |v: f64| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
    Some((Rgba::from_rgb(to_u8(r), to_u8(g), to_u8(b)), alpha))
}

fn parse_itermcolors_theme(
    text: &str,
    fallback_name: &str,
) -> Result<ImportedTerminalTheme, String> {
    let mut colors: Vec<(String, Rgba, Option<f64>)> = Vec::new();
    let mut name: Option<String> = None;
    let mut cursor = text;
    while let Some((key, rest)) = extract_tag(cursor, "key") {
        let key = key.trim().to_string();
        let trimmed = rest.trim_start();
        if let Some((_dict, after)) = extract_tag(trimmed, "dict") {
            if let Some((color, alpha)) = parse_iterm_color_dict(_dict) {
                colors.push((key, color, alpha));
            }
            cursor = after;
            continue;
        }
        if let Some((value, after)) = extract_tag(trimmed, "string") {
            if key.eq_ignore_ascii_case("name") || key.eq_ignore_ascii_case("scheme name") {
                let value = value.trim();
                if !value.is_empty() {
                    name = Some(value.to_string());
                }
            }
            cursor = after;
            continue;
        }
        if let Some((_value, after)) =
            extract_tag(trimmed, "real").or_else(|| extract_tag(trimmed, "integer"))
        {
            cursor = after;
            continue;
        }
        cursor = rest;
    }
    let mut theme = TerminalTheme::default();
    let mut applied = false;
    for (key, color, alpha) in colors {
        let normalized = key.to_ascii_lowercase();
        let mapped = match normalized.as_str() {
            "background color" => Some("bg"),
            "foreground color" => Some("fg"),
            "cursor color" => Some("cursor"),
            "selection color" => Some("selection"),
            "ansi 0 color" => Some("black"),
            "ansi 1 color" => Some("red"),
            "ansi 2 color" => Some("green"),
            "ansi 3 color" => Some("yellow"),
            "ansi 4 color" => Some("blue"),
            "ansi 5 color" => Some("magenta"),
            "ansi 6 color" => Some("cyan"),
            "ansi 7 color" => Some("white"),
            "ansi 8 color" => Some("bright_black"),
            "ansi 9 color" => Some("bright_red"),
            "ansi 10 color" => Some("bright_green"),
            "ansi 11 color" => Some("bright_yellow"),
            "ansi 12 color" => Some("bright_blue"),
            "ansi 13 color" => Some("bright_magenta"),
            "ansi 14 color" => Some("bright_cyan"),
            "ansi 15 color" => Some("bright_white"),
            _ => None,
        };
        let Some(target) = mapped else {
            continue;
        };
        applied = true;
        match target {
            "bg" => theme.bg = color,
            "fg" => theme.fg = color,
            "cursor" => theme.cursor = color,
            "selection" => {
                let a = alpha
                    .map(|v| (v.clamp(0.0, 1.0) * 255.0).round() as u8)
                    .unwrap_or(128);
                theme.selection = Rgba::from_rgba_premultiplied(color.r, color.g, color.b, a);
            }
            "black" => theme.black = color,
            "red" => theme.red = color,
            "green" => theme.green = color,
            "yellow" => theme.yellow = color,
            "blue" => theme.blue = color,
            "magenta" => theme.magenta = color,
            "cyan" => theme.cyan = color,
            "white" => theme.white = color,
            "bright_black" => theme.bright_black = color,
            "bright_red" => theme.bright_red = color,
            "bright_green" => theme.bright_green = color,
            "bright_yellow" => theme.bright_yellow = color,
            "bright_blue" => theme.bright_blue = color,
            "bright_magenta" => theme.bright_magenta = color,
            "bright_cyan" => theme.bright_cyan = color,
            "bright_white" => theme.bright_white = color,
            _ => {}
        }
    }
    if !applied {
        return Err("No iTerm2 color entries found in theme".to_string());
    }
    Ok(ImportedTerminalTheme {
        name: name.unwrap_or_else(|| fallback_name.to_string()),
        theme,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn imports_windows_terminal_json_scheme() {
        let json = r##"{
            "name": "Campbell",
            "background": "#0C0C0C",
            "foreground": "#CCCCCC",
            "cursorColor": "#FFFFFF",
            "selectionBackground": "#FFFFFF",
            "black": "#0C0C0C",
            "red": "#C50F1F",
            "green": "#13A10E",
            "yellow": "#C19C00",
            "blue": "#0037DA",
            "purple": "#881798",
            "cyan": "#3A96DD",
            "white": "#CCCCCC",
            "brightBlack": "#767676",
            "brightRed": "#E74856",
            "brightGreen": "#16C60C",
            "brightYellow": "#F9F1A5",
            "brightBlue": "#3B78FF",
            "brightPurple": "#B4009E",
            "brightCyan": "#61D6D6",
            "brightWhite": "#F2F2F2"
        }"##;
        let imported = import_theme_text(json, "fallback").unwrap();
        assert_eq!(imported.name, "Campbell");
        assert_eq!(imported.theme.bg, Rgba::from_rgb(0x0c, 0x0c, 0x0c));
        assert_eq!(imported.theme.red, Rgba::from_rgb(0xc5, 0x0f, 0x1f));
        assert_eq!(imported.theme.bright_cyan, Rgba::from_rgb(0x61, 0xd6, 0xd6));
    }

    #[test]
    fn rejects_non_ascii_and_malformed_color_values_without_panicking() {
        assert!(rgba_from_hex("中文", 255).is_none());
        assert!(rgba_from_hex("#中文", 255).is_none());
        assert!(rgba_from_hex("zzzzzz", 255).is_none());
        assert!(rgba_from_hex("abc", 255).is_some());
        assert!(rgba_from_hex("abcdef", 255).is_some());
        let json = r##"{"name":"bad","background":"中文","foreground":"#FFFFFF"}"##;
        let imported = import_theme_text(json, "fallback").unwrap();
        assert_eq!(imported.theme.fg, Rgba::from_rgb(255, 255, 255));
    }

    #[test]
    fn imports_itermcolors_plist_theme() {
        let plist = r#"<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>Background Color</key><dict>
<key>Red Component</key><real>0.1</real>
<key>Green Component</key><real>0.2</real>
<key>Blue Component</key><real>0.3</real>
</dict>
<key>Foreground Color</key><dict>
<key>Red Component</key><real>1</real>
<key>Green Component</key><real>1</real>
<key>Blue Component</key><real>1</real>
</dict>
<key>Ansi 1 Color</key><dict>
<key>Red Component</key><real>1</real>
<key>Green Component</key><real>0</real>
<key>Blue Component</key><real>0</real>
</dict>
</dict></plist>"#;
        let imported = import_theme_text(plist, "MyTheme").unwrap();
        assert_eq!(imported.name, "MyTheme");
        assert_eq!(imported.theme.bg, Rgba::from_rgb(26, 51, 77));
        assert_eq!(imported.theme.fg, Rgba::from_rgb(255, 255, 255));
        assert_eq!(imported.theme.red, Rgba::from_rgb(255, 0, 0));
    }
}
