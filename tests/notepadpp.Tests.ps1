# Pester tests for steps/notepadpp.ps1 (skip + upgrade paths; no real installs).

Describe 'steps/notepadpp.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        function Get-FakeNotepadppRelease {
            @(
                [pscustomobject]@{
                    tag_name   = 'v8.9.9.1'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'npp.8.9.9.1.Installer.x64.exe'; browser_download_url = 'https://example.invalid/npp-x64' },
                        [pscustomobject]@{ name = 'npp.8.9.9.1.Installer.x64.msi'; browser_download_url = 'https://example.invalid/npp-x64-msi' },
                        [pscustomobject]@{ name = 'npp.8.9.9.1.Installer.arm64.exe'; browser_download_url = 'https://example.invalid/npp-arm64' }
                    )
                }
            )
        }
    }

    BeforeEach {
        $global:regQueries = 0
        $global:nppFirstVersion = '8.9.9.1'
        $global:nppLaterVersion = '8.9.9.1'
        $global:nppStepLog = Join-Path $TestDrive 'notepadpp-step.log'
        if (Test-Path $global:nppStepLog) { Remove-Item $global:nppStepLog -Force }
        $global:WindowsSetupLogPath = $global:nppStepLog

        # Fabricate the registry uninstall entry: the first query reports the
        # installed version, later queries report the post-upgrade version.
        Mock Get-ItemProperty {
            $global:regQueries++
            $ver = if ($global:regQueries -le 1) { $global:nppFirstVersion } else { $global:nppLaterVersion }
            @([pscustomobject]@{ DisplayName = "Notepad++ ($ver x64)"; DisplayVersion = $ver })
        }
    }

    It 'skips when Notepad++ is at the latest release' {
        Mock Invoke-RestMethod { Get-FakeNotepadppRelease }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\notepadpp.ps1')

        $log = Get-Content $global:nppStepLog -Raw
        $log | Should -Match 'up to date'
        $log | Should -Match 'Notepad\+\+: 8\.9\.9\.1'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'upgrades Notepad++ via the MSI when older' {
        $global:nppFirstVersion = '8.9.8.1'
        $global:nppLaterVersion = '8.9.9.1'
        Mock Invoke-RestMethod { Get-FakeNotepadppRelease }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        $global:capturedMsiArgs = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            $global:capturedMsiArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\notepadpp.ps1')

        $log = Get-Content $global:nppStepLog -Raw
        $log | Should -Match 'upgrading'
        $log | Should -Match 'Notepad\+\+: 8\.9\.9\.1'
        $global:capturedMsiArgs | Should -Match '/quiet'
        $global:capturedMsiArgs | Should -Match 'npp\.8\.9\.9\.1\.Installer\.x64\.msi'
        Should -Invoke Start-Process -Exactly -Times 1
    }

    It 'downloads the installer without installing in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        $global:nppFirstVersion = '8.9.8.1'  # older than the latest release
        # Hermetic: force a cache miss so the download runs even with a populated setup\.
        Mock Test-Path { $false }
        Mock Invoke-RestMethod { Get-FakeNotepadppRelease }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\notepadpp.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = Get-Content $global:nppStepLog -Raw
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }
}
