#Requires -Version 5.1
# Step: install or upgrade 7-Zip to the latest release (official ip7z/7zip
# GitHub releases). x64 uses the MSI; arm64 ships an exe only (silent /S).
# Machine-wide with UAC elevation. Idempotent: skips when the installed
# version is already at or newer than the latest release.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

# --- Current state: installed 7-Zip version, if any ---
$installed = Get-InstalledVersion -NamePattern '^7-Zip'
if ($installed) {
    Write-Log -Message "Installed 7-Zip: $installed"
}

# --- Desired state: newest release shipping a Windows installer ---
# x64 has an MSI; arm64 ships an exe only (no arm64 MSI exists).
$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { '-arm64\.exe$' } else { '-x64\.msi$' }
Write-Log -Message "Looking up the latest 7-Zip $arch release..."
$releaseInfo = $null
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'ip7z/7zip' -AssetPattern $assetPattern
    if (-not $releaseInfo) {
        Write-Log -Level WARN -Message "No 7-Zip $arch installer asset matched."
    }
} catch {
    if (-not $installed) { throw }
    # A working 7-Zip should not hard-fail on a rate-limited API.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed 7-Zip $installed - skipping: $($_.Exception.Message)"
}

# Parse first: an unparseable tag nulls $releaseInfo so the guard below treats
# it exactly like a failed lookup.
$latestVersion = $null
if ($releaseInfo) {
    # Tags look like '26.06' (no v prefix), matching registry DisplayVersion.
    $latestVersion = Get-SetupVersion -Text $releaseInfo.TagName
    if (-not $latestVersion) {
        Write-Log -Level WARN -Message "Unparseable tag '$($releaseInfo.TagName)' - treating as no release."
        $releaseInfo = $null
    }
}

if (-not $releaseInfo -and -not $installed) {
    throw 'Cannot proceed: 7-Zip is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "7-Zip $installed is up to date (latest: $latestVersion) - nothing to do."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "7-Zip $installed is older than $latestVersion - upgrading."
        }
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath (Join-Path $setupDir $releaseInfo.AssetName)
        $installerPath = Join-Path $setupDir $releaseInfo.AssetName

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not installing."
        } elseif ($releaseInfo.AssetName -match '\.msi$') {
            Install-MsiSilently -MsiPath $installerPath -LogPath (Join-Path $setupDir '7zip-install.log')
        } else {
            # arm64: NSIS exe; silent install, self-elevates via UAC.
            Write-Log -Message "Installing $($releaseInfo.TagName) (exe, silent)..."
            $proc = Start-Process $installerPath -ArgumentList '/S' -Wait -PassThru
            Write-Log -Message "installer exit code: $($proc.ExitCode)"
            if ($proc.ExitCode -ne 0) {
                throw "7-Zip installer exited with $($proc.ExitCode)."
            }
        }
    }
}

# --- Verify (skipped in download-only mode; nothing was installed) ---
if (-not $global:WindowsSetupDownloadOnly) {
    $verifyVersion = Get-InstalledVersion -NamePattern '^7-Zip'
    if (-not $verifyVersion) {
        throw '7-Zip is not registered after install.'
    }
    if ($latestVersion -and $verifyVersion -lt $latestVersion) {
        Write-Log -Level WARN -Message "7-Zip reports $verifyVersion, expected $latestVersion."
    } else {
        Write-Log -Message "7-Zip: $verifyVersion"
    }
}
