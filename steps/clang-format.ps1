#Requires -Version 5.1
# Step: install or upgrade clang-format (llvm/llvm-project) per-user. LLVM ships
# no standalone clang-format asset - it comes inside the big clang+llvm release
# archive - and the newest release sometimes lacks the Windows x64 build (only
# ARM64 published), so Get-NewestReleaseAsset's release scan resolves the newest
# release that actually has one. The archive is .tar.xz (Windows' tar.exe reads
# it; .tar.zst is not an option - tar.exe cannot read zstd); the full tree is
# extracted to TEMP and only clang-format.exe is kept, copied into ~\.local\bin
# (already on PATH via uv/fnm) - no new PATH entry. Idempotent: skipped when the
# installed version already matches the resolved release (clang-format --version
# reports it; tags like 'llvmorg-23.1.7' carry the version the default pattern
# parses). No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { 'aarch64-pc-windows-msvc\.tar\.xz$' } else { 'x86_64-pc-windows-msvc\.tar\.xz$' }

Install-SetupReleaseExe -Repo 'llvm/llvm-project' -AssetPattern $assetPattern `
    -TargetExe 'clang-format.exe' -CommandName 'clang-format' -SourceExe 'clang-format.exe'