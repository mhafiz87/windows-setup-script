#Requires -Version 5.1
# Step: install or upgrade git-cliff (orhun/git-cliff) per-user. The release
# ships a single self-contained exe nested in a versioned folder, so it goes
# straight into ~\.local\bin rather than its own directory - no extra PATH
# entry is needed. Upstream builds native Windows x64 and arm64 (MSVC)
# targets, so the asset pattern is per-architecture; the zip's other two exes
# (completions/mangen generators) are not runtime tools and stay behind.
# Idempotent: skipped when the installed version already matches the latest
# release (git-cliff --version reports it). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'aarch64-pc-windows-msvc\.zip$' } else { 'x86_64-pc-windows-msvc\.zip$' }

Install-SetupReleaseExe -Repo 'orhun/git-cliff' -AssetPattern $assetPattern `
    -TargetExe 'git-cliff.exe' -CommandName 'git-cliff' -SourceExe 'git-cliff.exe'
