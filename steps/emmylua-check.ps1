#Requires -Version 5.1
# Step: install or upgrade emmylua_check (EmmyLuaLs/emmylua-analyzer-rust)
# per-user. The release zip carries a single exe, emmylua_check.exe, into
# ~\.local\bin. The emmylua_check- name prefix pins the static analyzer against
# the shared release's language server, formatter and doc generators.
# Upstream builds native Windows x64 and arm64 targets (ia32 skipped), so the
# asset pattern is per-architecture. Asset names carry no version, so the cache
# leaf gets one (jq convention). Its own staged key keeps the offline manifest
# entry from colliding with the release's other steps. Idempotent: skipped when
# the installed version already matches the latest release (emmylua_check
# --version reports 'emmylua_check x.y.z'). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'emmylua_check-win32-arm64\.zip$' } else { 'emmylua_check-win32-x64\.zip$' }

Install-SetupReleaseExe -Repo 'EmmyLuaLs/emmylua-analyzer-rust' -AssetPattern $assetPattern `
    -TargetExe 'emmylua_check.exe' -CommandName 'emmylua_check' -SourceExe 'emmylua_check.exe' `
    -StagedKey 'emmylua-check'
