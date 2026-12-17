# Pester tests for steps/llama-swap.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the release, the asset, the exe names, and the digit-only version pattern
# (upstream tags are integers like v283).

Describe 'steps/llama-swap.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'llama-swap-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs llama-swap.exe from the x64 asset with the integer version pattern' {
        & (Join-Path $PSScriptRoot '..\steps\llama-swap.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'mostlygeek/llama-swap' -and
            $AssetPattern -eq 'llama-swap_\d+_windows_amd64\.zip$' -and
            $TargetExe -eq 'llama-swap.exe' -and $CommandName -eq 'llama-swap' -and
            $SourceExe -eq 'llama-swap.exe' -and $VersionPattern -eq '(\d+)'
        }
    }
}