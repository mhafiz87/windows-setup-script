#Requires -Version 5.1
# Step: install or upgrade tombi (tombi-toml/tombi) per-user. The release zip
# carries a single self-contained exe, tombi.exe, so it goes straight into
# ~\.local\bin rather than its own directory - no extra PATH entry is needed.
# Upstream builds native Windows x64 and arm64 (MSVC) targets, so the asset
# pattern is per-architecture. Idempotent: skipped when the installed version
# already matches the latest release (tombi --version reports 'tombi x.y.z',
# which the default version pattern parses). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'tombi-cli-.*-aarch64-pc-windows-msvc\.zip$' } else { 'tombi-cli-.*-x86_64-pc-windows-msvc\.zip$' }

Install-SetupReleaseExe -Repo 'tombi-toml/tombi' -AssetPattern $assetPattern `
    -TargetExe 'tombi.exe' -CommandName 'tombi' -SourceExe 'tombi.exe'
