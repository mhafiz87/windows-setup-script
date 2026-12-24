# Pester tests for steps/lib/common.ps1 helpers.

# Stands in for the exception shape both shells expose on rate limits:
# Exception.Response.Headers['Retry-After'] (WebException in 5.1,
# HttpResponseException in 7).
class RateLimitException : System.Exception {
    [object]$Response

    # The explicit constructor is required: PowerShell classes do not inherit
    # base-class constructors, so ::new('msg') would fail without it.
    RateLimitException([string]$message) : base($message) { }
}

Describe 'steps/lib/common.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true
    }

    Describe 'Write-Log' {
        It 'writes a formatted line to the log file' {
            $log = Join-Path $TestDrive 'writelog.log'
            $global:WindowsSetupLogPath = $log
            Write-Log -Message 'hello world'
            Get-Content $log -Raw | Should -Match '\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] INFO {2}hello world'
        }

        It 'records WARN and ERROR levels' {
            $log = Join-Path $TestDrive 'levels.log'
            $global:WindowsSetupLogPath = $log
            Write-Log -Level WARN -Message 'careful'
            Write-Log -Level ERROR -Message 'broken'
            $content = Get-Content $log -Raw
            $content | Should -Match 'WARN {2}careful'
            $content | Should -Match 'ERROR broken'
        }

        It 'rejects unknown levels' {
            { Write-Log -Message 'x' -Level 'BOGUS' } | Should -Throw
        }

        It 'preserves non-ASCII characters in the trace' {
            # Logged paths carry usernames with diacritics; ASCII encoding
            # would turn them into '?' and lose the trace's value. Built with
            # [char] so the test itself stays encoding-independent.
            $eacute = [char]0x00E9
            $log = Join-Path $TestDrive 'unicode.log'
            $global:WindowsSetupLogPath = $log
            Write-Log -Message "Installed to C:\Users\Jos$eacute\.local\bin"
            [System.IO.File]::ReadAllText($log) | Should -Match "Jos$eacute"
        }
    }

    Describe 'Initialize-SetupLog' {
        It 'gives a same-second run its own file instead of appending to the claimed one' {
            # Initialize-SetupLog derives the log dir from the repo, not TestDrive:
            # snapshot what exists so cleanup only removes what this test creates.
            # common.ps1 sits two levels down (steps\lib); this test file sits one
            # level down (tests), so the repo root is one Split-Path up.
            $repoRoot = Split-Path $PSScriptRoot -Parent
            $logDir = Join-Path $repoRoot 'setup\logs'
            $preExisting = @(Get-ChildItem $logDir -Filter *.log -ErrorAction SilentlyContinue |
                Select-Object -ExpandProperty FullName)
            # Sibling Describes rely on whatever log path the Write-Log tests left
            # behind, so restore the pre-test value instead of nulling it.
            $prevPath = $global:WindowsSetupLogPath

            # Pin the clock so the collision is deterministic, not a race with
            # the second hand.
            $fixed = [datetime]'2026-12-19 10:00:00'
            Mock Get-Date {
                param([string]$Format)
                if ($Format) { return $fixed.ToString($Format) }
                return $fixed
            }

            # An earlier run in the same second already claimed the base name.
            $stamp = $fixed.ToString('yyyyMMdd-HHmmss')
            $claimed = Join-Path $logDir "setup-$stamp.log"
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
            Set-Content -Path $claimed -Value 'earlier run'

            try {
                $global:WindowsSetupLogInitialized = $false
                Initialize-SetupLog
                $global:WindowsSetupLogPath | Should -Be (Join-Path $logDir "setup-$stamp-1.log")
                # The claimed file must not gain this run's lines.
                Get-Content $claimed -Raw | Should -Not -Match 'Setup log started'
            } finally {
                $global:WindowsSetupLogInitialized = $true
                $global:WindowsSetupLogPath = $prevPath
                Remove-Item $claimed -Force -ErrorAction SilentlyContinue
                Get-ChildItem $logDir -Filter *.log -ErrorAction SilentlyContinue |
                    Where-Object { $_.FullName -notin $preExisting } |
                    Remove-Item
            }
        }
    }

    Describe 'Read-Setting' {
        It 'returns the default on empty input' {
            Mock Read-Host { '' }
            Read-Setting -Label 'x' -Default $true | Should -BeTrue
            Read-Setting -Label 'x' -Default $false | Should -BeFalse
        }

        It 'accepts y/yes case-insensitively' {
            Mock Read-Host { 'YES' }
            Read-Setting -Label 'x' -Default $false | Should -BeTrue
        }

        It 'accepts n/no' {
            Mock Read-Host { 'no' }
            Read-Setting -Label 'x' -Default $true | Should -BeFalse
        }

        It 're-prompts on invalid input' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue('maybe')
            $queue.Enqueue('y')
            Mock Read-Host { $queue.Dequeue() }
            Read-Setting -Label 'x' -Default $false | Should -BeTrue
            Should -Invoke Read-Host -Exactly -Times 2
        }
    }

    Describe 'Read-Choice' {
        It 'returns the default option on empty input' {
            Mock Read-Host { '' }
            Read-Choice -Label 'branch' -Options @('main', 'master') -DefaultIndex 0 | Should -Be 'main'
        }

        It 'returns the option selected by number' {
            Mock Read-Host { '2' }
            Read-Choice -Label 'branch' -Options @('main', 'master') -DefaultIndex 0 | Should -Be 'master'
        }

        It 're-prompts on out-of-range or invalid input' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue('9')
            $queue.Enqueue('x')
            $queue.Enqueue('2')
            Mock Read-Host { $queue.Dequeue() }
            Read-Choice -Label 'branch' -Options @('main', 'master') -DefaultIndex 0 | Should -Be 'master'
            Should -Invoke Read-Host -Exactly -Times 3
        }
    }

    Describe 'Show-ExcludeMenu' {
        # The console seams are mocked: [Console]::ReadKey blocks on redirected
        # input and [Console]::CursorTop throws on redirected output (CI pipes
        # both), so tests script keys through Read-ConsoleKey and stub out
        # Write-ExcludeMenu rendering. The menu only reads .Key off each key,
        # so queued stubs carry just that.
        It 'returns the item toggled with Space' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::DownArrow })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Spacebar })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Enter })
            Mock Read-ConsoleKey { $queue.Dequeue() }
            Mock Write-ExcludeMenu { 0 }

            Show-ExcludeMenu -Items @('a', 'b', 'c') | Should -Be 'b'
        }

        It 'keeps every toggled item in list order' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::DownArrow })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Spacebar })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::DownArrow })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Spacebar })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Enter })
            Mock Read-ConsoleKey { $queue.Dequeue() }
            Mock Write-ExcludeMenu { 0 }

            $result = Show-ExcludeMenu -Items @('a', 'b', 'c')
            $result.Count | Should -Be 2
            $result[0] | Should -Be 'b'
            $result[1] | Should -Be 'c'
        }

        It 'clamps Up at the first item instead of wrapping' {
            # Without clamping, cursor -1 would toggle the last item.
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::UpArrow })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Spacebar })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Enter })
            Mock Read-ConsoleKey { $queue.Dequeue() }
            Mock Write-ExcludeMenu { 0 }

            Show-ExcludeMenu -Items @('a', 'b', 'c') | Should -Be 'a'
        }

        It 'clamps Down at the last item instead of wrapping' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::DownArrow })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::DownArrow })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::DownArrow })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::DownArrow })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Spacebar })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Enter })
            Mock Read-ConsoleKey { $queue.Dequeue() }
            Mock Write-ExcludeMenu { 0 }

            Show-ExcludeMenu -Items @('a', 'b', 'c') | Should -Be 'c'
        }

        It 'throws on Escape so a cancel cannot fall through to a full setup' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Escape })
            Mock Read-ConsoleKey { $queue.Dequeue() }
            Mock Write-ExcludeMenu { 0 }

            { Show-ExcludeMenu -Items @('a', 'b') } | Should -Throw '*cancelled*'
        }

        It 'ignores keys it does not handle' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Q })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Spacebar })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Enter })
            Mock Read-ConsoleKey { $queue.Dequeue() }
            Mock Write-ExcludeMenu { 0 }

            Show-ExcludeMenu -Items @('a', 'b') | Should -Be 'a'
        }

        It 'returns nothing when Enter confirms without toggles' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Enter })
            Mock Read-ConsoleKey { $queue.Dequeue() }
            Mock Write-ExcludeMenu { 0 }

            Show-ExcludeMenu -Items @('a', 'b') | Should -BeNullOrEmpty
        }

        It 'selects everything when A is pressed with nothing selected' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::A })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Enter })
            Mock Read-ConsoleKey { $queue.Dequeue() }
            Mock Write-ExcludeMenu { 0 }

            $result = Show-ExcludeMenu -Items @('a', 'b', 'c')
            $result.Count | Should -Be 3
            $result[0] | Should -Be 'a'
            $result[2] | Should -Be 'c'
        }

        It 'selects everything when A is pressed with some selected' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Spacebar })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::A })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Enter })
            Mock Read-ConsoleKey { $queue.Dequeue() }
            Mock Write-ExcludeMenu { 0 }

            $result = Show-ExcludeMenu -Items @('a', 'b', 'c')
            $result.Count | Should -Be 3
        }

        It 'unselects everything when A is pressed with all selected' {
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::A })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::A })
            $queue.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Enter })
            Mock Read-ConsoleKey { $queue.Dequeue() }
            Mock Write-ExcludeMenu { 0 }

            Show-ExcludeMenu -Items @('a', 'b', 'c') | Should -BeNullOrEmpty
        }
    }

    Describe 'Resolve-Exclusion' {
        It 'passes requested names through and filters blanks' {
            $result = Resolve-Exclusion -KnownNames @('git', 'vlc') -Requested @('git', '', '  ')
            $result.Cancelled | Should -BeFalse
            $result.Excluded | Should -Be 'git'
        }

        It 'splits comma- and space-separated names within one value' {
            # -File hands '-Exclude git,vscode' over as one argument; the
            # README promises comma- or space-separated names either way.
            $result = Resolve-Exclusion -KnownNames @('git', 'vscode', 'jq') -Requested @('git,vscode', ' jq ')
            $result.Cancelled | Should -BeFalse
            $result.Excluded.Count | Should -Be 3
            $result.Excluded[0] | Should -Be 'git'
            $result.Excluded[1] | Should -Be 'vscode'
            $result.Excluded[2] | Should -Be 'jq'
            { Resolve-Exclusion -KnownNames @('git') -Requested 'git,bogus' } |
                Should -Throw '*Unknown app(s)*'
        }

        It 'throws on unknown names' {
            { Resolve-Exclusion -KnownNames @('git') -Requested @('bogus') } |
                Should -Throw '*Unknown app(s)*'
        }

        It 'merges the menu selection with requested names' {
            Mock Show-ExcludeMenu { @('vlc') }
            $result = Resolve-Exclusion -KnownNames @('git', 'vlc') -Requested @('git') -Menu
            $result.Cancelled | Should -BeFalse
            $result.Excluded.Count | Should -Be 2
            $result.Excluded[0] | Should -Be 'git'
            $result.Excluded[1] | Should -Be 'vlc'
        }

        It 'reports a menu cancel instead of throwing' {
            Mock Show-ExcludeMenu { throw 'Exclusion menu cancelled.' }
            $result = Resolve-Exclusion -KnownNames @('git') -Menu
            $result.Cancelled | Should -BeTrue
            $result.Excluded.Count | Should -Be 0
        }

        It 're-throws unexpected menu errors' {
            Mock Show-ExcludeMenu { throw 'boom' }
            { Resolve-Exclusion -KnownNames @('git') -Menu } | Should -Throw 'boom'
        }
    }

    Describe 'Invoke-SetupDownload' {
        It 'retries a failed download and succeeds on a later attempt' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'download.log'
            Mock Test-Path { return $false }  # nothing cached
            Mock New-Item { }
            Mock Move-Item { }
            Mock Start-Sleep { }
            $global:downloadAttempts = 0
            Mock Invoke-WebRequest {
                $global:downloadAttempts++
                if ($global:downloadAttempts -eq 1) { throw 'connection reset' }
            }

            Invoke-SetupDownload -Url 'https://example.invalid/x.zip' -DestinationPath (Join-Path $TestDrive 'x.zip')

            Should -Invoke Invoke-WebRequest -Exactly -Times 2
            Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'Download attempt 1 failed, retrying'
        }

        It 'passes a timeout so a hung mirror cannot stall the run' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'download-timeout.log'
            Mock Test-Path { return $false }  # nothing cached
            Mock New-Item { }
            Mock Move-Item { }
            Mock Invoke-WebRequest { }

            Invoke-SetupDownload -Url 'https://example.invalid/x.zip' -DestinationPath (Join-Path $TestDrive 'x.zip')

            Should -Invoke Invoke-WebRequest -ParameterFilter { $TimeoutSec -gt 0 }
        }

        It 'rejects a download shorter than the declared length' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'download-truncated.log'
            Mock Test-Path { return $false }  # nothing cached
            Mock New-Item { }
            Mock Move-Item { }
            Mock Start-Sleep { }
            # 5.1 accepts a body that ends early, so the helper compares sizes.
            Mock Invoke-WebRequest {
                param($OutFile)
                Set-Content -Path $OutFile -Value 'short' -NoNewline  # 5 bytes
                [pscustomobject]@{ Headers = @{ 'Content-Length' = '100' } }
            }

            { Invoke-SetupDownload -Url 'https://example.invalid/x.zip' -DestinationPath (Join-Path $TestDrive 'x.zip') } | Should -Throw
            Should -Invoke Invoke-WebRequest -Exactly -Times 3  # retried, then gave up
            Should -Invoke Move-Item -Exactly -Times 0          # never cached
        }

        It 'accepts a download that matches the declared length' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'download-complete.log'
            Mock Test-Path { return $false }  # nothing cached
            Mock New-Item { }
            Mock Move-Item { }
            Mock Invoke-WebRequest {
                param($OutFile)
                Set-Content -Path $OutFile -Value '12345' -NoNewline
                [pscustomobject]@{ Headers = @{ 'Content-Length' = '5' } }
            }

            Invoke-SetupDownload -Url 'https://example.invalid/x.zip' -DestinationPath (Join-Path $TestDrive 'x.zip')

            Should -Invoke Move-Item -Exactly -Times 1
        }

        It 'skips the download when the file is already cached' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'download-cached.log'
            Mock Test-Path { return $true }
            Mock Invoke-WebRequest { throw 'cached file must not be re-downloaded' }

            Invoke-SetupDownload -Url 'https://example.invalid/x.zip' -DestinationPath (Join-Path $TestDrive 'x.zip')

            Should -Invoke Invoke-WebRequest -Exactly -Times 0
            Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'Using cached installer: x.zip'
        }

        It 'offline mode raises the skip sentinel when the staged file is missing' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'download-offline.log'
            $global:WindowsSetupOffline = $true
            $global:WindowsSetupSkipStep = $false
            Mock Test-Path { return $false }  # the staged file was not copied over
            Mock Start-Sleep { }
            Mock Invoke-WebRequest { throw 'offline must never reach the network' }
            try {
                { Invoke-SetupDownload -Url 'https://example.invalid/x.zip' -DestinationPath (Join-Path $TestDrive 'x.zip') } |
                    Should -Throw '*was not staged*'
                $global:WindowsSetupSkipStep | Should -BeTrue
                Should -Invoke Invoke-WebRequest -Exactly -Times 0
            } finally {
                $global:WindowsSetupOffline = $false
                $global:WindowsSetupSkipStep = $false
            }
        }

        It 'offline mode still uses a staged file that is present' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'download-offline-cached.log'
            $global:WindowsSetupOffline = $true
            Mock Test-Path { return $true }  # the staged file was copied over
            Mock Invoke-WebRequest { throw 'a staged file must not be re-downloaded' }
            try {
                Invoke-SetupDownload -Url 'https://example.invalid/x.zip' -DestinationPath (Join-Path $TestDrive 'x.zip')
                Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'Using cached installer: x.zip'
                Should -Invoke Invoke-WebRequest -Exactly -Times 0
            } finally {
                $global:WindowsSetupOffline = $false
            }
        }

        It 'version-keys the cache leaf when the asset name carries no version' {
            # uv/fnm-style asset names have no version; without the key every
            # later run would reuse the first download forever. The callers
            # resolve the leaf with Get-SetupCacheLeaf and hand the download
            # the final path, so the file lands exactly where they read it.
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'download-versionkey.log'
            $versionedLeaf = Get-SetupCacheLeaf -Leaf 'tool.zip' -VersionKey '1.2.3'
            Mock Test-Path { return $false }
            Mock New-Item { }
            Mock Move-Item { }
            Mock Invoke-WebRequest {
                param($OutFile)
                Set-Content -Path $OutFile -Value '12345' -NoNewline
                [pscustomobject]@{ Headers = @{ 'Content-Length' = '5' } }
            }

            Invoke-SetupDownload -Url 'https://example.invalid/tool.zip' `
                -DestinationPath (Join-Path $TestDrive $versionedLeaf)

            Should -Invoke Move-Item -Exactly -Times 1 -ParameterFilter { $Destination -like '*1.2.3-tool.zip' }
            Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'Downloaded 1\.2\.3-tool\.zip'
        }

        It 'writes the file exactly at the destination the caller gave' {
            # The download must not rewrite the path behind the caller's back:
            # extraction and copy read the caller's variable afterwards.
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'download-exactpath.log'
            Mock Test-Path { return $false }
            Mock New-Item { }
            Mock Move-Item { }
            Mock Invoke-WebRequest {
                param($OutFile)
                Set-Content -Path $OutFile -Value '12345' -NoNewline
                [pscustomobject]@{ Headers = @{ 'Content-Length' = '5' } }
            }

            Invoke-SetupDownload -Url 'https://example.invalid/tool.zip' `
                -DestinationPath (Join-Path $TestDrive 'tool.zip')

            Should -Invoke Move-Item -Exactly -Times 1 -ParameterFilter { $Destination -like '*\tool.zip' }
        }

        It 'caps the inter-chunk stall on PowerShell 7.4+' -Skip:($PSVersionTable.PSVersion -lt [version]'7.4') {
            # A connection that accepts then stalls mid-download would hang the
            # run forever on pwsh 7 without it; 5.1 relies on ReadWriteTimeout,
            # where the parameter does not exist.
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'download-optimeout.log'
            Mock Test-Path { return $false }  # nothing cached
            Mock New-Item { }
            Mock Move-Item { }
            Mock Invoke-WebRequest { }

            Invoke-SetupDownload -Url 'https://example.invalid/x.zip' -DestinationPath (Join-Path $TestDrive 'x.zip')

            Should -Invoke Invoke-WebRequest -ParameterFilter { $OperationTimeoutSeconds -eq 60 }
        }
    }

    Describe 'Get-SetupCacheLeaf' {
        It 'prefixes the version when the leaf does not carry it' {
            Get-SetupCacheLeaf -Leaf 'jq-windows-amd64.exe' -VersionKey '1.8.2' |
                Should -Be '1.8.2-jq-windows-amd64.exe'
        }

        It 'keeps the leaf as-is when it already carries the version' {
            Get-SetupCacheLeaf -Leaf 'Fake-2.0.0-64-bit.exe' -VersionKey '2.0.0' |
                Should -Be 'Fake-2.0.0-64-bit.exe'
        }

        It 'returns the leaf unchanged without a version key' {
            Get-SetupCacheLeaf -Leaf '7z2606-x64.msi' | Should -Be '7z2606-x64.msi'
        }
    }

    Describe 'Staged manifest' {
        BeforeEach {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupSkipStep = $false
            $global:WindowsSetupStagedIndex = $null
        }
        AfterEach {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupSkipStep = $false
            $global:WindowsSetupStagedIndex = $null
        }

        It 'round-trips entries through staged.json' {
            Mock Get-StagedManifestPath { Join-Path $TestDrive 'staged.json' }
            Register-StagedEntry -Key 'fake/repo' -Tag 'v1.0.0' -AssetName 'Fake-1.0.0.exe' -Url 'https://example.invalid/1'
            Write-StagedIndex
            $global:WindowsSetupStagedIndex = $null
            Read-StagedIndex
            $global:WindowsSetupStagedIndex.Count | Should -Be 1
            $entry = Get-StagedEntry -Key 'fake/repo'
            $entry.tag | Should -Be 'v1.0.0'
            $entry.assetName | Should -Be 'Fake-1.0.0.exe'
            $entry.url | Should -Be 'https://example.invalid/1'
        }

        It 'round-trips multiple entries through staged.json' {
            # Regression (5.1): a multi-element manifest is a JSON array there,
            # and ConvertFrom-Json emits it as one pipeline object - @(pipeline)
            # nested it into a single array-keyed entry, corrupting the next
            # write. A single-entry manifest is a bare object and never hits it.
            Mock Get-StagedManifestPath { Join-Path $TestDrive 'staged-multi.json' }
            Register-StagedEntry -Key 'fake/repo' -Tag 'v1.0.0' -AssetName 'Fake-1.0.0.exe' -Url 'https://example.invalid/1'
            Register-StagedEntry -Key 'fake/other' -Tag 'v2.0.0' -AssetName 'Other-2.0.0.exe' -Url 'https://example.invalid/2'
            Write-StagedIndex
            $global:WindowsSetupStagedIndex = $null
            Read-StagedIndex
            $global:WindowsSetupStagedIndex.Count | Should -Be 2
            (Get-StagedEntry -Key 'fake/repo').tag | Should -Be 'v1.0.0'
            (Get-StagedEntry -Key 'fake/other').tag | Should -Be 'v2.0.0'
        }

        It 'upserts by key instead of duplicating' {
            Register-StagedEntry -Key 'fake/repo' -Tag 'v1' -AssetName 'a.exe' -Url 'https://example.invalid/1'
            Register-StagedEntry -Key 'fake/repo' -Tag 'v2' -AssetName 'b.exe' -Url 'https://example.invalid/2'
            $global:WindowsSetupStagedIndex.Count | Should -Be 1
            (Get-StagedEntry -Key 'fake/repo').tag | Should -Be 'v2'
        }

        It 'starts empty when no manifest exists' {
            Mock Get-StagedManifestPath { Join-Path $TestDrive 'absent.json' }
            Read-StagedIndex
            $global:WindowsSetupStagedIndex.Count | Should -Be 0
            Get-StagedEntry -Key 'nope' | Should -BeNull
        }

        It 'degrades to empty with a warning when the manifest is corrupt' {
            $corrupt = Join-Path $TestDrive 'corrupt.json'
            Mock Get-StagedManifestPath { $corrupt }
            Set-Content -Path $corrupt -Value '{not json'
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'manifest-corrupt.log'
            Read-StagedIndex
            $global:WindowsSetupStagedIndex.Count | Should -Be 0
            Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'unreadable'
        }

        It 'skips writing when the index is empty' {
            Mock Get-StagedManifestPath { Join-Path $TestDrive 'never-written.json' }
            Write-StagedIndex
            Test-Path (Join-Path $TestDrive 'never-written.json') | Should -BeFalse
        }

        It 'Test-SkipSentinel fires once per sentinel while offline' {
            $global:WindowsSetupOffline = $true
            $global:WindowsSetupSkipStep = $true
            Test-SkipSentinel | Should -BeTrue
            $global:WindowsSetupSkipStep | Should -BeFalse
            Test-SkipSentinel | Should -BeFalse
        }

        It 'Test-SkipSentinel never fires outside offline mode' {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupSkipStep = $true
            Test-SkipSentinel | Should -BeFalse
            $global:WindowsSetupSkipStep | Should -BeTrue  # left for the real error path
        }
    }

    Describe 'Expand-SetupArchive' {
        It 'extracts a real .zip with the system tar' {
            # tar is the primary engine for both formats now; pin it end to
            # end with a real archive rather than a mock.
            $src = Join-Path $TestDrive 'zipsrc'
            New-Item -ItemType Directory -Path (Join-Path $src 'inner') -Force | Out-Null
            'payload' | Set-Content -Path (Join-Path $src 'inner\file.txt') -Encoding ascii
            $zip = Join-Path $TestDrive 'real.zip'
            Compress-Archive -Path (Join-Path $src 'inner') -DestinationPath $zip
            $dest = Join-Path $TestDrive 'zipdest'

            Expand-SetupArchive -Path $zip -DestinationPath $dest

            Test-Path (Join-Path $dest 'inner\file.txt') | Should -BeTrue
            (Get-Content -Path (Join-Path $dest 'inner\file.txt') -Raw).Trim() | Should -Be 'payload'
        }

        It 'falls back to Expand-Archive when tar cannot read a .zip' {
            Mock Expand-Archive {
                param($Path, $DestinationPath, $Force)
                'fallback' | Set-Content -Path (Join-Path $DestinationPath 'via-fallback.txt') -Encoding ascii
            }
            $dest = Join-Path $TestDrive 'fallbackdest'

            # A missing file makes tar fail; the zip branch must fall back.
            Expand-SetupArchive -Path (Join-Path $TestDrive 'missing.zip') -DestinationPath $dest

            Should -Invoke Expand-Archive -Exactly -Times 1
            Test-Path (Join-Path $dest 'via-fallback.txt') | Should -BeTrue
        }

        It 'throws for a .7z tar cannot read (no fallback exists)' {
            Mock Expand-Archive { throw 'the 7z path must not fall back to Expand-Archive' }
            { Expand-SetupArchive -Path (Join-Path $TestDrive 'missing.7z') -DestinationPath $TestDrive } |
                Should -Throw '*tar.exe*'
        }

        It 'deletes and re-downloads a corrupt cache when given -RedownloadUrl' {
            $bad = Join-Path $TestDrive 'corrupt.zip'
            'not a zip' | Set-Content -Path $bad -Encoding ascii
            # Stand-in for the re-download: a real zip lands at the cache path.
            $src = Join-Path $TestDrive 'healsrc'
            New-Item -ItemType Directory -Path $src -Force | Out-Null
            'healed' | Set-Content -Path (Join-Path $src 'healed.txt') -Encoding ascii
            $global:goodArchive = Join-Path $TestDrive 'good.zip'
            Compress-Archive -Path (Join-Path $src 'healed.txt') -DestinationPath $global:goodArchive
            Mock Invoke-SetupDownload {
                param($Url, $DestinationPath)
                Copy-Item -Path $global:goodArchive -Destination $DestinationPath -Force
            }
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'heal.log'
            $dest = Join-Path $TestDrive 'healdest'

            Expand-SetupArchive -Path $bad -DestinationPath $dest -RedownloadUrl 'https://example.invalid/tool.zip'

            Test-Path (Join-Path $dest 'healed.txt') | Should -BeTrue
            Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'failed to extract'
            Should -Invoke Invoke-SetupDownload -Exactly -Times 1
        }

        It 'throws without re-downloading when no -RedownloadUrl is given' {
            $bad = Join-Path $TestDrive 'corrupt2.zip'
            'not a zip' | Set-Content -Path $bad -Encoding ascii
            Mock Invoke-SetupDownload { throw 'no re-download without a URL' }

            { Expand-SetupArchive -Path $bad -DestinationPath $TestDrive } | Should -Throw
            Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        }
    }

    Describe 'Get-WindowsArch' {
        BeforeAll {
            $script:origArch = $env:PROCESSOR_ARCHITECTURE
            $script:origArchW6432 = $env:PROCESSOR_ARCHITEW6432
        }
        AfterAll {
            $env:PROCESSOR_ARCHITECTURE = $script:origArch
            $env:PROCESSOR_ARCHITEW6432 = $script:origArchW6432
        }

        It 'returns x64 on plain AMD64' {
            $env:PROCESSOR_ARCHITECTURE = 'AMD64'
            $env:PROCESSOR_ARCHITEW6432 = ''
            Get-WindowsArch | Should -Be 'x64'
        }

        It 'returns arm64 when an x64 shell is emulated on ARM64' {
            $env:PROCESSOR_ARCHITECTURE = 'AMD64'
            $env:PROCESSOR_ARCHITEW6432 = 'ARM64'
            Get-WindowsArch | Should -Be 'arm64'
        }

        It 'returns arm64 natively' {
            $env:PROCESSOR_ARCHITECTURE = 'ARM64'
            $env:PROCESSOR_ARCHITEW6432 = ''
            Get-WindowsArch | Should -Be 'arm64'
        }

        It 'throws on unsupported architecture' {
            $env:PROCESSOR_ARCHITECTURE = 'LOONGARCH'
            { Get-WindowsArch } | Should -Throw
        }
    }

    Describe 'Test-SetupAvx2' {
        It 'reports the CPU AVX2 support as a boolean' {
            Test-SetupAvx2 | Should -BeOfType [bool]
        }

        It 'can be called repeatedly in one session' {
            # Re-runs and tests may call it more than once; the guard inside
            # must keep the P/Invoke type from being redefined.
            Test-SetupAvx2 | Out-Null
            Test-SetupAvx2 | Should -BeOfType [bool]
        }
    }

    Describe 'Invoke-SetupRequest' {
        It 'retries a failed lookup and succeeds on a later attempt' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'request.log'
            Mock Start-Sleep { }
            $global:requestAttempts = 0
            Mock Invoke-RestMethod {
                $global:requestAttempts++
                if ($global:requestAttempts -eq 1) { throw 'API down' }
                return 'ok'
            }

            Invoke-SetupRequest -Uri 'https://example.invalid/x' -Description 'test lookup' | Should -Be 'ok'

            Should -Invoke Invoke-RestMethod -Exactly -Times 2
            Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'test lookup attempt 1 failed, retrying'
        }

        It 'gives up after the last attempt' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'request-giveup.log'
            Mock Start-Sleep { }
            Mock Invoke-RestMethod { throw 'API down' }

            { Invoke-SetupRequest -Uri 'https://example.invalid/x' -Description 'test lookup' } | Should -Throw
            Should -Invoke Invoke-RestMethod -Exactly -Times 3
        }

        It 'waits the server-requested Retry-After when rate limited' {
            # GitHub 403/429 responses carry Retry-After; retrying sooner just
            # burns attempts. The header reads the same in both shells.
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'request-retryafter.log'
            $global:sleptSeconds = @()
            Mock Start-Sleep { param($Seconds) $global:sleptSeconds += $Seconds }
            $global:requestAttempts = 0
            Mock Invoke-RestMethod {
                $global:requestAttempts++
                if ($global:requestAttempts -eq 1) {
                    $ex = [RateLimitException]::new('API rate limited')
                    $ex.Response = [pscustomobject]@{ Headers = @{ 'Retry-After' = '30' } }
                    throw $ex
                }
                return 'ok'
            }

            Invoke-SetupRequest -Uri 'https://example.invalid/x' -Description 'test lookup' | Should -Be 'ok'

            Should -Invoke Invoke-RestMethod -Exactly -Times 2
            $global:sleptSeconds[0] | Should -Be 30
        }

        It 'caps a large Retry-After so it cannot stall the run' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'request-retryafter-cap.log'
            $global:sleptSeconds = @()
            Mock Start-Sleep { param($Seconds) $global:sleptSeconds += $Seconds }
            $global:requestAttempts = 0
            Mock Invoke-RestMethod {
                $global:requestAttempts++
                if ($global:requestAttempts -eq 1) {
                    $ex = [RateLimitException]::new('API rate limited')
                    $ex.Response = [pscustomobject]@{ Headers = @{ 'Retry-After' = '9999' } }
                    throw $ex
                }
                return 'ok'
            }

            Invoke-SetupRequest -Uri 'https://example.invalid/x' -Description 'test lookup' | Should -Be 'ok'

            $global:sleptSeconds[0] | Should -Be 120  # capped
        }
    }

    Describe 'Get-NewestReleaseAsset' {
        BeforeAll {
            function Get-FakeReleaseResponse {
                @(
                    [pscustomobject]@{
                        tag_name   = 'v9.9.9'
                        prerelease = $true
                        draft      = $false
                        assets     = @(
                            [pscustomobject]@{
                                name                 = 'Fake-9.9.9-win-x64.msi'
                                browser_download_url = 'https://example.invalid/9'
                            }
                        )
                    },
                    [pscustomobject]@{
                        tag_name   = 'v2.0.0'
                        prerelease = $false
                        draft      = $false
                        assets     = @(
                            [pscustomobject]@{
                                name                 = 'PortableFake-2.0.0-64-bit.7z.exe'
                                browser_download_url = 'https://example.invalid/portable'
                            },
                            [pscustomobject]@{
                                name                 = 'Fake-2.0.0-64-bit.exe'
                                browser_download_url = 'https://example.invalid/2'
                            }
                        )
                    }
                )
            }
        }

        It 'skips prereleases and matches the asset pattern' {
            Mock Invoke-RestMethod { Get-FakeReleaseResponse }
            $result = Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '-64-bit\.exe$'
            $result.TagName | Should -Be 'v2.0.0'
            $result.AssetName | Should -Be 'Fake-2.0.0-64-bit.exe'
            $result.DownloadUrl | Should -Be 'https://example.invalid/2'
        }

        It 'returns null when no release matches' {
            Mock Invoke-RestMethod { Get-FakeReleaseResponse }
            Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '-nothing\.msi$' | Should -BeNull
        }

        It 'throws when the API fails' {
            Mock Start-Sleep { }  # the helper retries before giving up
            Mock Invoke-RestMethod { throw 'API down' }
            { Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '.*' } | Should -Throw
        }

        It 'records the resolved release into the staged index' {
            $global:WindowsSetupStagedIndex = $null
            Mock Invoke-RestMethod { Get-FakeReleaseResponse }
            Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '-64-bit\.exe$' | Out-Null
            $entry = Get-StagedEntry -Key 'fake/repo'
            $entry.tag | Should -Be 'v2.0.0'
            $entry.assetName | Should -Be 'Fake-2.0.0-64-bit.exe'
            $entry.url | Should -Be 'https://example.invalid/2'
            $global:WindowsSetupStagedIndex = $null  # do not leak into siblings
        }

        It 'records and serves a custom staged key alongside the repo key' {
            $global:WindowsSetupStagedIndex = $null
            Mock Invoke-RestMethod { Get-FakeReleaseResponse }
            Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '-64-bit\.exe$' -StagedKey 'fake/tool' | Out-Null
            $entry = Get-StagedEntry -Key 'fake/tool'
            $entry.tag | Should -Be 'v2.0.0'
            $entry.assetName | Should -Be 'Fake-2.0.0-64-bit.exe'
            Get-StagedEntry -Key 'fake/repo' | Should -BeNull

            $global:WindowsSetupOffline = $true
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'release-custom-key-offline.log'
            Mock Invoke-RestMethod { throw 'offline must not hit the API' }
            try {
                $result = Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '-64-bit\.exe$' -StagedKey 'fake/tool'
                $result.TagName | Should -Be 'v2.0.0'
                $result.AssetName | Should -Be 'Fake-2.0.0-64-bit.exe'
            } finally {
                $global:WindowsSetupOffline = $false
                $global:WindowsSetupStagedIndex = $null
            }
        }

        It 'uses the releases/latest fast path when its asset matches' {
            $global:WindowsSetupStagedIndex = $null
            Mock Invoke-RestMethod {
                param($Uri)
                if ($Uri -like '*/releases/latest') {
                    return [pscustomobject]@{
                        tag_name   = 'v2.0.0'
                        prerelease = $false
                        draft      = $false
                        assets     = @(
                            [pscustomobject]@{ name = 'Fake-2.0.0-64-bit.exe'; browser_download_url = 'https://example.invalid/2' }
                        )
                    }
                }
                throw 'the 30-release scan must not run when the fast path matches'
            }

            $result = Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '-64-bit\.exe$'
            $result.TagName | Should -Be 'v2.0.0'
            $result.AssetName | Should -Be 'Fake-2.0.0-64-bit.exe'
            Should -Invoke Invoke-RestMethod -Exactly -Times 1
            (Get-StagedEntry -Key 'fake/repo').tag | Should -Be 'v2.0.0'
            $global:WindowsSetupStagedIndex = $null
        }

        It 'falls back to the scan when the latest release has no matching asset' {
            Mock Invoke-RestMethod {
                param($Uri)
                if ($Uri -like '*/releases/latest') {
                    return [pscustomobject]@{
                        tag_name   = 'v9.9.9'
                        prerelease = $false
                        draft      = $false
                        assets     = @(
                            [pscustomobject]@{ name = 'Fake-9.9.9.msi'; browser_download_url = 'https://example.invalid/9' }
                        )
                    }
                }
                return (Get-FakeReleaseResponse)
            }

            # The scan stays authoritative: newest stable with a matching asset.
            $result = Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '-64-bit\.exe$'
            $result.TagName | Should -Be 'v2.0.0'
            Should -Invoke Invoke-RestMethod -Exactly -Times 2
        }

        It 'falls back to the scan when the fast-path lookup fails' {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'release-fastpath-fail.log'
            Mock Start-Sleep { }
            $global:fastPathAttempts = 0
            Mock Invoke-RestMethod {
                $global:fastPathAttempts++
                if ($global:fastPathAttempts -eq 1) { throw 'latest endpoint down' }
                return (Get-FakeReleaseResponse)
            }

            $result = Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '-64-bit\.exe$'
            $result.TagName | Should -Be 'v2.0.0'
            Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'Fast-path latest-release lookup failed'
            Should -Invoke Invoke-RestMethod -Exactly -Times 2
        }

        It 'offline mode serves the staged release without touching the network' {
            $global:WindowsSetupOffline = $true
            $global:WindowsSetupStagedIndex = $null
            Register-StagedEntry -Key 'fake/repo' -Tag 'v2.0.0' -AssetName 'Fake-2.0.0-64-bit.exe' -Url 'https://example.invalid/2'
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'release-offline.log'
            Mock Start-Sleep { }
            Mock Invoke-RestMethod { throw 'offline must not hit the API' }
            try {
                $result = Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '-64-bit\.exe$'
                $result.TagName | Should -Be 'v2.0.0'
                $result.AssetName | Should -Be 'Fake-2.0.0-64-bit.exe'
                $result.DownloadUrl | Should -Be 'https://example.invalid/2'
                Should -Invoke Invoke-RestMethod -Exactly -Times 0
            } finally {
                $global:WindowsSetupOffline = $false
                $global:WindowsSetupStagedIndex = $null
            }
        }

        It 'offline mode returns null when the repo was never staged' {
            $global:WindowsSetupOffline = $true
            $global:WindowsSetupStagedIndex = [ordered]@{}
            $global:WindowsSetupSkipStep = $false
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'release-offline-miss.log'
            Mock Start-Sleep { }
            Mock Invoke-RestMethod { throw 'offline must not hit the API' }
            try {
                Get-NewestReleaseAsset -Repo 'fake/repo' -AssetPattern '.*' | Should -BeNull
                # The sentinel turns the callers' 'Cannot proceed' throws into
                # WARN + skip in setup.ps1's loop - the README's offline contract.
                $global:WindowsSetupSkipStep | Should -BeTrue
                Should -Invoke Invoke-RestMethod -Exactly -Times 0
                Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'no staged release recorded'
            } finally {
                $global:WindowsSetupOffline = $false
                $global:WindowsSetupSkipStep = $false
                $global:WindowsSetupStagedIndex = $null
            }
        }
    }

    Describe 'Get-SetupExeVersion' {
        BeforeAll {
            # A .bat stands in for an exe: it is executable, so the call operator
            # runs it and its stdout is what the version regex sees.
            $fakeExe = Join-Path $TestDrive 'fake-tool.bat'
            "@echo off`necho jq-1.8.2" | Set-Content -Path $fakeExe -Encoding ascii
        }

        It 'parses the version out of the tool output' {
            Get-SetupExeVersion -ExePath (Join-Path $TestDrive 'fake-tool.bat') `
                -VersionPattern '(\d+\.\d+(?:\.\d+)?)' | Should -BeOfType [version]
            Get-SetupExeVersion -ExePath (Join-Path $TestDrive 'fake-tool.bat') `
                -VersionPattern '(\d+\.\d+(?:\.\d+)?)' | ForEach-Object { $_.ToString() } | Should -Be '1.8.2'
        }

        It 'parses an integer version from vNNN-style output' {
            # llama-swap reports 'version: v280 (commit), built at <date>'; the
            # digit-only pattern must pick the version, not a digit in the date.
            # Integer versions pad to N.0: System.Version needs major.minor.
            $intExe = Join-Path $TestDrive 'fake-int-tool.bat'
            'echo version: v280 (acb9e0b), built at 2026-12-07T04:25:33Z' |
                Set-Content -Path $intExe -Encoding ascii
            Get-SetupExeVersion -ExePath $intExe -VersionPattern '(\d+)' |
                ForEach-Object { $_.ToString() } | Should -Be '280.0'
        }

        It 'returns null when the executable is absent' {
            Get-SetupExeVersion -ExePath (Join-Path $TestDrive 'missing.exe') `
                -VersionPattern '(\d+\.\d+(?:\.\d+)?)' | Should -BeNull
        }

        It 'returns null when the output does not match the pattern' {
            $noVersion = Join-Path $TestDrive 'fake-no-version.bat'
            "@echo off`necho no version here" | Set-Content -Path $noVersion -Encoding ascii
            Get-SetupExeVersion -ExePath $noVersion `
                -VersionPattern '(\d+\.\d+(?:\.\d+)?)' | Should -BeNull
        }
    }

    Describe 'Get-SetupVersion' {
        It 'extracts a dotted version from tags and file names' {
            (Get-SetupVersion -Text 'v0.13.0').ToString() | Should -Be '0.13.0'
            (Get-SetupVersion -Text 'jq-1.8.2').ToString() | Should -Be '1.8.2'
            # Stops at the first non-digit segment: '-64-bit' and '.windows' are
            # not part of the version.
            (Get-SetupVersion -Text 'Git-2.56.1.2-64-bit.exe').ToString() | Should -Be '2.56.1.2'
            (Get-SetupVersion -Text 'v2.56.1.2.windows.1').ToString() | Should -Be '2.56.1.2'
            (Get-SetupVersion -Text '1.8.2-jq-windows-amd64.exe').ToString() | Should -Be '1.8.2'
        }

        It 'pads integer-only values like llama-swap tags' {
            (Get-SetupVersion -Text 'v283').ToString() | Should -Be '283.0'
            (Get-SetupVersion -Text 'llama-swap_284_windows_amd64.zip').ToString() | Should -Be '284.0'
        }

        It 'returns null when nothing parsable exists' {
            Get-SetupVersion -Text 'nightly' | Should -BeNull
            Get-SetupVersion -Text 'no-digits-here' | Should -BeNull
        }
    }

    Describe 'Get-SetupFileVersion' {
        It 'reads the version resource of an executable' {
            # Any signed Windows executable carries a version resource; cmd.exe
            # is present on every supported machine and cheap to inspect.
            $systemExe = Join-Path $env:SystemRoot 'System32\cmd.exe'
            Get-SetupFileVersion -Path $systemExe | Should -BeOfType [version]
        }

        It 'returns null when the file is absent' {
            Get-SetupFileVersion -Path (Join-Path $TestDrive 'missing.exe') | Should -BeNull
        }
    }

    Describe 'Install-SetupTree' {
        BeforeEach {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'tree.log'
            if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
        }

        It 'moves the source tree into place when nothing is installed yet' {
            $dest = Join-Path $TestDrive 'fresh\tool'
            $src = Join-Path $TestDrive 'src-fresh'
            New-Item -ItemType Directory -Path $src -Force | Out-Null
            'x' | Set-Content (Join-Path $src 'tool.exe')

            Install-SetupTree -SourceDir $src -Destination $dest

            Test-Path (Join-Path $dest 'tool.exe') | Should -BeTrue
            Test-Path $src | Should -BeFalse  # moved, not copied
        }

        It 'swaps the old tree aside and deletes the backup on upgrade' {
            $dest = Join-Path $TestDrive 'swap\tool'
            New-Item -ItemType Directory -Path $dest -Force | Out-Null
            'old' | Set-Content (Join-Path $dest 'old.txt')
            $src = Join-Path $TestDrive 'src-swap'
            New-Item -ItemType Directory -Path $src -Force | Out-Null
            'new' | Set-Content (Join-Path $src 'new.txt')

            Install-SetupTree -SourceDir $src -Destination $dest

            Test-Path (Join-Path $dest 'new.txt') | Should -BeTrue
            Test-Path (Join-Path $dest 'old.txt') | Should -BeFalse
            Test-Path "$dest.old" | Should -BeFalse  # backup cleaned up
        }

        It 'rolls the old tree back when moving the new one fails' {
            $dest = Join-Path $TestDrive 'rollback\tool'
            New-Item -ItemType Directory -Path $dest -Force | Out-Null
            'old' | Set-Content (Join-Path $dest 'old.txt')
            $src = Join-Path $TestDrive 'src-rollback'
            New-Item -ItemType Directory -Path $src -Force | Out-Null

            # The first Move-Item (old tree -> backup) succeeds; the second (new
            # tree -> destination) fails, as a locked file would. Mock state lives
            # in $global: because mock bodies run in their own scope.
            $global:treeMoveCalls = 0
            Mock Move-Item {
                $global:treeMoveCalls++
                if ($global:treeMoveCalls -eq 2) { throw 'the file is locked' }
            }

            { Install-SetupTree -SourceDir $src -Destination $dest } | Should -Throw '*locked*'

            Test-Path (Join-Path $dest 'old.txt') | Should -BeTrue  # the old tree is back
        }
    }

    Describe 'Cache pruning' {
        BeforeEach {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'prune.log'
            if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
            $script:pruneDir = Join-Path $TestDrive 'cache'
            New-Item -ItemType Directory -Path $script:pruneDir -Force | Out-Null
        }

        It 'maps staged keys to their cache filters' {
            $cmake = Get-SetupCacheFilter -Key 'Kitware/CMake'
            $cmake.Count | Should -Be 1
            $cmake[0] | Should -Be 'cmake-*.zip'
            $opencode = Get-SetupCacheFilter -Key 'anomalyco/opencode'
            $opencode.Count | Should -Be 3
            $opencode | Should -Contain '*-opencode-windows-x64.zip'
            $opencode | Should -Contain '*-opencode-windows-x64-baseline.zip'
            $opencode | Should -Contain '*-opencode-windows-arm64.zip'
            $llvm = Get-SetupCacheFilter -Key 'llvm/llvm-project'
            $llvm.Count | Should -Be 2
            $llvm | Should -Contain 'clang+llvm-*-x86_64-pc-windows-msvc.tar.xz'
            $llvm | Should -Contain 'clang+llvm-*-aarch64-pc-windows-msvc.tar.xz'
            (Get-SetupCacheFilter -Key 'unknown/key').Count | Should -Be 0
            # 7zip is deliberately absent: its names compress the version
            # ('7z2606-x64.msi' for tag '26.06') and can't be compared reliably.
            (Get-SetupCacheFilter -Key 'ip7z/7zip').Count | Should -Be 0
        }

        It 'deletes cached installers older than the staged release' {
            $global:WindowsSetupStagedIndex = [ordered]@{
                'Kitware/CMake' = [pscustomobject]@{
                    key = 'Kitware/CMake'; tag = 'v4.5.2'
                    assetName = 'cmake-4.5.2-windows-x86_64.zip'; url = 'https://example.invalid/c'
                }
            }
            'x' | Set-Content (Join-Path $script:pruneDir 'cmake-4.5.1.zip')  # older than the staged release
            'x' | Set-Content (Join-Path $script:pruneDir 'cmake-4.5.2.zip')  # the staged release itself
            'x' | Set-Content (Join-Path $script:pruneDir 'nvim-0.13.0.zip')  # another tool: never in scope

            Clear-SetupCache -Key 'Kitware/CMake' -SetupDir $script:pruneDir

            Test-Path (Join-Path $script:pruneDir 'cmake-4.5.1.zip') | Should -BeFalse
            Test-Path (Join-Path $script:pruneDir 'cmake-4.5.2.zip') | Should -BeTrue
            Test-Path (Join-Path $script:pruneDir 'nvim-0.13.0.zip') | Should -BeTrue
            Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'Pruned stale cached installer: cmake-4\.5\.1\.zip'
            $global:WindowsSetupStagedIndex = $null
        }

        It 'is a no-op for keys without filters and unknown keys' {
            $global:WindowsSetupStagedIndex = [ordered]@{
                'ip7z/7zip' = [pscustomobject]@{
                    key = 'ip7z/7zip'; tag = '26.06'
                    assetName = '7z2606-x64.msi'; url = 'https://example.invalid/7z'
                }
            }
            'x' | Set-Content (Join-Path $script:pruneDir '7z2605-x64.msi')  # would be stale, but 7zip has no filter

            Clear-SetupCache -Key 'ip7z/7zip' -SetupDir $script:pruneDir
            Clear-SetupCache -Key 'some/unknown' -SetupDir $script:pruneDir

            Test-Path (Join-Path $script:pruneDir '7z2605-x64.msi') | Should -BeTrue
            $global:WindowsSetupStagedIndex = $null
        }

        It 'keeps files whose name carries no parsable version' {
            # The legacy unversioned fnm cache entry must survive pruning (its
            # name has no version to compare); a versioned older one goes.
            $global:WindowsSetupStagedIndex = [ordered]@{
                'Schniz/fnm' = [pscustomobject]@{
                    key = 'Schniz/fnm'; tag = 'v1.39.0'
                    assetName = 'fnm-windows.zip'; url = 'https://example.invalid/fnm'
                }
            }
            'x' | Set-Content (Join-Path $script:pruneDir 'fnm-windows.zip')
            'x' | Set-Content (Join-Path $script:pruneDir '1.38.0-fnm-windows.zip')

            Clear-SetupCache -Key 'Schniz/fnm' -SetupDir $script:pruneDir

            Test-Path (Join-Path $script:pruneDir 'fnm-windows.zip') | Should -BeTrue
            Test-Path (Join-Path $script:pruneDir '1.38.0-fnm-windows.zip') | Should -BeFalse
            $global:WindowsSetupStagedIndex = $null
        }

        It 'reads the version from the name without its extension' {
            # '.7z' would otherwise read as a phantom version segment
            # ('ffmpeg-release-full-8.0.7z' -> 8.0.7 instead of 8.0), which
            # would survive pruning against the later 8.0.1 release.
            $global:WindowsSetupStagedIndex = [ordered]@{
                'ffmpeg' = [pscustomobject]@{
                    key = 'ffmpeg'; tag = '8.0.1'
                    assetName = 'ffmpeg-release-full-8.0.1.7z'; url = 'https://example.invalid/f'
                }
            }
            'x' | Set-Content (Join-Path $script:pruneDir 'ffmpeg-release-full-8.0.7z')

            Clear-SetupCache -Key 'ffmpeg' -SetupDir $script:pruneDir

            Test-Path (Join-Path $script:pruneDir 'ffmpeg-release-full-8.0.7z') | Should -BeFalse
            $global:WindowsSetupStagedIndex = $null
        }

        It 'prunes older clang-format archives against the staged release' {
            # '.tar.xz': the extension strip leaves a digit-free '.tar' behind,
            # so the version still parses from the middle of the name.
            $global:WindowsSetupStagedIndex = [ordered]@{
                'llvm/llvm-project' = [pscustomobject]@{
                    key = 'llvm/llvm-project'; tag = 'llvmorg-23.1.7'
                    assetName = 'clang+llvm-23.1.7-x86_64-pc-windows-msvc.tar.xz'; url = 'https://example.invalid/l'
                }
            }
            'x' | Set-Content (Join-Path $script:pruneDir 'clang+llvm-23.1.6-x86_64-pc-windows-msvc.tar.xz')
            'x' | Set-Content (Join-Path $script:pruneDir 'clang+llvm-23.1.7-x86_64-pc-windows-msvc.tar.xz')

            Clear-SetupCache -Key 'llvm/llvm-project' -SetupDir $script:pruneDir

            Test-Path (Join-Path $script:pruneDir 'clang+llvm-23.1.6-x86_64-pc-windows-msvc.tar.xz') | Should -BeFalse
            Test-Path (Join-Path $script:pruneDir 'clang+llvm-23.1.7-x86_64-pc-windows-msvc.tar.xz') | Should -BeTrue
            $global:WindowsSetupStagedIndex = $null
        }
    }

    Describe 'Install-SetupReleaseExe' {
        BeforeAll {
            # Redirect the install root so tests never touch the real ~\.local.
            $script:origUserProfile = $env:USERPROFILE
            $env:USERPROFILE = Join-Path $TestDrive 'fake-home'

            function Get-FakeZipRelease {
                @(
                    [pscustomobject]@{
                        tag_name   = 'v1.2.3'
                        prerelease = $false
                        draft      = $false
                        assets     = @(
                            [pscustomobject]@{
                                name                 = 'tool-1.2.3-x86_64.zip'
                                browser_download_url = 'https://example.invalid/tool'
                            }
                        )
                    }
                )
            }

            function Get-FakeTarRelease {
                # LLVM style: 'llvmorg-' prefixed tag, the exe buried in a big
                # .tar.xz toolchain archive; the version sits in tag and name.
                @(
                    [pscustomobject]@{
                        tag_name   = 'llvmorg-1.2.3'
                        prerelease = $false
                        draft      = $false
                        assets     = @(
                            [pscustomobject]@{
                                name                 = 'clang+llvm-1.2.3-x86_64-pc-windows-msvc.tar.xz'
                                browser_download_url = 'https://example.invalid/llvm'
                            }
                        )
                    }
                )
            }

            function Get-FakeBareRelease {
                # jq-style asset: no version in the name, so the cache leaf has to
                # get one or every later run would reuse the old download.
                @(
                    [pscustomobject]@{
                        tag_name   = 'jq-1.2.3'
                        prerelease = $false
                        draft      = $false
                        assets     = @(
                            [pscustomobject]@{
                                name                 = 'jq-windows-amd64.exe'
                                browser_download_url = 'https://example.invalid/jq'
                            }
                        )
                    }
                )
            }

            function Get-FakeIntegerRelease {
                # llama-swap style: integer tag (v283) with the version embedded
                # in the asset name, so the cache leaf keeps the asset name.
                @(
                    [pscustomobject]@{
                        tag_name   = 'v283'
                        prerelease = $false
                        draft      = $false
                        assets     = @(
                            [pscustomobject]@{
                                name                 = 'llama-swap_283_windows_amd64.zip'
                                browser_download_url = 'https://example.invalid/llama-swap'
                            }
                        )
                    }
                )
            }
        }

        AfterAll {
            $env:USERPROFILE = $script:origUserProfile
        }

        BeforeEach {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'release-exe.log'
            if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
            $global:releaseInstalledVersion = $null
            $global:releaseSourceExe = 'tool.exe'
            $global:releaseDownloaded = $null
            $global:releaseExpandedFrom = $null
            $global:releaseCopied = $null
            $global:releaseCopiedFrom = $null

            Mock Invoke-RestMethod { Get-FakeZipRelease }
            Mock Get-SetupExeVersion { $global:releaseInstalledVersion }
            # The real download writes exactly at DestinationPath (callers own
            # the version-keyed leaf), so record it and let tests pin that the
            # extraction/copy reads the same file.
            Mock Invoke-SetupDownload {
                param($Url, $DestinationPath)
                $global:releaseDownloaded = $DestinationPath
            }
            Mock Expand-SetupArchive {
                param($Path, $DestinationPath, $RedownloadUrl)
                $global:releaseExpandedFrom = $Path
                New-Item -ItemType File -Path (Join-Path $DestinationPath $global:releaseSourceExe) -Force | Out-Null
            }
            Mock Copy-Item {
                param($Path, $Destination)
                $global:releaseCopiedFrom = $Path
                $global:releaseCopied = $Destination
            }
            Mock Add-BinDirToUserPath { }  # never touch the real user PATH
            Mock Get-Command { $null }     # no other copy on PATH unless a test says otherwise
        }

        It 'skips the install when the installed version is already the latest' {
            $global:releaseInstalledVersion = [version]'1.2.3'
            Mock Invoke-SetupDownload { throw 'no download on the skip path' }
            Mock Copy-Item { throw 'no copy on the skip path' }

            Install-SetupReleaseExe -Repo 'fake/tool' -AssetPattern 'x86_64\.zip$' `
                -TargetExe 'tool.exe' -CommandName 'tool' -SourceExe 'tool.exe'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'up to date'
            Should -Invoke Invoke-SetupDownload -Exactly -Times 0
            Should -Invoke Add-BinDirToUserPath -Exactly -Times 1
        }

        It 'passes a custom staged key to the release lookup' {
            $global:releaseInstalledVersion = [version]'1.2.3'
            Mock Get-NewestReleaseAsset {
                [pscustomobject]@{
                    TagName     = 'v1.2.3'
                    AssetName   = 'tool-1.2.3-x86_64.zip'
                    DownloadUrl = 'https://example.invalid/tool'
                }
            }
            Mock Invoke-SetupDownload { throw 'no download on the skip path' }

            Install-SetupReleaseExe -Repo 'fake/tool' -AssetPattern 'x86_64\.zip$' `
                -TargetExe 'tool.exe' -CommandName 'tool' -SourceExe 'tool.exe' `
                -StagedKey 'fake/tool'

            Should -Invoke Get-NewestReleaseAsset -Exactly -Times 1 -ParameterFilter {
                $StagedKey -eq 'fake/tool'
            }
        }

        It 'installs the exe nested inside the archive' {
            Install-SetupReleaseExe -Repo 'fake/tool' -AssetPattern 'x86_64\.zip$' `
                -TargetExe 'tool.exe' -CommandName 'tool' -SourceExe 'tool.exe'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'Installed tool\.exe'
            Should -Invoke Invoke-SetupDownload -Exactly -Times 1
            Should -Invoke Expand-SetupArchive -Exactly -Times 1
            $global:releaseCopied | Should -BeLike '*\.local\bin\tool.exe'
            $global:releaseDownloaded | Should -BeLike '*tool-1.2.3-x86_64.zip'
            # Regression: extraction must read the cache file the download
            # wrote, not a stale unversioned name kept beside it.
            $global:releaseExpandedFrom | Should -Be $global:releaseDownloaded
        }

        It 'installs the exe from a .tar.xz archive' {
            # LLVM ships clang-format only inside the big clang+llvm toolchain
            # archive; the helper must route .tar.xz through Expand-SetupArchive
            # (tar.exe reads xz), not copy the archive bytes as the exe.
            Mock Invoke-RestMethod { Get-FakeTarRelease }
            $global:releaseSourceExe = 'clang-format.exe'

            Install-SetupReleaseExe -Repo 'fake/llvm' -AssetPattern 'x86_64-pc-windows-msvc\.tar\.xz$' `
                -TargetExe 'clang-format.exe' -CommandName 'clang-format' -SourceExe 'clang-format.exe'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'Installed clang-format\.exe'
            Should -Invoke Invoke-SetupDownload -Exactly -Times 1
            Should -Invoke Expand-SetupArchive -Exactly -Times 1
            $global:releaseCopied | Should -BeLike '*\.local\bin\clang-format.exe'
            # The asset name carries the version, so the cache leaf keeps it as-is.
            $global:releaseDownloaded | Should -BeLike '*clang+llvm-1.2.3-x86_64-pc-windows-msvc.tar.xz'
            # Regression: extraction must read the cache file the download wrote.
            $global:releaseExpandedFrom | Should -Be $global:releaseDownloaded
        }

        It 'copies a bare exe into place and caches it under a versioned name' {
            Mock Invoke-RestMethod { Get-FakeBareRelease }
            $global:releaseSourceExe = ''  # no SourceExe: the asset is the exe

            Install-SetupReleaseExe -Repo 'fake/jq' -AssetPattern 'jq-windows-amd64\.exe$' `
                -TargetExe 'jq.exe' -CommandName 'jq'

            $global:releaseCopied | Should -BeLike '*\.local\bin\jq.exe'
            # The asset name carries no version; the cache entry must.
            $global:releaseDownloaded | Should -BeLike '*1.2.3-jq-windows-amd64.exe'
            # Regression: the copy must read the version-keyed file the
            # download wrote, not the bare asset name.
            $global:releaseCopiedFrom | Should -Be $global:releaseDownloaded
            Should -Invoke Expand-SetupArchive -Exactly -Times 0
        }

        It 'stops after the download in download-only mode' {
            $global:WindowsSetupDownloadOnly = $true
            Mock Expand-SetupArchive { throw 'extract must not happen in download-only mode' }
            Mock Copy-Item { throw 'copy must not happen in download-only mode' }
            try {
                Install-SetupReleaseExe -Repo 'fake/tool' -AssetPattern 'x86_64\.zip$' `
                    -TargetExe 'tool.exe' -CommandName 'tool' -SourceExe 'tool.exe'
            } finally {
                $global:WindowsSetupDownloadOnly = $false
            }

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'download-only'
            Should -Invoke Invoke-SetupDownload -Exactly -Times 1
            Should -Invoke Add-BinDirToUserPath -Exactly -Times 0
        }

        It 'keeps the installed copy when the release lookup fails' {
            $global:releaseInstalledVersion = [version]'1.2.3'
            Mock Start-Sleep { }  # the lookup retries before giving up
            Mock Invoke-RestMethod { throw 'API down' }

            Install-SetupReleaseExe -Repo 'fake/tool' -AssetPattern 'x86_64\.zip$' `
                -TargetExe 'tool.exe' -CommandName 'tool' -SourceExe 'tool.exe'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'Release lookup failed'
            Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        }

        It 'keeps the installed copy when the release tag is unparseable' {
            # 'treating as no release' must mean it: no download and no reinstall,
            # but the PATH entry and shadow check still run.
            $global:releaseInstalledVersion = [version]'1.2.3'
            Mock Invoke-RestMethod {
                @(
                    [pscustomobject]@{
                        tag_name   = 'not-a-version'
                        prerelease = $false
                        draft      = $false
                        assets     = @(
                            [pscustomobject]@{
                                name                 = 'tool-1.2.3-x86_64.zip'
                                browser_download_url = 'https://example.invalid/tool'
                            }
                        )
                    }
                )
            }
            Mock Invoke-SetupDownload { throw 'no download when the tag is unparseable' }

            Install-SetupReleaseExe -Repo 'fake/tool' -AssetPattern 'x86_64\.zip$' `
                -TargetExe 'tool.exe' -CommandName 'tool' -SourceExe 'tool.exe'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match "Unparseable tag 'not-a-version'"
            Should -Invoke Invoke-SetupDownload -Exactly -Times 0
            Should -Invoke Add-BinDirToUserPath -Exactly -Times 1
        }

        It 'throws when nothing is installed and no release resolves' {
            Mock Invoke-RestMethod { @() }  # no releases at all
            Mock Invoke-SetupDownload { throw 'no download expected' }

            { Install-SetupReleaseExe -Repo 'fake/tool' -AssetPattern 'x86_64\.zip$' `
                -TargetExe 'tool.exe' -CommandName 'tool' -SourceExe 'tool.exe' } | Should -Throw
        }

        It 'arms the skip sentinel when offline with nothing staged' {
            # The README's offline contract: a step whose files are missing
            # skips, it does not kill the run. The 'Cannot proceed' throw is
            # what setup.ps1's loop turns into WARN + skip via the sentinel.
            $global:WindowsSetupOffline = $true
            $global:WindowsSetupSkipStep = $false
            $global:WindowsSetupStagedIndex = [ordered]@{}
            Mock Invoke-RestMethod { throw 'offline must not hit the API' }
            try {
                { Install-SetupReleaseExe -Repo 'fake/tool' -AssetPattern 'x86_64\.zip$' `
                    -TargetExe 'tool.exe' -CommandName 'tool' -SourceExe 'tool.exe' } |
                    Should -Throw '*Cannot proceed*'
                $global:WindowsSetupSkipStep | Should -BeTrue
            } finally {
                $global:WindowsSetupOffline = $false
                $global:WindowsSetupSkipStep = $false
                $global:WindowsSetupStagedIndex = $null
            }
        }

        It 'warns when another copy of the tool resolves on PATH' {
            Mock Get-Command { [pscustomobject]@{ Source = 'C:\Tools\tool.exe' } }

            Install-SetupReleaseExe -Repo 'fake/tool' -AssetPattern 'x86_64\.zip$' `
                -TargetExe 'tool.exe' -CommandName 'tool' -SourceExe 'tool.exe'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'already resolves on PATH'
        }

        It 'upgrades with integer-only version tags' {
            Mock Invoke-RestMethod { Get-FakeIntegerRelease }
            # Installed versions come from Get-SetupExeVersion, which pads
            # integers to N.0 (System.Version needs major.minor).
            $global:releaseInstalledVersion = [version]'280.0'
            # The Expand-SetupArchive stub creates this name; the helper must
            # find it inside the archive under -SourceExe.
            $global:releaseSourceExe = 'llama-swap.exe'

            Install-SetupReleaseExe -Repo 'fake/llama-swap' -AssetPattern 'llama-swap_\d+_windows_amd64\.zip$' `
                -TargetExe 'llama-swap.exe' -CommandName 'llama-swap' -SourceExe 'llama-swap.exe' `
                -VersionPattern '(\d+)'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'older than 283\.0 - upgrading'
            Should -Invoke Invoke-SetupDownload -Exactly -Times 1
            # The asset name carries the version, so the cache leaf keeps it as-is.
            $global:releaseDownloaded | Should -BeLike '*llama-swap_283_windows_amd64.zip'
        }

        It 'skips with integer-only version tags when already latest' {
            Mock Invoke-RestMethod { Get-FakeIntegerRelease }
            $global:releaseInstalledVersion = [version]'283.0'
            Mock Invoke-SetupDownload { throw 'no download on the skip path' }
            Mock Copy-Item { throw 'no copy on the skip path' }

            Install-SetupReleaseExe -Repo 'fake/llama-swap' -AssetPattern 'llama-swap_\d+_windows_amd64\.zip$' `
                -TargetExe 'llama-swap.exe' -CommandName 'llama-swap' -SourceExe 'llama-swap.exe' `
                -VersionPattern '(\d+)'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'up to date'
            Should -Invoke Invoke-SetupDownload -Exactly -Times 0
        }

        It 'fetches the latest installer for an up-to-date tool in download-only force mode' {
            $global:releaseInstalledVersion = [version]'1.2.3'  # already the latest
            $global:WindowsSetupDownloadOnly = $true
            $global:WindowsSetupForceDownload = $true
            Mock Expand-SetupArchive { throw 'extract must not happen in download-only mode' }
            Mock Copy-Item { throw 'copy must not happen in download-only mode' }
            try {
                Install-SetupReleaseExe -Repo 'fake/tool' -AssetPattern 'x86_64\.zip$' `
                    -TargetExe 'tool.exe' -CommandName 'tool' -SourceExe 'tool.exe'
            } finally {
                $global:WindowsSetupDownloadOnly = $false
                $global:WindowsSetupForceDownload = $false
            }

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'download-only'
            $log | Should -Not -Match 'upgrading'  # same version: not an upgrade
            Should -Invoke Invoke-SetupDownload -Exactly -Times 1
            Should -Invoke Add-BinDirToUserPath -Exactly -Times 0
        }
    }

    Describe 'Install-SetupPsModule' {
        BeforeEach {
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'psmodule.log'
            if (Test-Path $global:WindowsSetupLogPath) { Remove-Item $global:WindowsSetupLogPath -Force }
            $global:psModuleInstalledVersion = $null
            $global:psModuleGalleryVersion = $null
            $global:psModuleGalleryError = $null
            $global:psModuleInstallSucceeds = $true

            Mock Find-Module {
                if ($global:psModuleGalleryError) { throw $global:psModuleGalleryError }
                if (-not $global:psModuleGalleryVersion) { return }
                [pscustomobject]@{ Name = 'FakeModule'; Version = $global:psModuleGalleryVersion }
            }
            # Get-Module is wrapped in Get-SetupModuleVersion precisely so
            # tests can stub it instead of mocking the cmdlet.
            Mock Get-SetupModuleVersion { $global:psModuleInstalledVersion }
            Mock Install-Module {
                if ($global:psModuleInstallSucceeds) {
                    # A successful install makes the new version visible.
                    $global:psModuleInstalledVersion = $global:psModuleGalleryVersion
                }
            }
        }

        It 'skips when the installed version is already the latest' {
            $global:psModuleInstalledVersion = [version]'1.2.0'
            $global:psModuleGalleryVersion = [version]'1.2.0'
            Mock Install-Module { throw 'no install on the skip path' }

            Install-SetupPsModule -Name 'FakeModule'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'up to date'
            Should -Invoke Install-Module -Exactly -Times 0
        }

        It 'installs the module when it is missing' {
            $global:psModuleGalleryVersion = [version]'1.2.0'

            Install-SetupPsModule -Name 'FakeModule'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'FakeModule: 1\.2\.0'
            Should -Invoke Install-Module -Exactly -Times 1 -ParameterFilter {
                $Name -eq 'FakeModule' -and $Scope -eq 'CurrentUser'
            }
        }

        It 'upgrades when the installed version is older' {
            $global:psModuleInstalledVersion = [version]'1.0.0'
            $global:psModuleGalleryVersion = [version]'1.2.0'

            Install-SetupPsModule -Name 'FakeModule'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'older than 1\.2\.0 - upgrading'
            Should -Invoke Install-Module -Exactly -Times 1
        }

        It 'throws when the module is not on PSGallery' {
            # Definitive absence is a typo in the module list, not a transient
            # error: it must surface even when a copy is installed.
            $global:psModuleInstalledVersion = [version]'1.0.0'

            { Install-SetupPsModule -Name 'NoSuchModule' } | Should -Throw '*not found on PSGallery*'
        }

        It 'keeps the installed copy when the lookup fails' {
            $global:psModuleInstalledVersion = [version]'1.0.0'
            $global:psModuleGalleryError = 'PSGallery unreachable'
            Mock Install-Module { throw 'no install on the lookup-failure path' }

            Install-SetupPsModule -Name 'FakeModule'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'keeping installed FakeModule 1\.0\.0'
            Should -Invoke Install-Module -Exactly -Times 0
        }

        It 'throws when the lookup fails and nothing is installed' {
            $global:psModuleGalleryError = 'PSGallery unreachable'

            { Install-SetupPsModule -Name 'FakeModule' } | Should -Throw '*Cannot proceed*'
        }

        It 'warns when the module still reports an older version after install' {
            $global:psModuleInstalledVersion = [version]'1.0.0'
            $global:psModuleGalleryVersion = [version]'1.2.0'
            $global:psModuleInstallSucceeds = $false  # the path copy never updates

            Install-SetupPsModule -Name 'FakeModule'

            $log = [System.IO.File]::ReadAllText($global:WindowsSetupLogPath)
            $log | Should -Match 'reports 1\.0\.0, expected 1\.2\.0'
        }
    }

    Describe 'Get-VsWorkloadInstallPath' {
        It 'returns the installation path vswhere reports' {
            $fake = Join-Path $TestDrive 'vswhere-found.bat'
            "@echo off`necho C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools" |
                Set-Content -Path $fake -Encoding ascii

            Get-VsWorkloadInstallPath -WorkloadId 'Microsoft.VisualStudio.Workload.VCTools' `
                -VsWherePath $fake |
                Should -Be 'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools'
        }

        It 'returns null when vswhere is absent' {
            Get-VsWorkloadInstallPath -WorkloadId 'Microsoft.VisualStudio.Workload.VCTools' `
                -VsWherePath (Join-Path $TestDrive 'missing.exe') | Should -BeNull
        }

        It 'returns null when vswhere reports no matching installation' {
            $fake = Join-Path $TestDrive 'vswhere-empty.bat'
            '@echo off' | Set-Content -Path $fake -Encoding ascii

            Get-VsWorkloadInstallPath -WorkloadId 'Microsoft.VisualStudio.Workload.VCTools' `
                -VsWherePath $fake | Should -BeNull
        }
    }

    Describe 'Get-InstalledVersion' {
        It 'returns null when no entry matches' {
            Mock Get-ItemProperty { }
            Get-InstalledVersion -NamePattern '^Nothing' | Should -BeNull
        }

        It 'prefers the per-user hive with -UserFirst' {
            # A stale machine-wide entry must not shadow the per-user install
            # (the Obsidian step installs per-user); the default keeps the
            # machine hives first for machine-wide installers.
            Mock Get-ItemProperty {
                param($Path, $ErrorAction)
                foreach ($p in @($Path)) {
                    if ($p -like 'HKCU*') {
                        [pscustomobject]@{ DisplayName = 'Obsidian'; DisplayVersion = '1.15.1' }
                    } else {
                        [pscustomobject]@{ DisplayName = 'Obsidian'; DisplayVersion = '1.9.0' }
                    }
                }
            }
            (Get-InstalledVersion -NamePattern '^Obsidian' -UserFirst).ToString() | Should -Be '1.15.1'
            (Get-InstalledVersion -NamePattern '^Obsidian').ToString() | Should -Be '1.9.0'
        }

        It 'warns and returns null for an unparseable DisplayVersion' {
            Mock Get-ItemProperty {
                [pscustomobject]@{ DisplayName = 'Odd'; DisplayVersion = 'not-a-version' }
            }
            $global:WindowsSetupLogPath = Join-Path $TestDrive 'installed-version.log'
            Get-InstalledVersion -NamePattern '^Odd' | Should -BeNull
            Get-Content $global:WindowsSetupLogPath -Raw | Should -Match 'unparseable DisplayVersion'
        }
    }

    Describe 'Sync-SessionPath' {
        BeforeAll {
            $script:origSessionPath = $env:Path
        }
        AfterAll {
            $env:Path = $script:origSessionPath
        }
        BeforeEach {
            $env:Path = 'C:\Session\Only;C:\Shared'
        }

        It 'orders Machine before User, the way a new session computes PATH' {
            Sync-SessionPath -MachinePath 'C:\Machine' -UserPath 'C:\User'
            $env:Path | Should -Be 'C:\Machine;C:\User;C:\Session\Only;C:\Shared'
        }

        It 'keeps session-only entries and collapses duplicates' {
            $env:Path = 'C:\Shared;C:\Machine;C:\Session\Only;C:\Shared'
            Sync-SessionPath -MachinePath 'C:\Machine' -UserPath 'C:\User;C:\Shared'
            $env:Path | Should -Be 'C:\Machine;C:\User;C:\Shared;C:\Session\Only'
        }

        It 'drops empty entries from the registry values' {
            Sync-SessionPath -MachinePath 'C:\Machine;' -UserPath ''
            $env:Path | Should -Be 'C:\Machine;C:\Session\Only;C:\Shared'
        }

        It 'is a no-op on the session when the stores add nothing' {
            $env:Path = 'C:\Machine;C:\User;C:\Session\Only'
            Sync-SessionPath -MachinePath 'C:\Machine' -UserPath 'C:\User'
            $env:Path | Should -Be 'C:\Machine;C:\User;C:\Session\Only'
        }
    }

    Describe 'Add-BinDirToUserPath' {
        BeforeAll {
            $script:origSessionPath = $env:Path
        }
        AfterAll {
            $env:Path = $script:origSessionPath
        }
        BeforeEach {
            $env:Path = 'C:\Session\Only'
            $global:pathWritten = $null
        }

        It 'adds the dir to the stored user PATH and the session' {
            Add-BinDirToUserPath -BinDir 'C:\Users\x\.local\bin' -UserPath 'C:\Other' `
                -SetUserPath { param($Value) $global:pathWritten = $Value }
            $global:pathWritten | Should -Be 'C:\Other;C:\Users\x\.local\bin'
            $env:Path | Should -Be 'C:\Session\Only;C:\Users\x\.local\bin'
        }

        It 'does not write when the stored entry differs only by a trailing separator' {
            # '...\bin\' and '...\bin' are the same directory; appending again
            # would duplicate the entry.
            Add-BinDirToUserPath -BinDir 'C:\Users\x\.local\bin' -UserPath 'C:\Users\x\.local\bin\' `
                -SetUserPath { param($Value) $global:pathWritten = $Value }
            $global:pathWritten | Should -BeNull
            $env:Path | Should -Be 'C:\Session\Only;C:\Users\x\.local\bin'
        }

        It 'does not duplicate when the session PATH already has it' {
            $env:Path = 'C:\Users\x\.local\bin;C:\Session\Only'
            Add-BinDirToUserPath -BinDir 'C:\Users\x\.local\bin' -UserPath 'C:\Other' `
                -SetUserPath { param($Value) $global:pathWritten = $Value }
            $global:pathWritten | Should -Be 'C:\Other;C:\Users\x\.local\bin'
            ([regex]::Matches($env:Path, [regex]::Escape('C:\Users\x\.local\bin'))).Count | Should -Be 1
        }
    }
}
