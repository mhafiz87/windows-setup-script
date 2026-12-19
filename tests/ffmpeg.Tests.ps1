# Pester tests for steps/ffmpeg.ps1 (skip + install + download-only paths; no
# real installs and never touches the real ~\.local\ffmpeg or the user PATH).
# Log reads use .NET APIs because Get-Content is mocked in these tests.

Describe 'steps/ffmpeg.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:LASTEXITCODE = 0
        $global:ffmpegMarkerExists = $false
        $global:ffmpegMarkerVersion = '9.1'
        $global:ffmpegStepLog = Join-Path $TestDrive 'ffmpeg-step.log'
        if (Test-Path $global:ffmpegStepLog) { Remove-Item $global:ffmpegStepLog -Force }
        $global:WindowsSetupLogPath = $global:ffmpegStepLog
    }

    It 'skips when the per-user marker is already the latest release' {
        $global:ffmpegMarkerExists = $true
        Mock Invoke-RestMethod { return '9.1' }  # the gyan.dev .ver API response
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:ffmpegMarkerExists }
            return $false
        }
        Mock Get-Content { return $global:ffmpegMarkerVersion }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Expand-SetupArchive { throw 'extract must not happen on the skip path' }
        Mock Move-Item { throw 'move must not happen on the skip path' }
        Mock Out-File { throw 'marker must not be rewritten on the skip path' }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH

        & (Join-Path $PSScriptRoot '..\steps\ffmpeg.ps1')

        $log = [System.IO.File]::ReadAllText($global:ffmpegStepLog)
        $log | Should -Match 'up to date'
        $log | Should -Match 'nothing to do'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }

    It 'installs the latest release tree when the marker is missing' {
        Mock Invoke-RestMethod { return '9.1' }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:ffmpegMarkerExists }
            if ($Path -like '*ffmpeg-extract*') { return $true }  # bin\ffmpeg.exe located
            return $false
        }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        # Create the archive root folder in the temp extract dir; Move-Item and
        # Out-File are mocked so the real ~\.local\ffmpeg is never touched.
        Mock Expand-SetupArchive {
            param($Path, $DestinationPath)
            New-Item -ItemType Directory -Path (Join-Path $DestinationPath 'ffmpeg-9.1-full_build') -Force | Out-Null
        }
        Mock Out-File { }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH

        & (Join-Path $PSScriptRoot '..\steps\ffmpeg.ps1')

        $log = [System.IO.File]::ReadAllText($global:ffmpegStepLog)
        $log | Should -Match 'Installed FFmpeg 9\.1'
        $log | Should -Match 'Resolved release: ffmpeg-release-full 9\.1'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 1
        Should -Invoke Out-File -Exactly -Times 1
    }

    It 'upgrades when the marker is older than the latest release' {
        $global:ffmpegMarkerExists = $true
        $global:ffmpegMarkerVersion = '9.0'
        Mock Invoke-RestMethod { return '9.1' }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:ffmpegMarkerExists }
            if ($Path -like '*ffmpeg-extract*') { return $true }
            return $false
        }
        Mock Get-Content { return $global:ffmpegMarkerVersion }
        Mock Invoke-WebRequest { }
        Mock Move-Item { }
        Mock Expand-SetupArchive {
            param($Path, $DestinationPath)
            New-Item -ItemType Directory -Path (Join-Path $DestinationPath 'ffmpeg-9.1-full_build') -Force | Out-Null
        }
        Mock Out-File { }
        Mock Add-BinDirToUserPath { }

        & (Join-Path $PSScriptRoot '..\steps\ffmpeg.ps1')

        $log = [System.IO.File]::ReadAllText($global:ffmpegStepLog)
        $log | Should -Match 'FFmpeg 9\.0 is older than 9\.1 - upgrading'
        $log | Should -Match 'Installed FFmpeg 9\.1'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 1
    }

    It 'downloads the archive without extracting in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Invoke-RestMethod { return '9.1' }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $false }  # marker absent -> update needed
            if ($Path -like '*ffmpeg-extract*') { return $true }
            return $false
        }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Expand-SetupArchive { throw 'extract must not happen in download-only mode' }
        Mock Out-File { throw 'marker must not be written in download-only mode' }
        Mock Add-BinDirToUserPath { }
        try {
            & (Join-Path $PSScriptRoot '..\steps\ffmpeg.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = [System.IO.File]::ReadAllText($global:ffmpegStepLog)
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }

    It 'records the resolved release into the staged index' {
        $global:WindowsSetupStagedIndex = $null
        $global:ffmpegMarkerExists = $true  # up to date: recording still happens at resolution
        $global:ffmpegMarkerVersion = '9.1'
        Mock Invoke-RestMethod { return '9.1' }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:ffmpegMarkerExists }
            return $false
        }
        Mock Get-Content { return $global:ffmpegMarkerVersion }
        Mock Invoke-WebRequest { throw 'nothing may download on the up-to-date path' }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH
        try {
            & (Join-Path $PSScriptRoot '..\steps\ffmpeg.ps1')
            $entry = Get-StagedEntry -Key 'ffmpeg'
            $entry.tag | Should -Be '9.1'
            $entry.assetName | Should -Be 'ffmpeg-release-full-9.1.7z'
            $entry.url | Should -Be 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-full.7z'
        } finally {
            $global:WindowsSetupStagedIndex = $null
        }
    }

    It 'offline mode installs from the staged release without the network' {
        $global:WindowsSetupOffline = $true
        $global:ffmpegMarkerExists = $true
        $global:ffmpegMarkerVersion = '9.0'  # older than the staged release
        $global:WindowsSetupStagedIndex = [ordered]@{
            ffmpeg = [pscustomobject]@{
                key       = 'ffmpeg'
                tag       = '9.1'
                assetName = 'ffmpeg-release-full-9.1.7z'
                url       = 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-full.7z'
            }
        }
        Mock Invoke-RestMethod { throw 'offline must not hit the network' }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:ffmpegMarkerExists }
            if ($Path -like '*ffmpeg-extract*') { return $true }
            if ($Path -like '*ffmpeg-release-full-9.1.7z') { return $true }  # staged archive present
            return $false
        }
        Mock Get-Content { return $global:ffmpegMarkerVersion }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        Mock Move-Item { }
        Mock Expand-SetupArchive {
            param($Path, $DestinationPath)
            New-Item -ItemType Directory -Path (Join-Path $DestinationPath 'ffmpeg-9.1-full_build') -Force | Out-Null
        }
        Mock Out-File { }
        Mock Add-BinDirToUserPath { }
        try {
            & (Join-Path $PSScriptRoot '..\steps\ffmpeg.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
        }
        $log = [System.IO.File]::ReadAllText($global:ffmpegStepLog)
        $log | Should -Match 'offline'
        $log | Should -Match 'Using cached installer'
        $log | Should -Match 'Installed FFmpeg 9\.1'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
    }

    It 'offline mode skips when no staged FFmpeg release is recorded' {
        $global:WindowsSetupOffline = $true
        $global:ffmpegMarkerExists = $true
        $global:ffmpegMarkerVersion = '9.1'
        $global:WindowsSetupStagedIndex = [ordered]@{}
        Mock Invoke-RestMethod { throw 'offline must not hit the network' }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*\.windows-setup-version') { return $global:ffmpegMarkerExists }
            return $false
        }
        Mock Get-Content { return $global:ffmpegMarkerVersion }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        Mock Out-File { throw 'marker must not be written when nothing is staged' }
        Mock Add-BinDirToUserPath { }
        try {
            & (Join-Path $PSScriptRoot '..\steps\ffmpeg.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
        }
        $log = [System.IO.File]::ReadAllText($global:ffmpegStepLog)
        $log | Should -Match 'no staged FFmpeg release'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }
}
