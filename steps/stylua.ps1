#Requires -Version 5.1
# Step: install or upgrade stylua (JohnnyMorganz/StyLua) per-user. The
# release zip carries a single exe, stylua.exe, into ~\.local\bin. Upstream
# builds native Windows x64 and arm64 targets, so the asset pattern is
# per-architecture. Asset names carry no version, so the cache leaf gets one
# (jq convention). Idempotent: skipped when the installed version already
# matches the latest release (stylua --version reports 'stylua x.y.z').
# No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'windows-aarch64\.zip$' } else { 'windows-x86_64\.zip$' }

Install-SetupReleaseExe -Repo 'JohnnyMorganz/StyLua' -AssetPattern $assetPattern `
    -TargetExe 'stylua.exe' -CommandName 'stylua' -SourceExe 'stylua.exe'
