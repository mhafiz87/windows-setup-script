#Requires -Version 5.1
# Step: install or upgrade llama-swap (mostlygeek/llama-swap) per-user. The
# release zip carries a single exe, llama-swap.exe, into ~\.local\bin - no
# extra PATH entry is needed. Upstream ships no Windows arm64 build (its
# goreleaser config ignores windows/arm64), so ARM64 machines run the x64
# build under emulation (same situation as Obsidian). Tags are integers
# (v283) and the exe reports 'version: vNNN', hence the digit-only version
# pattern. Idempotent: skipped when the installed version already matches
# the latest release. No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

Install-SetupReleaseExe -Repo 'mostlygeek/llama-swap' `
    -AssetPattern 'llama-swap_\d+_windows_amd64\.zip$' `
    -TargetExe 'llama-swap.exe' -CommandName 'llama-swap' `
    -SourceExe 'llama-swap.exe' -VersionPattern '(\d+)'