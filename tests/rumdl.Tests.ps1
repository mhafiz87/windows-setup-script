# Pester tests for steps/rumdl.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the release, the x64-only asset, and the exe names.

Describe 'steps/rumdl.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'rumdl-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs rumdl.exe from the x64 asset' {
        & (Join-Path $PSScriptRoot '..\steps\rumdl.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'rvben/rumdl' -and
            $AssetPattern -eq 'x86_64-pc-windows-msvc\.zip$' -and
            $TargetExe -eq 'rumdl.exe' -and $CommandName -eq 'rumdl' -and
            $SourceExe -eq 'rumdl.exe'
        }
    }
}