# Package the Flutter Windows release bundle into:
#   - rsTerminal_<version>_windows-x64-setup.exe    (Inno Setup installer)
#   - rsTerminal_<version>_windows-x64-portable.zip (green/portable folder archive)
#   - rsTerminal_<version>_windows-x64-portable.exe (single-file 7-Zip SFX)
#
# Usage:
#   flutter --no-version-check build windows --release
#   pwsh ./packaging/windows/build-windows.ps1
[CmdletBinding()]
param(
    [string]$Version = "",
    [string]$BundleDir = "",
    [string]$DistDir = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$Root = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path

if (-not $Version) {
    $versionFile = Join-Path $Root "VERSION"
    if (Test-Path -LiteralPath $versionFile) {
        $Version = (Get-Content -LiteralPath $versionFile -Raw).Trim()
    } else {
        throw "Could not read VERSION file"
    }
}

if (-not $BundleDir) {
    $BundleDir = Join-Path $Root "flutter\build\windows\x64\runner\Release"
}
if (-not $DistDir) {
    $DistDir = Join-Path $Root "dist"
}

$BundleDir = (Resolve-Path $BundleDir).Path
$exe = Join-Path $BundleDir "rsterm.exe"
if (-not (Test-Path -LiteralPath $exe)) {
    throw "Missing Flutter Windows bundle executable: $exe"
}

New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
$DistDir = (Resolve-Path $DistDir).Path

$tempRoot = [IO.Path]::GetTempPath()
if ($env:RUNNER_TEMP) { $tempRoot = $env:RUNNER_TEMP }
$stageRoot = Join-Path $tempRoot "rsTerminal-windows-package"
if (Test-Path -LiteralPath $stageRoot) {
    Remove-Item -LiteralPath $stageRoot -Recurse -Force
}
$appDir = Join-Path $stageRoot "rsterm"
New-Item -ItemType Directory -Force -Path $appDir | Out-Null

# Copy the whole Flutter release directory, preserving the data/ directory.
Copy-Item -Path (Join-Path $BundleDir "*") -Destination $appDir -Recurse -Force

# License and third-party notices travel with the portable/SFX/installer payloads.
Copy-Item -LiteralPath (Join-Path $Root "LICENSE") -Destination (Join-Path $appDir "LICENSE") -Force
Copy-Item -LiteralPath (Join-Path $Root "THIRD_PARTY_NOTICES.md") -Destination (Join-Path $appDir "THIRD_PARTY_NOTICES.md") -Force
$noticeFiles = @(
    "third_party\licenses\DejaVu-LICENSE.txt",
    "third_party\licenses\NotoSansCJK-OFL.txt",
    "third_party\licenses\LGPL-2.1-or-later.txt",
    "third_party\7zip-sfx\License.txt",
    "third_party\btleplug-android\LICENSE.md"
)
foreach ($relative in $noticeFiles) {
    $source = Join-Path $Root $relative
    $target = Join-Path $appDir $relative
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
    Copy-Item -LiteralPath $source -Destination $target -Force
}

# Bundle the MSVC runtime DLLs alongside the executable so both the installer
# and portable builds work on clean Windows installations.
$vsWhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
if (Test-Path -LiteralPath $vsWhere) {
    $vsPath = & $vsWhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if ($vsPath) {
        $redistRoot = Join-Path $vsPath "VC\Redist\MSVC"
        if (Test-Path -LiteralPath $redistRoot) {
            $crtDirs = Get-ChildItem -LiteralPath $redistRoot -Directory |
                Sort-Object Name -Descending |
                ForEach-Object {
                    Get-ChildItem -LiteralPath (Join-Path $_.FullName "x64") -Directory -Filter "Microsoft.VC*.CRT" -ErrorAction SilentlyContinue
                }
            $crtDir = $crtDirs | Select-Object -First 1
            if ($crtDir) {
                Copy-Item -Path (Join-Path $crtDir.FullName "*.dll") -Destination $appDir -Force
                Write-Host "Bundled MSVC runtime from $($crtDir.FullName)"
            }
        }
    }
}
if (-not (Test-Path -LiteralPath (Join-Path $appDir "vcruntime140.dll"))) {
    throw "Missing vcruntime140.dll in Windows bundle; MSVC redistributable was not bundled"
}

# Portable ZIP (preserves rsterm.exe + DLLs + data/ structure).
$zipPath = Join-Path $DistDir "rsTerminal_${Version}_windows-x64-portable.zip"
if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
Compress-Archive -Path $appDir -DestinationPath $zipPath -CompressionLevel Optimal
Write-Host "Created $zipPath"

# Find 7-Zip.
$sevenZipCandidates = @(
    (Join-Path $env:ProgramFiles "7-Zip\7z.exe"),
    (Join-Path ${env:ProgramFiles(x86)} "7-Zip\7z.exe")
)
$sevenZip = $sevenZipCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $sevenZip) {
    $cmd = Get-Command 7z.exe -ErrorAction SilentlyContinue
    if ($cmd) { $sevenZip = $cmd.Source }
}
if (-not $sevenZip) {
    throw "7-Zip (7z.exe) is required to create the single-file portable build"
}

