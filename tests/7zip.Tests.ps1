# Pester tests for steps/7zip.ps1 (skip + upgrade paths; no real installs).

Describe 'steps/7zip.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        function Get-Fake7zipRelease {
            @(
                [pscustomobject]@{
                    tag_name   = '26.06'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = '7z2606.exe'; browser_download_url = 'https://example.invalid/7z' },
                        [pscustomobject]@{ name = '7z2606-x64.msi'; browser_download_url = 'https://example.invalid/7z-x64' },
                        [pscustomobject]@{ name = '7z2606-arm64.exe'; browser_download_url = 'https://example.invalid/7z-arm64' }
                    )
                }
            )
        }
    }

    BeforeEach {
        $global:regQueries = 0
        $global:zipFirstVersion = '26.06'
        $global:zipLaterVersion = '26.06'
        $global:zipStepLog = Join-Path $TestDrive '7zip-step.log'
        if (Test-Path $global:zipStepLog) { Remove-Item $global:zipStepLog -Force }
        $global:WindowsSetupLogPath = $global:zipStepLog

        # Fabricate the registry uninstall entry: the first query reports the
        # installed version, later queries report the post-upgrade version.
        Mock Get-ItemProperty {
            $global:regQueries++
            $ver = if ($global:regQueries -le 1) { $global:zipFirstVersion } else { $global:zipLaterVersion }
            @([pscustomobject]@{ DisplayName = "7-Zip $ver (x64)"; DisplayVersion = $ver })
        }
    }

    It 'skips when 7-Zip is at the latest release' {
        Mock Invoke-RestMethod { Get-Fake7zipRelease }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\7zip.ps1')

        $log = Get-Content $global:zipStepLog -Raw
        $log | Should -Match 'up to date'
        $log | Should -Match '7-Zip: 26\.6'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'keeps the installed version and warns when the release tag is unparseable' {
        # A bare [version] cast would throw on an unexpected tag shape; the step
        # must WARN, keep the working install, and download nothing.
        Mock Invoke-RestMethod {
            @(
                [pscustomobject]@{
                    tag_name   = 'nightly'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = '7z2606-x64.msi'; browser_download_url = 'https://example.invalid/7z-x64' }
                    )
                }
            )
        }
        Mock Invoke-WebRequest { throw 'download must not happen when the tag is unparseable' }
        Mock Start-Process { throw 'install must not happen when the tag is unparseable' }

        & (Join-Path $PSScriptRoot '..\steps\7zip.ps1')

        $log = Get-Content $global:zipStepLog -Raw
        $log | Should -Match "Unparseable tag 'nightly'"
        $log | Should -Match '7-Zip: 26\.6'  # verification still reports the installed version
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'upgrades 7-Zip via the MSI when older' {
        $global:zipFirstVersion = '26.04'
        $global:zipLaterVersion = '26.06'
        Mock Invoke-RestMethod { Get-Fake7zipRelease }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        $global:capturedMsiArgs = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            $global:capturedMsiArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\7zip.ps1')

        $log = Get-Content $global:zipStepLog -Raw
        $log | Should -Match 'upgrading'
        $log | Should -Match '7-Zip: 26\.6'
        $global:capturedMsiArgs | Should -Match '/quiet'
        $global:capturedMsiArgs | Should -Match '7z2606-x64\.msi'
        Should -Invoke Start-Process -Exactly -Times 1
    }

    It 'downloads the installer without installing in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        $global:zipFirstVersion = '26.04'  # older than the latest release
        # Hermetic: force a cache miss so the download runs even with a populated setup\.
        Mock Test-Path { $false }
        Mock Invoke-RestMethod { Get-Fake7zipRelease }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\7zip.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = Get-Content $global:zipStepLog -Raw
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'fetches the latest installer for an up-to-date app in download-only force mode' {
        $global:WindowsSetupDownloadOnly = $true
        $global:WindowsSetupForceDownload = $true
        # Hermetic: force a cache miss so the download runs even with a populated setup\.
        Mock Test-Path { $false }
        # zipFirstVersion stays at the latest release: the installed app is up
        # to date, yet -Force must still stage its installer.
        Mock Invoke-RestMethod { Get-Fake7zipRelease }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\7zip.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
            $global:WindowsSetupForceDownload = $false
        }
        $log = Get-Content $global:zipStepLog -Raw
        $log | Should -Match 'download-only'
        $log | Should -Not -Match 'upgrading'  # same version: not an upgrade
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'reuses a cached installer in force mode instead of downloading again' {
        $global:WindowsSetupDownloadOnly = $true
        $global:WindowsSetupForceDownload = $true
        Mock Invoke-RestMethod { Get-Fake7zipRelease }
        # The step's only Test-Path call is Invoke-SetupDownload's cache check.
        Mock Test-Path { $true }  # the versioned cache entry already exists
        Mock Invoke-WebRequest { throw 'a cached installer must not be re-downloaded' }
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\7zip.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
            $global:WindowsSetupForceDownload = $false
        }
        $log = Get-Content $global:zipStepLog -Raw
        $log | Should -Match 'Using cached installer'
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }
}
