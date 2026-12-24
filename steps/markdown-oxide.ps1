#Requires -Version 5.1
# Step: install or upgrade markdown-oxide (Feel-ix-343/markdown-oxide)
# per-user. The release ships a bare Windows x64 exe alongside a zip carrying
# the same exe; the bare exe is copied into ~\.local\bin. Upstream ships no
# Windows arm64 build, so ARM64 machines run the x64 build under emulation
# (same situation as rumdl/basemind). Idempotent: skipped when the installed
# version already matches the latest release (markdown-oxide --version reports
# 'markdown-oxide x.y.z' and exits at once). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

Install-SetupReleaseExe -Repo 'Feel-ix-343/markdown-oxide' `
    -AssetPattern 'x86_64-pc-windows-gnu\.exe$' `
    -TargetExe 'markdown-oxide.exe' -CommandName 'markdown-oxide'
