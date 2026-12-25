# Pester tests for steps/tombi.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the release, the per-architecture asset, and the exe names.

Describe 'steps/tombi.ps1' {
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
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'tombi-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs tombi.exe from the x64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'AMD64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\tombi.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'tombi-toml/tombi' -and
            $AssetPattern -eq 'tombi-cli-.*-x86_64-pc-windows-msvc\.zip$' -and
            $TargetExe -eq 'tombi.exe' -and $CommandName -eq 'tombi' -and
            $SourceExe -eq 'tombi.exe'
        }
    }

    It 'installs tombi.exe from the arm64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'ARM64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\tombi.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'tombi-toml/tombi' -and
            $AssetPattern -eq 'tombi-cli-.*-aarch64-pc-windows-msvc\.zip$' -and
            $TargetExe -eq 'tombi.exe' -and $CommandName -eq 'tombi' -and
            $SourceExe -eq 'tombi.exe'
        }
    }
}
