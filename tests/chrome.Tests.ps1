# Pester tests for steps/chrome.ps1 (skip, upgrade, arm64, download-only and
# lookup-failure paths; no real installs, no UAC prompts).

Describe 'steps/chrome.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Fake winget-manifest response: folder listing only - the enterprise
        # MSI URL is fixed per architecture, there is no YAML fetch. The
        # non-version folders (Beta, Canary, Dev, the separate EXE package)
        # must not parse as versions.
        $global:chromeFolderPayload = @(
            [pscustomobject]@{ type = 'dir'; name = '159.0.8154.59' },
            [pscustomobject]@{ type = 'dir'; name = '159.0.8154.60' },
            [pscustomobject]@{ type = 'dir'; name = 'Beta' },
            [pscustomobject]@{ type = 'dir'; name = 'Canary' },
            [pscustomobject]@{ type = 'dir'; name = 'Dev' },
            [pscustomobject]@{ type = 'dir'; name = 'EXE' },
            [pscustomobject]@{ type = 'file'; name = 'README.md' }
        )
    }

    BeforeEach {
        $global:regQueries = 0
        $global:chromeFirstVersion = '159.0.8154.60'
        $global:chromeLaterVersion = '159.0.8154.60'
        $global:chromeStepLog = Join-Path $TestDrive 'chrome-step.log'
        Remove-Item $global:chromeStepLog -Force -ErrorAction SilentlyContinue
        $global:WindowsSetupLogPath = $global:chromeStepLog

        # Fabricate the registry uninstall entry: the first query reports the
        # installed version, later queries report the post-upgrade version.
        Mock Get-ItemProperty {
            $global:regQueries++
            $ver = if ($global:regQueries -le 1) { $global:chromeFirstVersion } else { $global:chromeLaterVersion }
            @([pscustomobject]@{ DisplayName = 'Google Chrome'; DisplayVersion = $ver })
        }
        Mock Invoke-RestMethod { return $global:chromeFolderPayload }
        Mock Invoke-SetupDownload { }
        # The MSI helper's elevation branch is shared-library behavior; pick
        # the deterministic admin path here.
        Mock Test-IsAdmin { $true }
        Mock Start-Process { [pscustomobject]@{ ExitCode = 0 } }
    }

    It 'skips when Chrome is at the latest manifest version' {
        Mock Invoke-SetupDownload { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\chrome.ps1')

        $log = Get-Content $global:chromeStepLog -Raw
        $log | Should -Match 'up to date'
        $log | Should -Match 'Chrome: 159\.0\.8154\.60'
        Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'upgrades Chrome via the enterprise MSI when older' {
        $global:chromeFirstVersion = '159.0.8154.59'
        $global:capturedMsiArgs = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            $global:capturedMsiArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\chrome.ps1')

        $log = Get-Content $global:chromeStepLog -Raw
        $log | Should -Match 'upgrading'
        $log | Should -Match 'Chrome: 159\.0\.8154\.60'
        # The fixed MSI URL plus a versioned destination file name.
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1 -ParameterFilter {
            $Url -eq 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi' -and
            $DestinationPath -like '*chrome-159.0.8154.60-x64.msi'
        }
        $global:capturedMsiArgs | Should -Match '/quiet'
        $global:capturedMsiArgs | Should -Match 'chrome-159\.0\.8154\.60-x64\.msi'
        Should -Invoke Start-Process -Exactly -Times 1
    }

    It 'picks the arm64 enterprise MSI when the host is arm64' {
        Mock Get-WindowsArch { 'arm64' }
        $global:chromeFirstVersion = '159.0.8154.59'
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\chrome.ps1')

        Should -Invoke Invoke-SetupDownload -Exactly -Times 1 -ParameterFilter {
            $Url -eq 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise_arm64.msi' -and
            $DestinationPath -like '*chrome-159.0.8154.60-arm64.msi'
        }
    }

    It 'downloads the installer without installing in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        $global:chromeFirstVersion = '159.0.8154.59'  # older than the latest manifest version
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\chrome.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = Get-Content $global:chromeStepLog -Raw
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'keeps installed Chrome when the manifest lookup fails' {
        Mock Invoke-RestMethod { throw 'API down' }
        Mock Start-Sleep { }  # the retry waits would stall the test
        Mock Invoke-SetupDownload { throw 'download must not happen when the lookup fails' }
        Mock Start-Process { throw 'install must not happen when the lookup fails' }
        $global:chromeFirstVersion = '159.0.8154.59'

        & (Join-Path $PSScriptRoot '..\steps\chrome.ps1')

        $log = Get-Content $global:chromeStepLog -Raw
        $log | Should -Match 'Release lookup failed'
        $log | Should -Match 'keeping installed Chrome 159\.0\.8154\.59'
    }

    It 'throws when Chrome is absent and the manifest lookup fails' {
        Mock Get-ItemProperty { @() }  # no uninstall entry in any hive
        Mock Invoke-RestMethod { throw 'API down' }
        Mock Start-Sleep { }
        Mock Invoke-SetupDownload { throw 'must not download when the lookup fails' }

        { & (Join-Path $PSScriptRoot '..\steps\chrome.ps1') } |
            Should -Throw -ExpectedMessage '*API down*'
    }

    It 'records the resolved release into the staged index' {
        $global:WindowsSetupStagedIndex = $null
        Mock Invoke-WebRequest { throw 'nothing may download on the up-to-date path' }
        Mock Start-Process { throw 'install must not happen on the up-to-date path' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\chrome.ps1')
            $entry = Get-StagedEntry -Key 'chrome'
            $entry.tag | Should -Be '159.0.8154.60'
            $entry.assetName | Should -Be 'chrome-159.0.8154.60-x64.msi'
            $entry.url | Should -Be 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi'
        } finally {
            $global:WindowsSetupStagedIndex = $null
        }
    }

    It 'offline mode installs from the staged release without the network' {
        $global:WindowsSetupOffline = $true
        $global:chromeFirstVersion = '159.0.8154.59'  # older than the staged release
        $global:WindowsSetupStagedIndex = [ordered]@{
            chrome = [pscustomobject]@{
                key       = 'chrome'
                tag       = '159.0.8154.60'
                assetName = 'chrome-159.0.8154.60-x64.msi'
                url       = 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi'
            }
        }
        Mock Invoke-RestMethod { throw 'offline must not hit the network' }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        $global:capturedMsiArgs = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            $global:capturedMsiArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }
        try {
            & (Join-Path $PSScriptRoot '..\steps\chrome.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
        }
        $log = Get-Content $global:chromeStepLog -Raw
        $log | Should -Match 'offline'
        # The staged entry drives the download: fixed MSI endpoint, versioned
        # destination file name.
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1 -ParameterFilter {
            $Url -eq 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi' -and
            $DestinationPath -like '*chrome-159.0.8154.60-x64.msi'
        }
        $global:capturedMsiArgs | Should -Match 'chrome-159\.0\.8154\.60-x64\.msi'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
    }

    It 'offline mode skips when no staged Chrome release is recorded' {
        $global:WindowsSetupOffline = $true
        $global:chromeFirstVersion = '159.0.8154.59'
        $global:WindowsSetupStagedIndex = [ordered]@{}
        Mock Invoke-RestMethod { throw 'offline must not hit the network' }
        Mock Invoke-SetupDownload { throw 'offline must not download' }
        Mock Start-Process { throw 'install must not happen when nothing is staged' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\chrome.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
        }
        $log = Get-Content $global:chromeStepLog -Raw
        $log | Should -Match 'no staged Chrome release'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
        Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }
}