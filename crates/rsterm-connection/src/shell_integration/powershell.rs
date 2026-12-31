//! PowerShell startup integration for local Windows terminals.
//!
//! Loaded through `-NoExit -Command`, so the user's profile and execution
//! policy files are not modified. Prompt hooks report cwd, prompt boundaries
//! and command completion; PowerShell has no portable preexec hook without
//! binding PSReadLine keys, so command-start is inferred from history changes
//! when the next prompt is rendered.

use super::{LocalLaunch, base64_encode, powershell_quote, write_private_file};

pub(super) const INTEGRATION: &str = r#"# rsTerminal PowerShell integration (OSC 7 + OSC 133)
if (-not (Test-Path variable:global:__rs_original_prompt)) {
    $global:__rs_original_prompt = $function:prompt
    if ($null -eq $global:__rs_original_prompt) {
        $global:__rs_original_prompt = { "PS $($executionContext.SessionState.Path.CurrentLocation)> " }
    }
}
function global:prompt {
    $__rs_ok = $?
    $__rs_code = $global:LASTEXITCODE
    if (-not $__rs_ok) {
        if ($null -eq $__rs_code -or $__rs_code -eq 0) { $__rs_code = 1 }
    } elseif ($null -eq $__rs_code) {
        $__rs_code = 0
    }
    $__rs_esc = [char]27
    $__rs_st = "$__rs_esc\"
    $__rs_path = (Get-Location).ProviderPath
    Write-Host -NoNewline "$__rs_esc]133;D;$__rs_code$__rs_st"
    Write-Host -NoNewline "$__rs_esc]7;$__rs_path$__rs_st"
    Write-Host -NoNewline "$__rs_esc]133;A$__rs_st"
    $__rs_prompt = & $global:__rs_original_prompt
    Write-Host -NoNewline "$__rs_prompt$__rs_esc]133;B$__rs_st"
    return ''
}
if (-not $global:__rs_preexec_installed) {
    $global:__rs_preexec_installed = $true
    if (Get-Command Set-PSReadLineKeyHandler -ErrorAction SilentlyContinue) {
        try {
            Set-PSReadLineKeyHandler -Key Enter -ScriptBlock {
                $__rs_line = $null
                $__rs_cursor = $null
                [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$__rs_line, [ref]$__rs_cursor)
                if (-not [string]::IsNullOrWhiteSpace($__rs_line)) {
                    $__rs_esc = [char]27
                    Write-Host -NoNewline "$__rs_esc]133;C$__rs_esc\"
                }
                [Microsoft.PowerShell.PSConsoleReadLine]::AcceptLine()
            }
        } catch {}
    }
}
"#;

pub(super) fn remote_command(executable: &str) -> String {
    let utf16: Vec<u8> = INTEGRATION
        .encode_utf16()
        .flat_map(|unit| unit.to_le_bytes())
        .collect();
    let encoded = base64_encode(&utf16);
    format!("{executable} -NoLogo -NoExit -ExecutionPolicy Bypass -EncodedCommand {encoded}")
}

pub(super) fn prepare_local(seq: u64) -> Option<LocalLaunch> {
    let path = std::env::temp_dir().join(format!(
        "rsterm-powershell-{}-{seq}.ps1",
        std::process::id()
    ));
    write_private_file(&path, INTEGRATION).ok()?;
    let path_text = path.to_string_lossy().into_owned();
    let command = format!(". {}", powershell_quote(&path_text));
    Some(LocalLaunch {
        args: vec![
            "-NoLogo".into(),
            "-NoExit".into(),
            "-ExecutionPolicy".into(),
            "Bypass".into(),
            "-Command".into(),
            command,
        ],
        env: Vec::new(),
        cleanup_paths: vec![path],
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn integration_uses_prompt_hooks_and_does_not_move_profile() {
        assert!(INTEGRATION.contains("function global:prompt"));
        assert!(INTEGRATION.contains("]133;D;"));
        assert!(INTEGRATION.contains("]133;A"));
        assert!(INTEGRATION.contains("]133;B"));
        assert!(INTEGRATION.contains("]7;$__rs_path"));
        assert!(!INTEGRATION.contains("profile.ps1"));
        let command = remote_command("powershell.exe");
        assert!(command.starts_with("powershell.exe -NoLogo -NoExit"));
        assert!(command.contains("-EncodedCommand "));
    }
}
