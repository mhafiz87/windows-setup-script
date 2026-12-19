# Pester tests for steps/nodejs.ps1 (skip + install paths; no real installs).

Describe 'steps/nodejs.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Stateful fnm stub: functions beat applications in command resolution.
        # Records subcommands; 'default' (no args) reports the configured
        # default, 'default <v>' sets it, 'exec' reports it as the node version.
        function global:fnm {
            param([Parameter(ValueFromRemainingArguments)]$rest)
            if (-not $rest) { return '' }
            $global:fnmCalls += ($rest -join ' ')
            switch ($rest[0]) {
                'list-remote' { return $global:fnmTarget }
                'default' {
                    if ($rest.Count -gt 1) { $global:fnmDefault = $rest[1]; return '' }
                    if ($global:fnmDefault) { return $global:fnmDefault }
                    return ''
                }
                'exec' { if ($global:fnmDefault) { return $global:fnmDefault }; return '' }
                default { return '' }
            }
        }
    }

    AfterAll {
        Remove-Item Function:global:fnm -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $global:fnmCalls = @()
        $global:fnmTarget = 'v26.15.0 (Lithium)'  # fnm appends the codename
        $global:fnmDefault = ''
        $global:LASTEXITCODE = 0
        $global:nodeStepLog = Join-Path $TestDrive 'node-step.log'
        if (Test-Path $global:nodeStepLog) { Remove-Item $global:nodeStepLog -Force }
        $global:WindowsSetupLogPath = $global:nodeStepLog
    }

    It 'skips when the fnm default is already the latest LTS' {
        $global:fnmDefault = 'v26.15.0'

        & (Join-Path $PSScriptRoot '..\steps\nodejs.ps1')

        $log = Get-Content $global:nodeStepLog -Raw
        $log | Should -Match 'nothing to do'
        $log | Should -Match 'node \(fnm context\): v26\.15\.0'
        $global:fnmCalls | Should -Not -Contain 'install v26.15.0'
        $global:fnmCalls | Should -Not -Contain 'default v26.15.0'
    }

    It 'installs the latest LTS and sets it as default when missing' {
        $global:fnmDefault = ''

        & (Join-Path $PSScriptRoot '..\steps\nodejs.ps1')

        $log = Get-Content $global:nodeStepLog -Raw
        $log | Should -Match 'Installing Node\.js v26\.15\.0 via fnm'
        $log | Should -Match 'fnm default set to v26\.15\.0'
        $log | Should -Match 'node \(fnm context\): v26\.15\.0'
        $global:fnmCalls | Should -Contain 'install v26.15.0'
        $global:fnmCalls | Should -Contain 'default v26.15.0'
        $global:fnmCalls | Should -Contain 'exec --using=default -- node --version'
    }

    It 'skips fnm entirely in download-only mode (fnm may not be installed)' {
        $global:WindowsSetupDownloadOnly = $true
        $global:fnmDefault = ''  # would normally install, but download-only skips it
        try {
            & (Join-Path $PSScriptRoot '..\steps\nodejs.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = Get-Content $global:nodeStepLog -Raw
        $log | Should -Match 'download-only'
        # The fnm step skips extracting in download-only mode, so fnm may not
        # even be on PATH here: the step must not invoke fnm at all.
        $global:fnmCalls | Should -HaveCount 0
    }

    It 'skips in offline mode (Node.js comes from the network via fnm)' {
        $global:WindowsSetupOffline = $true
        $global:fnmDefault = ''  # would normally install
        try {
            & (Join-Path $PSScriptRoot '..\steps\nodejs.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
        }
        $log = Get-Content $global:nodeStepLog -Raw
        $log | Should -Match 'WARN {2}offline'
        # Node.js is fetched by fnm from the network: there is nothing to stage
        # for it, so the step must not invoke fnm at all.
        $global:fnmCalls | Should -HaveCount 0
    }
}
