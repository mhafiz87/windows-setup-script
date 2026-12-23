# Pester tests for steps/shellcheck.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the release, the x64-only asset, and the exe names.

Describe 'steps/shellcheck.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'shellcheck-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs shellcheck.exe from the x64 asset' {
        & (Join-Path $PSScriptRoot '..\steps\shellcheck.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'koalaman/shellcheck' -and
            $AssetPattern -eq 'shellcheck-v\d+\.\d+\.\d+\.zip$' -and
            $TargetExe -eq 'shellcheck.exe' -and $CommandName -eq 'shellcheck' -and
            $SourceExe -eq 'shellcheck.exe'
        }
    }
}