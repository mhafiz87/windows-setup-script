#Requires -Version 5.1
# Step: install or upgrade shellcheck (koalaman/shellcheck) per-user. The
# release zip carries a single exe, shellcheck.exe, into ~\.local\bin - no
# extra PATH entry is needed (the readme and man page stay behind). The plain
# .zip asset is the only Windows build and is x64-only, so ARM64 machines run
# it under emulation (same situation as Obsidian/llama-swap). Idempotent:
# skipped when the installed version already matches the latest release
# (shellcheck --version reports 'version: x.y.z' on its own line). No
# elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

Install-SetupReleaseExe -Repo 'koalaman/shellcheck' `
    -AssetPattern 'shellcheck-v\d+\.\d+\.\d+\.zip$' `
    -TargetExe 'shellcheck.exe' -CommandName 'shellcheck' -SourceExe 'shellcheck.exe'