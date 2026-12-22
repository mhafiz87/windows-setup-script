#Requires -Version 5.1
# Step: install or upgrade basemind (Goldziher/basemind) per-user. The release
# zip is a full tree - basemind.exe plus the DLLs it loads at start (heif.dll,
# libde265.dll; the exe exits 0xC0000135 without them) - so the whole archive is
# extracted to ~\.local\basemind and that directory goes on PATH; copying the
# exe alone would break the DLL lookup, which Windows resolves beside the exe.
# Upstream ships no Windows arm64 build, so ARM64 machines run the x64 build
# under emulation (same situation as llama-swap/Obsidian). Unlike neovim/cmake,
# the exe reports its own version ('basemind X.Y.Z'), so no marker file is
# needed. Idempotent: skipped when the installed version already matches the
# latest release. No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
$basemindRoot = Join-Path $env:USERPROFILE '.local\basemind'
$targetExe = Join-Path $basemindRoot 'basemind.exe'
$versionPattern = '(\d+\.\d+(?:\.\d+)?)'  # same default as Install-SetupReleaseExe

# --- Current state: the version the installed exe reports, if any ---
$installed = Get-SetupExeVersion -ExePath $targetExe -VersionPattern $versionPattern
if ($installed) { Write-Log -Message "Installed basemind (per-user): $installed" }

# --- Desired state: newest basemind release ---
# x64 only: upstream ships no Windows arm64 asset.
Write-Log -Message 'Looking up the latest basemind release...'
$releaseInfo = $null
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'Goldziher/basemind' -AssetPattern 'x86_64-pc-windows-msvc\.zip$'
    if (-not $releaseInfo) {
        Write-Log -Level WARN -Message 'No basemind release asset matched.'
    }
} catch {
    if (-not $installed) { throw }
    # A working basemind should not hard-fail on a rate-limited API.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed basemind $installed - skipping update: $($_.Exception.Message)"
}

# Parse first: an unparseable tag nulls $releaseInfo so the guard below treats
# it exactly like a failed lookup.
$latestVersion = $null
if ($releaseInfo) {
    $latestVersion = Get-SetupVersion -Text $releaseInfo.TagName
    if (-not $latestVersion) {
        Write-Log -Level WARN -Message "Unparseable tag '$($releaseInfo.TagName)' - treating as no release."
        $releaseInfo = $null
    }
}

if (-not $releaseInfo -and -not $installed) {
    throw 'Cannot proceed: basemind is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "basemind $installed is up to date (latest: $latestVersion) - nothing to do."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "basemind $installed is older than $latestVersion - upgrading."
        }

        # Cache by version so a new release re-downloads.
        $zipPath = Join-Path $setupDir ('basemind-{0}.zip' -f $latestVersion)
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $zipPath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not extracting."
        } else {
            # Extract the full tree: the exe needs its sibling DLLs beside it.
            # The archive has no root folder (files sit at the archive root),
            # so the temp extract dir itself becomes the install dir.
            $extractDir = Join-Path $env:TEMP ('basemind-extract-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
            try {
                Expand-SetupArchive -Path $zipPath -DestinationPath $extractDir -RedownloadUrl $releaseInfo.DownloadUrl
                if (-not (Test-Path (Join-Path $extractDir 'basemind.exe'))) {
                    throw "Expected basemind.exe not found in $($releaseInfo.AssetName)"
                }
                Install-SetupTree -SourceDir $extractDir -Destination $basemindRoot
                Write-Log -Message "Installed basemind $latestVersion to $basemindRoot"
            } finally {
                Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if (-not $global:WindowsSetupDownloadOnly) {
    # --- Keep the install dir on PATH (same convention as uv/fnm/neovim) ---
    Add-BinDirToUserPath -BinDir $basemindRoot

    # --- Verify: the exe runs and reports the resolved version ---
    $verifyVersion = Get-SetupExeVersion -ExePath $targetExe -VersionPattern $versionPattern
    if (-not $verifyVersion) {
        throw "basemind.exe did not report a version after install ($targetExe)."
    }
    if ($latestVersion -and $verifyVersion -ne $latestVersion) {
        Write-Log -Level WARN -Message "basemind reports $verifyVersion, expected $latestVersion."
    } else {
        Write-Log -Message "basemind: $verifyVersion"
    }

    # --- Flag a basemind that resolves first on PATH (left untouched) ---
    $basemindCmd = Get-Command basemind -ErrorAction SilentlyContinue
    if ($basemindCmd -and $basemindCmd.Source -ne $targetExe) {
        Write-Log -Level WARN -Message "A basemind already resolves on PATH ($($basemindCmd.Source)); the per-user copy at $targetExe takes precedence only if $basemindRoot comes earlier on PATH."
    }
}