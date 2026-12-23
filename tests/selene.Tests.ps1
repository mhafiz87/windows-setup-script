# Pester tests for steps/selene.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the repo, the x64-only full (not light) asset, and the exe names.

Describe 'steps/selene.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'selene-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs selene.exe from the full x64 asset' {
        & (Join-Path $PSScriptRoot '..\steps\selene.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'Kampfkarren/selene' -and
            $AssetPattern -eq 'selene-\d+\.\d+\.\d+-windows\.zip$' -and
            $TargetExe -eq 'selene.exe' -and $CommandName -eq 'selene' -and
            $SourceExe -eq 'selene.exe'
        }
    }
}
