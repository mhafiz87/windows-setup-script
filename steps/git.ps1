#Requires -Version 5.1
# Step: install or upgrade Git for Windows to the newest GitHub release installer.
# Runs on Windows PowerShell 5.1. Idempotent: skips when the installed git is
# already at or newer than the latest release.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

# Git versions look like '2.56.0.windows.2'; normalize '.windows.N' to '.N'
# so installed versions and release tags compare as [version].
function ConvertTo-GitVersion {
    param([Parameter(Mandatory)][string]$Text)

    if ($Text -match '(\d+\.\d+\.\d+(?:\.windows\.\d+)?)') {
        return [version]($Matches[1] -replace '\.windows\.', '.')
    }
    throw "Cannot parse git version from: $Text"
}

# --- Current state: installed git version, if any ---
$installed = $null
if (Get-Command git -ErrorAction SilentlyContinue) {
    $versionOut = git --version
    try {
        $installed = ConvertTo-GitVersion $versionOut
        Write-Log -Message "Installed git: $installed ($versionOut)"
    } catch {
        Write-Log -Level WARN -Message "git found but version unparseable ('$versionOut') - treating as absent."
    }
}

# --- Desired state: newest stable release that ships a Windows installer ---
# The PortableGit .7z.exe assets do not match the -bit.exe pattern.
$arch = Get-WindowsArch
$bit = if ($arch -eq 'arm64') { 'arm64' } else { '64' }
Write-Log -Message "Looking up the latest Git for Windows $arch installer..."
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'git-for-windows/git' -AssetPattern "-$bit-bit\.exe$"
} catch {
    # A working git should not hard-fail on a rate-limited API; a missing one cannot proceed.
    if ($installed) {
        Write-Log -Level WARN -Message "Release lookup failed, keeping installed git $installed - skipping: $($_.Exception.Message)"
        return
    }
    throw
}
if (-not $releaseInfo) {
    throw "No stable Git for Windows release with a $bit-bit installer in the 30 most recent releases."
}

$latestVersion = ConvertTo-GitVersion $releaseInfo.TagName
Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

if ($installed -and $installed -ge $latestVersion) {
    Write-Log -Message "git $installed is up to date (latest: $latestVersion) - nothing to do."
    return
}
if ($installed) {
    Write-Log -Message "git $installed is older than $latestVersion - upgrading."
}

# --- Download (cached by filename, which embeds the version) ---
New-Item -ItemType Directory -Path $setupDir -Force | Out-Null
$exePath = Join-Path $setupDir $releaseInfo.AssetName
if (Test-Path $exePath) {
    Write-Log -Message "Using cached installer: $($releaseInfo.AssetName)"
} else {
    # Write to .part and move only on success, so the final name never exists
    # for an interrupted download.
    $partPath = "$exePath.part"
    Write-Log -Message "Downloading $($releaseInfo.TagName): $($releaseInfo.AssetName)"
    Invoke-WebRequest -UseBasicParsing -Uri $releaseInfo.DownloadUrl -OutFile $partPath
    Move-Item -Path $partPath -Destination $exePath -Force
}

if ($global:WindowsSetupDownloadOnly) {
    Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not installing."
    return
}

# --- Ask for install options ---
# Passed as /o:Key=Value (the installer's documented custom-option mechanism).
# Components are left at installer defaults: their names vary across versions.
Write-Log -Message 'Install options (Enter accepts the default):'
$credentialManager = Read-Setting -Label 'Enable Git Credential Manager' -Default $true
$defaultBranch = Read-Choice -Label 'Default branch name for new repositories' -Options @('main', 'master') -DefaultIndex 0
$editor = Read-Choice -Label 'Default editor' -Options @('VIM', 'VisualStudioCode', 'Notepad', 'Nano') -DefaultIndex 0

# --- Install ---
$logPath = Join-Path $setupDir 'git-install.log'
$installerArgs = @(
    '/VERYSILENT'
    '/NORESTART'
    '/NOCANCEL'
    '/SP-'
    '/SUPPRESSMSGBOXES'
    "/LOG=`"$logPath`""
    "/o:UseCredentialManager=$(if ($credentialManager) { 'Enabled' } else { 'Disabled' })"
    "/o:DefaultBranchOption=$defaultBranch"
    "/o:EditorOption=$editor"
)
Write-Log -Message "installer arguments: $($installerArgs -join ' ')"

Write-Log -Message "Installing $($releaseInfo.TagName)... installer log: $logPath"
$proc = if (Test-IsAdmin) {
    Start-Process $exePath -ArgumentList $installerArgs -Wait -PassThru
} else {
    # Machine-wide install needs admin; this triggers a UAC prompt.
    Start-Process $exePath -ArgumentList $installerArgs -Verb RunAs -Wait -PassThru
}
Write-Log -Message "installer exit code: $($proc.ExitCode)"
if ($proc.ExitCode -ne 0) {
    throw "Git installer exited with $($proc.ExitCode). See log: $logPath"
}

# --- Verify ---
# Refresh this session so later steps find git without opening a new shell.
$env:Path += ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')
$gitCmd = Get-Command git -ErrorAction SilentlyContinue
if (-not $gitCmd) {
    throw 'Install reported success but git is not on PATH.'
}
$installedVersion = ConvertTo-GitVersion (git --version)
if ($installedVersion -lt $latestVersion) {
    Write-Log -Level WARN -Message "git resolves to $installedVersion, older than $latestVersion - an older git may be earlier on PATH."
} else {
    Write-Log -Message "Installed: git $installedVersion"
}
