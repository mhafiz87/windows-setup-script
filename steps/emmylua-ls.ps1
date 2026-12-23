#Requires -Version 5.1
# Step: install or upgrade emmylua_ls (EmmyLuaLs/emmylua-analyzer-rust)
# per-user. The release zip carries a single exe, emmylua_ls.exe, into
# ~\.local\bin. The same release also ships emmylua_check, luafmt and
# emmylua_doc_cli zips; the emmylua_ls- name prefix pins the language
# server. Upstream builds native Windows x64 and arm64 targets (ia32
# skipped), so the asset pattern is per-architecture. Asset names carry no
# version, so the cache leaf gets one (jq convention). Idempotent: skipped
# when the installed version already matches the latest release
# (emmylua_ls --version reports 'emmylua_ls x.y.z' and exits at once - it
# does not start the LSP server, so Get-SetupExeVersion cannot hang).
# No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'emmylua_ls-win32-arm64\.zip$' } else { 'emmylua_ls-win32-x64\.zip$' }

Install-SetupReleaseExe -Repo 'EmmyLuaLs/emmylua-analyzer-rust' -AssetPattern $assetPattern `
    -TargetExe 'emmylua_ls.exe' -CommandName 'emmylua_ls' -SourceExe 'emmylua_ls.exe'
