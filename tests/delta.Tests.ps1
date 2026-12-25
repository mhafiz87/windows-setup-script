# Pester tests for steps/delta.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the release, the x64-only asset, and the exe names.

Describe 'steps/delta.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'delta-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs delta.exe from the x64 asset' {
        & (Join-Path $PSScriptRoot '..\steps\delta.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'dandavison/delta' -and
            $AssetPattern -eq 'x86_64-pc-windows-msvc\.zip$' -and
            $TargetExe -eq 'delta.exe' -and $CommandName -eq 'delta' -and
            $SourceExe -eq 'delta.exe'
        }
    }
}
