# Pester tests for setup.ps1's per-run state: the flag globals must reflect
# THIS run's switches even when a previous run leaked state into the session,
# and a run must initialize its own log instead of appending to one a previous
# run left behind. The orchestrator is only exercised through paths that run
# zero steps (-Force early exit, or every step excluded), so nothing installs
# or downloads.

Describe 'setup.ps1' {
    BeforeAll {
        $script:setupPs1 = Join-Path $PSScriptRoot '..\setup.ps1'
        $script:repoRoot = Split-Path $PSScriptRoot -Parent
        $script:logDir = Join-Path $script:repoRoot 'setup\logs'
        # Running the orchestrator creates a real log file (Initialize-SetupLog
        # derives its path from the repo, not TestDrive). Snapshot what exists
        # so AfterAll deletes only what these tests created.
        $script:preExistingLogs = @(Get-ChildItem $script:logDir -Filter *.log -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName)
    }

    AfterAll {
        Get-ChildItem $script:logDir -Filter *.log -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notin $script:preExistingLogs } |
            Remove-Item
    }

    BeforeEach {
        # Leak state as a previous run in this same PowerShell session would:
        # -DownloadOnly -Force sets both globals, and nothing else clears them.
        $global:WindowsSetupDownloadOnly = $true
        $global:WindowsSetupForceDownload = $true
    }

    AfterEach {
        # Never leak run state into the next test (or the next test file).
        $global:WindowsSetupDownloadOnly = $false
        $global:WindowsSetupForceDownload = $false
        $global:WindowsSetupLogInitialized = $false
        $global:WindowsSetupLogPath = $null
    }

    It 'resets flag globals leaked by a previous run in the same session' {
        # -Force without -DownloadOnly exits 1 early (WARN + exit) - after the
        # flag initialization at the top of setup.ps1 has run, before any step.
        & $script:setupPs1 -Force
        $LASTEXITCODE | Should -Be 1
        # -DownloadOnly was NOT passed: the leaked flag must be gone...
        $global:WindowsSetupDownloadOnly | Should -BeFalse
        # ...while -Force WAS passed: the globals mirror THIS run's switches.
        $global:WindowsSetupForceDownload | Should -BeTrue
    }

    It 'initializes its own log instead of appending to the session''s existing one' {
        # Simulate a previous run having initialized logging (the state a
        # -DownloadOnly run earlier in the session would leave behind).
        $sentinel = Join-Path $TestDrive 'stale-session.log'
        Set-Content -Path $sentinel -Value 'previous run'
        $global:WindowsSetupLogInitialized = $true
        $global:WindowsSetupLogPath = $sentinel

        # Derive exclusions from setup.ps1's own step list so every step is
        # skipped: the run proves flag handling without installing/downloading.
        # The class excludes backslashes so the 'steps\lib\common.ps1'
        # dot-source line does not match.
        $text = Get-Content $script:setupPs1 -Raw
        $names = @([regex]::Matches($text, "'steps\\([^'\\]+)\.ps1'") |
            ForEach-Object { $_.Groups[1].Value })
        if ($names.Count -eq 0) { throw 'Failed to parse step names from setup.ps1.' }

        & $script:setupPs1 -DownloadOnly -Exclude $names

        # The run must not log to the stale session file...
        Get-Content $sentinel -Raw | Should -Not -Match 'Download-only mode'
        # ...it initializes its own log under setup\logs, and the globals
        # mirror this run's switches (-DownloadOnly passed, -Force not).
        (Split-Path $global:WindowsSetupLogPath) | Should -Be $script:logDir
        Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'Download-only mode'
        $global:WindowsSetupDownloadOnly | Should -BeTrue
        $global:WindowsSetupForceDownload | Should -BeFalse
    }

    It 'logs the unknown -Exclude names and exits 1 instead of throwing' {
        # A typo'd -Exclude threw uncaught: the trace hit the console but
        # setup\logs only recorded 'Setup log started.'. Log it, then exit 1.
        { & $script:setupPs1 -Exclude 'definitely-not-a-step' } | Should -Not -Throw
        $LASTEXITCODE | Should -Be 1
        Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'Unknown app'
    }
}
