#Requires -Version 5.1
# Step: install or upgrade CMake per-user. CMake ships as a full tree (bin/ plus
# share/ modules), so the whole archive is extracted to a per-user directory and
# its bin/ goes on PATH - cmake.exe resolves share/ relative to bin/, so copying
# cmake.exe alone would break module lookup. A CMake bundled with Visual Studio
# (or installed machine-wide) shadows PATH precedence and the archive carries no
# version marker we can read, so the installed version is tracked in a marker
# file next to the install. Idempotent: skips when the marker already matches the
# latest release. No elevation. An existing CMake on PATH is flagged in the log.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
$cmakeRoot = Join-Path $env:USERPROFILE '.local\cmake'
$cmakeBin = Join-Path $cmakeRoot 'bin'
$markerPath = Join-Path $cmakeRoot '.windows-setup-version'

# --- Current state: version recorded by a previous run of this step ---
$installed = $null
if (Test-Path $markerPath) {
    $markerVersion = Get-Content $markerPath -Raw -ErrorAction SilentlyContinue
    if ($markerVersion -and $markerVersion.Trim() -match '(\d+\.\d+\.\d+)') {
        $installed = [version]$Matches[1]
        Write-Log -Message "Installed CMake (per-user): $installed"
    }
}

# --- Desired state: newest stable CMake release ---
# x64 and arm64 each ship a windows zip; the archive root folder matches the asset.
$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { '-windows-arm64\.zip$' } else { '-windows-x86_64\.zip$' }
Write-Log -Message "Looking up the latest CMake $arch release..."
$releaseInfo = $null
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'Kitware/CMake' -AssetPattern $assetPattern
    if (-not $releaseInfo) {
        Write-Log -Level WARN -Message "No CMake $arch release asset matched."
    }
} catch {
    if (-not $installed) { throw }
    # A working CMake should not hard-fail on a rate-limited API.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed CMake $installed - skipping update: $($_.Exception.Message)"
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
    throw 'Cannot proceed: CMake is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "CMake $installed is up to date (latest: $latestVersion) - nothing to do."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "CMake $installed is older than $latestVersion - upgrading."
        }

        # Cache by version so a new release re-downloads.
        $zipPath = Join-Path $setupDir ('cmake-{0}.zip' -f $latestVersion)
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $zipPath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $(Split-Path $zipPath -Leaf), not extracting."
        } else {
            # Extract the full tree; the archive root folder matches the asset name.
            $rootName = [System.IO.Path]::GetFileNameWithoutExtension($releaseInfo.AssetName)
            $extractDir = Join-Path $env:TEMP ('cmake-extract-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
            try {
                Expand-SetupArchive -Path $zipPath -DestinationPath $extractDir -RedownloadUrl $releaseInfo.DownloadUrl
                $srcRoot = Join-Path $extractDir $rootName
                if (-not (Test-Path $srcRoot)) { throw "Expected folder '$rootName' not found in $($releaseInfo.AssetName)" }
                Install-SetupTree -SourceDir $srcRoot -Destination $cmakeRoot
                $latestVersion.ToString() | Out-File -FilePath $markerPath -Encoding ascii
                Write-Log -Message "Installed CMake $latestVersion to $cmakeRoot"
            } finally {
                Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if (-not $global:WindowsSetupDownloadOnly) {
    # --- Keep the bin dir on PATH (same convention as uv/fnm/neovim) ---
    Add-BinDirToUserPath -BinDir $cmakeBin

    # --- Flag an existing CMake that shadows the per-user one ---
    $cmakeCmd = Get-Command cmake -ErrorAction SilentlyContinue
    if ($cmakeCmd -and $cmakeCmd.Source -notlike "*$cmakeBin*") {
        Write-Log -Level WARN -Message "A CMake already resolves on PATH ($($cmakeCmd.Source)); the per-user version is installed at $cmakeBin and takes precedence only if its bin comes earlier on PATH."
    }
}
