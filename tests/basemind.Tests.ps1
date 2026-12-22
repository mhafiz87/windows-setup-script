# Pester tests for steps/basemind.ps1 (skip + install paths; no real installs,
# no network, and never touches the real ~\.local\basemind or the user PATH).

Describe 'steps/basemind.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Fake release list: one real Windows x64 zip plus decoys (linux, macos,
        # plugins tarball, checksums) so the asset-pattern choice is proven by
        # the 'Resolved release' log line.
        function Get-FakeBasemindRelease {
            param([string]$Tag = 'v0.34.0')
            $ver = $Tag.TrimStart('v')
            @(
                [pscustomobject]@{
                    tag_name   = $Tag
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'basemind-x86_64-unknown-linux-gnu.tar.gz'; browser_download_url = 'https://example.invalid/linux' },
                        [pscustomobject]@{ name = 'basemind-aarch64-apple-darwin.tar.gz'; browser_download_url = 'https://example.invalid/macos' },
                        [pscustomobject]@{ name = "basemind-plugins-$Tag.tar.gz"; browser_download_url = 'https://example.invalid/plugins' },
                        [pscustomobject]@{ name = "basemind_${ver}_checksums.txt"; browser_download_url = 'https://example.invalid/checksums' },
                        [pscustomobject]@{ name = 'basemind-x86_64-pc-windows-msvc.zip'; browser_download_url = 'https://example.invalid/winzip' }
                    )
                }
            )
        }
    }

    BeforeEach {
        $global:LASTEXITCODE = 0
        # Exe state: $null = not installed; the Expand-SetupArchive mock flips it to
        # $basemindExeVersionAfterInstall to simulate the files landing.
        $global:basemindExeVersion = $null
        $global:basemindExeVersionAfterInstall = $null
        $global:WindowsSetupDownloadOnly = $false
        $global:WindowsSetupForceDownload = $false
        $global:WindowsSetupOffline = $false
        $global:WindowsSetupSkipStep = $false
        $global:WindowsSetupStagedIndex = $null
        $global:basemindStagedZipPresent = $false
        $global:basemindStepLog = Join-Path $TestDrive 'basemind-step.log'
        if (Test-Path $global:basemindStepLog) { Remove-Item $global:basemindStepLog -Force }
        $global:WindowsSetupLogPath = $global:basemindStepLog

        Mock Get-SetupExeVersion {
            param($ExePath, $VersionPattern)
            return $global:basemindExeVersion
        }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            # The post-extract exe check passes; the cache check misses (so the
            # download path runs) and no install root exists to wipe - unless
            # the test staged the zip (offline path).
            if ($Path -like '*basemind-extract*') { return $true }
            if ($global:basemindStagedZipPresent -and $Path -like '*basemind-0.34.0.zip') { return $true }
            return $false
        }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH
    }

    It 'skips when the installed exe already reports the latest release' {
        $global:basemindExeVersion = '0.34.0'
        Mock Invoke-RestMethod { Get-FakeBasemindRelease }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Expand-SetupArchive { throw 'extract must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\basemind.ps1')

        $log = Get-Content $global:basemindStepLog -Raw
        $log | Should -Match 'up to date'
        $log | Should -Match 'nothing to do'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        # PATH is still ensured on the skip path (the exe may predate it).
        Should -Invoke Add-BinDirToUserPath -Exactly -Times 1 -ParameterFilter { $BinDir -like '*\.local\basemind' }
    }

    It 'installs the whole tree when basemind is absent' {
        $global:basemindExeVersionAfterInstall = '0.34.0'
        Mock Invoke-RestMethod { Get-FakeBasemindRelease }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        Mock Expand-SetupArchive { $global:basemindExeVersion = $global:basemindExeVersionAfterInstall }

        & (Join-Path $PSScriptRoot '..\steps\basemind.ps1')

        $log = Get-Content $global:basemindStepLog -Raw
        # Only the Windows x64 zip matches the asset pattern (decoys ignored).
        $log | Should -Match 'Resolved release: v0\.34\.0 \(basemind-x86_64-pc-windows-msvc\.zip\)'
        $log | Should -Match 'Installed basemind 0\.34\.0'
        $log | Should -Match 'basemind: 0\.34\.0'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 1
        Should -Invoke Add-BinDirToUserPath -Exactly -Times 1 -ParameterFilter { $BinDir -like '*\.local\basemind' }
    }

    It 'upgrades when the installed exe is older than the latest release' {
        $global:basemindExeVersion = '0.33.0'
        $global:basemindExeVersionAfterInstall = '0.34.0'
        Mock Invoke-RestMethod { Get-FakeBasemindRelease }
        Mock Invoke-WebRequest { }
        Mock Move-Item { }
        Mock Expand-SetupArchive { $global:basemindExeVersion = $global:basemindExeVersionAfterInstall }

        & (Join-Path $PSScriptRoot '..\steps\basemind.ps1')

        $log = Get-Content $global:basemindStepLog -Raw
        $log | Should -Match 'older than 0\.34\.0 - upgrading'
        $log | Should -Match 'Installed basemind 0\.34\.0'
        Should -Invoke Expand-SetupArchive -Exactly -Times 1
    }

    It 'downloads the archive without extracting in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Invoke-RestMethod { Get-FakeBasemindRelease }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Expand-SetupArchive { throw 'extract must not happen in download-only mode' }
        Mock Add-BinDirToUserPath { throw 'PATH must not be touched in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\basemind.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = Get-Content $global:basemindStepLog -Raw
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Add-BinDirToUserPath -Exactly -Times 0
    }

    It 'warns when the installed exe reports a different version after install' {
        $global:basemindExeVersionAfterInstall = '0.34.0'  # stale binary vs. the 0.35.0 release
        Mock Invoke-RestMethod { Get-FakeBasemindRelease -Tag 'v0.35.0' }
        Mock Invoke-WebRequest { }
        Mock Move-Item { }
        Mock Expand-SetupArchive { $global:basemindExeVersion = $global:basemindExeVersionAfterInstall }

        & (Join-Path $PSScriptRoot '..\steps\basemind.ps1')

        $log = Get-Content $global:basemindStepLog -Raw
        $log | Should -Match 'reports 0\.34\.0, expected 0\.35\.0'
    }

    It 'keeps the installed version when the release lookup fails' {
        $global:basemindExeVersion = '0.34.0'
        Mock Invoke-RestMethod { throw 'GitHub API is down' }
        Mock Start-Sleep { }  # skip the retry backoff sleeps
        Mock Invoke-WebRequest { throw 'download must not happen when the lookup failed' }

        & (Join-Path $PSScriptRoot '..\steps\basemind.ps1')

        $log = Get-Content $global:basemindStepLog -Raw
        $log | Should -Match 'Release lookup failed, keeping installed basemind 0\.34\.0'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
    }

    It 'installs from the staged zip when offline' {
        $global:WindowsSetupOffline = $true
        $global:basemindStagedZipPresent = $true  # the zip is already in setup\
        # Seed the staged manifest the way Read-StagedIndex would.
        $global:WindowsSetupStagedIndex = [ordered]@{
            'Goldziher/basemind' = [pscustomobject]@{
                key       = 'Goldziher/basemind'
                tag       = 'v0.34.0'
                assetName = 'basemind-x86_64-pc-windows-msvc.zip'
                url       = 'https://example.invalid/winzip'
            }
        }
        Mock Invoke-RestMethod { throw 'offline must not reach the network' }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        Mock Move-Item { }
        Mock Expand-SetupArchive { $global:basemindExeVersion = '0.34.0' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\basemind.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
        }
        $log = Get-Content $global:basemindStepLog -Raw
        $log | Should -Match 'offline: using staged release for Goldziher/basemind'
        $log | Should -Match 'Installed basemind 0\.34\.0'
        $log | Should -Match 'basemind: 0\.34\.0'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
    }

    It 'throws the skip sentinel when the staged zip is missing offline' {
        # setup.ps1's step loop turns the sentinel into a WARN + skip; the step
        # itself must surface the offline guard's throw.
        $global:WindowsSetupOffline = $true
        $global:WindowsSetupStagedIndex = [ordered]@{
            'Goldziher/basemind' = [pscustomobject]@{
                key       = 'Goldziher/basemind'
                tag       = 'v0.34.0'
                assetName = 'basemind-x86_64-pc-windows-msvc.zip'
                url       = 'https://example.invalid/winzip'
            }
        }
        Mock Invoke-RestMethod { throw 'offline must not reach the network' }
        # basemindStagedZipPresent stays $false: the cache check misses.

        { & (Join-Path $PSScriptRoot '..\steps\basemind.ps1') } |
            Should -Throw '*Offline mode*'
        $global:WindowsSetupSkipStep | Should -BeTrue
    }

    It 'throws when no release asset matches and basemind is not installed' {
        # Lookup succeeds but nothing matches the asset pattern.
        Mock Invoke-RestMethod {
            @(
                [pscustomobject]@{
                    tag_name   = 'v0.34.0'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'basemind-x86_64-unknown-linux-gnu.tar.gz'; browser_download_url = 'https://example.invalid/linux' }
                    )
                }
            )
        }

        { & (Join-Path $PSScriptRoot '..\steps\basemind.ps1') } |
            Should -Throw '*not installed and no release*'
    }

    It 'propagates the lookup error when basemind is not installed' {
        # Nothing to fall back on: the boundary rethrows instead of swallowing.
        Mock Invoke-RestMethod { throw 'GitHub API is down' }
        Mock Start-Sleep { }  # skip the retry backoff sleeps

        { & (Join-Path $PSScriptRoot '..\steps\basemind.ps1') } |
            Should -Throw '*GitHub API is down*'
    }
}