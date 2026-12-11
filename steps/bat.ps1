#Requires -Version 5.1
# Step: install or upgrade bat (sharkdp/bat) per-user. The release ships a
# single self-contained exe nested in a versioned folder, so it goes straight
# into ~\.local\bin rather than its own directory - no extra PATH entry is
# needed. Idempotent: skipped when the installed version already matches the
# latest release. No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'aarch64-pc-windows-msvc\.zip$' } else { 'x86_64-pc-windows-msvc\.zip$' }

Install-SetupReleaseExe -Repo 'sharkdp/bat' -AssetPattern $assetPattern `
    -TargetExe 'bat.exe' -CommandName 'bat' -SourceExe 'bat.exe'