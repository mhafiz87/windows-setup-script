#Requires -Version 5.1
# Step: install or upgrade the OpenCode CLI (anomalyco/opencode) per-user. The
# release zip carries a single opencode.exe (Bun-compiled, everything embedded)
# into ~\.local\bin - no extra PATH entry is needed, and nothing goes through
# npm/Node.js/fnm. x64 machines pick the AVX2 build, falling back to the
# baseline build on pre-AVX2 CPUs (the same feature check upstream's installer
# makes); ARM64 gets its own build. Idempotent: the exe reports its own
# version. No elevation. An npm-managed (or otherwise foreign) OpenCode still
# resolving on PATH is flagged in the log.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

# Each arch ships its own windows zip; the x64 baseline build is for CPUs
# without AVX2 (the AVX2 build dies with "Illegal instruction" on them).
$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') {
    '-windows-arm64\.zip$'
} elseif (Test-SetupAvx2) {
    '-windows-x64\.zip$'
} else {
    '-windows-x64-baseline\.zip$'
}

Install-SetupReleaseExe -Repo 'anomalyco/opencode' `
    -AssetPattern $assetPattern `
    -TargetExe 'opencode.exe' -CommandName 'opencode' `
    -SourceExe 'opencode.exe' -VersionPattern '(\d+\.\d+\.\d+)'
