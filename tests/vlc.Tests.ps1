# Pester tests for steps/vlc.ps1 (skip + upgrade paths; no real installs).

Describe 'steps/vlc.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Fake winget-manifest responses: folder listing, then installer YAML.
        $global:vlcFolderPayload = @(
            [pscustomobject]@{ type = 'dir'; name = '3.0.23' },
            [pscustomobject]@{ type = 'dir'; name = '3.0.24' },
            [pscustomobject]@{ type = 'file'; name = 'README.md' }
        )
        $global:vlcYamlPayload = @"
Installers:
- Architecture: x64
  InstallerType: wix
  InstallerUrl: https://download.videolan.org/pub/videolan/vlc/3.0.24/win64/vlc-3.0.24-win64.msi
"@
    }

    BeforeEach {
        $global:vlcApiCalls = 0
        $global:regQueries = 0
        $global:vlcFirstVersion = '3.0.24'
        $global:vlcLaterVersion = '3.0.24'
        $global:vlcStepLog = Join-Path $TestDrive 'vlc-step.log'
        if (Test-Path $global:vlcStepLog) { Remove-Item $global:vlcStepLog -Force }
        $global:WindowsSetupLogPath = $global:vlcStepLog

        # First Invoke-RestMethod call lists manifest folders, the second
        # fetches the installer YAML.
        Mock Invoke-RestMethod {
            $global:vlcApiCalls++
            if ($global:vlcApiCalls -eq 1) { return $global:vlcFolderPayload }
            return $global:vlcYamlPayload
        }
        Mock Get-ItemProperty {
            $global:regQueries++
            $ver = if ($global:regQueries -le 1) { $global:vlcFirstVersion } else { $global:vlcLaterVersion }
            @([pscustomobject]@{ DisplayName = 'VLC media player'; DisplayVersion = $ver })
        }
    }

    It 'skips when VLC is at the latest release' {
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\vlc.ps1')

        $log = Get-Content $global:vlcStepLog -Raw
        $log | Should -Match 'up to date'
        $log | Should -Match 'VLC: 3\.0\.24'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'upgrades VLC via the MSI when older' {
        $global:vlcFirstVersion = '3.0.23'
        $global:vlcLaterVersion = '3.0.24'
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        $global:capturedMsiArgs = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            $global:capturedMsiArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\vlc.ps1')

        $log = Get-Content $global:vlcStepLog -Raw
        $log | Should -Match 'upgrading'
        $log | Should -Match 'VLC: 3\.0\.24'
        $global:capturedMsiArgs | Should -Match '/quiet'
        $global:capturedMsiArgs | Should -Match 'vlc-3\.0\.24-win64\.msi'
        Should -Invoke Start-Process -Exactly -Times 1
    }

    It 'downloads the installer without installing in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        $global:vlcFirstVersion = '3.0.23'  # older than the latest release
        # Hermetic: force a cache miss so the download runs even with a populated setup\.
        Mock Test-Path { $false }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vlc.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = Get-Content $global:vlcStepLog -Raw
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'records the resolved release into the staged index' {
        $global:WindowsSetupStagedIndex = $null
        Mock Invoke-WebRequest { throw 'nothing may download on the up-to-date path' }
        Mock Start-Process { throw 'install must not happen on the up-to-date path' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vlc.ps1')
            $entry = Get-StagedEntry -Key 'vlc'
            $entry.tag | Should -Be '3.0.24'
            $entry.assetName | Should -Be 'vlc-3.0.24-win64.msi'
            $entry.url | Should -Be 'https://download.videolan.org/pub/videolan/vlc/3.0.24/win64/vlc-3.0.24-win64.msi'
        } finally {
            $global:WindowsSetupStagedIndex = $null
        }
    }

    It 'offline mode installs from the staged release without the network' {
        $global:WindowsSetupOffline = $true
        $global:vlcFirstVersion = '3.0.23'  # older than the staged release
        $global:WindowsSetupStagedIndex = [ordered]@{
            vlc = [pscustomobject]@{
                key       = 'vlc'
                tag       = '3.0.24'
                assetName = 'vlc-3.0.24-win64.msi'
                url       = 'https://download.videolan.org/pub/videolan/vlc/3.0.24/win64/vlc-3.0.24-win64.msi'
            }
        }
        Mock Invoke-RestMethod { throw 'offline must not hit the network' }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        Mock Test-Path { $true }  # the staged MSI is present -> cache hit
        $global:capturedMsiArgs = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            $global:capturedMsiArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vlc.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
        }
        $log = Get-Content $global:vlcStepLog -Raw
        $log | Should -Match 'offline'
        $log | Should -Match 'Using cached installer'
        $global:capturedMsiArgs | Should -Match 'vlc-3\.0\.24-win64\.msi'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
    }

    It 'offline mode skips when no staged VLC release is recorded' {
        $global:WindowsSetupOffline = $true
        $global:vlcFirstVersion = '3.0.23'  # installed, but nothing staged to upgrade with
        $global:WindowsSetupStagedIndex = [ordered]@{}
        Mock Invoke-RestMethod { throw 'offline must not hit the network' }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        Mock Start-Process { throw 'install must not happen when nothing is staged' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vlc.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
        }
        $log = Get-Content $global:vlcStepLog -Raw
        $log | Should -Match 'no staged VLC release'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }
}
