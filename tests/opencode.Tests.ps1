# Pester tests for steps/opencode.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the release, the per-architecture asset - including the pre-AVX2 baseline
# build - and the exe names.

Describe 'steps/opencode.ps1' {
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
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'opencode-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs opencode.exe from the AVX2 x64 asset when the CPU has AVX2' {
        $env:PROCESSOR_ARCHITECTURE = 'AMD64'
        $env:PROCESSOR_ARCHITEW6432 = ''
        Mock Test-SetupAvx2 { $true }

        & (Join-Path $PSScriptRoot '..\steps\opencode.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'anomalyco/opencode' -and $AssetPattern -eq '-windows-x64\.zip$' -and
            $TargetExe -eq 'opencode.exe' -and $CommandName -eq 'opencode' -and
            $SourceExe -eq 'opencode.exe' -and $VersionPattern -eq '(\d+\.\d+\.\d+)'
        }
    }

    It 'installs the baseline x64 asset when the CPU lacks AVX2' {
        $env:PROCESSOR_ARCHITECTURE = 'AMD64'
        $env:PROCESSOR_ARCHITEW6432 = ''
        Mock Test-SetupAvx2 { $false }

        & (Join-Path $PSScriptRoot '..\steps\opencode.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $AssetPattern -eq '-windows-x64-baseline\.zip$'
        }
    }

    It 'installs the arm64 asset on ARM64 regardless of AVX2' {
        $env:PROCESSOR_ARCHITECTURE = 'ARM64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\opencode.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $AssetPattern -eq '-windows-arm64\.zip$'
        }
    }
}
