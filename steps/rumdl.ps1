#Requires -Version 5.1
# Step: install or upgrade rumdl (rvben/rumdl) per-user. The release zip carries
# a single exe, rumdl.exe, into ~\.local\bin - no extra PATH entry is needed.
# Upstream ships no Windows arm64 build (its aarch64 targets are macOS/Linux
# only), so ARM64 machines run the x64 build under emulation (same situation as
# Obsidian/llama-swap). Idempotent: skipped when the installed version already
# matches the latest release (rumdl --version reports 'rumdl x.y.z', which the
# default version pattern parses). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

Install-SetupReleaseExe -Repo 'rvben/rumdl' `
    -AssetPattern 'x86_64-pc-windows-msvc\.zip$' `
    -TargetExe 'rumdl.exe' -CommandName 'rumdl' -SourceExe 'rumdl.exe'