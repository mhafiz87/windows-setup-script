#Requires -Version 5.1
# Step: install or upgrade delta (dandavison/delta) per-user. The release zip
# carries a single self-contained exe, delta.exe, nested in a versioned folder,
# so it goes straight into ~\.local\bin rather than its own directory - no extra
# PATH entry is needed. Upstream ships no Windows arm64 build, so ARM64 machines
# run the x64 build under emulation (same situation as rumdl). Idempotent:
# skipped when the installed version already matches the latest release
# (delta --version reports 'delta x.y.z', which the default version pattern
# parses). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

Install-SetupReleaseExe -Repo 'dandavison/delta' `
    -AssetPattern 'x86_64-pc-windows-msvc\.zip$' `
    -TargetExe 'delta.exe' -CommandName 'delta' -SourceExe 'delta.exe'
