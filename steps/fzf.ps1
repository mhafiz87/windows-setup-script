#Requires -Version 5.1
# Step: install or upgrade fzf (junegunn/fzf) per-user. The release ships a
# single self-contained exe (at the archive root), so it goes straight into
# ~\.local\bin rather than its own directory - no extra PATH entry is needed.
# Idempotent: skipped when the installed version already matches the latest
# release. No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'windows_arm64\.zip$' } else { 'windows_amd64\.zip$' }

Install-SetupReleaseExe -Repo 'junegunn/fzf' -AssetPattern $assetPattern `
    -TargetExe 'fzf.exe' -CommandName 'fzf' -SourceExe 'fzf.exe'