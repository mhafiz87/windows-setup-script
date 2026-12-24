# Pester tests for steps/mingw-gcc.ps1 (skip + install + rev-bump +
# download-only paths; no real installs and never touches the real
# ~\.local\mingw64 or the user PATH). Log reads use .NET APIs because
# Get-Content is mocked in these tests.

Describe 'steps/mingw-gcc.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # WinLibs-shaped fake release. Asset naming mirrors upstream:
        # <arch>-<gcc ver>-release-<thread>-<exc>-<runtime>-<rt/rev>.7z, e.g.
        # tag '16.2.0-rt_v14-rev1' -> 'x86_64-16.2.0-release-posix-seh-ucrt-rt_v14-rev1.7z'.
        # The i686 and msvcrt decoys must NOT match the step's asset pattern.
        function Get-FakeWinLibsRelease {
            param([string]$Tag = '16.2.0-rt_v14-rev1')
            $ver = $Tag.Split('-')[0]
            $rtRev = ($Tag -split '-', 2)[1]
            @(
                [pscustomobject]@{
                    tag_name   = $Tag
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = "i686-$ver-release-posix-dwarf-ucrt-$rtRev.7z"; browser_download_url = 'https://example.invalid/i686' },
                        [pscustomobject]@{ name = "x86_64-$ver-release-posix-seh-msvcrt-$rtRev.7z"; browser_download_url = 'https://example.invalid/msvcrt' },
                        [pscustomobject]@{ name = "x86_64-$ver-release-posix-seh-ucrt-$rtRev.7z"; browser_download_url = 'https://example.invalid/ucrt' }
                    )
                }
            )
        }
    }

    BeforeEach {
        $global:LASTEXITCODE = 0
        # Run-state flags this step reads: never inherit another test's (or
        # another file's) mode, the same hygiene setup.Tests.ps1 keeps.
        $global:WindowsSetupDownloadOnly = $false
        $global:WindowsSetupForceDownload = $false
        $global:WindowsSetupOffline = $false
        $global:WindowsSetupSkipStep = $false
        $global:mingwMarkerExists = $false
        $global:mingwMarkerTag = '16.2.0-rt_v14-rev1'
        $global:mingwStepLog = Join-Path $TestDrive 'mingw-gcc-step.log'
        if (Test-Path $global:mingwStepLog) { Remove-Item $global:mingwStepLog -Force }
        $global:WindowsSetupLogPath = $global:mingwStepLog
        # Keep Get-NewestReleaseAsset's Register-StagedEntry writes from
        # leaking into the next test (in-memory only; setup\staged.json is
        # never touched by these tests).
        $global:WindowsSetupStagedIndex = $null
    }

    It 'skips when the per-user marker already matches the latest release tag' {
        $global:mingwMarkerExists = $true
        Mock Invoke-RestMethod { Get-FakeWinLibsRelease }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:mingwMarkerExists }
            if ($Path -like '*mingw-gcc-extract*') { return $true }
            return $false
        }
        Mock Get-Content { return $global:mingwMarkerTag }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Expand-SetupArchive { throw 'extract must not happen on the skip path' }
        Mock Move-Item { throw 'move must not happen on the skip path' }
        Mock Out-File { throw 'marker must not be rewritten on the skip path' }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH

        & (Join-Path $PSScriptRoot '..\steps\mingw-gcc.ps1')

        $log = [System.IO.File]::ReadAllText($global:mingwStepLog)
        $log | Should -Match 'up to date'
        $log | Should -Match 'nothing to do'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }

    It 'installs the latest release tree when the marker is missing' {
        Mock Invoke-RestMethod { Get-FakeWinLibsRelease }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:mingwMarkerExists }
            if ($Path -like '*mingw-gcc-extract*') { return $true }
            return $false
        }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        # Create the archive root folder in the temp extract dir; Move-Item and
        # Out-File are mocked so the real ~\.local\mingw64 is never touched.
        Mock Expand-SetupArchive {
            param($Path, $DestinationPath, $Force)
            New-Item -ItemType Directory -Path (Join-Path $DestinationPath 'mingw64') -Force | Out-Null
        }
        Mock Out-File { }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH

        & (Join-Path $PSScriptRoot '..\steps\mingw-gcc.ps1')

        $log = [System.IO.File]::ReadAllText($global:mingwStepLog)
        $log | Should -Match 'Installed gcc 16\.2\.0-rt_v14-rev1'
        $log | Should -Match 'Resolved release: 16\.2\.0-rt_v14-rev1 \(x86_64-16\.2\.0-release-posix-seh-ucrt-rt_v14-rev1\.7z\)'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 1
        Should -Invoke Out-File -Exactly -Times 1
    }

    It 'reinstalls when the same gcc version gets a new WinLibs rev' {
        # WinLibs re-cuts releases as rev2/rev3 under one gcc version; a
        # semantic-version compare would call these 'up to date' and miss them.
        $global:mingwMarkerExists = $true
        Mock Invoke-RestMethod { Get-FakeWinLibsRelease -Tag '16.2.0-rt_v14-rev2' }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:mingwMarkerExists }
            if ($Path -like '*mingw-gcc-extract*') { return $true }
            return $false
        }
        Mock Get-Content { return $global:mingwMarkerTag }
        Mock Invoke-WebRequest { }
        Mock Move-Item { }
        Mock Expand-SetupArchive {
            param($Path, $DestinationPath, $Force)
            New-Item -ItemType Directory -Path (Join-Path $DestinationPath 'mingw64') -Force | Out-Null
        }
        Mock Out-File { }
        Mock Add-BinDirToUserPath { }

        & (Join-Path $PSScriptRoot '..\steps\mingw-gcc.ps1')

        $log = [System.IO.File]::ReadAllText($global:mingwStepLog)
        $log | Should -Match 'differs from the latest'
        $log | Should -Match 'Installed gcc 16\.2\.0-rt_v14-rev2'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Out-File -Exactly -Times 1
    }

    It 'downloads the archive without extracting in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Invoke-RestMethod { Get-FakeWinLibsRelease }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $false }  # marker absent -> update needed
            if ($Path -like '*mingw-gcc-extract*') { return $true }
            return $false
        }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Expand-SetupArchive { throw 'extract must not happen in download-only mode' }
        Mock Out-File { throw 'marker must not be written in download-only mode' }
        Mock Add-BinDirToUserPath { }
        try {
            & (Join-Path $PSScriptRoot '..\steps\mingw-gcc.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = [System.IO.File]::ReadAllText($global:mingwStepLog)
        $log | Should -Match 'download-only'
        # The log names the staged file (tag-keyed), not the asset name.
        $log | Should -Match 'fetched mingw-gcc-16\.2\.0-rt_v14-rev1\.7z'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }
}