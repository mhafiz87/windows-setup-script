#Requires -Version 5.1
# Step: install or upgrade Neovim per-user. Neovim ships as a full tree
# (bin/ plus lib/ parsers), so the whole archive is extracted to a per-user
# directory and its bin/ goes on PATH - copying nvim.exe alone would break the
# lib/ lookup, which nvim resolves relative to its own folder. nvim.exe carries
# no version resource and a machine-wide Neovim shadows PATH precedence, so the
# installed version is tracked in a marker file next to the install. Idempotent:
# skips when the marker already matches the latest release. No elevation. A
# machine-wide Neovim is left untouched but flagged in the log.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
$nvimRoot = Join-Path $env:USERPROFILE '.local\nvim'
$nvimBin = Join-Path $nvimRoot 'bin'
$markerPath = Join-Path $nvimRoot '.windows-setup-version'

# --- Current state: version recorded by a previous run of this step ---
$installed = $null
if (Test-Path $markerPath) {
    $markerVersion = Get-Content $markerPath -Raw -ErrorAction SilentlyContinue
    if ($markerVersion -and $markerVersion.Trim() -match '(\d+\.\d+\.\d+)') {
        $installed = [version]$Matches[1]
        Write-Log -Message "Installed Neovim (per-user): $installed"
    }
}

# --- Desired state: newest stable Neovim release ---
# x64 and arm64 each ship a win zip; the archive root folder matches the asset.
$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { '-win-arm64\.zip$' } else { '-win64\.zip$' }
Write-Log -Message "Looking up the latest Neovim $arch release..."
$releaseInfo = $null
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'neovim/neovim' -AssetPattern $assetPattern
    if (-not $releaseInfo) {
        Write-Log -Level WARN -Message "No Neovim $arch release asset matched."
    }
} catch {
    if (-not $installed) { throw }
    # A working Neovim should not hard-fail on a rate-limited API.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed Neovim $installed - skipping update: $($_.Exception.Message)"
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
    throw 'Cannot proceed: Neovim is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "Neovim $installed is up to date (latest: $latestVersion) - nothing to do."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "Neovim $installed is older than $latestVersion - upgrading."
        }

        # Cache by version so a new release re-downloads.
        $zipPath = Join-Path $setupDir ('nvim-{0}.zip' -f $latestVersion)
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $zipPath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $(Split-Path $zipPath -Leaf), not extracting."
        } else {
            # Extract the full tree; the archive root folder matches the asset name.
            $rootName = [System.IO.Path]::GetFileNameWithoutExtension($releaseInfo.AssetName)
            $extractDir = Join-Path $env:TEMP ('nvim-extract-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
            try {
                Expand-SetupArchive -Path $zipPath -DestinationPath $extractDir -RedownloadUrl $releaseInfo.DownloadUrl
                $srcRoot = Join-Path $extractDir $rootName
                if (-not (Test-Path $srcRoot)) { throw "Expected folder '$rootName' not found in $($releaseInfo.AssetName)" }
                Install-SetupTree -SourceDir $srcRoot -Destination $nvimRoot
                $latestVersion.ToString() | Out-File -FilePath $markerPath -Encoding ascii
                Write-Log -Message "Installed Neovim $latestVersion to $nvimRoot"
            } finally {
                Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if (-not $global:WindowsSetupDownloadOnly) {
    # --- Keep the bin dir on PATH (same convention as uv/fnm) ---
    Add-BinDirToUserPath -BinDir $nvimBin

    # --- Flag a pre-existing machine-wide Neovim (left untouched) ---
    $nvimCmd = Get-Command nvim -ErrorAction SilentlyContinue
    if ($nvimCmd -and $nvimCmd.Source -like '*Program Files*') {
        Write-Log -Level WARN -Message "A machine-wide Neovim install still resolves on PATH ($($nvimCmd.Source)); the per-user version takes precedence only after it is removed. Remove it via Settings > Apps if unwanted."
    }
}
