#Requires -Version 5.1
# Step: install or upgrade Brave machine-wide. Brave publishes GitHub releases,
# but their tags are 3-segment (v1.101.63) while the uninstall entry and the
# winget manifest carry the 4-segment version with the Chromium major first
# (159.1.101.63) - comparing the two directly would never match, so the winget
# manifest tree is the version source and its installer YAML carries the exact
# release URL. Machine scope runs BraveBrowserStandaloneSetup*.exe with the
# winget-documented /silent /install switch; the installer requires elevation,
# so a non-elevated shell gets a UAC prompt. A per-user Brave is left untouched
# but flagged: this step never creates parallel installs. Idempotent: skips
# when the installed version is already at or newer than the latest manifest
# version.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

# --- Current state: a per-user copy is flagged and left alone ---
# The machine-wide installer would create a parallel install next to it, so
# the step stops here and lets the owner migrate deliberately.
$perUserExe = Join-Path $env:LOCALAPPDATA 'BraveSoftware\Brave-Browser\Application\brave.exe'
if (Test-Path $perUserExe) {
    Write-Log -Level WARN -Message "A per-user Brave install was found ($perUserExe); this step installs machine-wide and leaves it untouched. Remove it via Settings > Apps and re-run to migrate."
    return
}

# --- Current state: installed Brave version (uninstall entry), if any ---
$installed = Get-InstalledVersion -NamePattern '^Brave$'
if ($installed) {
    Write-Log -Message "Installed Brave: $installed"
}

# --- Desired state: newest version listed in the winget manifest ---
# One folder per version, plus non-version folders (Beta, Dev, Nightly) that
# fail [version]::TryParse and are skipped. Offline serves the release a
# staging run recorded; no entry means Brave was never staged: warn and skip.
$releaseInfo = $null
if ($global:WindowsSetupOffline) {
    $staged = Get-StagedEntry -Key 'brave'
    if (-not $staged) {
        Write-Log -Level WARN -Message 'offline: no staged Brave release recorded - skipping.'
        return
    }
    Write-Log -Message "offline: using staged Brave release ($($staged.tag))."
    $releaseInfo = [pscustomobject]@{
        Version     = [version]$staged.tag
        AssetName   = $staged.assetName
        DownloadUrl = $staged.url
    }
} else {
    try {
        $manifestBase = 'manifests/b/Brave/Brave'
        Write-Log -Message 'Looking up the latest Brave release...'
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
            # The YAML lists one installer per architecture and scope; take the
            # machine-scope entry for this architecture. The downloaded file name
            # carries the manifest version so Invoke-SetupDownload never reuses a
            # stale cache of the unversioned GitHub asset name.
            $arch = Get-WindowsArch
            $yaml = Invoke-SetupRequest -Uri "https://raw.githubusercontent.com/microsoft/winget-pkgs/master/$manifestBase/$latestVersion/Brave.Brave.installer.yaml" -Description 'winget installer manifest'
            if ($yaml -match "Architecture: $arch\s+Scope: machine\s+InstallerUrl: (\S+)") {
                $downloadUrl = $Matches[1]
                $releaseInfo = [pscustomobject]@{
                    Version     = $latestVersion
                    AssetName   = "brave-$latestVersion-$arch.exe"
                    DownloadUrl = $downloadUrl
                }
                Write-Log -Message "Resolved manifest version: $latestVersion ($(Split-Path $downloadUrl -Leaf))"
                # Record so a later -Offline run can serve this release from setup\.
                Register-StagedEntry -Key 'brave' -Tag "$latestVersion" -AssetName $releaseInfo.AssetName -Url $releaseInfo.DownloadUrl
            } else {
                Write-Log -Level WARN -Message "No $arch machine-scope Brave installer URL found in manifest $latestVersion."
            }
        } else {
            Write-Log -Level WARN -Message 'No Brave version folder matched in the winget manifest.'
        }
    } catch {
        if (-not $installed) { throw }
        # A working Brave should not hard-fail on a network or API failure.
        Write-Log -Level WARN -Message "Release lookup failed, keeping installed Brave $installed - skipping: $($_.Exception.Message)"
    }
}

if (-not $releaseInfo -and -not $installed) {
    throw 'Cannot proceed: Brave is not installed and no release was resolved.'
}

if ($releaseInfo) {
    if ($installed -and $installed -ge $releaseInfo.Version -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "Brave $installed is up to date (latest: $($releaseInfo.Version)) - nothing to do."
    } else {
        if ($installed -and $installed -lt $releaseInfo.Version) {
            Write-Log -Message "Brave $installed is older than $($releaseInfo.Version) - upgrading."
        }
        $installerPath = Join-Path $setupDir $releaseInfo.AssetName
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $installerPath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not installing."
        } else {
            # /silent /install is the winget-documented silent switch; the
            # machine-scope installer requires elevation (UAC when the shell
            # is not already elevated).
            Write-Log -Message 'Installing Brave (exe, silent)...'
            $installerArgs = '/silent /install'
            $proc = if (Test-IsAdmin) {
                Start-Process $installerPath -ArgumentList $installerArgs -Wait -PassThru
            } else {
                Start-Process $installerPath -ArgumentList $installerArgs -Verb RunAs -Wait -PassThru
            }
            Write-Log -Message "installer exit code: $($proc.ExitCode)"
            if ($proc.ExitCode -ne 0) {
                throw "Brave installer exited with $($proc.ExitCode)."
            }
        }
    }
}

# --- Verify (skipped in download-only mode; nothing was installed) ---
if (-not $global:WindowsSetupDownloadOnly) {
    $verifyVersion = Get-InstalledVersion -NamePattern '^Brave$'
    if (-not $verifyVersion) {
        throw 'Brave is not registered after install.'
    }
    if ($releaseInfo -and $verifyVersion -lt $releaseInfo.Version) {
        Write-Log -Level WARN -Message "Brave reports $verifyVersion, expected $($releaseInfo.Version)."
    } else {
        Write-Log -Message "Brave: $verifyVersion"
    }
}