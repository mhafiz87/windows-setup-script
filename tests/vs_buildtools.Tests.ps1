# Pester tests for steps/vs_buildtools.ps1 (skip, layout download, offline
# install, download-only and reboot paths; no real installs, no UAC prompts,
# never touches the host's Visual Studio install).

Describe 'steps/vs_buildtools.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:vsStepLog = Join-Path $TestDrive 'vs-step.log'
        Remove-Item $global:vsStepLog -Force -ErrorAction SilentlyContinue
        $global:WindowsSetupLogPath = $global:vsStepLog
        $global:vsInstalledPath = $null
        $global:vsExitCode = 0
        $global:vsLayoutExitCode = 0
        $global:vsLayoutExists = $false

        Mock Get-VsWorkloadInstallPath { $global:vsInstalledPath }
        Mock Invoke-SetupDownload { }
        Mock Test-IsAdmin { $false }
        # The step's only Test-Path call is the layout-exists check.
        Mock Test-Path { $global:vsLayoutExists }
        # The layout-creation call comes first, the offline install second.
        Mock Start-Process {
            if ($ArgumentList -contains '--layout') {
                # A successful layout creation leaves the layout installer behind.
                if ($global:vsLayoutExitCode -eq 0) { $global:vsLayoutExists = $true }
                [pscustomobject]@{ ExitCode = $global:vsLayoutExitCode }
            } else {
                [pscustomobject]@{ ExitCode = $global:vsExitCode }
            }
        }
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

    It 'downloads the components into a layout, then installs offline from it' {
        & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')

        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'Installed Microsoft\.VisualStudio\.Workload\.VCTools'
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1 -ParameterFilter {
            $Url -eq 'https://aka.ms/vs/stable/vs_buildtools.exe'
        }
        # Layout creation runs the downloaded bootstrapper with --layout.
        Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
            $FilePath -notlike '*vs_buildtools_components*' -and
            $ArgumentList -contains '--layout' -and
            $ArgumentList -contains '--lang' -and
            $ArgumentList -contains '--add' -and
            $ArgumentList -contains 'Microsoft.VisualStudio.Workload.VCTools' -and
            $Verb -eq 'RunAs'
        }
        # The install runs the layout's own bootstrapper copy with --noweb.
        Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
            $FilePath -like '*vs_buildtools_components*' -and
            $ArgumentList -contains '--noweb' -and
            $ArgumentList -contains '--quiet' -and
            $ArgumentList -contains '--norestart' -and
            $ArgumentList -contains '--add' -and
            $ArgumentList -contains 'Microsoft.VisualStudio.Workload.VCTools' -and
            $Verb -eq 'RunAs'
        }
    }

    It 'passes en-US regardless of an unsupported OS culture' {
        # VS rejects cultures outside its fixed locale list (the original en-MY
        # failure). Mock one so the assertion is deterministic on any host and
        # catches a revert to culture-based --lang even on an en-US machine (CI).
        Mock Get-Culture { [pscustomobject]@{ Name = 'en-MY' } }

        & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')

        Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
            $ArgumentList -contains '--layout' -and
            $ArgumentList -contains 'en-US' -and
            $ArgumentList -notcontains 'en-MY'
        }
    }

    It 'reuses an existing layout instead of downloading again' {
        $global:vsLayoutExists = $true

        & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')

        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'reusing'
        Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
            $ArgumentList -contains '--noweb'
        }
        Should -Invoke Start-Process -Exactly -Times 0 -ParameterFilter {
            $ArgumentList -contains '--layout'
        }
    }

    It 'throws when the layout download fails' {
        $global:vsLayoutExitCode = 5003

        { & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1') } |
            Should -Throw -ExpectedMessage '*exit code 5003*'

        Should -Invoke Start-Process -Exactly -Times 0 -ParameterFilter {
            $ArgumentList -contains '--noweb'
        }
    }

    It 'does not request elevation when already admin' {
        Mock Test-IsAdmin { $true }

        & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')

        # Both the layout download and the install run without a UAC prompt.
        Should -Invoke Start-Process -Exactly -Times 2 -ParameterFilter { -not $Verb }
    }

    It 'stops after the component download in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Start-Process {
            if ($ArgumentList -contains '--layout') {
                $global:vsLayoutExists = $true  # layout creation succeeds
                [pscustomobject]@{ ExitCode = 0 }
            }
            else { throw 'installer must not run in download-only mode' }
        }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }

        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
            $ArgumentList -contains '--layout'
        }
        Should -Invoke Start-Process -Exactly -Times 0 -ParameterFilter {
            $ArgumentList -contains '--noweb'
        }
    }

    It 'downloads components in download-only force mode when the workload is present' {
        $global:vsInstalledPath = 'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools'
        $global:WindowsSetupDownloadOnly = $true
        $global:WindowsSetupForceDownload = $true
        Mock Start-Process {
            if ($ArgumentList -contains '--layout') {
                $global:vsLayoutExists = $true  # layout creation succeeds
                [pscustomobject]@{ ExitCode = 0 }
            }
            else { throw 'installer must not run in download-only mode' }
        }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
            $global:WindowsSetupForceDownload = $false
        }

        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'download-only'
        $log | Should -Not -Match 'nothing to do'  # -Force overrides the skip
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
            $ArgumentList -contains '--layout'
        }
        Should -Invoke Start-Process -Exactly -Times 0 -ParameterFilter {
            $ArgumentList -contains '--noweb'
        }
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

    It 'offline mode installs from the staged component layout' {
        $global:WindowsSetupOffline = $true
        $global:vsLayoutExists = $true
        try {
            & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
        }
        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'offline'
        $log | Should -Match 'Installed Microsoft\.VisualStudio\.Workload\.VCTools'
        # The bootstrapper is not fetched: the layout's own installer runs.
        Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
            $ArgumentList -contains '--noweb'
        }
        Should -Invoke Start-Process -Exactly -Times 0 -ParameterFilter {
            $ArgumentList -contains '--layout'
        }
    }

    It 'offline mode skips when no component layout is staged' {
        $global:WindowsSetupOffline = $true
        $global:vsLayoutExists = $false
        Mock Invoke-SetupDownload { throw 'offline must not fetch the bootstrapper' }
        Mock Start-Process { throw 'nothing may run without a staged layout' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vs_buildtools.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
        }
        $log = [System.IO.File]::ReadAllText($global:vsStepLog)
        $log | Should -Match 'WARN {2}offline: no component layout'
        Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }
}