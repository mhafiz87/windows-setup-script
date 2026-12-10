#Requires -Version 5.1
# Step: install PowerShell 7 from the newest GitHub release that ships an MSI.
# Runs on Windows PowerShell 5.1 so it can bootstrap pwsh on a fresh machine.
# Re-runnable: skips when pwsh is already on PATH.

$ErrorActionPreference = 'Stop'

# GitHub rejects pre-TLS 1.2 requests; 5.1's default can lag on locked-down machines.
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $identity).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Read-Setting {
    param([string]$Label, [bool]$Default)

    $hint = if ($Default) { 'Y/n' } else { 'y/N' }
    while ($true) {
        $answer = Read-Host "$Label [$hint]"
        if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
        if ($answer -match '^(y|yes)$') { return $true }
        if ($answer -match '^(n|no)$') { return $false }
        Write-Host '  Answer y/n, or press Enter for the default.'
    }
}

# --- Skip when already installed ---
if (Get-Command pwsh -ErrorAction SilentlyContinue) {
    Write-Host "pwsh already installed ($(& pwsh --version)) - nothing to do."
    return
}

# --- Resolve the newest stable release that ships an MSI ---
# 7.7+ ships MSIX only, so scan recent releases instead of trusting releases/latest.
$arch = switch ($env:PROCESSOR_ARCHITECTURE) {
    'AMD64' { if ($env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' } else { 'x64' } }
    'ARM64' { 'arm64' }
    default { throw "Unsupported architecture: $($env:PROCESSOR_ARCHITECTURE)" }
}

Write-Host "Looking up the latest PowerShell $arch MSI..."
$releases = Invoke-RestMethod -UseBasicParsing `
    -Uri 'https://api.github.com/repos/PowerShell/PowerShell/releases?per_page=30' `
    -Headers @{ 'User-Agent' = 'windows-setup-script' }

$release = $null
$asset = $null
foreach ($r in $releases) {
    if ($r.prerelease -or $r.draft) { continue }
    $candidate = $r.assets | Where-Object { $_.name -match "-win-$arch\.msi$" } | Select-Object -First 1
    if ($candidate) { $release = $r; $asset = $candidate; break }
}
if (-not $asset) {
    throw "No stable PowerShell release with a win-$arch MSI in the 30 most recent releases."
}

# --- Download (cached by filename, which embeds the version) ---
New-Item -ItemType Directory -Path $setupDir -Force | Out-Null
$msiPath = Join-Path $setupDir $asset.name
if (Test-Path $msiPath) {
    Write-Host "Using cached installer: $($asset.name)"
} else {
    Write-Host "Downloading $($release.tag_name): $($asset.name)"
    Invoke-WebRequest -UseBasicParsing -Uri $asset.browser_download_url -OutFile $msiPath
}

# --- Ask for install options ---
Write-Host "`nInstall options (Enter accepts the default):"
$addToPath        = Read-Setting 'Add pwsh to PATH' $true
$contextMenu      = Read-Setting 'Explorer Open-here context menu' $true
$psRemoting       = Read-Setting 'Enable PowerShell remoting (WinRM)' $false
$muUpdates        = Read-Setting 'Receive updates via Microsoft Update' $true
$disableTelemetry = Read-Setting 'Disable telemetry' $false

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

Write-Host "Installing $($release.tag_name)... (log: $logPath)"
$proc = if (Test-IsAdmin) {
    Start-Process msiexec -ArgumentList $msiArgs -Wait -PassThru
} else {
    # Machine-wide install needs admin; this triggers a UAC prompt.
    Start-Process msiexec -ArgumentList $msiArgs -Verb RunAs -Wait -PassThru
}
if ($proc.ExitCode -notin 0, 3010) {
    throw "msiexec exited with $($proc.ExitCode). See log: $logPath"
}

# --- Verify ---
if ($addToPath) {
    # Refresh this session so later steps find pwsh without opening a new shell.
    $env:Path += ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')
}
if (-not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
    throw 'Install reported success but pwsh is not on PATH.'
}
Write-Host "Installed: $(& pwsh --version)"
if ($proc.ExitCode -eq 3010) {
    Write-Host 'Note: a restart is required to finish the install.'
}
