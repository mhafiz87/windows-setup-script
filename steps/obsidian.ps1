#Requires -Version 5.1
# Step: install or upgrade Obsidian per-user. Obsidian publishes one Windows
# installer (an NSIS exe) in the obsidianmd/obsidian-releases GitHub releases;
# there is no arm64 Windows asset, so ARM64 machines run the x64 build under
# emulation. The installer manifest is asInvoker, so /S installs silently with
# no elevation. Idempotent: the installed version comes from the uninstall
# entry, with the exe version resource as a fallback for entries that carry no
# DisplayVersion. No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

# The installer picks its own per-user location; these cover the usual
# Squirrel-style and NSIS-style layouts for the version fallback.
$exeCandidates = @(
    (Join-Path $env:LOCALAPPDATA 'Obsidian\Obsidian.exe')
    (Join-Path $env:LOCALAPPDATA 'Programs\Obsidian\Obsidian.exe')
)

function Get-ObsidianVersion {
    # The uninstall entry is location-independent; the exe version covers an
    # entry whose DisplayVersion is missing. -UserFirst: a stale machine-wide
    # entry must not shadow the per-user install this step maintains.
    $version = Get-InstalledVersion -NamePattern '^Obsidian' -UserFirst
    if ($version) { return $version }
    foreach ($candidate in $exeCandidates) {
        $fileVersion = Get-SetupFileVersion -Path $candidate
        if ($fileVersion) { return $fileVersion }
    }
    return $null
}

# --- Current state: installed version, if any ---
$installed = Get-ObsidianVersion
if ($installed) { Write-Log -Message "Installed Obsidian: $installed" }

# --- Desired state: newest release carrying the Windows installer ---
Write-Log -Message 'Looking up the latest Obsidian release...'
$releaseInfo = $null
try {
    # The asset pattern excludes the .deb, .AppImage and .tar assets; the
    # single .exe is the Windows installer.
    $releaseInfo = Get-NewestReleaseAsset -Repo 'obsidianmd/obsidian-releases' -AssetPattern '^Obsidian-\d+\.\d+\.\d+\.exe$'
    if (-not $releaseInfo) {
        Write-Log -Level WARN -Message 'No Obsidian Windows installer asset matched.'
    }
} catch {
    if (-not $installed) { throw }
    # A working Obsidian should not hard-fail on a rate-limited API.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed Obsidian $installed - skipping update: $($_.Exception.Message)"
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
    throw 'Cannot proceed: Obsidian is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "Obsidian $installed is up to date (latest: $latestVersion) - nothing to do."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "Obsidian $installed is older than $latestVersion - upgrading."
        }
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath (Join-Path $setupDir $releaseInfo.AssetName)
        $installerPath = Join-Path $setupDir $releaseInfo.AssetName

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not installing."
        } else {
            # NSIS installer: /S is silent. asInvoker means no UAC prompt.
            Write-Log -Message 'Installing Obsidian (exe, silent)...'
            $proc = Start-Process $installerPath -ArgumentList '/S' -Wait -PassThru
            Write-Log -Message "installer exit code: $($proc.ExitCode)"
            if ($proc.ExitCode -ne 0) {
                throw "Obsidian installer exited with $($proc.ExitCode)."
            }
        }
    }
}

# --- Verify (skipped in download-only mode; nothing was installed) ---
if (-not $global:WindowsSetupDownloadOnly) {
    $verifyVersion = Get-ObsidianVersion
    if (-not $verifyVersion) {
        Write-Log -Level WARN -Message 'Obsidian is not registered after install - the uninstall entry may be missing or carry no DisplayVersion.'
    } elseif ($latestVersion -and $verifyVersion -lt $latestVersion) {
        Write-Log -Level WARN -Message "Obsidian reports $verifyVersion, expected $latestVersion."
    } else {
        Write-Log -Message "Obsidian: $verifyVersion"
    }
}