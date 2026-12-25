#Requires -Version 5.1
# Orchestrator for the Windows 11 setup. Runs each step in order, stops on first failure.
# Usage: powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1
# Fetch installers without installing them: ... -File .\setup.ps1 -DownloadOnly
# Also fetch installers for up-to-date apps (requires -DownloadOnly):
#   ... -File .\setup.ps1 -DownloadOnly -Force
# Skip apps (no install, no download): ... -File .\setup.ps1 -Exclude git,vscode
# Pick the exclusions interactively: ... -File .\setup.ps1 -ExcludeMenu
# Install from installers already staged in setup\ (never downloads):
#   ... -File .\setup.ps1 -Offline

param(
    [switch]$DownloadOnly,
    [switch]$Force,       # with -DownloadOnly: fetch latest installers even for up-to-date apps
    [string[]]$Exclude,   # step names to skip, e.g. 'git', 'vs_buildtools'
    [switch]$ExcludeMenu, # interactive multi-select of steps to skip
    [switch]$Offline      # install from installers staged in setup\; never download
)

. (Join-Path $PSScriptRoot 'steps\lib\common.ps1')

$ErrorActionPreference = 'Stop'

# Steps read these globals to decide whether to download, install, or work
# offline from the staged manifest. Assign them unconditionally: they live in
# the interactive session's global scope, so a previous run's -DownloadOnly
# would otherwise leak into this one.
$global:WindowsSetupDownloadOnly = [bool]$DownloadOnly
$global:WindowsSetupForceDownload = [bool]$Force
$global:WindowsSetupOffline = [bool]$Offline
$global:WindowsSetupSkipStep = $false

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
    'steps\github-cli.ps1'
    'steps\basemind.ps1'
    'steps\esptool.ps1'
    'steps\git-cliff.ps1'
    'steps\ruff.ps1'
    'steps\clang-format.ps1'
    'steps\rumdl.ps1'
    'steps\ryl.ps1'
    'steps\prek.ps1'
    'steps\shellcheck.ps1'
    'steps\emmylua-ls.ps1'
    'steps\stylua.ps1'
    'steps\selene.ps1'
    'steps\emmylua-check.ps1'
    'steps\emmylua-formatter.ps1'
    'steps\emmylua-doc-cli.ps1'
    'steps\markdown-oxide.ps1'
    'steps\mingw-gcc.ps1'
    'steps\tree-sitter.ps1'
    'steps\delta.ps1'
    'steps\tombi.ps1'
)

# Each orchestrated run gets its own log file, even when setup.ps1 is re-run
# in the same interactive session (Initialize-SetupLog's guard exists so
# standalone step runs append to one file).
$global:WindowsSetupLogInitialized = $false
Initialize-SetupLog

# -Force only stages installers; without -DownloadOnly a normal run has
# nothing for it to fetch. Mirrors the exclusion-cancel stop: WARN + exit 1.
if ($Force -and -not $DownloadOnly) {
    Write-Log -Level WARN -Message '-Force requires -DownloadOnly: it stages installers, it never installs.'
    exit 1
}

# -Offline installs from what setup\ already holds; staging (-DownloadOnly) in
# the same run contradicts that. Mirrors the -Force guard: WARN + exit 1.
if ($Offline -and $DownloadOnly) {
    Write-Log -Level WARN -Message '-Offline installs from staged installers; it cannot stage (-DownloadOnly) in the same run.'
    exit 1
}

# --- Exclusions: -Exclude values and/or an -ExcludeMenu selection ---
# App name = step file name without extension (steps\7zip.ps1 -> 7zip).
$appNames = @($steps | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) })
try {
    $exclusion = Resolve-Exclusion -KnownNames $appNames -Requested $Exclude -Menu:$ExcludeMenu
} catch {
    # A typo'd -Exclude (or a menu error) is a hard stop. Log it so the trace
    # in setup\logs shows why the run aborted, not just the console.
    Write-Log -Level ERROR -Message $_.Exception.Message
    exit 1
}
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

if ($Offline) {
    Write-Log -Message 'Offline mode: installing from installers staged in setup\; no downloads.'
}

# Load the staged manifest once per run: steps upsert into it as they resolve
# releases, and the finally-block write merges back. Offline runs never write.
Read-StagedIndex

try {
    foreach ($step in $steps) {
        $appName = [IO.Path]::GetFileNameWithoutExtension($step)
        # Clear any stale sentinel so a later real error is never mistaken for it.
        # Before the exclusion check: an excluded step must not leave an earlier
        # step's sentinel armed for the next step that does run.
        $global:WindowsSetupSkipStep = $false
        if ($excluded -contains $appName) {
            Write-Log -Message "Excluded: $appName - skipping $step"
            continue
        }
        $path = Join-Path $PSScriptRoot $step
        Write-Log -Message "=== $step ==="
        # A machine-wide installer updates the registry PATH, not this process's
        # copy of it; realign first so this step sees whatever earlier steps
        # installed. Only the change is logged - the refresh itself is cheap,
        # but the trace should show when the session's view actually moved.
        $pathBefore = $env:Path
        Sync-SessionPath
        if ($env:Path -ne $pathBefore) { Write-Log -Message 'Session PATH updated from the registry.' }
        try {
            & $path
        } catch {
            if (Test-SkipSentinel) {
                Write-Log -Level WARN -Message "Offline: no staged installer for $appName - skipping $step."
                continue
            }
            Write-Log -Level ERROR -Message "Step failed: $step"
            Write-Log -Level ERROR -Message $_.Exception.Message
            Write-Log -Level ERROR -Message ($_.ScriptStackTrace -replace "`r`n|`n", ' | ')
            throw
        }
    }
} finally {
    if (-not $Offline) {
        Write-StagedIndex
        # Prune cached installers this run has superseded: for every staged
        # key, delete setup\ files whose embedded version is older than the
        # release just resolved. Runs after Write-StagedIndex so the tags it
        # prunes against are the ones just persisted.
        if ($global:WindowsSetupStagedIndex) {
            foreach ($key in @($global:WindowsSetupStagedIndex.Keys)) {
                Clear-SetupCache -Key $key
            }
        }
    }
}

Write-Log -Message 'Setup complete.'
