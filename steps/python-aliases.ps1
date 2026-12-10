#Requires -Version 5.1
# Step: disable the python.exe / python3.exe App Execution Aliases that the
# App Installer package drops into %LOCALAPPDATA%\Microsoft\WindowsApps, so a
# real Python install resolves `python` cleanly instead of opening the Store.
# Per-user: each profile needs its own run. Re-runnable: skips when no stubs.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'

if ($global:WindowsSetupDownloadOnly) {
    # This step removes Store aliases; there is no installer to fetch.
    Write-Log -Message 'download-only: no installer to fetch - skipping.'
    return
}

$aliasesDir = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
$stubs = @('python.exe', 'python3.exe') | ForEach-Object { Join-Path $aliasesDir $_ }

# --- Find alias stubs; the real aliases are reparse points ---
$existing = @()
foreach ($stub in $stubs) {
    if (-not (Test-Path $stub)) { continue }
    $item = Get-Item $stub -Force
    if ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) {
        $existing += $item
    } else {
        Write-Log -Level WARN -Message "$stub exists but is not a reparse point - leaving it alone."
    }
}

if (-not $existing) {
    Write-Log -Message 'No python App Execution Aliases present - nothing to do.'
    return
}

Write-Log -Message "Found alias stubs: $($existing.Name -join ', ')"
if (-not (Read-Setting -Label 'Disable python/python3 app execution aliases' -Default $true)) {
    Write-Log -Message 'Skipped - aliases left enabled.'
    return
}

foreach ($item in $existing) {
    Remove-Item $item.FullName -Force
    Write-Log -Message "Removed: $($item.Name)"
}

# --- Verify the stubs no longer win command resolution ---
foreach ($name in 'python', 'python3') {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -like '*WindowsApps*') {
        throw "$name still resolves to a WindowsApps alias: $($cmd.Source)"
    }
}

Write-Log -Message 'Done. Note: the Settings toggle may still show On - cosmetic only, since filesystem removal does not update the State Repository.'
