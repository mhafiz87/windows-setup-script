#Requires -Version 5.1
# Step: install or upgrade emmylua_formatter (EmmyLuaLs/emmylua-analyzer-rust)
# per-user. Upstream's formatter crate ships the binary luafmt.exe: the release
# zip carries that single exe into ~\.local\bin, and the CLI is `luafmt`.
# Release assets use the luafmt- prefix, which pins the formatter against the
# shared release's other binaries. Upstream builds native Windows x64 and arm64
# targets (ia32 skipped), so the asset pattern is per-architecture. Asset names
# carry no version, so the cache leaf gets one (jq convention). Its own staged
# key keeps the offline manifest entry from colliding with the release's other
# steps. Idempotent: skipped when the installed version already matches the
# latest release (luafmt --version reports 'luafmt x.y.z'). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'luafmt-win32-arm64\.zip$' } else { 'luafmt-win32-x64\.zip$' }

Install-SetupReleaseExe -Repo 'EmmyLuaLs/emmylua-analyzer-rust' -AssetPattern $assetPattern `
    -TargetExe 'luafmt.exe' -CommandName 'luafmt' -SourceExe 'luafmt.exe' `
    -StagedKey 'emmylua-formatter'
