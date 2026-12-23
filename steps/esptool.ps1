#Requires -Version 5.1
# Step: install or upgrade esptool (espressif/esptool) per-user. The release
# zip is a PyInstaller tree - four self-contained (onefile) exes (esptool,
# espefuse, espsecure, esp_rfc2217_server) plus LICENSE/README - so the whole
# archive is extracted to ~\.local\esptool and that directory goes on PATH
# (Install-SetupTree's atomic swap, and the version marker lives beside the
# exes). Upstream ships no Windows arm64 build, so ARM64 machines run the x64
# build under emulation (same situation as llama-swap/basemind/Obsidian). The
# esptool CLI has no --version flag (its click options reject it), so - like
# neovim/cmake - the installed version is tracked in a marker file next to the
# install. Idempotent: skips when the marker already matches the latest
# release. No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
$esptoolRoot = Join-Path $env:USERPROFILE '.local\esptool'
$targetExe = Join-Path $esptoolRoot 'esptool.exe'
$markerPath = Join-Path $esptoolRoot '.windows-setup-version'

# --- Current state: version recorded by a previous run of this step ---
$installed = $null
if (Test-Path $markerPath) {
    $markerVersion = Get-Content $markerPath -Raw -ErrorAction SilentlyContinue
    if ($markerVersion -and $markerVersion.Trim() -match '(\d+\.\d+\.\d+)') {
        $installed = [version]$Matches[1]
        Write-Log -Message "Installed esptool (per-user): $installed"
    }
}

# --- Desired state: newest esptool release ---
# x64 only: upstream ships no Windows arm64 asset.
Write-Log -Message 'Looking up the latest esptool release...'
$releaseInfo = $null
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'espressif/esptool' -AssetPattern 'windows-amd64\.zip$'
    if (-not $releaseInfo) {
        Write-Log -Level WARN -Message 'No esptool release asset matched.'
    }
} catch {
    if (-not $installed) { throw }
    # A working esptool should not hard-fail on a rate-limited API.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed esptool $installed - skipping update: $($_.Exception.Message)"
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
    throw 'Cannot proceed: esptool is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "esptool $installed is up to date (latest: $latestVersion) - nothing to do."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "esptool $installed is older than $latestVersion - upgrading."
        }

        # Cache by version so a new release re-downloads.
        $zipPath = Join-Path $setupDir ('esptool-{0}.zip' -f $latestVersion)
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $zipPath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $(Split-Path $zipPath -Leaf), not extracting."
        } else {
            # Extract the full tree. The archive's root folder is named after the
            # platform ('esptool-windows-amd64') and carries no version, so it
            # cannot be derived from the asset name (neovim's archive does);
            # locate esptool.exe and take its folder as the tree root.
            $extractDir = Join-Path $env:TEMP ('esptool-extract-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
            try {
                Expand-SetupArchive -Path $zipPath -DestinationPath $extractDir -RedownloadUrl $releaseInfo.DownloadUrl
                $srcExe = Get-ChildItem -Path $extractDir -Recurse -Filter 'esptool.exe' -File |
                    Select-Object -First 1
                if (-not $srcExe) { throw "Expected esptool.exe not found in $($releaseInfo.AssetName)" }
                Install-SetupTree -SourceDir $srcExe.DirectoryName -Destination $esptoolRoot
                $latestVersion.ToString() | Out-File -FilePath $markerPath -Encoding ascii
                Write-Log -Message "Installed esptool $latestVersion to $esptoolRoot"
            } finally {
                Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if (-not $global:WindowsSetupDownloadOnly) {
    # --- Keep the install dir on PATH (same convention as uv/fnm/neovim) ---
    Add-BinDirToUserPath -BinDir $esptoolRoot

    # --- Flag an esptool that resolves first on PATH (left untouched - e.g. a
    # uv tool install whose shim sits in ~\.local\bin) ---
    $esptoolCmd = Get-Command esptool -ErrorAction SilentlyContinue
    if ($esptoolCmd -and $esptoolCmd.Source -ne $targetExe) {
        Write-Log -Level WARN -Message "An esptool already resolves on PATH ($($esptoolCmd.Source)); the per-user copy at $targetExe takes precedence only if $esptoolRoot comes earlier on PATH."
    }
}