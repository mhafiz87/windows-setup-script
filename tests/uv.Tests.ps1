# Pester tests for steps/uv.ps1 (skip + upgrade paths; no real installs).

Describe 'steps/uv.ps1' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\steps\lib\common.ps1')
        # Isolate logging: never touch the repo's real setup/logs from tests.
        $global:WindowsSetupLogInitialized = $true

        # Stateful uv stub: --version reports the installed version; the python
        # subcommand records the call. Functions beat applications in resolution.
        function global:uv {
            param([Parameter(ValueFromRemainingArguments)]$rest)
            if ($rest.Count -eq 0 -or $rest[0] -eq '--version') {
                return "uv $($global:uvInstalledVersion) (test build)"
            }
            if ($rest[0] -eq 'python') {
                $global:uvPythonInstallCalls++
                return 'Installed Python 3.14.8 (test)'
            }
            return ''
        }

        # Stub python so verification never depends on the host machine.
        function global:python {
            param([Parameter(ValueFromRemainingArguments)]$rest)
            return 'Python 3.14.8 (test)'
        }

        function Get-FakeUvReleaseResponse {
            @(
                [pscustomobject]@{
                    tag_name   = '0.13.13'
                    prerelease = $false
                    draft      = $false
                    assets     = @(
                        [pscustomobject]@{ name = 'uv-x86_64-pc-windows-msvc.zip'; browser_download_url = 'https://example.invalid/uv64' },
                        [pscustomobject]@{ name = 'uv-aarch64-pc-windows-msvc.zip'; browser_download_url = 'https://example.invalid/uvarm' },
                        [pscustomobject]@{ name = 'uv-x86_64-pc-windows-msvc.zip.sha256'; browser_download_url = 'https://example.invalid/sum' }
                    )
                }
            )
        }
    }

    AfterAll {
        Remove-Item Function:global:uv -ErrorAction SilentlyContinue
        Remove-Item Function:global:python -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $global:uvInstalledVersion = '0.13.13'
        $global:uvPythonInstallCalls = 0
        $global:LASTEXITCODE = 0
        $global:uvStepLog = Join-Path $TestDrive 'uv-step.log'
        if (Test-Path $global:uvStepLog) { Remove-Item $global:uvStepLog -Force }
        $global:WindowsSetupLogPath = $global:uvStepLog
    }

    It 'skips the update when uv is at the latest release' {
        Mock Invoke-RestMethod { Get-FakeUvReleaseResponse }
        Mock Invoke-WebRequest { throw 'download must not happen on the skip path' }
        Mock Expand-SetupArchive { throw 'extract must not happen on the skip path' }
        Mock Copy-Item { throw 'copy must not happen on the skip path' }

        & (Join-Path $PSScriptRoot '..\steps\uv.ps1')

        $log = Get-Content $global:uvStepLog -Raw
        $log | Should -Match 'up to date'
        $log | Should -Match 'Ensuring the latest Python'
        $global:uvPythonInstallCalls | Should -Be 1
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Copy-Item -Exactly -Times 0
    }

    It 'upgrades uv and keeps the python delegation' {
        $global:uvInstalledVersion = '0.13.4'
        # Hermetic: cache misses (download runs) but the Expand-SetupArchive sources are found.
        Mock Test-Path { param([Parameter(Position=0)]$Path) $Path -like '*uv-extract*' }
        Mock Invoke-RestMethod { Get-FakeUvReleaseResponse }
        Mock Invoke-WebRequest { }  # no file written; Move-Item is mocked too
        Mock Move-Item { }
        # Create the archive's binaries in the temp extract dir; Copy-Item is
        # mocked so the host's real .local\bin is never touched.
        Mock Expand-SetupArchive {
            param($Path, $DestinationPath, $Force)
            # Regression: extraction must read the version-keyed cache file the
            # download wrote, not the bare asset name.
            if ($Path -notlike '*0.13.13-uv-*-pc-windows-msvc.zip') { throw "wrong extraction source: $Path" }
            foreach ($exe in 'uv.exe', 'uvx.exe', 'uvw.exe') {
                New-Item -ItemType File -Path (Join-Path $DestinationPath $exe) -Force | Out-Null
            }
        }
        Mock Copy-Item { }

        & (Join-Path $PSScriptRoot '..\steps\uv.ps1')

        $log = Get-Content $global:uvStepLog -Raw
        $log | Should -Match 'upgrading'
        # The asset name carries no version; the cache leaf must.
        $log | Should -Match 'Downloading 0\.13\.13-uv-.*-pc-windows-msvc\.zip'
        $log | Should -Match 'Installed uv\.exe'
        $global:uvPythonInstallCalls | Should -Be 1
        Should -Invoke Copy-Item -Exactly -Times 3
    }

    It 'skips the python delegation when offline' {
        # uv resolves 'latest' over the network, so an offline run keeps the
        # current Python default instead of failing the run (the nodejs and
        # powershell-modules steps take the same stance).
        $global:WindowsSetupOffline = $true
        $global:WindowsSetupStagedIndex = [ordered]@{
            'astral-sh/uv' = [pscustomobject]@{
                key = 'astral-sh/uv'; tag = '0.13.13'
                assetName = 'uv-x86_64-pc-windows-msvc.zip'
                url = 'https://example.invalid/uv64'
            }
        }
        $global:WindowsSetupSkipStep = $false
        Mock Invoke-RestMethod { throw 'offline must not hit the API' }
        Mock Invoke-WebRequest { throw 'offline must not download' }
        Mock Add-BinDirToUserPath { }  # never touch the real user PATH
        try {
            & (Join-Path $PSScriptRoot '..\steps\uv.ps1')
        } finally {
            $global:WindowsSetupOffline = $false
            $global:WindowsSetupStagedIndex = $null
            $global:WindowsSetupSkipStep = $false
        }
        $log = Get-Content $global:uvStepLog -Raw
        $log | Should -Match 'offline'
        $global:uvPythonInstallCalls | Should -Be 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 0
    }

    It 'downloads the archive without extracting in download-only mode' {
        $global:WindowsSetupDownloadOnly = $true
        $global:uvInstalledVersion = '0.13.4'  # older than the latest release
        # Hermetic: force a cache miss so the download runs even with a populated setup\.
        Mock Test-Path { $false }
        Mock Invoke-RestMethod { Get-FakeUvReleaseResponse }
        Mock Invoke-WebRequest { }  # the download still happens
        Mock Move-Item { }
        Mock Expand-SetupArchive { throw 'extract must not happen in download-only mode' }
        Mock Copy-Item { throw 'copy must not happen in download-only mode' }
        Mock Add-BinDirToUserPath { }
        try {
            & (Join-Path $PSScriptRoot '..\steps\uv.ps1')
        } finally {
            $global:WindowsSetupDownloadOnly = $false
        }
        $log = Get-Content $global:uvStepLog -Raw
        $log | Should -Match 'download-only'
        # The python delegation and PATH update sit behind the download-only guard.
        $global:uvPythonInstallCalls | Should -Be 0
        Should -Invoke Invoke-WebRequest -Exactly -Times 1
        Should -Invoke Expand-SetupArchive -Exactly -Times 0
        Should -Invoke Copy-Item -Exactly -Times 0
    }
}
