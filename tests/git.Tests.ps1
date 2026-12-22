# Pester tests for steps/git.ps1 (skip + upgrade paths; no real installs).

Describe 'steps/git.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Stateful git stub: functions beat applications in command resolution,
        # so the step's `git --version` hits this. The first call reports the
        # installed version; later calls report the post-upgrade version.
        function global:git {
            param([Parameter(ValueFromRemainingArguments)]$rest)
            $global:gitCalls++
            if ($global:gitCalls -eq 1) { "git version $($global:gitInstalledVersion)" }
            else { "git version $($global:gitPostUpgradeVersion)" }
        }

        function Get-FakeGitReleaseResponse {
            @(
                [pscustomobject]@{
                    tag_name   = 'v2.56.1.windows.2'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'PortableGit-2.56.1.2-64-bit.7z.exe'; browser_download_url = 'https://example.invalid/portable' },
                        [pscustomobject]@{ name = 'Git-2.56.1.2-64-bit.exe'; browser_download_url = 'https://example.invalid/64' },
                        [pscustomobject]@{ name = 'Git-2.56.1.2-arm64.exe'; browser_download_url = 'https://example.invalid/arm64' }
                    )
                }
            )
        }
    }

    AfterAll {
        Remove-Item Function:global:git -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $global:gitCalls = 0
        $global:gitInstalledVersion = '2.56.0.windows.2'
        $global:gitPostUpgradeVersion = '2.56.1.windows.2'
        $global:capturedInstallerArgs = $null
        $global:gitStepLog = Join-Path $TestDrive 'git-step.log'
        if (Test-Path $global:gitStepLog) { Remove-Item $global:gitStepLog -Force }
        $global:WindowsSetupLogPath = $global:gitStepLog
    }

    It 'skips when git is at the latest release' {
        $global:gitInstalledVersion = '2.56.1.windows.2'
        Mock Invoke-RestMethod { Get-FakeGitReleaseResponse }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\git.ps1')

        Get-Content $global:gitStepLog -Raw | Should -Match 'nothing to do'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'resolves the arm64 installer on ARM64 machines' {
        # The arm64 asset is Git-<ver>-arm64.exe - no '-bit' on the name, so a
        # pattern that assumes one finds nothing and the step cannot proceed.
        Mock Get-WindowsArch { 'arm64' }
        $global:gitInstalledVersion = '2.56.1.windows.2'  # up to date
        Mock Invoke-RestMethod { Get-FakeGitReleaseResponse }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\git.ps1')

        $log = Get-Content $global:gitStepLog -Raw
        $log | Should -Match 'Resolved release: v2\.56\.1\.windows\.2 \(Git-2\.56\.1\.2-arm64\.exe\)'
        $log | Should -Match 'nothing to do'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
    }

    It 'upgrades and passes the prompted options as /o: flags' {
        Mock Invoke-RestMethod { Get-FakeGitReleaseResponse }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        $queue = [System.Collections.Queue]::new()  # defaults for the three prompts
        $queue.Enqueue('')
        $queue.Enqueue('')
        $queue.Enqueue('')
        Mock Read-Host { $queue.Dequeue() }
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            $global:capturedInstallerArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\git.ps1')

        $log = Get-Content $global:gitStepLog -Raw
        $log | Should -Match 'upgrading'
        $log | Should -Match 'Installed: git 2\.56\.1\.2'

        $installerArgs = $global:capturedInstallerArgs -join ' '
        $installerArgs | Should -Match '/VERYSILENT'
        $installerArgs | Should -Match '/LOG='
        $installerArgs | Should -Match '/o:UseCredentialManager=Enabled'
        $installerArgs | Should -Match '/o:DefaultBranchOption=main'
        $installerArgs | Should -Match '/o:EditorOption=VIM'
    }

    It 'downloads the installer without installing in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        # Hermetic: force a cache miss so the download runs even with a populated setup\.
        Mock Test-Path { $false }
        Mock Invoke-RestMethod { Get-FakeGitReleaseResponse }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\git.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        Get-Content $global:gitStepLog -Raw | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'keeps the installed git when no installer release matches' {
        # A working git must survive the scan finding no installer (the
        # PortableGit .7z.exe asset matches neither arch pattern).
        Mock Invoke-RestMethod {
            @(
                [pscustomobject]@{
                    tag_name   = 'v2.57.0'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'PortableGit-2.57.0-64-bit.7z.exe'; browser_download_url = 'https://example.invalid/portable' }
                    )
                }
            )
        }
        Mock Invoke-WebRequest { throw 'no download when no release matches' }
        Mock Start-Process { throw 'no install when no release matches' }

        & (Join-Path $PSScriptRoot '..\steps\git.ps1')

        # $installed interpolates as the normalized [version] (2.56.0.2).
        Get-Content $global:gitStepLog -Raw | Should -Match 'keeping installed git 2\.56\.0\.2'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'fetches the latest installer for an up-to-date git in download-only force mode' {
        $global:WindowsSetupDownloadOnly = $true
        $global:WindowsSetupForceDownload = $true
        $global:gitInstalledVersion = '2.56.1.windows.2'  # already the latest
        # Hermetic: force a cache miss so the download runs even with a populated setup\.
        Mock Test-Path { $false }
        Mock Invoke-RestMethod { Get-FakeGitReleaseResponse }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\git.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
            $global:WindowsSetupForceDownload = $false
        }
        $log = Get-Content $global:gitStepLog -Raw
        $log | Should -Match 'download-only'
        $log | Should -Not -Match 'upgrading'  # same version: not an upgrade
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }
}
