# Pester tests for steps/opencode.ps1 (skip + install paths; no real installs).

Describe 'steps/opencode.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Stateful fnm stub: functions beat applications in command resolution.
        # 'exec ... opencode --version' reports the stubbed installed version;
        # 'exec ... npm install ...' is recorded and simulates a successful
        # install (opencode runs afterwards).
        function global:fnm {
            param([Parameter(ValueFromRemainingArguments)]$rest)
            if (-not $rest) { return '' }
            $global:fnmCalls += ($rest -join ' ')
            $joined = $rest -join ' '
            if ($joined -match 'npm install') {
                $global:opencodeVersionOut = 'opencode v2.5.1'
                return ''
            }
            if ($joined -match 'opencode --version') { return $global:opencodeVersionOut }
            return ''
        }
    }

    AfterAll {
        Remove-Item Function:global:fnm -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $global:fnmCalls = @()
        $global:opencodeVersionOut = ''   # opencode not installed by default
        $global:LASTEXITCODE = 0
        $global:opencodeStepLog = Join-Path $TestDrive 'opencode-step.log'
        if (Test-Path $global:opencodeStepLog) { Remove-Item $global:opencodeStepLog -Force }
        $global:WindowsSetupLogPath = $global:opencodeStepLog
    }

    It 'skips when the installed version is already the latest' {
        $global:opencodeVersionOut = 'opencode v2.5.1'
        Mock Invoke-SetupRequest { [pscustomobject]@{ version = '2.5.1' } }

        & (Join-Path $PSScriptRoot '..\steps\opencode.ps1')

        $log = Get-Content $global:opencodeStepLog -Raw
        $log | Should -Match 'nothing to do'
        $global:fnmCalls | Should -Not -Contain 'exec --using=default -- npm install -g @opencode/cli@2.5.1'
    }

    It 'installs via npm when OpenCode is missing' {
        Mock Invoke-SetupRequest { [pscustomobject]@{ version = '2.5.1' } }

        & (Join-Path $PSScriptRoot '..\steps\opencode.ps1')

        $log = Get-Content $global:opencodeStepLog -Raw
        $log | Should -Match 'Installing @opencode/cli@2\.5\.1 via npm'
        $log | Should -Match 'opencode \(fnm context\): 2\.5\.1'
        $global:fnmCalls | Should -Contain 'exec --using=default -- npm install -g @opencode/cli@2.5.1'
    }

    It 'upgrades when the installed version is older' {
        $global:opencodeVersionOut = 'opencode v2.4.0'
        Mock Invoke-SetupRequest { [pscustomobject]@{ version = '2.5.1' } }

        & (Join-Path $PSScriptRoot '..\steps\opencode.ps1')

        $log = Get-Content $global:opencodeStepLog -Raw
        $log | Should -Match 'older than 2\.5\.1 - upgrading'
        $global:fnmCalls | Should -Contain 'exec --using=default -- npm install -g @opencode/cli@2.5.1'
    }

    It 'skips fnm entirely in download-only mode (fnm may not be installed)' {
        $global:WindowsSetupDownloadOnly = $true
        # Kept hermetic even though the fixed step returns before the lookup:
        # an unused mock is harmless, a real registry call in a test is not.
        Mock Invoke-SetupRequest { [pscustomobject]@{ version = '2.5.1' } }
        try {
            & (Join-Path $PSScriptRoot '..\steps\opencode.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = Get-Content $global:opencodeStepLog -Raw
        $log | Should -Match 'download-only'
        # The fnm step skips extracting in download-only mode, so fnm may not
        # even be on PATH here: the step must not invoke fnm at all.
        $global:fnmCalls | Should -HaveCount 0
    }

    It 'throws when nothing is installed and the registry lookup fails' {
        Mock Invoke-SetupRequest { throw 'registry unreachable' }

        { & (Join-Path $PSScriptRoot '..\steps\opencode.ps1') } | Should -Throw '*Cannot proceed*'
    }

    It 'keeps the installed version when the registry lookup fails' {
        $global:opencodeVersionOut = 'opencode v2.4.0'
        Mock Invoke-SetupRequest { throw 'registry unreachable' }

        & (Join-Path $PSScriptRoot '..\steps\opencode.ps1')

        $log = Get-Content $global:opencodeStepLog -Raw
        $log | Should -Match 'Registry lookup failed'
        $global:fnmCalls | Should -Not -Contain 'exec --using=default -- npm install -g @opencode/cli@2.5.1'
    }

    It 'flags an OpenCode that resolves on PATH outside fnm management' {
        $global:opencodeVersionOut = 'opencode v2.5.1'
        Mock Invoke-SetupRequest { [pscustomobject]@{ version = '2.5.1' } }
        # One unfiltered mock: a ParameterFilter'd mock rejects non-matching
        # calls instead of falling through to the real command, and the step
        # asks for both fnm (guard) and opencode (coexistence flag).
        Mock Get-Command {
            if ($Name -eq 'opencode') {
                return [pscustomobject]@{ Source = 'C:\Users\test\AppData\Roaming\npm\opencode.ps1' }
            }
            return [pscustomobject]@{ Source = 'C:\fnm\fnm.exe' }
        }

        & (Join-Path $PSScriptRoot '..\steps\opencode.ps1')

        $log = Get-Content $global:opencodeStepLog -Raw
        $log | Should -Match 'already resolves on PATH'
    }

    It 'skips in offline mode (OpenCode comes from the network via npm)' {
        $global:WindowsSetupOffline = $true
        # Kept hermetic even though the fixed step returns before the lookup:
        # an unused mock is harmless, a real registry call in a test is not.
        Mock Invoke-SetupRequest { throw 'offline must not hit the registry' }
        try {
            & (Join-Path $PSScriptRoot '..\steps\opencode.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
        }
        $log = Get-Content $global:opencodeStepLog -Raw
        $log | Should -Match 'WARN {2}offline'
        $global:fnmCalls | Should -HaveCount 0
    }
}
