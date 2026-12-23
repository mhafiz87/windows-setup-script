# Pester tests for steps/emmylua-ls.ps1. The install mechanics belong to
# Install-SetupReleaseExe (covered in lib.common.Tests.ps1); these tests pin
# the repo, the per-architecture asset, and the exe names. The emmylua_ls-
# prefix in the pattern also has to keep the release's emmylua_check, luafmt
# and emmylua_doc_cli zips out - covered by the exact-pattern assertions.

Describe 'steps/emmylua-ls.ps1' {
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
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'emmylua-ls-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        Mock Install-SetupReleaseExe { }  # never install anything for real
    }

    It 'installs emmylua_ls.exe from the x64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'AMD64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\emmylua-ls.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'EmmyLuaLs/emmylua-analyzer-rust' -and
            $AssetPattern -eq 'emmylua_ls-win32-x64\.zip$' -and
            $TargetExe -eq 'emmylua_ls.exe' -and $CommandName -eq 'emmylua_ls' -and
            $SourceExe -eq 'emmylua_ls.exe'
        }
    }

    It 'installs emmylua_ls.exe from the arm64 asset' {
        $env:PROCESSOR_ARCHITECTURE = 'ARM64'
        $env:PROCESSOR_ARCHITEW6432 = ''

        & (Join-Path $PSScriptRoot '..\steps\emmylua-ls.ps1')

        Should -Invoke Install-SetupReleaseExe -Exactly -Times 1 -ParameterFilter {
            $Repo -eq 'EmmyLuaLs/emmylua-analyzer-rust' -and
            $AssetPattern -eq 'emmylua_ls-win32-arm64\.zip$'
        }
    }
}
