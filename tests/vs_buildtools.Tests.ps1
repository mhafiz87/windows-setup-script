# Pester tests for steps/vs_buildtools.ps1 (skip, install, download-only and
# reboot paths; no real installs, no UAC prompts, never touches the host's
# Visual Studio install).

Describe 'steps/vs_buildtools.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:vsStepLog = Join-Path $TestDrive 'vs-step.log'
        if (Test-Path $global:vsStepLog) { Remove-Item $global:vsStepLog -Force }
        $global:WindowsSetupLogPath = $global:vsStepLog
        $global:vsInstalledPath = $null
        $global:vsExitCode = 0

        Mock Get-VsWorkloadInstallPath { $global:vsInstalledPath }
        Mock Invoke-SetupDownload { }
        Mock Test-IsAdmin { $false }
        Mock Start-Process { [pscustomobject]@{ ExitCode = $global:vsExitCode } }
    }

    It 'skips when vswhere reports the workload' {
        $global:vsInstalledPath = 'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools'
        Mock Invoke-SetupDownload { throw 'download must not happen when the workload is present' }
        Mock Start-Process { throw 'installer must not run when the workload is present' }

        & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')

        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'already installed'
        $log | Should -Match 'nothing to do'
        Should -Invoke Get-VsWorkloadInstallPath -ParameterFilter {
            $WorkloadId -eq 'Microsoft.VisualStudio.Workload.VCTools'
        }
        Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'downloads the bootstrapper and installs the VCTools workload' {
        & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')

        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'Installed Microsoft\.VisualStudio\.Workload\.VCTools'
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1 -ParameterFilter {
            $Url -eq 'https://aka.ms/vs/stable/vs_buildtools.exe'
        }
        Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
            $ArgumentList -contains '--quiet' -and
            $ArgumentList -contains '--norestart' -and
            $ArgumentList -contains '--add' -and
            $ArgumentList -contains 'Microsoft.VisualStudio.Workload.VCTools' -and
            $Verb -eq 'RunAs'
        }
    }

    It 'does not request elevation when already admin' {
        Mock Test-IsAdmin { $true }

        & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')

        Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter { -not $Verb }
    }

    It 'stops after the download in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Start-Process { throw 'installer must not run in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }

        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'warns but continues when the installer asks for a restart' {
        $global:vsExitCode = 3010

        & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')

        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'WARN {2}A restart is required'
    }

    It 'warns but continues on an unexpected exit code' {
        $global:vsExitCode = 1602

        & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')

        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'WARN {2}vs_buildtools\.exe exited with 1602'
    }
}