# Pester tests for steps/powershell-modules.ps1. The module mechanics belong
# to Install-SetupPsModule (covered in lib.common.Tests.ps1); these tests pin
# the declared list and the runtime handoff. The two branches split by
# runtime: under pwsh 7 the step installs natively; under Windows PowerShell
# 5.1 it re-invokes itself through pwsh. Each CI runtime covers its own
# branch and skips the other.

Describe 'steps/powershell-modules.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Stateful pwsh stub: functions beat applications in command
        # resolution. Records the re-invoke instead of spawning a child.
        function global:pwsh {
            param([Parameter(ValueFromRemainingArguments)]$rest)
            $global:pwshCalls += ($rest -join ' ')
            $global:LASTEXITCODE = 0
        }
    }

    AfterAll {
        Remove-Item Function:global:pwsh -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $global:pwshCalls = @()
        $global:psModuleCalls = @()
        $global:WindowsSetupDownloadOnly = $false
        $global:WindowsSetupLogPath = Join-Path $TestDrive 'psmodules-step.log'
        if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
    }

    It 'installs every declared module under pwsh 7' {
        if ($PSVersionTable.PSEdition -ne 'Core') {
            Set-ItResult -Skipped -Because 'the native branch only runs under pwsh 7'
            return
        }
        Mock Install-SetupPsModule { $global:psModuleCalls += $Name }

        & (Join-Path $PSScriptRoot '..\steps\powershell-modules.ps1')

        $global:psModuleCalls | Should -Be @(
            'Terminal-Icons', '7Zip4Powershell', 'PSFzf', 'PSTree'
        )
    }

    It 're-invokes itself under pwsh on Windows PowerShell' {
        if ($PSVersionTable.PSEdition -eq 'Core') {
            Set-ItResult -Skipped -Because 'the re-invoke branch only runs on Windows PowerShell'
            return
        }
        Mock Install-SetupPsModule { throw 'the parent must not install directly' }

        & (Join-Path $PSScriptRoot '..\steps\powershell-modules.ps1')

        $global:pwshCalls | Should -HaveCount 1
        $global:pwshCalls[0] | Should -Match '-NoProfile -File .*powershell-modules\.ps1$'
        Should -Invoke Install-SetupPsModule -Exactly -Times 0
    }

    It 'skips in download-only mode without installing or re-invoking' {
        $global:WindowsSetupDownloadOnly = $true
        Mock Install-SetupPsModule { $global:psModuleCalls += $Name }

        & (Join-Path $PSScriptRoot '..\steps\powershell-modules.ps1')

        $log = Get-Content $global:WindowsSetupLogPath -Raw
        $log | Should -Match 'download-only'
        $global:pwshCalls | Should -HaveCount 0
        $global:psModuleCalls | Should -BeNullOrEmpty
    }

    It 'skips in offline mode without installing or re-invoking' {
        $global:WindowsSetupOffline = $true
        Mock Install-SetupPsModule { $global:psModuleCalls += $Name }
        try {
            & (Join-Path $PSScriptRoot '..\steps\powershell-modules.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
        }
        # The offline decision happens before the pwsh re-invoke, so both
        # engines must skip without spawning a child or installing.
        $log = Get-Content $global:WindowsSetupLogPath -Raw
        $log | Should -Match 'WARN {2}offline'
        $global:pwshCalls | Should -HaveCount 0
        $global:psModuleCalls | Should -BeNullOrEmpty
    }
}