# Shared helpers for setup steps: run logging, prompts, admin check,
# Windows architecture detection, and GitHub release resolution.
# Dot-source this file from setup.ps1 and each step. Steps run standalone
# lazily initialize their own log file when Write-Log is first called.

function Initialize-SetupLog {
    if ($global:WindowsSetupLogInitialized) { return }

    # This lib lives in steps\lib\, so the repo root is two levels up.
    $repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $logDir = Join-Path $repoRoot 'setup\logs'
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    # Second-precision names collide when two runs start in the same second;
    # suffix each collision instead of appending every run to one file.
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $logPath = Join-Path $logDir ('setup-{0}.log' -f $stamp)
    $suffix = 1
    while (Test-Path $logPath) {
        $logPath = Join-Path $logDir ('setup-{0}-{1}.log' -f $stamp, $suffix)
        $suffix++
    }
    $global:WindowsSetupLogPath = $logPath
    $global:WindowsSetupLogInitialized = $true
    Write-Log -Message 'Setup log started.'
}

function Write-Log {
    param(
        [Parameter(Mandatory)]
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )

    if (-not $global:WindowsSetupLogInitialized) { Initialize-SetupLog }

    $line = '[{0}] {1,-5} {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    $color = switch ($Level) {
        'WARN' { 'Yellow' }
        'ERROR' { 'Red' }
        default { 'Gray' }
    }
    Write-Host $line -ForegroundColor $color
    # UTF-8 so non-ASCII paths (usernames with diacritics) survive the trace;
    # 5.1 writes a BOM when the file is created, and readers detect it.
    Add-Content -Path $global:WindowsSetupLogPath -Value $line -Encoding UTF8
}

function Read-Setting {
    param(
        [Parameter(Mandatory)]
        [string]$Label,
        [Parameter(Mandatory)]
        [bool]$Default
    )

    $hint = if ($Default) { 'Y/n' } else { 'y/N' }
    while ($true) {
        $answer = Read-Host "$Label [$hint]"
        if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
        if ($answer -match '^(y|yes)$') { return $true }
        if ($answer -match '^(n|no)$') { return $false }
        Write-Log -Level WARN -Message 'Answer y/n, or press Enter for the default.'
    }
}

function Read-Choice {
    param(
        [Parameter(Mandatory)]
        [string]$Label,
        [Parameter(Mandatory)]
        [string[]]$Options,
        [Parameter(Mandatory)]
        [int]$DefaultIndex
    )

    Write-Host "$Label (Enter = $($Options[$DefaultIndex])):"
    for ($i = 0; $i -lt $Options.Count; $i++) {
        $marker = if ($i -eq $DefaultIndex) { '*' } else { ' ' }
        Write-Host ('  {0} {1}. {2}' -f $marker, ($i + 1), $Options[$i])
    }
    while ($true) {
        $answer = Read-Host 'Choice'
        if ([string]::IsNullOrWhiteSpace($answer)) { return $Options[$DefaultIndex] }
        $index = 0
        if ([int]::TryParse($answer, [ref]$index) -and $index -ge 1 -and $index -le $Options.Count) {
            return $Options[$index - 1]
        }
        Write-Log -Level WARN -Message "Enter a number 1-$($Options.Count), or press Enter for the default."
    }
}

function Read-ConsoleKey {
    # Thin wrapper over [Console]::ReadKey so tests can mock key input. The
    # intercepting overload reports arrows as Key=UpArrow/DownArrow instead of
    # mangling their escape sequences into KeyChar.
    [Console]::ReadKey($true)
}

function Write-ExcludeMenu {
    param(
        [Parameter(Mandatory)][string[]]$Items,
        [Parameter(Mandatory)][bool[]]$Selected,
        [Parameter(Mandatory)][int]$Cursor,
        [int]$Top = -1   # line the items start on; -1 draws the header first
    )

    # Rendering only - Show-ExcludeMenu owns the selection state. The first
    # draw prints the header and returns the line the items start on; later
    # draws move the cursor back there. All physical console calls live here
    # so tests can mock them: [Console]::CursorTop throws on redirected
    # stdout (CI pipes output).
    if ($Top -lt 0) {
        Write-Host 'Exclude menu: Up/Down move, Space toggles, A toggles all, Enter confirms, Esc cancels'
        $Top = [Console]::CursorTop
    } else {
        [Console]::SetCursorPosition(0, $Top)
    }
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $mark = if ($i -eq $Cursor) { '>' } else { ' ' }
        $check = if ($Selected[$i]) { '[x]' } else { '[ ]' }
        Write-Host ('  {0} {1} {2}' -f $mark, $check, $Items[$i])
    }
    return $Top
}

function Show-ExcludeMenu {
    param(
        [Parameter(Mandatory)][string[]]$Items
    )

    # Interactive multi-select for -ExcludeMenu: returns the items toggled on
    # with Space, in list order. Esc aborts the run - the user opened the menu
    # to pick exclusions, so a cancel must not fall through to a full setup.
    if ($Items.Count -eq 0) { return @() }

    $selected = New-Object 'bool[]' $Items.Count
    $cursor = 0
    $top = Write-ExcludeMenu -Items $Items -Selected $selected -Cursor $cursor

    while ($true) {
        $key = Read-ConsoleKey
        if ($key.Key -eq 'Escape') { throw 'Exclusion menu cancelled.' }
        if ($key.Key -eq 'Enter') { break }
        switch ($key.Key) {
            'UpArrow'   { if ($cursor -gt 0) { $cursor-- } }
            'DownArrow' { if ($cursor -lt $Items.Count - 1) { $cursor++ } }
            # The enum member is Spacebar, not Space - 'Space' resolves to $null.
            'Spacebar'  { $selected[$cursor] = -not $selected[$cursor] }
            # Toggle-all: select everything unless every item is already on.
            'A'         {
                $target = $selected -contains $false
                for ($i = 0; $i -lt $Items.Count; $i++) { $selected[$i] = $target }
            }
        }
        $top = Write-ExcludeMenu -Items $Items -Selected $selected -Cursor $cursor -Top $top
    }

    $picked = @()
    for ($i = 0; $i -lt $Items.Count; $i++) {
        if ($selected[$i]) { $picked += $Items[$i] }
    }
    Write-Host ''
    return $picked
}

