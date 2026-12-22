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
        # Dot-source the lib so its functions can be mocked regardless of which
        # test file happened to run first.
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Running the orchestrator creates a real log file (Initialize-SetupLog
        # derives its path from the repo, not TestDrive). Snapshot what exists
        # so AfterAll deletes only what these tests created.
        $script:preExistingLogs = @(Get-ChildItem $script:logDir -Filter *.log -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName)
        # Step names parsed from setup.ps1 itself so the list never drifts; the
        # class excludes backslashes so the 'steps\lib\common.ps1' dot-source
        # line does not match.
        $script:stepNames = @([regex]::Matches((Get-Content $script:setupPs1 -Raw), "'steps\\([^'\\]+)\.ps1'") |
            ForEach-Object { $_.Groups[1].Value })
        if ($script:stepNames.Count -eq 0) { throw 'Failed to parse step names from setup.ps1.' }
        # Hermetic manifest: never read or write the repo's real setup\staged.json
        # (machines that ran setup for real have one; the tests must neither
        # depend on it nor touch it).
        $global:WindowsSetupTestManifestPath = Join-Path $TestDrive 'staged.json'
        Mock Get-StagedManifestPath { $global:WindowsSetupTestManifestPath }
    }

    AfterAll {
        Get-ChildItem $script:logDir -Filter *.log -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notin $script:preExistingLogs } |
            Remove-Item
        Remove-Item Variable:global:WindowsSetupTestManifestPath -ErrorAction SilentlyContinue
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
        $global:WindowsSetupOffline = $false
        $global:WindowsSetupSkipStep = $false
        $global:WindowsSetupStagedIndex = $null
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

        # $script:stepNames (parsed in BeforeAll) excludes every step: the run
        # proves flag handling without installing/downloading.
        & $script:setupPs1 -DownloadOnly -Exclude $script:stepNames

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

    It 'rejects -Offline together with -DownloadOnly' {
        & $script:setupPs1 -Offline -DownloadOnly
        $LASTEXITCODE | Should -Be 1
        Get-Content $global:WindowsSetupLogPath -Raw | Should -Match '-Offline installs from staged installers'
    }

    It 'logs offline mode and completes when every step is excluded' {
        & $script:setupPs1 -Offline -Exclude $script:stepNames
        $global:WindowsSetupOffline | Should -BeTrue
        $log = Get-Content $global:WindowsSetupLogPath -Raw
        $log | Should -Match 'Offline mode'
        $log | Should -Match 'Setup complete'
    }

    It 'does not refresh the session PATH when every step is excluded' {
        # The hook sits after the exclusion check: a run that executes no step
        # must not touch PATH (or log a refresh).
        Mock Sync-SessionPath { }
        & $script:setupPs1 -DownloadOnly -Exclude $script:stepNames
        Should -Invoke Sync-SessionPath -Exactly -Times 0
    }

    It 'writes the staged index after a normal run but never when offline' {
        Mock Write-StagedIndex { }
        & $script:setupPs1 -Exclude $script:stepNames
        & $script:setupPs1 -Offline -Exclude $script:stepNames
        Should -Invoke Write-StagedIndex -Exactly -Times 1
    }

    It 'prunes the cache for every staged key after a normal run but never when offline' {
        Mock Write-StagedIndex { }
        Mock Clear-SetupCache { }
        # Two staged entries as a resolved run would leave behind; Read-StagedIndex
        # is mocked so the run loads them instead of the (absent) test manifest.
        Mock Read-StagedIndex {
            $global:WindowsSetupStagedIndex = [ordered]@{
                'fake/repo'  = [pscustomobject]@{ key = 'fake/repo';  tag = 'v1.0.0'; assetName = 'a.zip'; url = 'u' }
                'fake/other' = [pscustomobject]@{ key = 'fake/other'; tag = 'v2.0.0'; assetName = 'b.zip'; url = 'u' }
            }
        }

        & $script:setupPs1 -DownloadOnly -Exclude $script:stepNames
        Should -Invoke Clear-SetupCache -Exactly -Times 2  # once per staged key

        & $script:setupPs1 -Offline -Exclude $script:stepNames
        Should -Invoke Clear-SetupCache -Exactly -Times 2  # offline never prunes
    }
}
