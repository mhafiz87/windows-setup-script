# Pester tests for steps/brave.ps1 (skip, upgrade, elevation, per-user guard,
# download-only and arm64 paths; no real installs, no UAC prompts).

Describe 'steps/brave.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Fake winget-manifest responses: folder listing, then installer YAML.
        # The Beta/Dev/Nightly folders must not parse as versions; the YAML
        # field order (Architecture, Scope, InstallerUrl) mirrors the real
        # manifest, with one entry per architecture and scope.
        $global:braveFolderPayload = @(
            [pscustomobject]@{ type = 'dir'; name = '158.1.100.62' },
            [pscustomobject]@{ type = 'dir'; name = '159.1.101.63' },
            [pscustomobject]@{ type = 'dir'; name = 'Beta' },
            [pscustomobject]@{ type = 'dir'; name = 'Dev' },
            [pscustomobject]@{ type = 'dir'; name = 'Nightly' },
            [pscustomobject]@{ type = 'file'; name = 'README.md' }
        )
        $global:braveYamlPayload = @'
Installers:
- Architecture: x86
  Scope: user
  InstallerUrl: https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSilentSetup32.exe
- Architecture: x86
  Scope: machine
  InstallerUrl: https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSetup32.exe
- Architecture: x64
  Scope: user
  InstallerUrl: https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSilentSetup.exe
- Architecture: x64
  Scope: machine
  InstallerUrl: https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSetup.exe
- Architecture: arm64
  Scope: user
  InstallerUrl: https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSilentSetupArm64.exe
- Architecture: arm64
  Scope: machine
  InstallerUrl: https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSetupArm64.exe
