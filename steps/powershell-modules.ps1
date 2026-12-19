#Requires -Version 5.1
# Step: install or upgrade the declared PowerShell 7 modules from PSGallery,
# per-user (CurrentUser scope -> ~\Documents\PowerShell\Modules). Setup often
# runs on Windows PowerShell 5.1, whose Install-Module would target the 5.1
# module path, so this step re-invokes itself under pwsh 7 and does the work
# there. Always installs the latest version; idempotent via version compare.
# PSFzf needs the fzf exe, which the fzf step (earlier in setup.ps1) provides.
# No elevation.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'

# Re-invoked from Windows PowerShell 5.1? Adopt the parent's log file so the
# whole setup run stays in one trace: globals don't cross processes, env vars
# do. Standalone runs fall back to lazy log initialization.
if ($env:WINDOWS_SETUP_LOG_PATH) {
    $global:WindowsSetupLogInitialized = $true
    $global:WindowsSetupLogPath = $env:WINDOWS_SETUP_LOG_PATH
}

# Download-only is decided before any re-invoke, so the child never needs the
# global. PSGallery installs cannot be meaningfully prefetched (the opencode
# and nodejs steps log the same way).
if ($global:WindowsSetupDownloadOnly) {
    Write-Log -Message 'download-only: modules install via PSGallery; skipping install.'
    return
}

# Offline is decided at the same point: PSGallery installs need the network,
# and there is nothing to stage for them.
if ($global:WindowsSetupOffline) {
    Write-Log -Level WARN -Message 'offline: modules install via PSGallery from the network - skipping.'
    return
}

# --- Runtime handoff: the install must happen under pwsh 7 ---
if ($PSVersionTable.PSEdition -ne 'Core') {
    if (-not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
        throw 'pwsh 7 is not on PATH - run the powershell7 step first (setup.ps1 orders it before this one).'
    }
    if ($global:WindowsSetupLogPath) {
        $env:WINDOWS_SETUP_LOG_PATH = $global:WindowsSetupLogPath
    }
    try {
        & pwsh -NoProfile -File $PSCommandPath
        $reinvokeExit = $LASTEXITCODE
    } finally {
        Remove-Item Env:WINDOWS_SETUP_LOG_PATH -ErrorAction SilentlyContinue
    }
    if ($reinvokeExit -ne 0) {
        throw "powershell-modules.ps1 failed under pwsh 7 (exit code $reinvokeExit) - see the console output above."
    }
    return
}

# --- Desired state: the declared modules, always latest from PSGallery ---
$modules = @(
    # PSReadLine is deliberately absent: it ships with pwsh and is upgraded by
    # the MSI the powershell7 step keeps current. A user-path copy would only
    # shadow the tested bundled one.
    'Terminal-Icons'
    '7Zip4Powershell'
    'PSFzf'
    'PSTree'
)

foreach ($module in $modules) {
    Install-SetupPsModule -Name $module
}