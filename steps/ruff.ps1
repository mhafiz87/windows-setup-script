#Requires -Version 5.1
# Step: install or upgrade ruff (astral-sh/ruff) per-user. The release ships a
# single self-contained exe at the archive root, so it goes straight into
# ~\.local\bin rather than its own directory - no extra PATH entry is needed.
# Upstream builds native Windows x64 and arm64 (MSVC) targets, so the asset
# pattern is per-architecture. Idempotent: skipped when the installed version
# already matches the latest release (ruff --version reports it; ruff tags
# carry no 'v' prefix, which the default version pattern already handles).
# No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'aarch64-pc-windows-msvc\.zip$' } else { 'x86_64-pc-windows-msvc\.zip$' }

Install-SetupReleaseExe -Repo 'astral-sh/ruff' -AssetPattern $assetPattern `
    -TargetExe 'ruff.exe' -CommandName 'ruff' -SourceExe 'ruff.exe'