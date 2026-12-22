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

    It 'keeps the installed pwsh when no MSI release matches' {
        # A working pwsh must survive the scan finding no MSI - e.g. a future
        # where every recent release ships MSIX only.
        Mock Invoke-RestMethod {
            @(
                [pscustomobject]@{
                    tag_name   = 'v7.7.0'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'PowerShell-7.7.0-win-arm64.msix'; browser_download_url = 'https://example.invalid/msix' }
                    )
                }
            )
        }
        Mock Invoke-WebRequest { throw 'no download when no release matches' }
        Mock Start-Process { throw 'no install when no release matches' }

        & (Join-Path $PSScriptRoot '..\steps\powershell7.ps1')

        Get-Content $global:pwStepLog -Raw | Should -Match 'keeping installed pwsh 7\.6\.11'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'warns instead of failing when the PATH option was declined' {
        # Fresh install (pwsh not found) and the user answered 'n' to 'Add pwsh
        # to PATH': the install succeeded, so failing would contradict the
        # user's choice - warn and let later steps that need pwsh complain.
        Mock Get-Command { $null }  # pwsh neither installed nor findable
        Mock Invoke-RestMethod {
            @(
                [pscustomobject]@{
                    tag_name   = 'v7.7.0'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'PowerShell-7.7.0-win-x64.msi'; browser_download_url = 'https://example.invalid/x64' }
                    )
                }
            )
        }
        Mock Test-Path { $false }  # hermetic cache miss
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        $queue = [System.Collections.Queue]::new()
        $queue.Enqueue('n')  # Add pwsh to PATH: declined
        $queue.Enqueue('')   # context menu: default
        $queue.Enqueue('')   # remoting: default
        $queue.Enqueue('')   # Microsoft Update: default
        $queue.Enqueue('')   # telemetry: default
        Mock Read-Host { $queue.Dequeue() }
        Mock Start-Process { [pscustomobject]@{ ExitCode = 0 } }
        Mock Sync-SessionPath { }  # not called when addToPath is false, but safe

        & (Join-Path $PSScriptRoot '..\steps\powershell7.ps1')

        Get-Content $global:pwStepLog -Raw | Should -Match 'not on PATH'
        Should -Invoke Start-Process -Exactly -Times 1  # the install itself ran
    }
}
