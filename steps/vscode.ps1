#Requires -Version 5.1
# Step: install or upgrade VS Code per-user. The official user installer
# (VSCodeUserSetup-*.exe, winget Scope: user) installs to
# %LOCALAPPDATA%\Programs\Microsoft VS Code with no elevation. VS Code has no
# GitHub releases, so the latest version comes from the update.code.visualstudio
# .com /latest redirect. A machine-wide VS Code shadows PATH precedence and the
# installer writes no version marker we can read, so the per-user version is
# tracked in a marker file next to the install. Idempotent: skips when the
# marker already matches the latest release. No elevation. A machine-wide VS
# Code is left untouched but flagged in the log.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
$vsCodeRoot = Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code'
$markerPath = Join-Path $vsCodeRoot '.windows-setup-version'

# --- Current state: version recorded by a previous run of this step ---
$installed = $null
if (Test-Path $markerPath) {
    $markerVersion = Get-Content $markerPath -Raw -ErrorAction SilentlyContinue
    if ($markerVersion -and $markerVersion.Trim() -match '(\d+\.\d+\.\d+)') {
        $installed = [version]$Matches[1]
        Write-Log -Message "Installed VS Code (per-user): $installed"
    }
}

# --- Desired state: latest stable VS Code user installer ---
$latestVersion = $null
$assetName = $null
$downloadUrl = $null
if ($global:WindowsSetupOffline) {
    # Offline serves the release a staging run recorded; the update endpoint is
    # never consulted. No entry means VS Code was never staged: warn and skip.
    $staged = Get-StagedEntry -Key 'vscode'
    if (-not $staged) {
        Write-Log -Level WARN -Message 'offline: no staged VS Code release recorded - skipping.'
        return
    }
    Write-Log -Message "offline: using staged VS Code release ($($staged.tag))."
    $latestVersion = [version]$staged.tag
    $assetName = $staged.assetName
    $downloadUrl = $staged.url
} else {
    $arch = Get-WindowsArch
    $platform = if ($arch -eq 'arm64') { 'win32-arm64-user' } else { 'win32-x64-user' }
    Write-Log -Message "Looking up the latest VS Code $arch release..."
    try {
        $location = Get-RedirectLocation -Url "https://update.code.visualstudio.com/latest/$platform/stable"
        if ($location -and $location -match 'VSCodeUserSetup-(x64|arm64)-(\d+\.\d+\.\d+)\.exe') {
            $assetName = $Matches[0]
            $latestVersion = [version]$Matches[2]
            $downloadUrl = $location
            Write-Log -Message "Resolved release: $assetName"
            # Record so a later -Offline run can serve this release from setup\.
            Register-StagedEntry -Key 'vscode' -Tag "$latestVersion" -AssetName $assetName -Url $downloadUrl
        } else {
            Write-Log -Level WARN -Message 'Could not parse a VS Code version from the redirect.'
        }
    } catch {
        if (-not $installed) { throw }
        # A working VS Code should not hard-fail on a network hiccup.
        Write-Log -Level WARN -Message "Release lookup failed, keeping installed VS Code $installed - skipping update: $($_.Exception.Message)"
    }
}

if (-not $latestVersion -and -not $installed) {
    throw 'Cannot proceed: VS Code is not installed and no release was resolved.'
}

# --- Install or upgrade VS Code ---
if ($latestVersion) {
    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "VS Code $installed is up to date (latest: $latestVersion) - nothing to do."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "VS Code $installed is older than $latestVersion - upgrading."
        }

        Invoke-SetupDownload -Url $downloadUrl -DestinationPath (Join-Path $setupDir $assetName)
        $installerPath = Join-Path $setupDir $assetName

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $assetName, not installing."
        } else {
            # User installer: silent, no elevation. File associations are left
            # alone (no associatewithfiles); context menus and PATH are added.
            $innoArgs = '/VERYSILENT /NORESTART /MERGETASKS=!runcode,addcontextmenufiles,addcontextmenufolders,addtopath'
            Write-Log -Message "installer arguments: $innoArgs"
            $proc = Start-Process $installerPath -ArgumentList $innoArgs -Wait -PassThru
            Write-Log -Message "installer exit code: $($proc.ExitCode)"
            if ($proc.ExitCode -ne 0) {
                throw "VS Code installer exited with $($proc.ExitCode)."
            }

            # Verify the exe actually landed before recording the version: the
            # marker is this step's only record of what is installed, and a
            # wrong install location would re-install on every later run.
            $codeExe = Join-Path $vsCodeRoot 'Code.exe'
            if (-not (Test-Path $codeExe)) {
                throw "VS Code installer exited 0 but $codeExe is missing."
            }
            $exeVersion = Get-SetupFileVersion -Path $codeExe
            if ($exeVersion -and $latestVersion -and $exeVersion -ne $latestVersion) {
                Write-Log -Level WARN -Message "VS Code reports $exeVersion, expected $latestVersion."
            }

            New-Item -ItemType Directory -Path $vsCodeRoot -Force | Out-Null
            $latestVersion.ToString() | Out-File -FilePath $markerPath -Encoding ascii
            Write-Log -Message "Installed VS Code $latestVersion to $vsCodeRoot"
        }
    }
}

if (-not $global:WindowsSetupDownloadOnly) {
    # --- Flag a pre-existing machine-wide VS Code (left untouched) ---
    $codeCmd = Get-Command code -ErrorAction SilentlyContinue
    if ($codeCmd -and $codeCmd.Source -like '*Program Files*') {
        Write-Log -Level WARN -Message "A machine-wide VS Code install still resolves on PATH ($($codeCmd.Source)); the per-user version takes precedence only after it is removed. Remove it via Settings > Apps if unwanted."
    }
}
