#Requires -Version 5.1
# Orchestrator for the Windows 11 setup. Runs each step in order, stops on first failure.
# Usage: powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1
# Fetch installers without installing them: ... -File .\setup.ps1 -DownloadOnly

param([switch]$DownloadOnly)

. (Join-Path $PSScriptRoot 'steps\lib\common.ps1')

$ErrorActionPreference = 'Stop'

if ($DownloadOnly) {
    # Steps read this global to download their installer and then stop.
    $global:WindowsSetupDownloadOnly = $true
}

# Steps run top to bottom; append new steps at the end.
$steps = @(
    # First: later steps (and un-elevated shells) rely on Developer Mode for symlinks.
    'steps\developer-mode.ps1'
    'steps\powershell7.ps1'
    'steps\python-aliases.ps1'
    'steps\7zip.ps1'
    'steps\vlc.ps1'
    'steps\notepadpp.ps1'
    'steps\git.ps1'
    'steps\uv.ps1'
    'steps\fnm.ps1'
    'steps\nodejs.ps1'
    'steps\vscode.ps1'
    'steps\neovim.ps1'
    'steps\cmake.ps1'
    'steps\ffmpeg.ps1'
    'steps\fzf.ps1'
    'steps\jq.ps1'
    'steps\bat.ps1'
    'steps\ripgrep.ps1'
    'steps\vs_buildtools.ps1'
    'steps\obsidian.ps1'
)

Initialize-SetupLog

if ($DownloadOnly) {
    Write-Log -Message 'Download-only mode: fetching installers without installing.'
}

foreach ($step in $steps) {
    $path = Join-Path $PSScriptRoot $step
    Write-Log -Message "=== $step ==="
    try {
        & $path
    } catch {
        Write-Log -Level ERROR -Message "Step failed: $step"
        Write-Log -Level ERROR -Message $_.Exception.Message
        Write-Log -Level ERROR -Message ($_.ScriptStackTrace -replace "`r`n|`n", ' | ')
        throw
    }
}

Write-Log -Message 'Setup complete.'
