# Pester tests for steps/developer-mode.ps1 (all registry access mocked; the
# real HKLM AppModelUnlock key is never touched).

Describe 'steps/developer-mode.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    BeforeEach {
        $global:devModeStepLog = Join-Path $TestDrive 'dev-mode-step.log'
        if (Test-Path $global:devModeStepLog) { Remove-Item $global:devModeStepLog -Force }
        $global:WindowsSetupLogPath = $global:devModeStepLog
        # Simulated registry state; the Set-ItemProperty mock writes through it.
        $global:devModeValue = 0
    }

    It 'skips when Developer Mode is already enabled' {
        Mock Get-ItemProperty { [pscustomobject]@{ AllowDevelopmentWithoutDevLicense = 1 } }
        Mock Set-ItemProperty { throw 'write must not happen when already enabled' }

        & (Join-Path $PSScriptRoot '..\steps\developer-mode.ps1')

        Get-Content $global:devModeStepLog -Raw | Should -Match 'already enabled'
        Should -Invoke Set-ItemProperty -Exactly -Times 0
    }

    It 'enables Developer Mode and verifies the write' {
        Mock Get-ItemProperty { [pscustomobject]@{ AllowDevelopmentWithoutDevLicense = $global:devModeValue } }
        Mock Set-ItemProperty {
            param($Path, $Name, $Value, $Type)
            $global:devModeValue = $Value
        }
        Mock New-Item { }
        Mock Test-IsAdmin { $true }
        Mock Read-Host { '' }  # accept the default (enable)

        & (Join-Path $PSScriptRoot '..\steps\developer-mode.ps1')

        $log = Get-Content $global:devModeStepLog -Raw
        $log | Should -Match 'Enabling Developer Mode'
        $log | Should -Match 'Developer Mode enabled'
        Should -Invoke New-Item -Exactly -Times 1
        Should -Invoke Set-ItemProperty -Exactly -Times 1
    }

    It 'throws when the value does not stick' {
        Mock Get-ItemProperty { [pscustomobject]@{ AllowDevelopmentWithoutDevLicense = $global:devModeValue } }
        Mock Set-ItemProperty { }  # write silently fails to change state
        Mock New-Item { }
        Mock Test-IsAdmin { $true }
        Mock Read-Host { '' }

        { & (Join-Path $PSScriptRoot '..\steps\developer-mode.ps1') } | Should -Throw
    }

    It 'skips with a warning when not elevated' {
        Mock Get-ItemProperty { [pscustomobject]@{ AllowDevelopmentWithoutDevLicense = $global:devModeValue } }
        Mock Test-IsAdmin { $false }
        Mock Set-ItemProperty { throw 'write must not happen without admin' }

        & (Join-Path $PSScriptRoot '..\steps\developer-mode.ps1')

        Get-Content $global:devModeStepLog -Raw | Should -Match 'Not elevated'
        Should -Invoke Set-ItemProperty -Exactly -Times 0
    }

    It 'leaves the value alone when the prompt is declined' {
        Mock Get-ItemProperty { [pscustomobject]@{ AllowDevelopmentWithoutDevLicense = $global:devModeValue } }
        Mock Test-IsAdmin { $true }
        Mock Read-Host { 'n' }
        Mock Set-ItemProperty { throw 'write must not happen when declined' }

        & (Join-Path $PSScriptRoot '..\steps\developer-mode.ps1')

        Get-Content $global:devModeStepLog -Raw | Should -Match 'left off'
        Should -Invoke Set-ItemProperty -Exactly -Times 0
    }

    It 'skips entirely in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Get-ItemProperty { throw 'registry must not be read in download-only mode' }
        Mock Set-ItemProperty { throw 'write must not happen in download-only mode' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\developer-mode.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        Get-Content $global:devModeStepLog -Raw | Should -Match 'download-only'
        Should -Invoke Set-ItemProperty -Exactly -Times 0
    }
}
