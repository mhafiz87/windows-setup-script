#Requires -Version 5.1
# Step: install or upgrade ryl (owenlamont/ryl) per-user. The release zip
# carries a single exe, ryl.exe, into ~\.local\bin - no extra PATH entry is
# needed (the zip's license files and the ryl-yaml-parser license folder stay
# behind). Upstream builds native Windows x64 and arm64 (MSVC) targets, so the
# asset pattern is per-architecture. Asset names carry no version, so the cache
# leaf gets one (jq convention). Idempotent: skipped when the installed version
# already matches the latest release (ryl --version reports 'ryl x.y.z'). No
# elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'aarch64-pc-windows-msvc\.zip$' } else { 'x86_64-pc-windows-msvc\.zip$' }

Install-SetupReleaseExe -Repo 'owenlamont/ryl' -AssetPattern $assetPattern `
    -TargetExe 'ryl.exe' -CommandName 'ryl' -SourceExe 'ryl.exe'