#Requires -Version 5.1
# Step: install or upgrade the tree-sitter CLI (tree-sitter/tree-sitter)
# per-user. The release zip carries a single exe, tree-sitter.exe, at its
# root (upstream zips with -j), into ~\.local\bin. Upstream builds native
# Windows x64 and arm64 targets (x86 skipped), so the asset pattern is
# per-architecture. Asset names carry no version, so the cache leaf gets one
# (jq convention). The daily 'nightly' prerelease is never resolved:
# Get-NewestReleaseAsset only considers non-prerelease, non-draft releases.
# Idempotent: skipped when the installed version already matches the latest
# release (tree-sitter --version reports the bare version). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'tree-sitter-cli-windows-arm64\.zip$' } else { 'tree-sitter-cli-windows-x64\.zip$' }

Install-SetupReleaseExe -Repo 'tree-sitter/tree-sitter' -AssetPattern $assetPattern `
    -TargetExe 'tree-sitter.exe' -CommandName 'tree-sitter' -SourceExe 'tree-sitter.exe'
