#Requires -Version 5.1
# Step: install or upgrade selene (Kampfkarren/selene) per-user. The release
# zip carries a single exe, selene.exe, into ~\.local\bin. The versioned
# selene-<ver>-windows.zip is the sole Windows build and is x64-only; the
# selene-light-* variant (no Roblox support) stays out via the digit right
# after 'selene-'. ARM64 machines run it under emulation (same situation as
# Obsidian/llama-swap/shellcheck). The asset name carries the version, so the
# cache leaf needs no prefix. Idempotent: skipped when the installed version
# already matches the latest release (selene --version reports 'selene
# x.y.z'). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

Install-SetupReleaseExe -Repo 'Kampfkarren/selene' `
    -AssetPattern 'selene-\d+\.\d+\.\d+-windows\.zip$' `
    -TargetExe 'selene.exe' -CommandName 'selene' -SourceExe 'selene.exe'
