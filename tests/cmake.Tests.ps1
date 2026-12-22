# Pester tests for steps/cmake.ps1 (skip + install paths; no real installs and
# never touches the real ~\.local\cmake or the user PATH). Log reads use .NET
# APIs because Get-Content is mocked in these tests.

Describe 'steps/cmake.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        function Get-FakeCMakeRelease {
            @(
                [pscustomobject]@{
                    tag_name   = 'v4.5.1'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'cmake-4.5.1-linux-x86_64.tar.gz'; browser_download_url = 'https://example.invalid/linux' },
                        [pscustomobject]@{ name = 'cmake-4.5.1-windows-x86_64.msi'; browser_download_url = 'https://example.invalid/msi' },
                        [pscustomobject]@{ name = 'cmake-4.5.1-windows-x86_64.zip'; browser_download_url = 'https://example.invalid/zip' }
                    )
                }
            )
        }
    }

    BeforeEach {
        $global:LASTEXITCODE = 0
        $global:cmakeMarkerExists = $false
        $global:cmakeMarkerVersion = '4.5.1'
        $global:cmakeStepLog = Join-Path $TestDrive 'cmake-step.log'
        if (Test-Path $global:cmakeStepLog) { Remove-Item $global:cmakeStepLog -Force }
        $global:WindowsSetupLogPath = $global:cmakeStepLog
    }

    It 'skips when the per-user marker is already the latest release' {
        $global:cmakeMarkerExists = $true
        Mock Invoke-RestMethod { Get-FakeCMakeRelease }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:cmakeMarkerExists }
            if ($Path -like '*cmake-extract*') { return $true }
            return $false
        }
        Mock Get-Content { return $global:cmakeMarkerVersion }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Expand-SetupArchive { throw 'extract must not happen on the skip path' }
        Mock Move-Item { throw 'move must not happen on the skip path' }
        Mock Out-File { throw 'marker must not be rewritten on the skip path' }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH

        & (Join-Path $PSScriptRoot '..\steps\cmake.ps1')

        $log = [System.IO.File]::ReadAllText($global:cmakeStepLog)
        $log | Should -Match 'up to date'
        $log | Should -Match 'nothing to do'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }

    It 'installs the latest release tree when the marker is missing' {
        Mock Invoke-RestMethod { Get-FakeCMakeRelease }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:cmakeMarkerExists }
            if ($Path -like '*cmake-extract*') { return $true }
            return $false
        }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        # Create the archive root folder in the temp extract dir; Move-Item and
        # Out-File are mocked so the real ~\.local\cmake is never touched.
        Mock Expand-SetupArchive {
            param($Path, $DestinationPath, $Force)
            New-Item -ItemType Directory -Path (Join-Path $DestinationPath 'cmake-4.5.1-windows-x86_64') -Force | Out-Null
        }
        Mock Out-File { }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH

        & (Join-Path $PSScriptRoot '..\steps\cmake.ps1')

        $log = [System.IO.File]::ReadAllText($global:cmakeStepLog)
        $log | Should -Match 'Installed CMake 4\.5\.1'
        $log | Should -Match 'Resolved release: v4\.5\.1 \(cmake-4\.5\.1-windows-x86_64\.zip\)'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 1
        Should -Invoke Out-File -Exactly -Times 1
    }

    It 'downloads the archive without extracting in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Invoke-RestMethod { Get-FakeCMakeRelease }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $false }  # marker absent -> update needed
            if ($Path -like '*cmake-extract*') { return $true }
            return $false
        }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Expand-SetupArchive { throw 'extract must not happen in download-only mode' }
        Mock Out-File { throw 'marker must not be written in download-only mode' }
        Mock Add-BinDirToUserPath { }
        try {
            & (Join-Path $PSScriptRoot '..\steps\cmake.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = [System.IO.File]::ReadAllText($global:cmakeStepLog)
        $log | Should -Match 'download-only'
        # The log names the staged file (version-keyed), not the asset name.
        $log | Should -Match 'fetched cmake-4\.5\.1\.zip'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }
}
