# Pester tests for steps/fzf.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the release, the per-architecture asset, and the exe names.

Describe 'steps/fzf.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        $script:origArch = $env:PROCESSOR_ARCHITECTURE
        $script:origArchW6432 = $env:PROCESSOR_ARCHITEW6432
    }

    AfterAll {
        $env:PROCESSOR_ARCHITECTURE = $script:origArch
        $env:PROCESSOR_ARCHITEW6432 = $script:origArchW6432
    }

    BeforeEach {
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'fzf-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs fzf.exe from the x64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'AMD64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\fzf.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'junegunn/fzf' -and $AssetPattern -eq 'windows_amd64\.zip$' -and
            $TargetExe -eq 'fzf.exe' -and $CommandName -eq 'fzf' -and $SourceExe -eq 'fzf.exe'
        }
    }

    It 'installs fzf.exe from the arm64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'ARM64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\fzf.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'junegunn/fzf' -and $AssetPattern -eq 'windows_arm64\.zip$' -and
            $TargetExe -eq 'fzf.exe'
        }
    }
}