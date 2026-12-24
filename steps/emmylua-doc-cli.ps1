#Requires -Version 5.1
# Step: install or upgrade emmylua_doc_cli (EmmyLuaLs/emmylua-analyzer-rust)
# per-user. The release zip carries a single exe, emmylua_doc_cli.exe, into
# ~\.local\bin. The emmylua_doc_cli- name prefix pins the doc generator against
# the shared release's language server, analyzer and formatter. Upstream builds
# native Windows x64 and arm64 targets (ia32 skipped), so the asset pattern is
# per-architecture. Asset names carry no version, so the cache leaf gets one
# (jq convention). Its own staged key keeps the offline manifest entry from
# colliding with the release's other steps. Idempotent: skipped when the
# installed version already matches the latest release (emmylua_doc_cli
# --version reports 'emmylua_doc_cli x.y.z'). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'emmylua_doc_cli-win32-arm64\.zip$' } else { 'emmylua_doc_cli-win32-x64\.zip$' }

Install-SetupReleaseExe -Repo 'EmmyLuaLs/emmylua-analyzer-rust' -AssetPattern $assetPattern `
    -TargetExe 'emmylua_doc_cli.exe' -CommandName 'emmylua_doc_cli' -SourceExe 'emmylua_doc_cli.exe' `
    -StagedKey 'emmylua-doc-cli'