# Use the vendored official 7-Zip installer SFX module. Recent 7-Zip Extra
# releases no longer ship 7zS.sfx, so downloading them at build time is not
# reliable.
$sfxModule = Join-Path $Root "third_party\7zip-sfx\7zS.sfx"
if (-not (Test-Path -LiteralPath $sfxModule)) {
    throw "Missing vendored 7-Zip SFX module: $sfxModule"
}

$sfxConfig = @"
;!@Install@!UTF-8!
Title="RsTerminal Portable"
RunProgram="rsterm.exe"
;!@InstallEnd@!
"@
$configPath = Join-Path $stageRoot "portable.sfx.txt"
[IO.File]::WriteAllText($configPath, $sfxConfig, (New-Object System.Text.UTF8Encoding($false)))

$payloadPath = Join-Path $stageRoot "payload.7z"
Push-Location $appDir
try {
    & $sevenZip a -t7z -mx=7 $payloadPath "*" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to create 7-Zip payload" }
} finally {
    Pop-Location
}

$portableExe = Join-Path $DistDir "rsTerminal_${Version}_windows-x64-portable.exe"
if (Test-Path -LiteralPath $portableExe) { Remove-Item -LiteralPath $portableExe -Force }
$outStream = [IO.File]::Create($portableExe)
try {
    foreach ($part in @($sfxModule, $configPath, $payloadPath)) {
        $bytes = [IO.File]::ReadAllBytes($part)
        $outStream.Write($bytes, 0, $bytes.Length)
    }
} finally {
    $outStream.Dispose()
}
Write-Host "Created $portableExe"

# Inno Setup installer.
$isccCandidates = @(
    (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe"),
    (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe")
)
$iscc = $isccCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $iscc) {
    $cmd = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($cmd) { $iscc = $cmd.Source }
}
if (-not $iscc) {
    throw "Inno Setup 6 (ISCC.exe) not found"
}

$issPath = Join-Path $PSScriptRoot "rsTerminal.iss"
$iconPath = Join-Path $Root "flutter\windows\runner\resources\app_icon.ico"
& $iscc "/DAppVersion=$Version" "/DSourceDir=$appDir" "/DOutputDir=$DistDir" "/DIconFile=$iconPath" $issPath
if ($LASTEXITCODE -ne 0) { throw "Inno Setup compilation failed" }

$setupExe = Join-Path $DistDir "rsTerminal_${Version}_windows-x64-setup.exe"
if (-not (Test-Path -LiteralPath $setupExe)) { throw "Installer was not created: $setupExe" }
Write-Host "Created $setupExe"
Write-Host "Windows packaging complete for version $Version"
