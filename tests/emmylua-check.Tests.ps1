# Pester tests for steps/emmylua-check.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the repo, the per-architecture asset, the exe names, and the per-step staged
# key that keeps offline manifest entries from colliding with sibling tools.

Describe 'steps/emmylua-check.ps1' {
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
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'emmylua-check-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs emmylua_check.exe from the x64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'AMD64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\emmylua-check.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'EmmyLuaLs/emmylua-analyzer-rust' -and
            $AssetPattern -eq 'emmylua_check-win32-x64\.zip$' -and
            $TargetExe -eq 'emmylua_check.exe' -and $CommandName -eq 'emmylua_check' -and
            $SourceExe -eq 'emmylua_check.exe' -and $StagedKey -eq 'emmylua-check'
        }
    }

    It 'installs emmylua_check.exe from the arm64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'ARM64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\emmylua-check.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'EmmyLuaLs/emmylua-analyzer-rust' -and
            $AssetPattern -eq 'emmylua_check-win32-arm64\.zip$' -and
            $StagedKey -eq 'emmylua-check'
        }
    }
}
