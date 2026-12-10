# Shared helpers for setup steps: run logging, prompts, admin check.
# Dot-source this file from setup.ps1 and each step. Steps run standalone
# lazily initialize their own log file when Write-Log is first called.

function Initialize-SetupLog {
    if ($global:WindowsSetupLogInitialized) { return }

    # This lib lives in steps\lib\, so the repo root is two levels up.
    $repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $logDir = Join-Path $repoRoot 'setup\logs'
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    $global:WindowsSetupLogPath = Join-Path $logDir ('setup-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $global:WindowsSetupLogInitialized = $true
    Write-Log -Message 'Setup log started.'
}

function Write-Log {
    param(
        [Parameter(Mandatory)]
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )

    if (-not $global:WindowsSetupLogInitialized) { Initialize-SetupLog }

    $line = '[{0}] {1,-5} {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    $color = switch ($Level) {
        'WARN' { 'Yellow' }
        'ERROR' { 'Red' }
        default { 'Gray' }
    }
    Write-Host $line -ForegroundColor $color
    Add-Content -Path $global:WindowsSetupLogPath -Value $line -Encoding ASCII
}

function Read-Setting {
    param(
        [Parameter(Mandatory)]
        [string]$Label,
        [Parameter(Mandatory)]
        [bool]$Default
    )

    $hint = if ($Default) { 'Y/n' } else { 'y/N' }
    while ($true) {
        $answer = Read-Host "$Label [$hint]"
        if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
        if ($answer -match '^(y|yes)$') { return $true }
        if ($answer -match '^(n|no)$') { return $false }
        Write-Log -Level WARN -Message 'Answer y/n, or press Enter for the default.'
    }
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $identity).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}
