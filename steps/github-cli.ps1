#Requires -Version 5.1
# Step: install or upgrade GitHub CLI (gh) per-user. The release ships a
# self-contained gh.exe in the zip, so it goes straight into ~\.local\bin
# rather than its own directory - no extra PATH entry is needed. Idempotent:
# skipped when the installed version already matches the latest release. No
# elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
# Asset names are gh_<ver>_windows_<arch>.zip; pin the zip (not the .msi)
# and the architecture.
$assetPattern = if ($arch -eq 'arm64') { 'windows_arm64\.zip$' } else { 'windows_amd64\.zip$' }

Install-SetupReleaseExe -Repo 'cli/cli' -AssetPattern $assetPattern `
    -TargetExe 'gh.exe' -CommandName 'gh' -SourceExe 'gh.exe'
