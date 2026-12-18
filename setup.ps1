#Requires -Version 5.1
# Orchestrator for the Windows 11 setup. Runs each step in order, stops on first failure.
# Usage: powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1
# Fetch installers without installing them: ... -File .\setup.ps1 -DownloadOnly
# Also fetch installers for up-to-date apps (requires -DownloadOnly):
#   ... -File .\setup.ps1 -DownloadOnly -Force
# Skip apps (no install, no download): ... -File .\setup.ps1 -Exclude git,vscode
# Pick the exclusions interactively: ... -File .\setup.ps1 -ExcludeMenu

param(
    [switch]$DownloadOnly,
    [switch]$Force,       # with -DownloadOnly: fetch latest installers even for up-to-date apps
    [string[]]$Exclude,   # step names to skip, e.g. 'git', 'vs_buildtools'
    [switch]$ExcludeMenu  # interactive multi-select of steps to skip
)

. (Join-Path $PSScriptRoot 'steps\lib\common.ps1')

$ErrorActionPreference = 'Stop'

if ($DownloadOnly) {
    # Steps read this global to download their installer and then stop.
    $global:WindowsSetupDownloadOnly = $true
}
if ($Force) {
    # Steps read this global to fetch an up-to-date app's latest installer too.
    $global:WindowsSetupForceDownload = $true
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
    'steps\opencode.ps1'
    'steps\llama-swap.ps1'
    'steps\powershell-modules.ps1'
    'steps\chrome.ps1'
    'steps\brave.ps1'
)

Initialize-SetupLog

# -Force only stages installers; without -DownloadOnly a normal run has
# nothing for it to fetch. Mirrors the exclusion-cancel stop: WARN + exit 1.
if ($Force -and -not $DownloadOnly) {
    Write-Log -Level WARN -Message '-Force requires -DownloadOnly: it stages installers, it never installs.'
    exit 1
}

# --- Exclusions: -Exclude values and/or an -ExcludeMenu selection ---
# App name = step file name without extension (steps\7zip.ps1 -> 7zip).
$appNames = @($steps | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) })
$exclusion = Resolve-Exclusion -KnownNames $appNames -Requested $Exclude -Menu:$ExcludeMenu
if ($exclusion.Cancelled) {
    Write-Log -Level WARN -Message 'Exclusion menu cancelled - aborting setup.'
    exit 1
}
$excluded = $exclusion.Excluded
if ($excluded.Count -gt 0) {
    Write-Log -Message "Excluding: $($excluded -join ', ')"
}

if ($DownloadOnly) {
    Write-Log -Message 'Download-only mode: fetching installers without installing.'
    if ($Force) {
        Write-Log -Message 'Force mode: up-to-date apps will have their latest installer fetched too.'
    }
}

foreach ($step in $steps) {
    $appName = [IO.Path]::GetFileNameWithoutExtension($step)
    if ($excluded -contains $appName) {
        Write-Log -Message "Excluded: $appName - skipping $step"
        continue
    }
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
