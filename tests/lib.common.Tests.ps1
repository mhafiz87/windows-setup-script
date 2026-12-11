# Pester tests for steps/lib/common.ps1 helpers.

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
    }

    Describe 'Expand-SetupArchive' {
        It 'extracts .zip through Expand-Archive' {
            Mock Expand-Archive { }
            Expand-SetupArchive -Path (Join-Path $TestDrive 'x.zip') -DestinationPath $TestDrive
            Should -Invoke Expand-Archive -Exactly -Times 1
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
    }
}
