# Pester tests for steps/fnm.ps1 (skip + install paths; no real installs and
# never touches the real PowerShell profiles). Log reads use .NET APIs because
# Get-Content is mocked in these tests.

Describe 'steps/fnm.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Stub fnm: functions beat applications in command resolution.
        function global:fnm {
            param([Parameter(ValueFromRemainingArguments)]$rest)
            if ($rest -and $rest[0] -eq '--version') { return "fnm $($global:fnmInstalledVersion)" }
            return ''
        }

        # The profile-append test redirects the install root; snapshot it.
        $script:origUserProfile = $env:USERPROFILE

        function Get-FakeFnmReleaseResponse {
            @(
                [pscustomobject]@{
                    tag_name   = 'v1.39.0'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'fnm-linux.zip'; browser_download_url = 'https://example.invalid/linux' },
                        [pscustomobject]@{ name = 'fnm-windows.zip'; browser_download_url = 'https://example.invalid/win' }
                    )
                }
            )
        }
    }

    AfterAll {
        Remove-Item Function:global:fnm -ErrorAction SilentlyContinue
        $env:USERPROFILE = $script:origUserProfile
    }

    BeforeEach {
        $global:fnmInstalledVersion = '1.39.0'
        $global:fnmStepLog = Join-Path $TestDrive 'fnm-step.log'
        if (Test-Path $global:fnmStepLog) { Remove-Item $global:fnmStepLog -Force }
        $global:WindowsSetupLogPath = $global:fnmStepLog
    }

    It 'skips the update and profile changes when fnm is current and integrated' {
        Mock Invoke-RestMethod { Get-FakeFnmReleaseResponse }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Expand-SetupArchive { throw 'extract must not happen on the skip path' }
        Mock Copy-Item { throw 'copy must not happen on the skip path' }
        Mock Out-File { throw 'profiles must not be modified when already integrated' }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            return ($Path -like '*Microsoft.PowerShell_profile.ps1')
        }
        Mock Get-Content { return 'fnm env --use-on-cd --shell powershell | Out-String | Invoke-Expression' }

        & (Join-Path $PSScriptRoot '..\steps\fnm.ps1')

        $log = [System.IO.File]::ReadAllText($global:fnmStepLog)
        $log | Should -Match 'up to date'
        ([regex]::Matches($log, 'Profile already integrated')).Count | Should -Be 2
        Should -Invoke Out-File -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Copy-Item -Exactly -Times 0
    }

    It 'installs fnm and adds the profile line when missing or outdated' {
        $global:fnmInstalledVersion = '1.30.0'
        Mock Invoke-RestMethod { Get-FakeFnmReleaseResponse }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        # Create fnm.exe in the temp extract dir; Copy-Item is mocked so the
        # host's real .local\bin is never touched.
        Mock Expand-SetupArchive {
            param($Path, $DestinationPath, $Force)
            # Regression: extraction must read the version-keyed cache file the
            # download wrote, not the bare asset name.
            if ($Path -notlike '*1.39.0-fnm-windows.zip') { throw "wrong extraction source: $Path" }
            New-Item -ItemType File -Path (Join-Path $DestinationPath 'fnm.exe') -Force | Out-Null
        }
        Mock Copy-Item { }
        Mock Test-Path {
            param([Parameter(Position=0)]$Path)
            return ($Path -like '*fnm.exe' -or $Path -like '*Microsoft.PowerShell_profile.ps1')
        }
        Mock Get-Content { return '# some existing profile content' }
        Mock Out-File { }

        & (Join-Path $PSScriptRoot '..\steps\fnm.ps1')

        $log = [System.IO.File]::ReadAllText($global:fnmStepLog)
        $log | Should -Match 'upgrading'
        # The asset name carries no version; the cache leaf must.
        $log | Should -Match 'Downloading 1\.39\.0-fnm-windows\.zip'
        $log | Should -Match 'Installed fnm\.exe'
        ([regex]::Matches($log, 'Added fnm env to profile')).Count | Should -Be 2
        Should -Invoke Copy-Item -Exactly -Times 1
        Should -Invoke Out-File -Exactly -Times 2
    }

    It 'appends the profile block on a fresh line when the profile lacks a trailing newline' {
        # Regression: a profile whose last line has no newline would otherwise
        # glue the header onto it ('Import-Module X# fnm ...'), breaking it.
        # fake-home keeps the real profiles and .local\bin untouched.
        $env:USERPROFILE = Join-Path $TestDrive 'fnm-home'
        $profilePath = Join-Path $env:USERPROFILE 'Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1'
        New-Item -ItemType Directory -Path (Split-Path $profilePath -Parent) -Force | Out-Null
        'Import-Module PSFzf' | Set-Content -Path $profilePath -NoNewline -Encoding ascii

        # fnm is current (1.39.0): the profile integration runs regardless.
        Mock Invoke-RestMethod { Get-FakeFnmReleaseResponse }
        Mock Invoke-WebRequest { throw 'no download on the up-to-date path' }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH

        & (Join-Path $PSScriptRoot '..\steps\fnm.ps1')

        $lines = @(Get-Content $profilePath)
        $lines[0] | Should -Be 'Import-Module PSFzf'  # the original line is intact
        $lines | Should -Contain 'fnm env --use-on-cd --shell powershell | Out-String | Invoke-Expression'
    }

    It 'downloads the archive without extracting in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        $global:fnmInstalledVersion = '1.30.0'  # older than the latest release
        # Hermetic: force a cache miss so the download runs even with a populated setup\.
        Mock Test-Path { $false }
        Mock Invoke-RestMethod { Get-FakeFnmReleaseResponse }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Expand-SetupArchive { throw 'extract must not happen in download-only mode' }
        Mock Copy-Item { throw 'copy must not happen in download-only mode' }
        Mock Out-File { throw 'profiles must not be modified in download-only mode' }
        Mock Add-BinDirToUserPath { }
        try {
            & (Join-Path $PSScriptRoot '..\steps\fnm.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = [System.IO.File]::ReadAllText($global:fnmStepLog)
        $log | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Out-File -Exactly -Times 0
    }
}
