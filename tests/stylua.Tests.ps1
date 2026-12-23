# Pester tests for steps/stylua.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the repo, the per-architecture asset, and the exe names.

Describe 'steps/stylua.ps1' {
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
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'stylua-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs stylua.exe from the x64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'AMD64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\stylua.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'JohnnyMorganz/StyLua' -and $AssetPattern -eq 'windows-x86_64\.zip$' -and
            $TargetExe -eq 'stylua.exe' -and $CommandName -eq 'stylua' -and $SourceExe -eq 'stylua.exe'
        }
    }

    It 'installs stylua.exe from the arm64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'ARM64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\stylua.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'JohnnyMorganz/StyLua' -and $AssetPattern -eq 'windows-aarch64\.zip$'
        }
    }
}
