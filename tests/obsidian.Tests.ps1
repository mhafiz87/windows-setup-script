# Pester tests for steps/obsidian.ps1 (skip + install paths; no real installs).

Describe 'steps/obsidian.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        function Get-FakeObsidianRelease {
            @(
                [pscustomobject]@{
                    tag_name   = 'v1.15.1'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'obsidian_1.15.1_amd64.deb'; browser_download_url = 'https://example.invalid/obsidian-deb' },
                        [pscustomobject]@{ name = 'Obsidian-1.15.1.AppImage'; browser_download_url = 'https://example.invalid/obsidian-appimage' },
                        [pscustomobject]@{ name = 'Obsidian-1.15.1.exe'; browser_download_url = 'https://example.invalid/obsidian-exe' }
                    )
                }
            )
        }
    }

    BeforeEach {
        $global:regQueries = 0
        $global:obsidianFirstVersion = '1.15.1'
        $global:obsidianLaterVersion = '1.15.1'
        $global:obsidianStepLog = Join-Path $TestDrive 'obsidian-step.log'
        if (Test-Path $global:obsidianStepLog) { Remove-Item $global:obsidianStepLog -Force }
        $global:WindowsSetupLogPath = $global:obsidianStepLog

        # Fabricate the registry uninstall entry: the first query reports the
        # installed version, later queries report the post-install version.
        Mock Get-ItemProperty {
            $global:regQueries++
            if ($global:regQueries -le 1) {
                if (-not $global:obsidianFirstVersion) { return }
                return @([pscustomobject]@{ DisplayName = 'Obsidian'; DisplayVersion = $global:obsidianFirstVersion })
            }
            if (-not $global:obsidianLaterVersion) { return }
            @([pscustomobject]@{ DisplayName = 'Obsidian'; DisplayVersion = $global:obsidianLaterVersion })
        }
    }

    It 'skips when Obsidian is at the latest release' {
        Mock Invoke-SetupRequest { Get-FakeObsidianRelease }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\obsidian.ps1')

        $log = Get-Content $global:obsidianStepLog -Raw
        $log | Should -Match 'up to date'
        $log | Should -Match 'Obsidian: 1\.15\.1'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'installs the Windows installer when Obsidian is absent' {
        $global:obsidianFirstVersion = $null
        $global:obsidianLaterVersion = '1.15.1'
        # Hermetic: exe-version fallback and cache check both miss (Obsidian absent).
        Mock Test-Path { $false }
        Mock Invoke-SetupRequest { Get-FakeObsidianRelease }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        $global:capturedInstallerArgs = $null
        $global:capturedInstallerPath = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Wait, $PassThru)
            $global:capturedInstallerPath = $FilePath
            $global:capturedInstallerArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\obsidian.ps1')

        $log = Get-Content $global:obsidianStepLog -Raw
        $log | Should -Match 'Installing Obsidian \(exe, silent\)'
        $log | Should -Match 'Resolved release: v1\.15\.1 \(Obsidian-1\.15\.1\.exe\)'
        $global:capturedInstallerPath | Should -Match 'Obsidian-1\.15\.1\.exe$'
        $global:capturedInstallerArgs | Should -Be '/S'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 1
    }

    It 'upgrades Obsidian when an older version is installed' {
        $global:obsidianFirstVersion = '1.14.0'
        $global:obsidianLaterVersion = '1.15.1'
        Mock Invoke-SetupRequest { Get-FakeObsidianRelease }
        Mock Invoke-WebRequest { }
        Mock Move-Item { }
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Wait, $PassThru)
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\obsidian.ps1')

        $log = Get-Content $global:obsidianStepLog -Raw
        $log | Should -Match '1\.14\.0 is older than 1\.15\.1 - upgrading'
        $log | Should -Match 'Obsidian: 1\.15\.1'
        Should -Invoke Start-Process -Exactly -Times 1
    }

    It 'downloads the installer without installing in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        $global:obsidianFirstVersion = $null  # absent -> update needed
        # Hermetic: exe-version fallback and cache check both miss (Obsidian absent).
        Mock Test-Path { $false }
        Mock Invoke-SetupRequest { Get-FakeObsidianRelease }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\obsidian.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = Get-Content $global:obsidianStepLog -Raw
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'warns when the installed version still trails the release after installing' {
        $global:obsidianFirstVersion = '1.14.0'
        $global:obsidianLaterVersion = '1.14.0'  # installer did not update the entry
        Mock Invoke-SetupRequest { Get-FakeObsidianRelease }
        Mock Invoke-WebRequest { }
        Mock Move-Item { }
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Wait, $PassThru)
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\obsidian.ps1')

        $log = Get-Content $global:obsidianStepLog -Raw
        $log | Should -Match 'WARN.*reports 1\.14\.0, expected 1\.15\.1'
    }

    It 'keeps the installed copy when the release lookup fails' {
        Mock Invoke-SetupRequest { throw 'rate limited' }
        Mock Invoke-WebRequest { throw 'download must not happen when the lookup failed' }
        Mock Start-Process { throw 'install must not happen when the lookup failed' }

        & (Join-Path $PSScriptRoot '..\steps\obsidian.ps1')

        $log = Get-Content $global:obsidianStepLog -Raw
        $log | Should -Match 'WARN.*Release lookup failed.*1\.15\.1'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'fails when the release lookup errors and Obsidian is absent' {
        $global:obsidianFirstVersion = $null
        Mock Invoke-SetupRequest { throw 'rate limited' }

        { & (Join-Path $PSScriptRoot '..\steps\obsidian.ps1') } | Should -Throw '*rate limited*'
    }

    It 'fails when no Windows installer asset matches and Obsidian is absent' {
        $global:obsidianFirstVersion = $null
        Mock Invoke-SetupRequest {
            @(
                [pscustomobject]@{
                    tag_name   = 'v1.15.1'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'obsidian_1.15.1_amd64.deb'; browser_download_url = 'https://example.invalid/obsidian-deb' }
                    )
                }
            )
        }
        Mock Start-Process { throw 'install must not happen without a resolved release' }

        { & (Join-Path $PSScriptRoot '..\steps\obsidian.ps1') } | Should -Throw '*no release was resolved*'

        $log = Get-Content $global:obsidianStepLog -Raw
        $log | Should -Match 'No Obsidian Windows installer asset matched'
        Should -Invoke Start-Process -Exactly -Times 0
    }
}