'@
    }

    BeforeEach {
        $global:regQueries = 0
        $global:braveApiCalls = 0
        $global:braveFirstVersion = '159.1.101.63'
        $global:braveLaterVersion = '159.1.101.63'
        $global:bravePerUserExists = $false
        $global:braveStepLog = Join-Path $TestDrive 'brave-step.log'
        Remove-Item $global:braveStepLog -Force -ErrorAction SilentlyContinue
        $global:WindowsSetupLogPath = $global:braveStepLog

        # Fabricate the registry uninstall entry: the first query reports the
        # installed version, later queries report the post-upgrade version.
        Mock Get-ItemProperty {
            $global:regQueries++
            $ver = if ($global:regQueries -le 1) { $global:braveFirstVersion } else { $global:braveLaterVersion }
            @([pscustomobject]@{ DisplayName = 'Brave'; DisplayVersion = $ver })
        }
        # The step's only Test-Path call is the per-user guard.
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*BraveSoftware*brave.exe') { return $global:bravePerUserExists }
            return $false
        }
        # First Invoke-RestMethod call lists manifest folders, the second
        # fetches the installer YAML.
        Mock Invoke-RestMethod {
            $global:braveApiCalls++
            if ($global:braveApiCalls -eq 1) { return $global:braveFolderPayload }
            return $global:braveYamlPayload
        }
        Mock Invoke-SetupDownload { }
        Mock Test-IsAdmin { $false }  # deterministic: exercise the UAC branch
        Mock Start-Process { [pscustomobject]@{ ExitCode = 0 } }
    }

    It 'skips when Brave is at the latest manifest version' {
        Mock Invoke-SetupDownload { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\brave.ps1')

        $log = Get-Content $global:braveStepLog -Raw
        $log | Should -Match 'up to date'
        $log | Should -Match 'Brave: 159\.1\.101\.63'
        Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'upgrades Brave machine-wide with /silent /install when older' {
        $global:braveFirstVersion = '159.1.101.62'
        $global:capturedInstall = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            $global:capturedInstall = [pscustomobject]@{
                FilePath     = $FilePath
                ArgumentList = $ArgumentList
                Verb         = $Verb
            }
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\brave.ps1')

        $log = Get-Content $global:braveStepLog -Raw
        $log | Should -Match 'upgrading'
        $log | Should -Match 'Brave: 159\.1\.101\.63'
        # The machine-scope x64 asset from the manifest YAML, under a
        # versioned destination file name.
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1 -ParameterFilter {
            $Url -eq 'https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSetup.exe' -and
            $DestinationPath -like '*brave-159.1.101.63-x64.exe'
        }
        $global:capturedInstall.FilePath | Should -Match 'brave-159\.1\.101\.63-x64\.exe$'
        $global:capturedInstall.ArgumentList | Should -Be '/silent /install'
        # Not elevated: the installer runs through a UAC prompt.
        $global:capturedInstall.Verb | Should -Be 'RunAs'
    }

    It 'does not request elevation when already admin' {
        Mock Test-IsAdmin { $true }
        $global:braveFirstVersion = '159.1.101.62'
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\brave.ps1')

        Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter { -not $Verb }
    }

    It 'flags a per-user Brave and stops without touching it' {
        $global:bravePerUserExists = $true
        Mock Invoke-RestMethod { throw 'the manifest must not be consulted for a per-user install' }

        & (Join-Path $PSScriptRoot '..\steps\brave.ps1')

        $log = Get-Content $global:braveStepLog -Raw
        $log | Should -Match 'WARN {2}A per-user Brave install was found'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
        Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'downloads the installer without installing in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        $global:braveFirstVersion = '159.1.101.62'  # older than the latest manifest version
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\brave.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = Get-Content $global:braveStepLog -Raw
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'picks the arm64 machine installer when the host is arm64' {
        Mock Get-WindowsArch { 'arm64' }
        $global:braveFirstVersion = '159.1.101.62'
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\brave.ps1')

        Should -Invoke Invoke-SetupDownload -Exactly -Times 1 -ParameterFilter {
            $Url -eq 'https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSetupArm64.exe' -and
            $DestinationPath -like '*brave-159.1.101.63-arm64.exe'
        }
    }

    It 'records the resolved release into the staged index' {
        $global:WindowsSetupStagedIndex = $null
        Mock Invoke-WebRequest { throw 'nothing may download on the up-to-date path' }
        Mock Start-Process { throw 'install must not happen on the up-to-date path' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\brave.ps1')
            $entry = Get-StagedEntry -Key 'brave'
            $entry.tag | Should -Be '159.1.101.63'
            $entry.assetName | Should -Be 'brave-159.1.101.63-x64.exe'
            $entry.url | Should -Be 'https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSetup.exe'
        } finally {
            $global:WindowsSetupStagedIndex = $null
        }
    }

    It 'offline mode installs from the staged release without the network' {
        $global:WindowsSetupOffline = $true
        $global:braveFirstVersion = '159.1.101.62'  # older than the staged release
        $global:WindowsSetupStagedIndex = [ordered]@{
            brave = [pscustomobject]@{
                key       = 'brave'
                tag       = '159.1.101.63'
                assetName = 'brave-159.1.101.63-x64.exe'
                url       = 'https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSetup.exe'
            }
        }
        Mock Invoke-RestMethod { throw 'offline must not hit the network' }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        $global:capturedInstall = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            $global:capturedInstall = [pscustomobject]@{
                FilePath     = $FilePath
                ArgumentList = $ArgumentList
                Verb         = $Verb
            }
            [pscustomobject]@{ ExitCode = 0 }
        }
        try {
            & (Join-Path $PSScriptRoot '..\steps\brave.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
        }
        $log = Get-Content $global:braveStepLog -Raw
        $log | Should -Match 'offline'
        Should -Invoke Invoke-SetupDownload -Exactly -Times 1 -ParameterFilter {
            $Url -eq 'https://github.com/brave/brave-browser/releases/download/v1.101.63/BraveBrowserStandaloneSetup.exe' -and
            $DestinationPath -like '*brave-159.1.101.63-x64.exe'
        }
        $global:capturedInstall.ArgumentList | Should -Be '/silent /install'
        # Not elevated: the installer runs through a UAC prompt.
        $global:capturedInstall.Verb | Should -Be 'RunAs'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
    }

    It 'offline mode skips when no staged Brave release is recorded' {
        $global:WindowsSetupOffline = $true
        $global:braveFirstVersion = '159.1.101.62'
        $global:WindowsSetupStagedIndex = [ordered]@{}
        Mock Invoke-RestMethod { throw 'offline must not hit the network' }
        Mock Invoke-SetupDownload { throw 'offline must not download' }
        Mock Start-Process { throw 'install must not happen when nothing is staged' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\brave.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
        }
        $log = Get-Content $global:braveStepLog -Raw
        $log | Should -Match 'no staged Brave release'
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
        Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }
}