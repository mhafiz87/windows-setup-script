#Requires -Version 5.1
# Step: install Visual Studio Build Tools with the MSVC x64/x86 workload
# (Microsoft.VisualStudio.Workload.VCTools) machine-wide. The workload's
# components are downloaded first into a bootstrapper layout under
# setup\vs_buildtools_components, then installed offline from there (--noweb);
# -DownloadOnly stops after the download, so components can be fetched without
# installing. -Offline installs from a layout a staging run already left in
# setup\; without one, the step warns and skips. The bootstrapper is a fixed
# aka.ms URL; vswhere reports whether the workload is already present. Install-only - an
# existing install is left untouched, not upgraded. No version marker: vswhere
# answers 'workload present' rather than 'which version'. Idempotent: skips
# when the workload is already installed and reuses an existing layout. Needs
# elevation (UAC). A pending reboot is logged as a warning and does not stop
# later steps.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
$workloadId = 'Microsoft.VisualStudio.Workload.VCTools'

# --- Current state: vswhere reports the workload when it is installed ---
$installedPath = Get-VsWorkloadInstallPath -WorkloadId $workloadId
if ($installedPath -and -not $global:WindowsSetupForceDownload) {
    Write-Log -Message "Visual Studio Build Tools ($workloadId) already installed at $installedPath - nothing to do."
    return
}

# Every bootstrapper command requires elevation (MS docs) and shows a UAC
# prompt when not started from an elevated shell, so both the layout download
# and the install go through this helper.
function Invoke-Bootstrapper {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string[]]$ArgumentList
    )
    if (Test-IsAdmin) {
        Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -Wait -PassThru
    } else {
        Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -Verb RunAs -Wait -PassThru
    }
}

# --- Desired state: the stable bootstrapper, the component layout, the workload ---
$componentsDir = Join-Path $setupDir 'vs_buildtools_components'
$layoutInstaller = Join-Path $componentsDir 'vs_buildtools.exe'

if ($global:WindowsSetupOffline) {
    # Offline installs only from what setup\ already holds. The component
    # layout is the install source; the top-level bootstrapper is only needed
    # to build the layout, so it is not fetched here.
    if (-not (Test-Path $layoutInstaller)) {
        Write-Log -Level WARN -Message "offline: no component layout at $componentsDir - stage one with -DownloadOnly -Force on a networked machine; skipping."
        return
    }
    Write-Log -Message "offline: installing $workloadId from the staged component layout at $componentsDir."
} else {
    $bootstrapper = Join-Path $setupDir 'vs_buildtools.exe'
    Invoke-SetupDownload -Url 'https://aka.ms/vs/stable/vs_buildtools.exe' -DestinationPath $bootstrapper

    # Download the workload's packages into a layout first, then install offline
    # from it. An existing layout is reused; delete the folder to re-download
    # (re-running --layout on an existing directory also fills in what is missing).
    if (Test-Path $layoutInstaller) {
        Write-Log -Message "Component layout already present at $componentsDir - reusing."
    } else {
        # --lang keeps the layout to one language; without it the bootstrapper can
        # pull every locale (~0.5 GB each). en-US is always supported by VS - an OS
        # culture like en-MY is not in VS's locale list and fails planning with 1603.
        $layoutArgs = @(
            '--quiet'
            '--wait'
            '--norestart'
            '--layout', $componentsDir
            '--lang', 'en-US'
            '--add', $workloadId
        )
        Write-Log -Message "Downloading $workloadId components to $componentsDir (several GB and can take a while)..."
        Write-Log -Message "vs_buildtools.exe layout arguments: $($layoutArgs -join ' ')"
        $proc = Invoke-Bootstrapper -FilePath $bootstrapper -ArgumentList $layoutArgs
        Write-Log -Message "Layout creation exit code: $($proc.ExitCode)"
        if ($proc.ExitCode -ne 0) {
            throw "Component layout creation failed (exit code $($proc.ExitCode)); see $env:TEMP\dd_*.log."
        }
        if (-not (Test-Path $layoutInstaller)) {
            throw "Layout creation reported success but $layoutInstaller is missing."
        }
    }
}

if ($global:WindowsSetupDownloadOnly) {
    Write-Log -Message 'download-only: components are in setup\vs_buildtools_components, not installing.'
    return
}

$installerArgs = @(
    '--noweb'
    '--quiet'
    '--wait'
    '--norestart'
    '--add', $workloadId
)
Write-Log -Message "Installing $workloadId offline from $componentsDir..."
Write-Log -Message "vs_buildtools.exe arguments: $($installerArgs -join ' ')"

$proc = Invoke-Bootstrapper -FilePath $layoutInstaller -ArgumentList $installerArgs
Write-Log -Message "vs_buildtools.exe exit code: $($proc.ExitCode)"

# The installer's own logs are the place to look when this is not 0.
if ($proc.ExitCode -eq 0) {
    Write-Log -Message "Installed $workloadId."
} elseif ($proc.ExitCode -eq 3010) {
    Write-Log -Level WARN -Message 'A restart is required to finish the Build Tools install; later steps will continue.'
} else {
    Write-Log -Level WARN -Message "vs_buildtools.exe exited with $($proc.ExitCode); see $env:TEMP\dd_*.log. Later steps will continue."
}
