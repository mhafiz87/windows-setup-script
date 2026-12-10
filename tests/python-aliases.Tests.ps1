# Pester tests for steps/python-aliases.ps1 (all filesystem access mocked;
# real WindowsApps stubs are never touched).

Describe 'steps/python-aliases.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:aliasStepLog = Join-Path $TestDrive 'alias-step.log'
        if (Test-Path $global:aliasStepLog) { Remove-Item $global:aliasStepLog -Force }
        $global:WindowsSetupLogPath = $global:aliasStepLog
    }

    It 'skips when no alias stubs exist' {
        Mock Test-Path { $false }
        Mock Remove-Item { throw 'remove must not happen when no stubs exist' }
        Mock Get-Command { $null }

        & (Join-Path $PSScriptRoot '..\steps\python-aliases.ps1')

        Get-Content $global:aliasStepLog -Raw | Should -Match 'nothing to do'
        Should -Invoke Remove-Item -Exactly -Times 0
    }

    It 'removes stub reparse points after the prompt accepts' {
        Mock Test-Path { $true }
        Mock Get-Item {
            param($Path, $Force)
            [pscustomobject]@{
                FullName   = $Path
                Name       = Split-Path $Path -Leaf
                Attributes = [System.IO.FileAttributes]::ReparsePoint
            }
        }
        Mock Read-Host { '' }  # accept the default (disable)
        Mock Remove-Item { }
        Mock Get-Command { $null }  # verification: nothing resolves to WindowsApps

        & (Join-Path $PSScriptRoot '..\steps\python-aliases.ps1')

        $log = Get-Content $global:aliasStepLog -Raw
        $log | Should -Match 'Removed: python\.exe'
        $log | Should -Match 'Removed: python3\.exe'
        Should -Invoke Remove-Item -Exactly -Times 2
    }

    It 'warns and leaves files that are not reparse points' {
        Mock Test-Path { $true }
        Mock Get-Item {
            param($Path, $Force)
            [pscustomobject]@{
                FullName   = $Path
                Name       = Split-Path $Path -Leaf
                Attributes = [System.IO.FileAttributes]::Normal
            }
        }
        Mock Remove-Item { throw 'must not remove non-reparse files' }
        Mock Get-Command { $null }

        & (Join-Path $PSScriptRoot '..\steps\python-aliases.ps1')

        Get-Content $global:aliasStepLog -Raw | Should -Match 'not a reparse point'
        Should -Invoke Remove-Item -Exactly -Times 0
    }

    It 'skips entirely in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Remove-Item { throw 'remove must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\python-aliases.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        Get-Content $global:aliasStepLog -Raw | Should -Match 'download-only'
        Should -Invoke Remove-Item -Exactly -Times 0
    }
}
