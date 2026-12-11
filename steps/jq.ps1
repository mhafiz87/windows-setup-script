#Requires -Version 5.1
# Step: install or upgrade jq (jqlang/jq) per-user. jq ships a bare .exe under a
# platform-specific name (jq-windows-amd64.exe), so the asset is renamed to
# jq.exe in ~\.local\bin - no extra PATH entry is needed. Idempotent: skipped
# when the installed version already matches the latest release. No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
# The pattern excludes jq-win64.exe, the older 32-bit naming.
$assetPattern = if ($arch -eq 'arm64') { 'jq-windows-arm64\.exe$' } else { 'jq-windows-amd64\.exe$' }

Install-SetupReleaseExe -Repo 'jqlang/jq' -AssetPattern $assetPattern `
    -TargetExe 'jq.exe' -CommandName 'jq'