#Requires -Version 5.1
# Step: enable Windows Developer Mode (registry) so later steps and un-elevated
# shells can create file symlinks and deploy unpackaged apps without admin.
# Registry-only: the Settings extras (SSH server, Device Portal) are not
# provisioned by this value.
# Idempotent: skips when AllowDevelopmentWithoutDevLicense is already 1.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'

if ($global:WindowsSetupDownloadOnly) {
    # This step flips a registry value; there is no installer to fetch.
    Write-Log -Message 'download-only: no installer to fetch - skipping.'
    return
}

$keyPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
$valueName = 'AllowDevelopmentWithoutDevLicense'

# --- Current state ---
$current = (Get-ItemProperty -Path $keyPath -Name $valueName -ErrorAction SilentlyContinue).$valueName
if ($current -eq 1) {
    Write-Log -Message 'Developer Mode already enabled - nothing to do.'
    return
}

if (-not (Test-IsAdmin)) {
    # HKLM writes need elevation; there is no per-user fallback for this toggle.
    Write-Log -Level WARN -Message 'Not elevated - cannot write HKLM; skipping Developer Mode.'
    return
}

if (-not (Read-Setting -Label 'Enable Developer Mode' -Default $true)) {
    Write-Log -Message 'Skipped - Developer Mode left off.'
    return
}

# --- Desired state ---
Write-Log -Message 'Enabling Developer Mode...'
New-Item -Path $keyPath -Force | Out-Null  # -Force tolerates an existing key
Set-ItemProperty -Path $keyPath -Name $valueName -Value 1 -Type DWord

# --- Verify ---
$verify = (Get-ItemProperty -Path $keyPath -Name $valueName -ErrorAction SilentlyContinue).$valueName
if ($verify -ne 1) {
    throw "Developer Mode did not stick: $keyPath\$valueName = $verify"
}
Write-Log -Message 'Developer Mode enabled.'