function Resolve-Exclusion {
    param(
        [Parameter(Mandatory)][string[]]$KnownNames,
        [string[]]$Requested,
        [switch]$Menu
    )

    # Turns -Exclude values and/or an -ExcludeMenu selection into the final
    # exclusion list. Unknown names are a hard stop: a typo'd exclude that
    # silently installs the app is worse. A menu cancel comes back as
    # Cancelled (not an exception) so the caller can log and exit gracefully -
    # a $null sentinel would be ambiguous because the pipeline flattens an
    # empty @() to nothing.
    # Split on commas/whitespace too: powershell.exe -File hands -Exclude
    # 'git,vscode' over as one argument, and the README promises
    # comma- or space-separated names whichever way it was parsed.
    $excluded = @($Requested | ForEach-Object { "$_" -split '[,\s]+' } | Where-Object { $_ })
    $unknown = @($excluded | Where-Object { $_ -notin $KnownNames })
    if ($unknown.Count -gt 0) {
        throw "Unknown app(s) for -Exclude: $($unknown -join ', '). Valid names: $($KnownNames -join ', ')"
    }
    if ($Menu) {
        try {
            $excluded += @(Show-ExcludeMenu -Items $KnownNames)
        } catch {
            if ($_.Exception.Message -notlike '*cancelled*') { throw }
            return [pscustomobject]@{ Excluded = @(); Cancelled = $true }
        }
    }
    return [pscustomobject]@{ Excluded = $excluded; Cancelled = $false }
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $identity).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Add-BinDirToUserPath {
    param(
        [Parameter(Mandatory)][string]$BinDir,
        # Registry seams for tests (same pattern as Sync-SessionPath's
        # -MachinePath/-UserPath): the defaults read/write the real user PATH.
        [string]$UserPath = [Environment]::GetEnvironmentVariable('Path', 'User'),
        [scriptblock]$SetUserPath = { param($Value) [Environment]::SetEnvironmentVariable('Path', $Value, 'User') }
    )

    # Per-user installers (uv, fnm) keep binaries here; keep it on PATH,
    # persistently for future shells and in the current session. Entries are
    # compared without trailing separators, so '...\bin\' and '...\bin' count
    # as the same directory instead of gaining a duplicate.
    $canonical = $BinDir.TrimEnd('\', '/')
    $storedEntries = @(($UserPath -split ';') | ForEach-Object { $_.TrimEnd('\', '/') } | Where-Object { $_ })
    if ($storedEntries -notcontains $canonical) {
        $newPath = if ($UserPath) { "$UserPath;$canonical" } else { $canonical }
        & $SetUserPath $newPath
        Write-Log -Message "Added $canonical to the user PATH."
    }
    $sessionEntries = @(($env:Path -split ';') | ForEach-Object { $_.TrimEnd('\', '/') } | Where-Object { $_ })
    if ($sessionEntries -notcontains $canonical) {
        $env:Path += ';' + $canonical
    }
}

function Sync-SessionPath {
    param(
        [string]$MachinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine'),
        [string]$UserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    )

    # Realign this session's PATH with the persisted stores, the way a new
    # session computes it (Machine, then User), so steps later in the run see
    # tools a machine-wide installer just registered - installers update the
    # registry, not this process's copy of PATH. Session-only entries (added
    # mid-run, never persisted) are kept at the end rather than dropped, and
    # duplicates collapse. The parameters exist so tests can stub the registry
    # (same pattern as Get-VsWorkloadInstallPath's -VsWherePath).
    $fresh = @((@($MachinePath, $UserPath) -join ';') -split ';' | Where-Object { $_ })
    $sessionOnly = @(($env:Path -split ';') | Where-Object { $_ -and $_ -notin $fresh })
    $env:Path = ((@($fresh) + @($sessionOnly)) | Select-Object -Unique) -join ';'
}

function Get-InstalledVersion {
    param(
        [Parameter(Mandatory)]
        [string]$NamePattern,
        # Per-user installers (Obsidian) pass this so a stale machine-wide
        # entry cannot shadow the per-user one; the default scans machine
        # hives first, which suits machine-wide installers.
        [switch]$UserFirst
    )

    # Uninstall entries live in the 64-bit, 32-bit, and per-user hives.
    $machineKeyPaths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $userKeyPaths = @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')
    $keyPaths = if ($UserFirst) { $userKeyPaths + $machineKeyPaths } else { $machineKeyPaths + $userKeyPaths }
    $entry = Get-ItemProperty $keyPaths -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match $NamePattern } |
        Select-Object -First 1
    if (-not $entry) { return $null }
    if (-not $entry.DisplayVersion) {
        Write-Log -Level WARN -Message "'$($entry.DisplayName)' has no DisplayVersion - treating as absent."
        return $null
    }
    if ($entry.DisplayVersion -match '(\d+(\.\d+)+)') {
        return [version]$Matches[1]
    }
    Write-Log -Level WARN -Message "'$($entry.DisplayName)' has unparseable DisplayVersion '$($entry.DisplayVersion)' - treating as absent."
    return $null
}

# --- Staged manifest (setup\staged.json): the map -Offline runs install from.
# Key = GitHub repo or app name; the cache file name is re-derived from the
# entry, never stored, so it always matches what staging downloaded.

function Get-StagedManifestPath {
    # Same repo-root derivation as Initialize-SetupLog: this lib lives in steps\lib\.
    $repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    return (Join-Path $repoRoot 'setup\staged.json')
}

function Read-StagedIndex {
    # Load the manifest into the run's index. setup.ps1 calls this at start;
    # a corrupt manifest degrades to empty (with a warning), not a dead run.
    $global:WindowsSetupStagedIndex = [ordered]@{}
    $manifestPath = Get-StagedManifestPath
    if (-not (Test-Path $manifestPath)) { return }
    try {
        # Assign before wrapping: 5.1 emits a multi-element JSON array from
        # ConvertFrom-Json as one pipeline object, so @(pipeline) would nest
        # the whole manifest into a single array-keyed entry; @() on the
        # variable enumerates it in both shells.
        $parsed = Get-Content $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json
        foreach ($entry in @($parsed)) {
            if ($entry.key -and $entry.tag -and $entry.assetName -and $entry.url) {
                $global:WindowsSetupStagedIndex[$entry.key] = $entry
            }
        }
    } catch {
        Write-Log -Level WARN -Message "staged.json is unreadable ($($_.Exception.Message)) - continuing with an empty index."
    }
}

function Write-StagedIndex {
    # Persist the index. setup.ps1 calls this at the end of a non-offline run;
    # an empty index writes nothing, so a run that resolved no releases cannot
    # clobber an existing manifest.
    if (-not $global:WindowsSetupStagedIndex -or $global:WindowsSetupStagedIndex.Count -eq 0) { return }
    $manifestPath = Get-StagedManifestPath
    New-Item -ItemType Directory -Path (Split-Path $manifestPath -Parent) -Force | Out-Null
    @($global:WindowsSetupStagedIndex.Values) | ConvertTo-Json -Depth 5 | Set-Content -Path $manifestPath -Encoding ASCII
}

function Register-StagedEntry {
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string]$Tag,
        [Parameter(Mandatory)][string]$AssetName,
        [Parameter(Mandatory)][string]$Url
    )
    if (-not $global:WindowsSetupStagedIndex) { $global:WindowsSetupStagedIndex = [ordered]@{} }
    $global:WindowsSetupStagedIndex[$Key] = [pscustomobject]@{
        key       = $Key
        tag       = $Tag
        assetName = $AssetName
        url       = $Url
    }
}

function Get-StagedEntry {
    param([Parameter(Mandatory)][string]$Key)
    if (-not $global:WindowsSetupStagedIndex) { return $null }
    if ($global:WindowsSetupStagedIndex.Contains($Key)) { return $global:WindowsSetupStagedIndex[$Key] }
    return $null
}

function Get-SetupCacheFilter {
    param(
        [Parameter(Mandatory)][string]$Key   # staged key: GitHub repo or app name
    )

    # Filename filters identifying a step's cached installers in setup\, so a
    # run can prune the ones older than the release it resolved. 7zip is absent
    # on purpose - its names compress the version without dots ('7z2606-x64.msi'
    # for tag '26.06') and can't be compared reliably; vs_buildtools' bootstrapper
    # and component layout are unversioned by design and never pruned.
    $table = @{
        'notepad-plus-plus/notepad-plus-plus' = @('npp.*.Installer.x64.msi', 'npp.*.Installer.arm64.exe')
        'git-for-windows/git'                 = @('Git-*-64-bit.exe', 'Git-*-arm64.exe')
        'astral-sh/uv'                        = @('*uv-*-pc-windows-msvc.zip')
        'Schniz/fnm'                          = @('*fnm-windows.zip')
        'Kitware/CMake'                       = @('cmake-*.zip')
        'neovim/neovim'                       = @('nvim-*.zip')
        'ffmpeg'                              = @('ffmpeg-release-full-*.7z')
        'obsidianmd/obsidian-releases'        = @('Obsidian-*.exe')
        'mostlygeek/llama-swap'               = @('llama-swap_*.zip')
        'sharkdp/bat'                         = @('bat-*.zip')
        'BurntSushi/ripgrep'                  = @('ripgrep-*.zip')
        'junegunn/fzf'                        = @('fzf-*.zip')
        'cli/cli'                             = @('gh_*.zip')
        'jqlang/jq'                           = @('*-jq-windows-amd64.exe', '*-jq-windows-arm64.exe')
        'Goldziher/basemind'                  = @('basemind-*.zip')
        'anomalyco/opencode'                  = @('*-opencode-windows-x64.zip', '*-opencode-windows-x64-baseline.zip', '*-opencode-windows-arm64.zip')
        'PowerShell/PowerShell'               = @('PowerShell-*-win-x64.msi', 'PowerShell-*-win-arm64.msi')
        'vscode'                              = @('VSCodeUserSetup-*.exe')
        'chrome'                              = @('chrome-*.msi')
        'brave'                               = @('brave-*.exe')
        'vlc'                                 = @('vlc-*.msi')
        'llvm/llvm-project'                   = @('clang+llvm-*-x86_64-pc-windows-msvc.tar.xz', 'clang+llvm-*-aarch64-pc-windows-msvc.tar.xz')
        'niXman/mingw-builds-binaries'        = @('mingw-gcc-*.7z')
        'tree-sitter/tree-sitter'             = @('*-tree-sitter-cli-windows-x64.zip', '*-tree-sitter-cli-windows-arm64.zip')
        'dandavison/delta'                    = @('delta-*.zip')
        'tombi-toml/tombi'                    = @('tombi-cli-*.zip')
    }
    if ($table.Contains($Key)) { return ,$table[$Key] }
    return ,@()
}

function Clear-SetupCache {
    param(
        [Parameter(Mandatory)][string]$Key,
        # Tests point this at $TestDrive; the default is the real setup\ dir
        # (same derivation as the staged manifest).
        [string]$SetupDir = (Split-Path (Get-StagedManifestPath) -Parent)
    )

    # Prune the cached installers a staged key no longer needs: files whose
    # embedded version is older than the release this run resolved. The staged
    # tag is the run's authoritative 'latest', so no extra lookups happen here.
    $entry = Get-StagedEntry -Key $Key
    if (-not $entry) { return }
    $filters = Get-SetupCacheFilter -Key $Key
    if (-not $filters -or $filters.Count -eq 0) { return }

    $keepVersion = Get-SetupVersion -Text "$($entry.tag)"
    if (-not $keepVersion) { return }

    foreach ($filter in $filters) {
        Get-ChildItem -Path $SetupDir -Filter $filter -File -ErrorAction SilentlyContinue | ForEach-Object {
            # Parse the version from the name without its extension: a
            # digit-leading extension ('.7z') would otherwise read as a phantom
            # version segment ('ffmpeg-release-full-8.0.7z' -> 8.0.7, not 8.0)
            # and a stale file could survive pruning against a later release.
            $fileVersion = Get-SetupVersion -Text ([IO.Path]::GetFileNameWithoutExtension($_.Name))
            if ($fileVersion -and $fileVersion -lt $keepVersion) {
                Remove-Item $_.FullName -Force
                Write-Log -Message "Pruned stale cached installer: $($_.Name) ($fileVersion < $keepVersion)"
            }
        }
    }
}

function Test-SkipSentinel {
    # The offline guards (Invoke-SetupDownload, Get-NewestReleaseAsset) set the
    # flag before the step's throw; the setup.ps1 step loop consumes it to skip
    # the step and continue the run.
    if ($global:WindowsSetupOffline -and $global:WindowsSetupSkipStep) {
        $global:WindowsSetupSkipStep = $false
        return $true
    }
    return $false
}

function Get-SetupCacheLeaf {
    param(
        [Parameter(Mandatory)][string]$Leaf,
        [string]$VersionKey
    )

    # Version-keyed cache naming: when the file name doesn't already carry the
    # version, prefix it, so a new release is a cache miss instead of a reuse of
    # the old file. Upstream assets for uv, fnm and jq carry no version at all.
    if ($VersionKey -and -not $Leaf.Contains($VersionKey)) {
        return '{0}-{1}' -f $VersionKey, $Leaf
    }
    return $Leaf
}

function Invoke-SetupDownload {
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$DestinationPath,
        [int]$TimeoutSec = 120
    )

    # Cache by filename: the file lands exactly at DestinationPath, so the
    # caller's own path stays valid for the extraction that follows. Callers
    # that need a version in the name resolve it first with Get-SetupCacheLeaf
    # (asset names for uv/fnm/jq/opencode carry none). .part keeps the final
    # name reserved for complete files only.
    $leaf = Split-Path $DestinationPath -Leaf
    if (Test-Path $DestinationPath) {
        Write-Log -Message "Using cached installer: $leaf"
        return
    }
    # Offline must never reach for the network: flag the step for skipping and
    # stop here; the setup.ps1 loop turns the sentinel into a warning.
    if ($global:WindowsSetupOffline) {
        Write-Log -Level WARN -Message "offline: staged installer '$leaf' is missing - cannot fetch it."
        $global:WindowsSetupSkipStep = $true
        throw "Offline mode: '$leaf' was not staged in setup\; skipping this step."
    }
    New-Item -ItemType Directory -Path (Split-Path $DestinationPath -Parent) -Force | Out-Null
    $partPath = "$DestinationPath.part"

    # Mirrors (gyan.dev included) drop long transfers when they are busy; retry
    # from scratch a few times instead of aborting the whole setup run.
    # -TimeoutSec is what makes a hung mirror recoverable: a socket that accepts
    # and then goes silent would otherwise wait forever, so the retry below
    # never runs. It bounds the wait for the response, not the body.
    $attempts = 3
    for ($attempt = 1; $attempt -le $attempts; $attempt++) {
        Write-Log -Message "Downloading $leaf (attempt $attempt of $attempts)"
        try {
            # -TimeoutSec bounds the wait for response headers in both shells.
            # pwsh 7.4+ also caps the pause between body chunks
            # (-OperationTimeoutSeconds), so a connection that accepts then
            # stalls mid-download recovers via the retry below instead of
            # hanging forever; 5.1's ReadWriteTimeout already does that.
            $requestArgs = @{
                UseBasicParsing = $true
                Uri             = $Url
                OutFile         = $partPath
                TimeoutSec      = $TimeoutSec
                PassThru        = $true
            }
            $pv = $PSVersionTable.PSVersion
            if ($pv.Major -gt 7 -or ($pv.Major -eq 7 -and $pv.Minor -ge 4)) {
                $requestArgs['OperationTimeoutSeconds'] = 60
            }
            $response = Invoke-WebRequest @requestArgs

            # pwsh 7 throws when a body ends early; 5.1 reports it as a complete
            # download, so compare the bytes against the length the server
            # declared - a truncated installer would otherwise be cached and
            # reused by every later run. No response means no declared length to
            # check. 5.1 returns the header as a string, 7 as a string[].
            $size = (Get-Item $partPath -ErrorAction SilentlyContinue).Length
            $declared = if ($response) { [string](@($response.Headers['Content-Length']) -join '') } else { '' }
            if ($declared -and [long]$declared -ne $size) {
                throw "Downloaded $size bytes; the server declared $declared"
            }

            Move-Item -Path $partPath -Destination $DestinationPath -Force
            $sizeMb = [math]::Round((Get-Item $DestinationPath -ErrorAction SilentlyContinue).Length / 1MB)
            Write-Log -Message "Downloaded $leaf ($sizeMb MB)"
            return
        } catch {
            Remove-Item $partPath -Force -ErrorAction SilentlyContinue
            if ($attempt -eq $attempts) { throw }
            Write-Log -Level WARN -Message "Download attempt $attempt failed, retrying: $($_.Exception.Message)"
            Start-Sleep -Seconds (5 * $attempt)
        }
    }
}

function Expand-SetupArchive {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$DestinationPath,
        # Optional self-heal: when extraction fails and this URL is given, the
        # cached archive is deleted and re-downloaded once, then extracted
        # again. Without it, a truncated or tampered cache file would fail
        # every later run; a second failure throws.
        [string]$RedownloadUrl
    )

    # .7z (gyan.dev's full FFmpeg build) and .zip both go through the bsdtar
    # that ships with Windows 11 (System32\tar.exe): far faster than
    # Expand-Archive on big trees, and the System32 path avoids picking up
    # GNU tar from Git. Expand-Archive is the fallback for a .zip tar cannot
    # read; .7z has no fallback (only tar reads it).
    $extractOnce = {
        New-Item -ItemType Directory -Path $DestinationPath -Force | Out-Null
        & (Join-Path $env:SystemRoot 'System32\tar.exe') -xf $Path -C $DestinationPath
        if ($LASTEXITCODE -ne 0) {
            if ($Path -like '*.zip') {
                Write-Log -Level WARN -Message "tar.exe failed on $Path (exit code $LASTEXITCODE) - falling back to Expand-Archive."
                Expand-Archive -Path $Path -DestinationPath $DestinationPath -Force
            } else {
                throw "tar.exe failed to extract $Path (exit code $LASTEXITCODE)."
            }
        }
    }

    try {
        & $extractOnce
        return
    } catch {
        if (-not $RedownloadUrl) { throw }
        Write-Log -Level WARN -Message "Cached archive '$(Split-Path $Path -Leaf)' failed to extract ($($_.Exception.Message)) - deleting and re-downloading once."
        Remove-Item $Path -Force -ErrorAction SilentlyContinue
        Invoke-SetupDownload -Url $RedownloadUrl -DestinationPath $Path
        & $extractOnce
    }
}

function Install-SetupTree {
    param(
        [Parameter(Mandatory)][string]$SourceDir,   # fully extracted in TEMP, validated by the caller
        [Parameter(Mandatory)][string]$Destination  # final per-user install root
    )

    # Swap the old tree aside before moving the new one in. Deleting first
    # destroys a working install when the move then fails on locked files (a
    # running tool, an AV scan); a same-volume rename is atomic, and a failed
    # move rolls the old tree back into place.
    New-Item -ItemType Directory -Path (Split-Path $Destination -Parent) -Force | Out-Null
    if (-not (Test-Path $Destination)) {
        Move-Item -Path $SourceDir -Destination $Destination
        return
    }

    $backup = "$Destination.old"
    if (Test-Path $backup) { Remove-Item $backup -Recurse -Force }
    Move-Item -Path $Destination -Destination $backup
    try {
        Move-Item -Path $SourceDir -Destination $Destination
    } catch {
        $moveError = $_
        try {
            Move-Item -Path $backup -Destination $Destination -Force
        } catch {
            Write-Log -Level WARN -Message "Rollback of $Destination failed ($($_.Exception.Message)); the previous tree is kept at $backup."
        }
        throw $moveError
    }
    Remove-Item $backup -Recurse -Force
}

function Install-MsiSilently {
    param(
        [Parameter(Mandatory)][string]$MsiPath,
        [Parameter(Mandatory)][string]$LogPath
    )

    $msiArgs = @(
        "/i `"$MsiPath`""
        '/quiet'
        '/norestart'
        "/l*v `"$LogPath`""
    ) -join ' '
    Write-Log -Message "msiexec arguments: $msiArgs"

    $proc = if (Test-IsAdmin) {
        Start-Process msiexec -ArgumentList $msiArgs -Wait -PassThru
    } else {
        # Machine-wide install needs admin; this triggers a UAC prompt.
        Start-Process msiexec -ArgumentList $msiArgs -Verb RunAs -Wait -PassThru
    }
    Write-Log -Message "msiexec exit code: $($proc.ExitCode)"
    if ($proc.ExitCode -notin 0, 3010) {
        throw "msiexec exited with $($proc.ExitCode). See log: $LogPath"
    }
    if ($proc.ExitCode -eq 3010) {
        Write-Log -Level WARN -Message 'A restart is required to finish the install.'
    }
}

function Get-WindowsArch {
    switch ($env:PROCESSOR_ARCHITECTURE) {
        'AMD64' { if ($env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' } else { 'x64' } }
        'ARM64' { 'arm64' }
        default { throw "Unsupported architecture: $($env:PROCESSOR_ARCHITECTURE)" }
    }
}

function Test-SetupAvx2 {
    # x64 builds compiled for AVX2 die with "Illegal instruction" on CPUs
    # without it; upstream's installer makes the same check (processor feature
    # 40) to pick its baseline build. The -as [type] guard keeps repeated calls
    # (re-runs, tests) from redefining the P/Invoke.
    $type = 'Win32.Kernel32' -as [type]
    if (-not $type) {
        $type = Add-Type -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool IsProcessorFeaturePresent(int ProcessorFeature);' -Name Kernel32 -Namespace Win32 -PassThru
    }
    return [bool]$type::IsProcessorFeaturePresent(40)
}

function Get-RedirectLocation {
    param(
        [Parameter(Mandatory)]
        [string]$Url
    )

    # Resolves a redirect's Location header without downloading the body. Used
    # for version redirects (e.g. VS Code's /latest endpoint). HttpWebRequest is
    # used deliberately: Invoke-WebRequest's redirect handling differs between
    # 5.1 and 7 - under -MaximumRedirection 0, 5.1 cannot read the Location at
    # all, while 7 populates ResponseUri inconsistently for HEAD.
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.AllowAutoRedirect = $false
    $req.Method = 'HEAD'
    $req.UserAgent = 'windows-setup-script'
    $resp = $req.GetResponse()
    try {
        return $resp.Headers['Location']
    } finally {
        $resp.Close()
    }
}

function Invoke-SetupRequest {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][string]$Description,  # logged when an attempt fails
        [int]$TimeoutSec = 60,
        [int]$MaxAttempts = 3,
        # Return the body verbatim as text. Invoke-RestMethod parses by content
        # type: gyan.dev's .ver file ('8.0') comes back as [double] on 5.1,
        # which stringifies to '8' and loses the version the caller needs.
        [switch]$Raw
    )

    # Version lookups hit the same flaky hosts as the downloads, so they get the
    # same treatment: bounded attempts, then give up. -TimeoutSec keeps a socket
    # that accepts and then goes silent from stalling the run.
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        # GitHub and gyan.dev reject pre-TLS 1.2; 5.1's default can lag on locked-down machines.
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        try {
            if ($Raw) {
                return (Invoke-WebRequest -UseBasicParsing -Uri $Uri `
                    -Headers @{ 'User-Agent' = 'windows-setup-script' } -TimeoutSec $TimeoutSec).Content
            }
            return Invoke-RestMethod -UseBasicParsing -Uri $Uri `
                -Headers @{ 'User-Agent' = 'windows-setup-script' } -TimeoutSec $TimeoutSec
        } catch {
            if ($attempt -eq $MaxAttempts) { throw }
            # Honor a server-requested wait when the API says so (GitHub 403/429
            # rate limits carry Retry-After; the header reads the same in both
            # shells). Capped so a bogus value cannot stall the run.
            $waitSeconds = 5 * $attempt
            $retryAfter = $null
            try {
                $retryAfter = [int]"$($_.Exception.Response.Headers['Retry-After'])"
            } catch {
                $retryAfter = $null
            }
            if ($retryAfter -gt 0) { $waitSeconds = [math]::Min($retryAfter, 120) }
            Write-Log -Level WARN -Message "$Description attempt $attempt failed, retrying in $waitSeconds s: $($_.Exception.Message)"
            Start-Sleep -Seconds $waitSeconds
        }
    }
}

function Get-NewestReleaseAsset {
    param(
        [Parameter(Mandatory)]
        [string]$Repo,          # e.g. 'PowerShell/PowerShell'
        [Parameter(Mandatory)]
        [string]$AssetPattern,  # regex matched against asset names
        # Optional manifest key when several steps install different assets
        # from one repo: the default key is the repo, which the next step's
        # asset would overwrite.
        [string]$StagedKey,
        [int]$PerPage = 30
    )
    if (-not $StagedKey) { $StagedKey = $Repo }

    # Offline serves the staged release from the manifest instead of the network;
    # no entry means the app was never staged, so return $null (the step's
    # existing handling decides skip vs. fail).
    if ($global:WindowsSetupOffline) {
        $staged = Get-StagedEntry -Key $StagedKey
        if ($staged) {
            Write-Log -Message "offline: using staged release for $StagedKey ($($staged.tag))."
            return [pscustomobject]@{
                TagName     = $staged.tag
                AssetName   = $staged.assetName
                DownloadUrl = $staged.url
            }
        }
        Write-Log -Level WARN -Message "offline: no staged release recorded for $StagedKey."
        # Nothing can be installed from: arm the skip sentinel so the callers'
        # 'Cannot proceed' throws reach setup.ps1's loop as WARN + skip (the
        # README's offline contract), not a dead run.
        $global:WindowsSetupSkipStep = $true
        return $null
    }

    # Fast path: releases/latest is the newest non-prerelease, non-draft
    # release, so one small call replaces the 30-release scan. When its assets
    # don't match (e.g. PowerShell's MSIX-only releases) or the call fails,
    # fall back to the scan, which stays the authoritative answer. The shape
    # guard keeps array-shaped responses (mocks, unexpected payloads) on the
    # scan path; the single attempt avoids paying the backoff twice when the
    # API is down (the scan retries properly).
    try {
        $latest = Invoke-SetupRequest -Uri "https://api.github.com/repos/$Repo/releases/latest" `
            -Description "GitHub latest-release lookup ($Repo)" -MaxAttempts 1
        if ($latest -isnot [array]) {
            $candidate = $latest.assets | Where-Object { $_.name -match $AssetPattern } | Select-Object -First 1
            if ($candidate) {
                Register-StagedEntry -Key $StagedKey -Tag $latest.tag_name -AssetName $candidate.name -Url $candidate.browser_download_url
                return [pscustomobject]@{
                    TagName     = $latest.tag_name
                    AssetName   = $candidate.name
                    DownloadUrl = $candidate.browser_download_url
                }
            }
        }
    } catch {
        Write-Log -Level WARN -Message "Fast-path latest-release lookup failed for $Repo - falling back to the release scan: $($_.Exception.Message)"
    }

    $releases = Invoke-SetupRequest `
        -Uri "https://api.github.com/repos/$Repo/releases?per_page=$PerPage" `
        -Description "GitHub release lookup ($Repo)"

    foreach ($r in $releases) {
        if ($r.prerelease -or $r.draft) { continue }
        $candidate = $r.assets | Where-Object { $_.name -match $AssetPattern } | Select-Object -First 1
        if ($candidate) {
            # Record so a later -Offline run can serve this release from setup\.
            Register-StagedEntry -Key $StagedKey -Tag $r.tag_name -AssetName $candidate.name -Url $candidate.browser_download_url
            return [pscustomobject]@{
                TagName     = $r.tag_name
                AssetName   = $candidate.name
                DownloadUrl = $candidate.browser_download_url
            }
        }
    }
    return $null
}

function ConvertTo-SetupVersion {
    param(
        [Parameter(Mandatory)][string]$Text
    )

    # System.Version needs at least major.minor from a string; integer-only
    # versions (llama-swap tags like v283) pad to N.0 so the [version]
    # comparisons used everywhere else keep working.
    if ($Text -notmatch '\.') { $Text = "$Text.0" }
    return [version]$Text
}

function Get-SetupVersion {
    param(
        [Parameter(Mandatory)][string]$Text
    )

    # Pull the first version out of a release tag or cache file name ('v0.13.0',
    # 'jq-1.8.2', 'Git-2.56.1.2-64-bit.exe', 'llama-swap_284_windows_amd64.zip').
    # A dotted run wins and stops at the first non-digit segment (so a git tag's
    # '.windows.1' suffix doesn't leak in); integer-only tags fall back to
    # ConvertTo-SetupVersion's padding. $null when nothing parsable exists, so
    # callers WARN and skip instead of a bare [version] cast that throws on an
    # unexpected tag shape.
    if ($Text -match '(\d+(?:\.\d+)+)') { return [version]$Matches[1] }
    if ($Text -match '(\d+)') { return ConvertTo-SetupVersion -Text $Matches[1] }
    return $null
}

function Get-SetupExeVersion {
    param(
        [Parameter(Mandatory)][string]$ExePath,
        [Parameter(Mandatory)][string]$VersionPattern  # must capture the version
    )

    # Returns the version a tool reports for itself, or $null when the file is
    # absent or its output does not match, so callers treat that as 'not
    # installed'. Tools format the line differently (jq prefixes its own name),
    # so the caller supplies the regex.
    if (-not (Test-Path $ExePath)) { return $null }

    # Merging native stderr under ErrorActionPreference 'Stop' throws on 5.1, so
    # relax it for this call only; an unparseable line still means 'unknown'.
    $ErrorActionPreference = 'Continue'
    $out = @(& $ExePath --version 2>&1)

    foreach ($line in $out) {
        if ("$line" -match $VersionPattern) { return ConvertTo-SetupVersion -Text $Matches[1] }
    }
    return $null
}

function Install-SetupReleaseExe {
    param(
        [Parameter(Mandatory)][string]$Repo,          # e.g. 'BurntSushi/ripgrep'
        [Parameter(Mandatory)][string]$AssetPattern,  # arch-specific regex over asset names
        [Parameter(Mandatory)][string]$TargetExe,     # leaf name in ~\.local\bin, e.g. 'rg.exe'
        [Parameter(Mandatory)][string]$CommandName,   # what the user types, for the shadow warning
        [string]$SourceExe,                           # exe inside a zip; unused for a bare exe
        # Must capture the version in group 1. The default covers x.y.z tags;
        # integer-tag repos (llama-swap: v283) pass '(\d+)'.
        [string]$VersionPattern = '(\d+\.\d+(?:\.\d+)?)',
        # Manifest key; defaults to the repo. Same-repo multi-binary steps pass
        # their own key so their staged entries don't overwrite each other.
        [string]$StagedKey
    )

    # Per-user install for tools that ship one self-contained executable: the exe
    # lands in ~\.local\bin, which uv and fnm already keep on PATH, so no new
    # PATH entry is needed. Idempotent: skipped when the installed version
    # already matches the latest release. No elevation.
    $repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $setupDir = Join-Path $repoRoot 'setup'
    $binDir = Join-Path $env:USERPROFILE '.local\bin'
    $targetPath = Join-Path $binDir $TargetExe

    $installed = Get-SetupExeVersion -ExePath $targetPath -VersionPattern $VersionPattern
    if ($installed) { Write-Log -Message "Installed $CommandName (per-user): $installed" }

    # --- Desired state: newest release ---
    Write-Log -Message "Looking up the latest $CommandName release..."
    $releaseInfo = $null
    try {
        $releaseInfo = Get-NewestReleaseAsset -Repo $Repo -AssetPattern $AssetPattern -StagedKey $StagedKey
        if (-not $releaseInfo) {
            Write-Log -Level WARN -Message "No $CommandName release asset matched."
        }
    } catch {
        if (-not $installed) { throw }
        # A working install should not hard-fail on a transient lookup error.
        Write-Log -Level WARN -Message "Release lookup failed, keeping installed $CommandName $installed - skipping update: $($_.Exception.Message)"
    }

    $latestVersion = $null
    $tagVersion = $null
    if ($releaseInfo -and $releaseInfo.TagName -match $VersionPattern) {
        # Tags differ per repo ('v0.75.0', 'jq-1.8.2', '16.0.0', 'v283'); the
        # version is the leading number in all of them. The matched text is kept
        # verbatim as the cache key so version-keyed names match the tag's own
        # digits (llama-swap's 'v283' stays '283', not the padded '283.0').
        $tagVersion = $Matches[1]
        $latestVersion = ConvertTo-SetupVersion -Text $tagVersion
        Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"
    } elseif ($releaseInfo) {
        Write-Log -Level WARN -Message "Unparseable tag '$($releaseInfo.TagName)' - treating as no release."
    }

    if (-not $latestVersion -and -not $installed) {
        throw "Cannot proceed: $CommandName is not installed and no release was resolved."
    }

    if ($latestVersion -and $installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "$CommandName $installed is up to date (latest: $latestVersion) - nothing to do."
    } elseif ($releaseInfo -and $latestVersion) {
        # An unparseable tag above already warned and left $latestVersion null;
        # downloading anyway would reinstall the same bytes on every run.
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "$CommandName $installed is older than $latestVersion - upgrading."
        }

        # Cache by version. jq/opencode asset names carry no version, so the
        # leaf gets a version prefix; resolving it here keeps the extraction
        # and copy below reading the exact file the download writes.
        $downloadPath = Join-Path $setupDir (Get-SetupCacheLeaf -Leaf $releaseInfo.AssetName -VersionKey $tagVersion)
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $downloadPath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $(Split-Path $downloadPath -Leaf), not extracting."
        } else {
            New-Item -ItemType Directory -Path $binDir -Force | Out-Null
            # .tar.xz (LLVM's clang-format) goes through the same tar.exe path
            # Expand-SetupArchive already uses for .7z; .tar.zst is not matched -
            # tar.exe cannot read zstd, so no step may resolve one.
            if ($releaseInfo.AssetName -like '*.zip' -or $releaseInfo.AssetName -like '*.tar.xz') {
                $extractDir = Join-Path $env:TEMP ('exe-extract-' + [guid]::NewGuid().ToString('N'))
                New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
                try {
                    Expand-SetupArchive -Path $downloadPath -DestinationPath $extractDir -RedownloadUrl $releaseInfo.DownloadUrl
                    # bat and ripgrep nest the exe in a versioned folder while fzf
                    # puts it at the archive root, so search instead of deriving
                    # the path from the asset name.
                    $src = Get-ChildItem -Path $extractDir -Recurse -Filter $SourceExe -File |
                        Select-Object -First 1
                    if (-not $src) { throw "Expected $SourceExe not found in $($releaseInfo.AssetName)" }
                    Copy-Item -Path $src.FullName -Destination $targetPath -Force
                } finally {
                    Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
                }
            } else {
                # jq ships a bare .exe under a platform-specific name.
                Copy-Item -Path $downloadPath -Destination $targetPath -Force
            }
            Write-Log -Message "Installed $TargetExe to $binDir"
        }
    }

    if (-not $global:WindowsSetupDownloadOnly) {
        # --- Keep the bin dir on PATH (same convention as uv/fnm) ---
        Add-BinDirToUserPath -BinDir $binDir

        # --- Flag a copy of the same tool that resolves first ---
        $existing = Get-Command $CommandName -ErrorAction SilentlyContinue
        if ($existing -and $existing.Source -ne $targetPath) {
            Write-Log -Level WARN -Message "A $CommandName already resolves on PATH ($($existing.Source)); the per-user copy at $targetPath takes precedence only if ~\.local\bin comes earlier on PATH."
        }
    }
}

function Get-SetupModuleVersion {
    param(
        [Parameter(Mandatory)][string]$Name
    )

    # Newest copy of a module anywhere on the module path, or $null. Wrapped
    # so tests can stub it instead of mocking the Get-Module cmdlet.
    $cmd = Get-Module -Name $Name -ListAvailable |
        Sort-Object Version -Descending | Select-Object -First 1
    if ($cmd) { return $cmd.Version }
    return $null
}

function Install-SetupPsModule {
    param(
        [Parameter(Mandatory)][string]$Name
    )

    # Per-user PSGallery module install for PowerShell 7: the CurrentUser
    # scope lands in ~\Documents\PowerShell\Modules, which precedes the
    # bundled $PSHOME\Modules on PSModulePath. Idempotent: skipped when the
    # newest available copy already matches the latest PSGallery version.
    # No elevation; the step re-invokes this under pwsh 7.
    $installed = Get-SetupModuleVersion -Name $Name
    if ($installed) { Write-Log -Message "Installed ${Name}: $installed" }

    # --- Desired state: latest on PSGallery ---
    Write-Log -Message "Looking up the latest $Name on PSGallery..."
    $found = $null
    $lookupError = $null
    try {
        $found = Find-Module -Name $Name -ErrorAction Stop
    } catch {
        $lookupError = $_.Exception.Message
    }

    if ($lookupError) {
        if ($installed) {
            # A working install should not hard-fail on a transient lookup error.
            Write-Log -Level WARN -Message "PSGallery lookup failed, keeping installed ${Name} $installed - skipping update: $lookupError"
            return
        }
        throw "Cannot proceed: ${Name} is not installed and the PSGallery lookup failed: $lookupError"
    }
    if (-not $found) {
        # Definitive absence, not a transient error: a wrong name must surface.
        throw "${Name} was not found on PSGallery - check the module list for a typo."
    }

    $latest = $found.Version
    Write-Log -Message "Resolved latest: ${Name} $latest"

    if ($installed -and $installed -ge $latest) {
        Write-Log -Message "${Name} $installed is up to date (latest: $latest) - nothing to do."
        return
    }
    if ($installed) {
        Write-Log -Message "${Name} $installed is older than $latest - upgrading."
    }

    Write-Log -Message "Installing ${Name} $latest (CurrentUser scope)..."
    # -Force -AllowClobber keep the install fully unattended.
    Install-Module -Name $Name -Scope CurrentUser -Force -AllowClobber -ErrorAction Stop

    # --- Verify ---
    $verified = Get-SetupModuleVersion -Name $Name
    if (-not $verified) {
        throw "${Name} is not visible on the module path after install."
    }
    if ($verified -lt $latest) {
        Write-Log -Level WARN -Message "${Name} reports $verified, expected $latest."
    } else {
        Write-Log -Message "${Name}: $verified"
    }
}

function Get-SetupFileVersion {
    param(
        [Parameter(Mandatory)][string]$Path
    )

    # Reads the version from an executable's version resource, for tools that
    # would launch a UI instead of printing `--version` (Electron apps such as
    # Obsidian). Returns $null when the file is absent or carries no version.
    if (-not (Test-Path $Path)) { return $null }

    $info = (Get-Item $Path).VersionInfo
    $text = if ($info.ProductVersion) { $info.ProductVersion } else { $info.FileVersion }
    if ($text -match '(\d+\.\d+\.\d+)') { return [version]$Matches[1] }
    return $null
}

function Get-VsWorkloadInstallPath {
    param(
        [Parameter(Mandatory)][string]$WorkloadId,
        # vswhere ships with the Visual Studio Installer; the path is its
        # documented location. Tests pass a stub.
        [string]$VsWherePath = (Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe')
    )

    # Query the Visual Studio Installer instead of scanning for binaries: the
    # answer is 'does this workload exist', not 'did some VS product leave a
    # cl.exe behind'. No vswhere means no VS product was ever installed.
    if (-not (Test-Path $VsWherePath)) { return $null }

    # -requires filters to installations that carry the workload and -latest
    # keeps the answer deterministic when several share it. vswhere exits 0 with
    # empty stdout when nothing matches; stderr is dropped so a diagnostic line
    # can never be mistaken for a path.
    $ErrorActionPreference = 'Continue'
    $paths = @(& $VsWherePath -products '*' -requires $WorkloadId -property installationPath -latest 2>$null)

    foreach ($path in $paths) {
        if (-not [string]::IsNullOrWhiteSpace("$path")) { return "$path".Trim() }
    }
    return $null
}
