# Pester tests for steps/jq.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the release, the per-architecture asset, and the exe names. jq ships a bare
# .exe, so no -SourceExe is passed.

Describe 'steps/jq.ps1' {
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
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'jq-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs jq.exe from the x64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'AMD64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\jq.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'jqlang/jq' -and $AssetPattern -eq 'jq-windows-amd64\.exe$' -and
            $TargetExe -eq 'jq.exe' -and $CommandName -eq 'jq' -and -not $SourceExe
        }
    }

    It 'installs jq.exe from the arm64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'ARM64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\jq.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'jqlang/jq' -and $AssetPattern -eq 'jq-windows-arm64\.exe$'
        }
    }
}