# Pester tests for steps/tree-sitter.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the repo and the per-architecture asset patterns. The staged key defaults
# to the repo, which no sibling step shares, so it is not passed.

Describe 'steps/tree-sitter.ps1' {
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
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'tree-sitter-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs tree-sitter.exe from the x64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'AMD64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\tree-sitter.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'tree-sitter/tree-sitter' -and
            $AssetPattern -eq 'tree-sitter-cli-windows-x64\.zip$' -and
            $TargetExe -eq 'tree-sitter.exe' -and $CommandName -eq 'tree-sitter' -and
            $SourceExe -eq 'tree-sitter.exe'
        }
    }

    It 'installs tree-sitter.exe from the arm64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'ARM64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\tree-sitter.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'tree-sitter/tree-sitter' -and
            $AssetPattern -eq 'tree-sitter-cli-windows-arm64\.zip$' -and
            $TargetExe -eq 'tree-sitter.exe' -and $CommandName -eq 'tree-sitter'
        }
    }
}
