#Requires -Version 5.1
# Step: install or upgrade prek (j178/prek) per-user. The release zip carries
# a single exe, prek.exe, into ~\.local\bin - no extra PATH entry is needed
# (the license notices stay behind). Upstream builds native Windows x64 and
# arm64 (MSVC) targets, so the asset pattern is per-architecture. Asset names
# carry no version, so the cache leaf gets one (jq convention). Idempotent:
# skipped when the installed version already matches the latest release
# (prek --version reports 'prek x.y.z'). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'aarch64-pc-windows-msvc\.zip$' } else { 'x86_64-pc-windows-msvc\.zip$' }

Install-SetupReleaseExe -Repo 'j178/prek' -AssetPattern $assetPattern `
    -TargetExe 'prek.exe' -CommandName 'prek' -SourceExe 'prek.exe'