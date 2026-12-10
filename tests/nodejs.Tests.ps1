# Pester tests for steps/nodejs.ps1 (skip + upgrade paths; no real installs).

Describe 'steps/nodejs.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Stub node/npm: functions beat applications in command resolution.
        # The node stub reports the installed version on the first call and the
        # post-upgrade version afterwards, like a real MSI replacement.
        function global:node {
            param([Parameter(ValueFromRemainingArguments)]$rest)
            $global:nodeCalls++
            if ($global:nodeCalls -le 1) { return "v$($global:nodeInstalledVersion)" }
            return "v$($global:nodeTargetVersion)"
        }
        function global:npm {
            param([Parameter(ValueFromRemainingArguments)]$rest)
            return '11.21.3 (test)'
        }

        # Fake index.json: a prerelease leads, the LTS entry is middle,
        # and an older non-LTS entry trails - exercises the filtering.
        function Get-FakeNodeIndex {
            @(
                [pscustomobject]@{ version = 'v27.0.0-alpha.0.1.0'; lts = $false; files = @('win-x64-msi') },
                [pscustomobject]@{ version = 'v26.15.0'; lts = 'Lithium'; files = @('win-x64-msi', 'win-arm64-msi', 'win-x64-zip') },
                [pscustomobject]@{ version = 'v24.22.0'; lts = $false; files = @('win-x64-msi') }
            )
        }
    }

    AfterAll {
        Remove-Item Function:global:node -ErrorAction SilentlyContinue
        Remove-Item Function:global:npm -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $global:nodeCalls = 0
        $global:nodeInstalledVersion = '26.15.0'
        $global:nodeTargetVersion = '26.15.0'
        $global:capturedMsiArgs = $null
        $global:nodeStepLog = Join-Path $TestDrive 'node-step.log'
        if (Test-Path $global:nodeStepLog) { Remove-Item $global:nodeStepLog -Force }
        $global:WindowsSetupLogPath = $global:nodeStepLog
    }

    It 'skips when node is at the latest LTS' {
        Mock Invoke-RestMethod { Get-FakeNodeIndex }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Start-Process { throw 'install must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\nodejs.ps1')

        $log = Get-Content $global:nodeStepLog -Raw
        $log | Should -Match 'Resolved LTS release: v26\.15\.0'
        $log | Should -Match 'nothing to do'
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Start-Process -Exactly -Times 0
    }

    It 'upgrades to the latest LTS when node is older' {
        $global:nodeInstalledVersion = '24.22.0'
        Mock Invoke-RestMethod { Get-FakeNodeIndex }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        Mock Start-Process {
            param($FilePath, $ArgumentList, $Verb, $Wait, $PassThru)
            $global:capturedMsiArgs = $ArgumentList
            [pscustomobject]@{ ExitCode = 0 }
        }

        & (Join-Path $PSScriptRoot '..\steps\nodejs.ps1')

        $log = Get-Content $global:nodeStepLog -Raw
        $log | Should -Match 'upgrading'
        $log | Should -Match 'Downloading v26\.15\.0'
        $log | Should -Match 'node: v26\.15\.0'
        $global:capturedMsiArgs | Should -Match '/quiet'
        $global:capturedMsiArgs | Should -Match 'node-v26\.15\.0'
    }
}
