# Pester tests for steps/esptool.ps1 (skip + install paths; no real installs,
# no network, and never touches the real ~\.local\esptool or the user PATH).
# Log reads use .NET APIs because Get-Content is mocked in these tests.

Describe 'steps/esptool.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Fake release list: the Windows x64 zip plus decoys (linux, macos,
        # checksums) so the asset-pattern choice is proven by the 'Resolved
        # release' log line.
        function Get-FakeEsptoolRelease {
            @(
                [pscustomobject]@{
                    tag_name   = 'v5.7.0'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'esptool-v5.7.0-linux-amd64.tar.gz'; browser_download_url = 'https://example.invalid/linux' },
                        [pscustomobject]@{ name = 'esptool-v5.7.0-macos-arm64.tar.gz'; browser_download_url = 'https://example.invalid/macos' },
                        [pscustomobject]@{ name = 'esptool-v5.7.0-checksums.txt'; browser_download_url = 'https://example.invalid/checksums' },
                        [pscustomobject]@{ name = 'esptool-v5.7.0-windows-amd64.zip'; browser_download_url = 'https://example.invalid/winzip' }
                    )
                }
            )
        }
    }

    BeforeEach {
        $global:LASTEXITCODE = 0
        # Marker state: exists=false simulates a first install; the version the
        # mocked Get-Content reports for the marker.
        $global:esptoolMarkerExists = $false
        $global:esptoolMarkerVersion = '5.7.0'
        $global:WindowsSetupDownloadOnly = $false
        $global:WindowsSetupForceDownload = $false
        $global:WindowsSetupOffline = $false
        $global:WindowsSetupSkipStep = $false
        $global:WindowsSetupStagedIndex = $null
        $global:esptoolStagedZipPresent = $false
        $global:esptoolStepLog = Join-Path $TestDrive 'esptool-step.log'
        if (Test-Path $global:esptoolStepLog) { Remove-Item $global:esptoolStepLog -Force }
        $global:WindowsSetupLogPath = $global:esptoolStepLog

        Mock Get-Content { return $global:esptoolMarkerVersion }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:esptoolMarkerExists }
            if ($Path -like '*esptool-extract*') { return $true }
            if ($global:esptoolStagedZipPresent -and $Path -like '*esptool-5.7.0.zip') { return $true }
            return $false
        }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH
        # Stands in for the archive's contents: a version-less root folder with
        # the four exes, as upstream's PyInstaller tree ships them. Tests that
        # must not extract re-mock this with a throw.
        Mock Expand-SetupArchive {
            param($Path, $DestinationPath, $RedownloadUrl)
            $root = Join-Path $DestinationPath 'esptool-windows-amd64'
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            foreach ($exe in 'esptool.exe', 'espefuse.exe', 'espsecure.exe', 'esp_rfc2217_server.exe') {
                New-Item -ItemType File -Path (Join-Path $root $exe) -Force | Out-Null
            }
        }
    }

    It 'skips when the marker is already the latest release' {
        $global:esptoolMarkerExists = $true
        Mock Invoke-RestMethod { Get-FakeEsptoolRelease }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Expand-SetupArchive { throw 'extract must not happen on the skip path' }
        Mock Out-File { throw 'marker must not be rewritten on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\esptool.ps1')

        $log = [System.IO.File]::ReadAllText($global:esptoolStepLog)
        $log | Should -Match 'up to date'
        $log | Should -Match 'nothing to do'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
        # PATH is still ensured on the skip path (the tree may predate it).
        Should -Invoke Add-BinDirToUserPath -Exactly -Times 1 -ParameterFilter { $BinDir -like '*\.local\esptool' }
    }

    It 'installs the tree and writes the marker when the marker is missing' {
        Mock Invoke-RestMethod { Get-FakeEsptoolRelease }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        Mock Out-File { }

        & (Join-Path $PSScriptRoot '..\steps\esptool.ps1')

        $log = [System.IO.File]::ReadAllText($global:esptoolStepLog)
        # Only the Windows x64 zip matches the asset pattern (decoys ignored).
        $log | Should -Match 'Resolved release: v5\.7\.0 \(esptool-v5\.7\.0-windows-amd64\.zip\)'
        $log | Should -Match 'Installed esptool 5\.7\.0'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 1
        Should -Invoke Out-File -Exactly -Times 1
        Should -Invoke Add-BinDirToUserPath -Exactly -Times 1 -ParameterFilter { $BinDir -like '*\.local\esptool' }
    }

    It 'upgrades when the marker is older than the latest release' {
        $global:esptoolMarkerExists = $true
        $global:esptoolMarkerVersion = '5.6.0'
        Mock Invoke-RestMethod { Get-FakeEsptoolRelease }
        Mock Invoke-WebRequest { }
        Mock Move-Item { }
        Mock Out-File { }

        & (Join-Path $PSScriptRoot '..\steps\esptool.ps1')

        $log = [System.IO.File]::ReadAllText($global:esptoolStepLog)
        $log | Should -Match 'older than 5\.7\.0 - upgrading'
        $log | Should -Match 'Installed esptool 5\.7\.0'
        Should -Invoke Expand-SetupArchive -Exactly -Times 1
    }

    It 'downloads the archive without extracting in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Invoke-RestMethod { Get-FakeEsptoolRelease }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Expand-SetupArchive { throw 'extract must not happen in download-only mode' }
        Mock Out-File { throw 'marker must not be written in download-only mode' }
        Mock Add-BinDirToUserPath { throw 'PATH must not be touched in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\esptool.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = [System.IO.File]::ReadAllText($global:esptoolStepLog)
        $log | Should -Match 'download-only'
        # The log names the staged file (version-keyed), not the asset name.
        $log | Should -Match 'fetched esptool-5\.7\.0\.zip'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
        Should -Invoke Add-BinDirToUserPath -Exactly -Times 0
    }

    It 'installs from the staged zip when offline' {
        $global:WindowsSetupOffline = $true
        $global:esptoolStagedZipPresent = $true  # the zip is already in setup\
        # Seed the staged manifest the way Read-StagedIndex would.
        $global:WindowsSetupStagedIndex = [ordered]@{
            'espressif/esptool' = [pscustomobject]@{
                key       = 'espressif/esptool'
                tag       = 'v5.7.0'
                assetName = 'esptool-v5.7.0-windows-amd64.zip'
                url       = 'https://example.invalid/winzip'
            }
        }
        Mock Invoke-RestMethod { throw 'offline must not reach the network' }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        Mock Move-Item { }
        Mock Out-File { }
        try {
            & (Join-Path $PSScriptRoot '..\steps\esptool.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
        }
        $log = [System.IO.File]::ReadAllText($global:esptoolStepLog)
        $log | Should -Match 'offline: using staged release for espressif/esptool'
        $log | Should -Match 'Installed esptool 5\.7\.0'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
    }

    It 'throws the skip sentinel when the staged zip is missing offline' {
        # setup.ps1's step loop turns the sentinel into a WARN + skip; the step
        # itself must surface the offline guard's throw.
        $global:WindowsSetupOffline = $true
        $global:WindowsSetupStagedIndex = [ordered]@{
            'espressif/esptool' = [pscustomobject]@{
                key       = 'espressif/esptool'
                tag       = 'v5.7.0'
                assetName = 'esptool-v5.7.0-windows-amd64.zip'
                url       = 'https://example.invalid/winzip'
            }
        }
        Mock Invoke-RestMethod { throw 'offline must not reach the network' }
        # esptoolStagedZipPresent stays $false: the cache check misses.

        { & (Join-Path $PSScriptRoot '..\steps\esptool.ps1') } |
            Should -Throw '*Offline mode*'
        $global:WindowsSetupSkipStep | Should -BeTrue
    }

    It 'throws when no release asset matches and esptool is not installed' {
        # Lookup succeeds but nothing matches the asset pattern.
        Mock Invoke-RestMethod {
            @(
                [pscustomobject]@{
                    tag_name   = 'v5.7.0'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'esptool-v5.7.0-linux-amd64.tar.gz'; browser_download_url = 'https://example.invalid/linux' }
                    )
                }
            )
        }

        { & (Join-Path $PSScriptRoot '..\steps\esptool.ps1') } |
            Should -Throw '*not installed and no release*'
    }

    It 'keeps the installed version when the release lookup fails' {
        $global:esptoolMarkerExists = $true
        $global:esptoolMarkerVersion = '5.6.0'
        Mock Invoke-RestMethod { throw 'GitHub API is down' }
        Mock Start-Sleep { }  # skip the retry backoff sleeps
        Mock Invoke-WebRequest { throw 'download must not happen when the lookup failed' }

        & (Join-Path $PSScriptRoot '..\steps\esptool.ps1')

        $log = [System.IO.File]::ReadAllText($global:esptoolStepLog)
        $log | Should -Match 'Release lookup failed, keeping installed esptool 5\.6\.0'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
    }

    It 'propagates the lookup error when esptool is not installed' {
        # Nothing to fall back on: the boundary rethrows instead of swallowing.
        Mock Invoke-RestMethod { throw 'GitHub API is down' }
        Mock Start-Sleep { }  # skip the retry backoff sleeps

        { & (Join-Path $PSScriptRoot '..\steps\esptool.ps1') } |
            Should -Throw '*GitHub API is down*'
    }
}