#Requires -Version 5.1
# Step: install PowerShell 7 from the newest GitHub release that ships an MSI.
# Runs on Windows PowerShell 5.1 so it can bootstrap pwsh on a fresh machine.
# Re-runnable: skips when pwsh is already on PATH.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'

# GitHub rejects pre-TLS 1.2 requests; 5.1's default can lag on locked-down machines.
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

# --- Skip when already installed ---
if (Get-Command pwsh -ErrorAction SilentlyContinue) {
    Write-Log -Message "pwsh already installed ($(& pwsh --version)) - nothing to do."
    return
}

# --- Resolve the newest stable release that ships an MSI ---
# 7.7+ ships MSIX only, so scan recent releases instead of trusting releases/latest.
$arch = switch ($env:PROCESSOR_ARCHITECTURE) {
    'AMD64' { if ($env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' } else { 'x64' } }
    'ARM64' { 'arm64' }
    default { throw "Unsupported architecture: $($env:PROCESSOR_ARCHITECTURE)" }
}

Write-Log -Message "Looking up the latest PowerShell $arch MSI..."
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
Write-Log -Message "Resolved release: $($release.tag_name) ($($asset.name))"

# --- Download (cached by filename, which embeds the version) ---
New-Item -ItemType Directory -Path $setupDir -Force | Out-Null
$msiPath = Join-Path $setupDir $asset.name
if (Test-Path $msiPath) {
    Write-Log -Message "Using cached installer: $($asset.name)"
} else {
    Write-Log -Message "Downloading $($release.tag_name): $($asset.name)"
    Invoke-WebRequest -UseBasicParsing -Uri $asset.browser_download_url -OutFile $msiPath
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

Write-Log -Message "Installing $($release.tag_name)... MSI engine log: $logPath"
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
    $env:Path += ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')
}
if (-not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
    throw 'Install reported success but pwsh is not on PATH.'
}
Write-Log -Message "Installed: $(& pwsh --version)"
if ($proc.ExitCode -eq 3010) {
    Write-Log -Level WARN -Message 'A restart is required to finish the install.'
}
