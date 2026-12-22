#Requires -Version 5.1
# Step: install or upgrade Notepad++ to the latest release (official
# notepad-plus-plus GitHub releases). x64 uses the MSI; arm64 ships an exe
# only (silent /S). Machine-wide with UAC elevation. Idempotent: skips when
# the installed version is already at or newer than the latest release.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

# --- Current state: installed Notepad++ version, if any ---
$installed = Get-InstalledVersion -NamePattern '^Notepad\+\+'
if ($installed) {
    Write-Log -Message "Installed Notepad++: $installed"
}

# --- Desired state: newest release shipping a Windows installer ---
# x64 has an MSI; arm64 ships an exe only (no arm64 MSI exists).
$arch = Get-WindowsArch
$assetPattern = if ($arch -eq 'arm64') { '-arm64\.exe$' } else { '\.x64\.msi$' }
Write-Log -Message "Looking up the latest Notepad++ $arch release..."
$releaseInfo = $null
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'notepad-plus-plus/notepad-plus-plus' -AssetPattern $assetPattern
    if (-not $releaseInfo) {
        Write-Log -Level WARN -Message "No Notepad++ $arch installer asset matched."
    }
} catch {
    if (-not $installed) { throw }
    # A working Notepad++ should not hard-fail on a rate-limited API.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed Notepad++ $installed - skipping: $($_.Exception.Message)"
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
    throw 'Cannot proceed: Notepad++ is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "Notepad++ $installed is up to date (latest: $latestVersion) - nothing to do."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "Notepad++ $installed is older than $latestVersion - upgrading."
        }
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath (Join-Path $setupDir $releaseInfo.AssetName)
        $installerPath = Join-Path $setupDir $releaseInfo.AssetName

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not installing."
        } elseif ($releaseInfo.AssetName -match '\.msi$') {
            Install-MsiSilently -MsiPath $installerPath -LogPath (Join-Path $setupDir 'notepadpp-install.log')
        } else {
            # arm64: NSIS exe; silent install, self-elevates via UAC.
            Write-Log -Message "Installing $($releaseInfo.TagName) (exe, silent)..."
            $proc = Start-Process $installerPath -ArgumentList '/S' -Wait -PassThru
            Write-Log -Message "installer exit code: $($proc.ExitCode)"
            if ($proc.ExitCode -ne 0) {
                throw "Notepad++ installer exited with $($proc.ExitCode)."
            }
        }
    }
}

# --- Verify (skipped in download-only mode; nothing was installed) ---
if (-not $global:WindowsSetupDownloadOnly) {
    $verifyVersion = Get-InstalledVersion -NamePattern '^Notepad\+\+'
    if (-not $verifyVersion) {
        throw 'Notepad++ is not registered after install.'
    }
    if ($latestVersion -and $verifyVersion -lt $latestVersion) {
        Write-Log -Level WARN -Message "Notepad++ reports $verifyVersion, expected $latestVersion."
    } else {
        Write-Log -Message "Notepad++: $verifyVersion"
    }
}
