#Requires -Version 5.1
# Step: install or upgrade Google Chrome machine-wide. Google publishes no
# versioned GitHub releases; the winget manifest tree is the machine-readable
# source for the latest stable version, and the download is Google's fixed
# enterprise MSI endpoint - one per architecture, always serving the current
# build. The MSI path carries no version, so the file can lag or lead the
# manifest folder; verification reports what actually installed. Machine-wide
# with UAC elevation (Install-MsiSilently handles it). Chrome's own updater
# (Google Update) keeps the browser current between runs. Idempotent: skips
# when the installed version is already at or newer than the latest manifest
# version.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

# --- Current state: installed Chrome version, if any ---
$installed = Get-InstalledVersion -NamePattern '^Google Chrome$'
if ($installed) {
    Write-Log -Message "Installed Chrome: $installed"
}

# --- Desired state: newest version listed in the winget manifest ---
# One folder per version, plus non-version folders (Beta, Canary, Dev) and the
# separate Google.Chrome.EXE package under EXE\ - only version-named folders
# parse and compete for the latest. Offline serves the release a staging run
# recorded; no entry means Chrome was never staged: warn and skip.
$releaseInfo = $null
if ($global:WindowsSetupOffline) {
    $staged = Get-StagedEntry -Key 'chrome'
    if (-not $staged) {
        Write-Log -Level WARN -Message 'offline: no staged Chrome release recorded - skipping.'
        return
    }
    Write-Log -Message "offline: using staged Chrome release ($($staged.tag))."
    $releaseInfo = [pscustomobject]@{
        Version     = [version]$staged.tag
        AssetName   = $staged.assetName
        DownloadUrl = $staged.url
    }
} else {
    try {
        $manifestBase = 'manifests/g/Google/Chrome'
        Write-Log -Message 'Looking up the latest Chrome release...'
        $dirs = Invoke-SetupRequest -Uri "https://api.github.com/repos/microsoft/winget-pkgs/contents/$manifestBase" -Description 'winget manifest listing'

        $latestVersion = $null
        foreach ($d in $dirs) {
            if ($d.type -ne 'dir') { continue }
            $dirVersion = [version]'0.0'
            if ([version]::TryParse($d.name, [ref]$dirVersion)) {
                if (-not $latestVersion -or $dirVersion -gt $latestVersion) {
                    $latestVersion = $dirVersion
                }
            }
        }

        if ($latestVersion) {
            # Fixed enterprise MSI endpoint per architecture. The downloaded file
            # name carries the manifest version so Invoke-SetupDownload never
            # reuses a stale cache of the unversioned URL.
            $arch = Get-WindowsArch
            $msiLeaf = if ($arch -eq 'arm64') {
                'googlechromestandaloneenterprise_arm64.msi'
            } else {
                'googlechromestandaloneenterprise64.msi'
            }
            $releaseInfo = [pscustomobject]@{
                Version     = $latestVersion
                AssetName   = "chrome-$latestVersion-$arch.msi"
                DownloadUrl = "https://dl.google.com/dl/chrome/install/$msiLeaf"
            }
            Write-Log -Message "Resolved manifest version: $latestVersion ($msiLeaf)"
            # Record so a later -Offline run can serve this release from setup\.
            Register-StagedEntry -Key 'chrome' -Tag "$latestVersion" -AssetName $releaseInfo.AssetName -Url $releaseInfo.DownloadUrl
        } else {
            Write-Log -Level WARN -Message 'No Chrome version folder matched in the winget manifest.'
        }
    } catch {
        if (-not $installed) { throw }
        # A working Chrome should not hard-fail on a network or API failure.
        Write-Log -Level WARN -Message "Release lookup failed, keeping installed Chrome $installed - skipping: $($_.Exception.Message)"
    }
}

if (-not $releaseInfo -and -not $installed) {
    throw 'Cannot proceed: Chrome is not installed and no release was resolved.'
}

if ($releaseInfo) {
    if ($installed -and $installed -ge $releaseInfo.Version -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "Chrome $installed is up to date (latest: $($releaseInfo.Version)) - nothing to do."
    } else {
        if ($installed -and $installed -lt $releaseInfo.Version) {
            Write-Log -Message "Chrome $installed is older than $($releaseInfo.Version) - upgrading."
        }
        $installerPath = Join-Path $setupDir $releaseInfo.AssetName
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $installerPath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not installing."
        } else {
            # Machine-wide MSI; Install-MsiSilently raises the UAC prompt when
            # the shell is not already elevated.
            Install-MsiSilently -MsiPath $installerPath -LogPath (Join-Path $setupDir 'chrome-install.log')
        }
    }
}

# --- Verify (skipped in download-only mode; nothing was installed) ---
if (-not $global:WindowsSetupDownloadOnly) {
    $verifyVersion = Get-InstalledVersion -NamePattern '^Google Chrome$'
    if (-not $verifyVersion) {
        throw 'Chrome is not registered after install.'
    }
    if ($releaseInfo -and $verifyVersion -lt $releaseInfo.Version) {
        Write-Log -Level WARN -Message "Chrome reports $verifyVersion, expected $($releaseInfo.Version)."
    } else {
        Write-Log -Message "Chrome: $verifyVersion"
    }
}