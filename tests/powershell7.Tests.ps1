# Pester tests for steps/powershell7.ps1 (skip path; no real installs).

Describe 'steps/powershell7.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Stub pwsh as a function: functions beat applications in command
        # resolution, so the step's `& pwsh --version` hits this stub.
        function global:pwsh {
            param([Parameter(ValueFromRemainingArguments)]$rest)
            'PowerShell 7.6.11'
        }
    }

    AfterAll {
        Remove-Item Function:global:pwsh -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $global:pwStepLog = Join-Path $TestDrive 'pwsh-step.log'
        if (Test-Path $global:pwStepLog) { Remove-Item $global:pwStepLog -Force }
        $global:WindowsSetupLogPath = $global:pwStepLog
    }

    It 'skips when pwsh is at the latest release' {
        # Fake API payload covers both arches so the test is machine-independent.
        Mock Invoke-RestMethod {
            @(
                [pscustomobject]@{
                    tag_name   = 'v7.6.11'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'PowerShell-7.6.11-win-x64.msi'; browser_download_url = 'https://example.invalid/x64' },
                        [pscustomobject]@{ name = 'PowerShell-7.6.11-win-arm64.msi'; browser_download_url = 'https://example.invalid/arm64' }
                    )
                }
            )
        }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\powershell7.ps1')

        Get-Content $global:pwStepLog -Raw | Should -Match 'nothing to do'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'downloads the installer without installing in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        # A release newer than the stubbed pwsh (7.6.11) forces the download path.
        Mock Invoke-RestMethod {
            @(
                [pscustomobject]@{
                    tag_name   = 'v7.7.0'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'PowerShell-7.7.0-win-x64.msi'; browser_download_url = 'https://example.invalid/x64' },
                        [pscustomobject]@{ name = 'PowerShell-7.7.0-win-arm64.msi'; browser_download_url = 'https://example.invalid/arm64' }
                    )
                }
            )
        }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Start-Process { throw 'install must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\powershell7.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        Get-Content $global:pwStepLog -Raw | Should -Match 'download-only'
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Start-Process -Exactly -Times 0
    }
}
