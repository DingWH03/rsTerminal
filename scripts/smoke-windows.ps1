# Run the desktop first-frame smoke test against a built Windows bundle or
# packaged release artifact.
# Usage: pwsh ./scripts/smoke-windows.ps1 -Kind {bundle|portable-zip|installer} -Path <path>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('bundle', 'portable-zip', 'installer')]
    [string]$Kind,
    [Parameter(Mandatory = $true)]
    [string]$Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Smoke artifact not found: $Path"
}
$Path = (Resolve-Path -LiteralPath $Path).Path

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("rsterm-smoke-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null
$env:APPDATA = Join-Path $tempRoot 'Roaming'
$env:LOCALAPPDATA = Join-Path $tempRoot 'Local'
New-Item -ItemType Directory -Force -Path $env:APPDATA, $env:LOCALAPPDATA | Out-Null
$marker = Join-Path $tempRoot 'smoke-ok.txt'

function Invoke-Smoke([string]$exe, [string]$workDir) {
    if (-not (Test-Path -LiteralPath $exe)) {
        throw "Smoke executable not found: $exe"
    }
    $stdout = Join-Path $tempRoot 'smoke-stdout.log'
    $stderr = Join-Path $tempRoot 'smoke-stderr.log'
    foreach ($file in @($marker, $stdout, $stderr)) {
        if (Test-Path -LiteralPath $file) {
            Remove-Item -LiteralPath $file -Force
        }
    }
    # Start-Process joins -ArgumentList elements with spaces without quoting;
    # keep the marker as one explicitly quoted argument so temp paths with
    # spaces survive argument parsing.
    $arguments = "--smoke-test --smoke-test-marker `"$marker`""
    $process = Start-Process -FilePath $exe -ArgumentList $arguments `
        -WorkingDirectory $workDir -PassThru `
        -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    if (-not $process.WaitForExit(60000)) {
        try { $process.Kill() } catch {}
        throw "Smoke test timed out after 60s: $exe"
    }
    if ($process.ExitCode -ne 0) {
        $out = if (Test-Path -LiteralPath $stdout) { Get-Content -Raw -LiteralPath $stdout } else { '' }
        $err = if (Test-Path -LiteralPath $stderr) { Get-Content -Raw -LiteralPath $stderr } else { '' }
        throw "Smoke test failed (exit $($process.ExitCode)): $exe`nSTDOUT:`n$out`nSTDERR:`n$err"
    }
    if (-not (Test-Path -LiteralPath $marker)) {
        throw "Smoke marker was not written: $exe"
    }
    $value = (Get-Content -Raw -LiteralPath $marker).Trim()
    if ($value -ne 'RSTERM_SMOKE_OK') {
        throw "Unexpected smoke marker '$value' from $exe"
    }
}

try {
    switch ($Kind) {
        'bundle' {
            Invoke-Smoke (Join-Path $Path 'rsterm.exe') $Path
        }
        'portable-zip' {
            $extractDir = Join-Path $tempRoot 'portable'
            Expand-Archive -LiteralPath $Path -DestinationPath $extractDir -Force
            $exe = Get-ChildItem -LiteralPath $extractDir -Recurse -Filter 'rsterm.exe' |
                Select-Object -First 1
            if (-not $exe) {
                throw "rsterm.exe missing from portable zip: $Path"
            }
            Invoke-Smoke $exe.FullName $exe.DirectoryName
        }
        'installer' {
            $installDir = Join-Path $tempRoot 'installed'
            $installLog = Join-Path $tempRoot 'install.log'
            $installArgs = @(
                '/CURRENTUSER',
                '/VERYSILENT',
                '/SUPPRESSMSGBOXES',
                '/NORESTART',
                '/SP-',
                "/DIR=`"$installDir`"",
                "/LOG=`"$installLog`""
            )
            $install = Start-Process -FilePath $Path -ArgumentList $installArgs -PassThru -Wait
            if ($install.ExitCode -ne 0) {
                $logText = if (Test-Path -LiteralPath $installLog) { Get-Content -Raw -LiteralPath $installLog } else { '' }
                throw "Installer failed (exit $($install.ExitCode)): $Path`n$logText"
            }
            try {
                Invoke-Smoke (Join-Path $installDir 'rsterm.exe') $installDir
            }
            finally {
                $uninstaller = Join-Path $installDir 'unins000.exe'
                if (Test-Path -LiteralPath $uninstaller) {
                    $uninstall = Start-Process -FilePath $uninstaller `
                        -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') `
                        -PassThru -Wait
                    if ($uninstall.ExitCode -ne 0) {
                        Write-Warning "Installer uninstall exited with code $($uninstall.ExitCode)"
                    }
                }
            }
        }
    }
    Write-Host "Windows smoke OK ($Kind): $Path"
}
finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
