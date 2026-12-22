#Requires -Version 5.1
# Step: install or upgrade VLC to the latest release. VideoLAN publishes no
# GitHub releases; the winget manifest is the machine-readable source for the
# version and the official MSI URL. Machine-wide with UAC elevation.
# Idempotent: skips when the installed version is already the latest.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

# --- Current state: installed VLC version, if any ---
$installed = Get-InstalledVersion -NamePattern '^VLC'
if ($installed) {
    Write-Log -Message "Installed VLC: $installed"
}

# --- Desired state: newest version listed in the winget manifest ---
# Offline serves the release a staging run recorded; the manifest tree is
# never consulted. No entry means VLC was never staged: warn and skip.
$releaseInfo = $null
if ($global:WindowsSetupOffline) {
    $staged = Get-StagedEntry -Key 'vlc'
    if (-not $staged) {
        Write-Log -Level WARN -Message 'offline: no staged VLC release recorded - skipping.'
        return
    }
    Write-Log -Message "offline: using staged VLC release ($($staged.tag))."
    $releaseInfo = [pscustomobject]@{
        TagName     = $staged.tag
        AssetName   = $staged.assetName
        DownloadUrl = $staged.url
    }
} else {
    try {
        $manifestBase = 'manifests/v/VideoLAN/VLC'
        Write-Log -Message 'Looking up the latest VLC release...'
        $dirs = Invoke-SetupRequest -Uri "https://api.github.com/repos/microsoft/winget-pkgs/contents/$manifestBase" -Description 'winget manifest listing'

        $latestFolder = $null
        $latestFolderVersion = $null
        foreach ($d in $dirs) {
            if ($d.type -ne 'dir') { continue }
            $folderVersion = [version]'0.0'
            if ([version]::TryParse($d.name, [ref]$folderVersion)) {
                if (-not $latestFolderVersion -or $folderVersion -gt $latestFolderVersion) {
                    $latestFolder = $d.name
                    $latestFolderVersion = $folderVersion
                }
            }
        }

        if ($latestFolder) {
            $yaml = Invoke-SetupRequest -Uri "https://raw.githubusercontent.com/microsoft/winget-pkgs/master/$manifestBase/$latestFolder/VideoLAN.VLC.installer.yaml" -Description 'winget installer manifest'
            $arch = Get-WindowsArch
            $suffix = if ($arch -eq 'arm64') { 'winarm64' } else { 'win64' }
            $pattern = 'InstallerUrl:\s*(https://download\.videolan\.org/pub/videolan/vlc/([\d.]+)/' + $suffix + '/vlc-[\d.]+-' + $suffix + '\.msi)'
            if ($yaml -match $pattern) {
                $releaseInfo = [pscustomobject]@{
                    TagName     = $Matches[2]
                    AssetName   = Split-Path $Matches[1] -Leaf
                    DownloadUrl = $Matches[1]
                }
                # Record so a later -Offline run can serve this release from setup\.
                Register-StagedEntry -Key 'vlc' -Tag $Matches[2] -AssetName $releaseInfo.AssetName -Url $releaseInfo.DownloadUrl
            } else {
                Write-Log -Level WARN -Message "No $suffix VLC MSI URL found in manifest $latestFolder."
            }
        }
    } catch {
        if (-not $installed) { throw }
        # A working VLC should not hard-fail on a network or API failure.
        Write-Log -Level WARN -Message "Release lookup failed, keeping installed VLC $installed - skipping: $($_.Exception.Message)"
    }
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
    throw 'Cannot proceed: VLC is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "VLC $installed is up to date (latest: $latestVersion) - nothing to do."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "VLC $installed is older than $latestVersion - upgrading."
        }
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath (Join-Path $setupDir $releaseInfo.AssetName)
        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not installing."
        } else {
            Install-MsiSilently -MsiPath (Join-Path $setupDir $releaseInfo.AssetName) -LogPath (Join-Path $setupDir 'vlc-install.log')
        }
    }
}

# --- Verify (skipped in download-only mode; nothing was installed) ---
if (-not $global:WindowsSetupDownloadOnly) {
    $verifyVersion = Get-InstalledVersion -NamePattern '^VLC'
    if (-not $verifyVersion) {
        throw 'VLC is not registered after install.'
    }
    if ($latestVersion -and $verifyVersion -lt $latestVersion) {
        Write-Log -Level WARN -Message "VLC reports $verifyVersion, expected $latestVersion."
    } else {
        Write-Log -Message "VLC: $verifyVersion"
    }
}
