#Requires -Version 5.1
# Step: install Visual Studio Build Tools with the MSVC x64/x86 workload
# (Microsoft.VisualStudio.Workload.VCTools) machine-wide. The bootstrapper is a
# fixed aka.ms URL; vswhere reports whether the workload is already present.
# Install-only - an existing install is left untouched, not upgraded. No version
# marker: vswhere answers 'workload present' rather than 'which version'.
# Idempotent: skips when the workload is already installed. Needs elevation
# (UAC). A pending reboot is logged as a warning and does not stop later steps.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
$workloadId = 'Microsoft.VisualStudio.Workload.VCTools'

# --- Current state: vswhere reports the workload when it is installed ---
$installedPath = Get-VsWorkloadInstallPath -WorkloadId $workloadId
if ($installedPath) {
    Write-Log -Message "Visual Studio Build Tools ($workloadId) already installed at $installedPath - nothing to do."
    return
}

# --- Desired state: the stable bootstrapper, then the workload ---
$bootstrapper = Join-Path $setupDir 'vs_buildtools.exe'
Invoke-SetupDownload -Url 'https://aka.ms/vs/stable/vs_buildtools.exe' -DestinationPath $bootstrapper

if ($global:WindowsSetupDownloadOnly) {
    Write-Log -Message 'download-only: fetched vs_buildtools.exe, not installing.'
    return
}

$installerArgs = @(
    '--quiet'
    '--wait'
    '--norestart'
    '--add', $workloadId
)
Write-Log -Message "Installing $workloadId (the download is several GB and can take a while)..."
Write-Log -Message "vs_buildtools.exe arguments: $($installerArgs -join ' ')"

$proc = if (Test-IsAdmin) {
    Start-Process -FilePath $bootstrapper -ArgumentList $installerArgs -Wait -PassThru
} else {
    # Machine-wide install needs admin; this triggers a UAC prompt.
    Start-Process -FilePath $bootstrapper -ArgumentList $installerArgs -Verb RunAs -Wait -PassThru
}
Write-Log -Message "vs_buildtools.exe exit code: $($proc.ExitCode)"

# The installer's own logs are the place to look when this is not 0.
if ($proc.ExitCode -eq 0) {
    Write-Log -Message "Installed $workloadId."
} elseif ($proc.ExitCode -eq 3010) {
    Write-Log -Level WARN -Message 'A restart is required to finish the Build Tools install; later steps will continue.'
} else {
    Write-Log -Level WARN -Message "vs_buildtools.exe exited with $($proc.ExitCode); see $env:TEMP\dd_*.log. Later steps will continue."
}