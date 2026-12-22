#Requires -Version 5.1
# Step: install or upgrade PowerShell 7 to the newest GitHub release that ships an MSI.
# Runs on Windows PowerShell 5.1 so it can bootstrap pwsh on a fresh machine.
# Idempotent: skips when the installed pwsh is already at or newer than the latest release.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

# --- Current state: installed pwsh version, if any ---
$installed = $null
if (Get-Command pwsh -ErrorAction SilentlyContinue) {
    $versionOut = & pwsh --version
    if ($versionOut -match '(\d+\.\d+\.\d+)') {
        $installed = [version]$Matches[1]
        Write-Log -Message "Installed pwsh: $installed"
    } else {
        Write-Log -Level WARN -Message "pwsh found but version unparseable ('$versionOut') - treating as absent."
    }
}

# --- Desired state: newest stable release that ships an MSI ---
# 7.7+ ships MSIX only, so scan recent releases instead of trusting releases/latest.
$arch = Get-WindowsArch
Write-Log -Message "Looking up the latest PowerShell $arch MSI..."
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'PowerShell/PowerShell' -AssetPattern "-win-$arch\.msi$"
} catch {
    # A working pwsh should not hard-fail on a rate-limited API; a missing one cannot proceed.
    if ($installed) {
        Write-Log -Level WARN -Message "Release lookup failed, keeping installed pwsh $installed - skipping: $($_.Exception.Message)"
        return
    }
    throw
}
if (-not $releaseInfo) {
    if ($installed) {
        # A working pwsh must not hard-fail because the scan found no MSI -
        # e.g. a future where every recent release ships MSIX only.
        Write-Log -Level WARN -Message "No PowerShell $arch MSI in the 30 most recent releases - keeping installed pwsh $installed."
        return
    }
    throw "No stable PowerShell release with a win-$arch MSI in the 30 most recent releases."
}

$latestVersion = Get-SetupVersion -Text $releaseInfo.TagName
if (-not $latestVersion) {
    Write-Log -Level WARN -Message "Unparseable tag '$($releaseInfo.TagName)' - treating as no release."
    if ($installed) {
        Write-Log -Message "Keeping installed pwsh $installed - skipping update."
        return
    }
    throw 'Cannot proceed: pwsh is not installed and no release was resolved.'
}
Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
    Write-Log -Message "pwsh $installed is up to date (latest: $latestVersion) - nothing to do."
    return
}
if ($installed -and $installed -lt $latestVersion) {
    Write-Log -Message "pwsh $installed is older than $latestVersion - upgrading."
}

# --- Download (cached by filename, which embeds the version) ---
$msiPath = Join-Path $setupDir $releaseInfo.AssetName
Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $msiPath

if ($global:WindowsSetupDownloadOnly) {
    Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not installing."
    return
}

# --- Ask for install options ---
Write-Log -Message 'Install options (Enter accepts the default):'
$addToPath        = Read-Setting -Label 'Add pwsh to PATH' -Default $true
$contextMenu      = Read-Setting -Label 'Explorer Open-here context menu' -Default $true
$psRemoting       = Read-Setting -Label 'Enable PowerShell remoting (WinRM)' -Default $false
$muUpdates        = Read-Setting -Label 'Receive updates via Microsoft Update' -Default $true
$disableTelemetry = Read-Setting -Label 'Disable telemetry' -Default $false

# --- Install ---
$logPath = Join-Path $setupDir 'powershell-install.log'
$msiArgs = @(
    "/i `"$msiPath`""
    '/quiet'
    '/norestart'
    "/l*v `"$logPath`""
    "ADD_PATH=$([int]$addToPath)"
    "ADD_EXPLORER_CONTEXT_MENU_OPENPOWERSHELL=$([int]$contextMenu)"
    "ENABLE_PSREMOTING=$([int]$psRemoting)"
    "USE_MU=$([int]$muUpdates)"
    "ENABLE_MU=$([int]$muUpdates)"
    "DISABLE_TELEMETRY=$([int]$disableTelemetry)"
) -join ' '
Write-Log -Message "msiexec arguments: $msiArgs"

Write-Log -Message "Installing $($releaseInfo.TagName)... MSI engine log: $logPath"
$proc = if (Test-IsAdmin) {
    Start-Process msiexec -ArgumentList $msiArgs -Wait -PassThru
} else {
    # Machine-wide install needs admin; this triggers a UAC prompt.
    Start-Process msiexec -ArgumentList $msiArgs -Verb RunAs -Wait -PassThru
}
Write-Log -Message "msiexec exit code: $($proc.ExitCode)"
if ($proc.ExitCode -notin 0, 3010) {
    throw "msiexec exited with $($proc.ExitCode). See log: $logPath"
}

# --- Verify ---
if ($addToPath) {
    # Refresh this session so later steps find pwsh without opening a new shell.
    Sync-SessionPath
}
if (-not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
    if ($addToPath) {
        throw 'Install reported success but pwsh is not on PATH.'
    }
    # The user declined the PATH option; steps that need pwsh later
    # (powershell-modules) will say so themselves.
    Write-Log -Level WARN -Message 'pwsh is not on PATH (the Add-to-PATH option was declined) - later steps that need it will skip or fail.'
} else {
    Write-Log -Message "Installed: $(& pwsh --version)"
}
if ($proc.ExitCode -eq 3010) {
    Write-Log -Level WARN -Message 'A restart is required to finish the install.'
}
