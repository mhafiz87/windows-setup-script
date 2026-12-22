# Pester tests for steps/vscode.ps1 (skip + install paths; no real installs).
# Log reads use .NET APIs because Get-Content is mocked in these tests.

Describe 'steps/vscode.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:LASTEXITCODE = 0
        $global:vscodeMarkerExists = $false
        $global:vscodeMarkerVersion = '1.150.0'
        $global:vscodeStepLog = Join-Path $TestDrive 'vscode-step.log'
        if (Test-Path $global:vscodeStepLog) { Remove-Item $global:vscodeStepLog -Force }
        $global:WindowsSetupLogPath = $global:vscodeStepLog
    }

    It 'skips when the per-user marker is already the latest release' {
        $global:vscodeMarkerExists = $true
        Mock Get-RedirectLocation {
            return 'https://vscode.download.prss.microsoft.com/dbazure/download/stable/abc/VSCodeUserSetup-x64-1.150.0.exe'
        }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*.windows-setup-version') { return $global:vscodeMarkerExists }
            return $false
        }
        Mock Get-Content { return $global:vscodeMarkerVersion }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }
        Mock Out-File { throw 'marker must not be rewritten on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\vscode.ps1')

        $log = [System.IO.File]::ReadAllText($global:vscodeStepLog)
        $log | Should -Match 'up to date'
        $log | Should -Match 'nothing to do'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }

    It 'installs the latest user installer when the marker is missing' {
        Mock Get-RedirectLocation {
            return 'https://vscode.download.prss.microsoft.com/dbazure/download/stable/abc/VSCodeUserSetup-x64-1.150.0.exe'
        }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*.windows-setup-version') { return $global:vscodeMarkerExists }
            if ($Path -like '*Code.exe') { return $true }  # the exe landed where expected
            return $false
        }
        Mock Get-SetupFileVersion { return [version]'1.150.0' }  # verification reads the exe resource
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        $global:capturedInstallerArgs = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Wait, $PassThru)
            $global:capturedInstallerArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }
        Mock Out-File { }

        & (Join-Path $PSScriptRoot '..\steps\vscode.ps1')

        $log = [System.IO.File]::ReadAllText($global:vscodeStepLog)
        $log | Should -Match 'Installed VS Code 1\.150\.0'
        $log | Should -Match 'Resolved release: VSCodeUserSetup-x64-1\.150\.0\.exe'
        $global:capturedInstallerArgs | Should -Match '/VERYSILENT'
        $global:capturedInstallerArgs | Should -Match 'addtopath'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 1
        Should -Invoke Out-File -Exactly -Times 1
    }

    It 'downloads the installer without installing in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Get-RedirectLocation {
            return 'https://vscode.download.prss.microsoft.com/dbazure/download/stable/abc/VSCodeUserSetup-x64-1.150.0.exe'
        }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*.windows-setup-version') { return $false }  # marker absent -> update needed
            return $false
        }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        Mock Out-File { throw 'marker must not be written in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vscode.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = [System.IO.File]::ReadAllText($global:vscodeStepLog)
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }

    It 'records the resolved release into the staged index' {
        $global:WindowsSetupStagedIndex = $null
        $global:vscodeMarkerExists = $true  # up to date: recording still happens at resolution
        Mock Get-RedirectLocation {
            return 'https://vscode.download.prss.microsoft.com/dbazure/download/stable/abc/VSCodeUserSetup-x64-1.150.0.exe'
        }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*.windows-setup-version') { return $global:vscodeMarkerExists }
            return $false
        }
        Mock Get-Content { return $global:vscodeMarkerVersion }
        Mock Invoke-WebRequest { throw 'nothing may download on the up-to-date path' }
        Mock Start-Process { throw 'install must not happen on the up-to-date path' }
        Mock Out-File { throw 'marker must not be rewritten on the up-to-date path' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vscode.ps1')
            $entry = Get-StagedEntry -Key 'vscode'
            $entry.tag | Should -Be '1.150.0'
            $entry.assetName | Should -Be 'VSCodeUserSetup-x64-1.150.0.exe'
            $entry.url | Should -Be 'https://vscode.download.prss.microsoft.com/dbazure/download/stable/abc/VSCodeUserSetup-x64-1.150.0.exe'
        } finally {
            $global:WindowsSetupStagedIndex = $null
        }
    }

    It 'offline mode installs from the staged release without the network' {
        $global:WindowsSetupOffline = $true
        $global:vscodeMarkerExists = $true
        $global:vscodeMarkerVersion = '1.149.0'  # older than the staged release
        $global:WindowsSetupStagedIndex = [ordered]@{
            vscode = [pscustomobject]@{
                key       = 'vscode'
                tag       = '1.150.0'
                assetName = 'VSCodeUserSetup-x64-1.150.0.exe'
                url       = 'https://vscode.download.prss.microsoft.com/dbazure/download/stable/abc/VSCodeUserSetup-x64-1.150.0.exe'
            }
        }
        Mock Get-RedirectLocation { throw 'offline must not hit the network' }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*.windows-setup-version') { return $global:vscodeMarkerExists }
            if ($Path -like '*VSCodeUserSetup-x64-1.150.0.exe') { return $true }  # staged installer present
            if ($Path -like '*Code.exe') { return $true }  # the exe landed where expected
            return $false
        }
        Mock Get-SetupFileVersion { return [version]'1.150.0' }  # verification reads the exe resource
        Mock Get-Content { return $global:vscodeMarkerVersion }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        Mock Move-Item { }
        $global:capturedInstallerArgs = $null
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Wait, $PassThru)
            $global:capturedInstallerArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }
        Mock Out-File { }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vscode.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
        }
        $log = [System.IO.File]::ReadAllText($global:vscodeStepLog)
        $log | Should -Match 'offline'
        $log | Should -Match 'Using cached installer'
        $log | Should -Match 'Installed VS Code 1\.150\.0'
        $global:capturedInstallerArgs | Should -Match '/VERYSILENT'
        Should -Invoke Get-RedirectLocation -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
    }

    It 'throws when the installer exits 0 but the exe never landed' {
        # The marker is this step's only record of what is installed; writing it
        # without the exe would make every later run re-install forever.
        Mock Get-RedirectLocation {
            return 'https://vscode.download.prss.microsoft.com/dbazure/download/stable/abc/VSCodeUserSetup-x64-1.150.0.exe'
        }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*Code.exe') { return $false }  # wrong install location: exe missing
            return $false
        }
        Mock Invoke-WebRequest { }
        Mock Move-Item { }
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Wait, $PassThru)
            [pscustomobject]@{ ExitCode = 0 }
        }
        Mock Out-File { throw 'the marker must not be written when verification fails' }

        { & (Join-Path $PSScriptRoot '..\steps\vscode.ps1') } |
            Should -Throw '*Code.exe is missing*'
        Should -Invoke Out-File -Exactly -Times 0
    }

    It 'offline mode skips when no staged VS Code release is recorded' {
        $global:WindowsSetupOffline = $true
        $global:vscodeMarkerExists = $true
        $global:vscodeMarkerVersion = '1.150.0'
        $global:WindowsSetupStagedIndex = [ordered]@{}
        Mock Get-RedirectLocation { throw 'offline must not hit the network' }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            if ($Path -like '*.windows-setup-version') { return $global:vscodeMarkerExists }
            return $false
        }
        Mock Get-Content { return $global:vscodeMarkerVersion }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        Mock Start-Process { throw 'install must not happen when nothing is staged' }
        Mock Out-File { throw 'marker must not be written when nothing is staged' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\vscode.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
        }
        $log = [System.IO.File]::ReadAllText($global:vscodeStepLog)
        $log | Should -Match 'no staged VS Code release'
        Should -Invoke Get-RedirectLocation -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }
}
