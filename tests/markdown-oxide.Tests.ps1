# Pester tests for steps/markdown-oxide.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the repo, the x64-only bare exe asset, and the exe names.

Describe 'steps/markdown-oxide.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'markdown-oxide-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs markdown-oxide.exe from the x64 Windows bare exe asset' {
        & (Join-Path $PSScriptRoot '..\steps\markdown-oxide.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'Feel-ix-343/markdown-oxide' -and
            $AssetPattern -eq 'x86_64-pc-windows-gnu\.exe$' -and
            $TargetExe -eq 'markdown-oxide.exe' -and $CommandName -eq 'markdown-oxide'
        }
    }

    It 'matches the Windows bare exe asset but not the zip' {
        $assetPattern = 'x86_64-pc-windows-gnu\.exe$'

        'markdown-oxide-v0.25.12-x86_64-pc-windows-gnu.exe' | Should -Match $assetPattern
        'markdown-oxide-v0.25.12-x86_64-pc-windows-gnu.zip' | Should -Not -Match $assetPattern
    }
}
