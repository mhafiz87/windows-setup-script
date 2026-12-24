#Requires -Version 5.1
# Step: install or upgrade gcc (WinLibs MinGW-w64, niXman/mingw-builds-binaries)
# per-user. WinLibs ships the whole toolchain as one .7z whose single root
# folder is 'mingw64' (bin/ plus the rest of the tree), so the tree is installed
# to a per-user directory and its bin/ goes on PATH. Upstream publishes no
# Windows arm64 build, so ARM64 machines run the x86_64 build under emulation
# (same situation as Obsidian/llama-swap/rumdl). Idempotency is release-tag
# equality, not a semantic version compare: WinLibs re-cuts a gcc release as
# rev2/rev3 (rebuilt toolchain, same gcc version) and 'gcc --version' cannot
# see the rev, so the marker file records the full tag (e.g.
# '16.2.0-rt_v14-rev1'). No elevation. An existing gcc on PATH is flagged in
# the log.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
$mingwRoot = Join-Path $env:USERPROFILE '.local\mingw64'
$mingwBin = Join-Path $mingwRoot 'bin'
$markerPath = Join-Path $mingwRoot '.windows-setup-version'

# --- Current state: release tag recorded by a previous run of this step ---
$installedTag = $null
if (Test-Path $markerPath) {
    $markerTag = Get-Content $markerPath -Raw -ErrorAction SilentlyContinue
    if ($markerTag -and $markerTag.Trim()) {
        $installedTag = $markerTag.Trim()
        Write-Log -Message "Installed gcc (per-user): $installedTag"
    }
}

# --- Desired state: newest WinLibs release with an x86_64 posix-seh-ucrt build ---
Write-Log -Message 'Looking up the latest WinLibs MinGW-w64 release...'
$releaseInfo = $null
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'niXman/mingw-builds-binaries' `
        -AssetPattern '^x86_64-.*-release-posix-seh-ucrt-.*\.7z$'
    if (-not $releaseInfo) {
        Write-Log -Level WARN -Message 'No WinLibs x86_64 posix-seh-ucrt release asset matched.'
    }
} catch {
    if (-not $installedTag) { throw }
    # A working gcc should not hard-fail on a rate-limited API.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed gcc $installedTag - skipping update: $($_.Exception.Message)"
}

if (-not $releaseInfo -and -not $installedTag) {
    throw 'Cannot proceed: gcc is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installedTag -and $installedTag -eq $releaseInfo.TagName -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "gcc $installedTag is up to date (latest: $($releaseInfo.TagName)) - nothing to do."
    } else {
        if ($installedTag) {
            Write-Log -Message "gcc $installedTag differs from the latest $($releaseInfo.TagName) - installing."
        }

        # Cache by release tag so a new release (including a rev re-cut) re-downloads.
        $archivePath = Join-Path $setupDir ('mingw-gcc-{0}.7z' -f $releaseInfo.TagName)
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $archivePath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $(Split-Path $archivePath -Leaf), not extracting."
        } else {
            # Extract the full tree; the archive's single root folder is 'mingw64'.
            $extractDir = Join-Path $env:TEMP ('mingw-gcc-extract-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
            try {
                Expand-SetupArchive -Path $archivePath -DestinationPath $extractDir -RedownloadUrl $releaseInfo.DownloadUrl
                $srcRoot = Join-Path $extractDir 'mingw64'
                if (-not (Test-Path $srcRoot)) { throw "Expected folder 'mingw64' not found in $($releaseInfo.AssetName)" }
                Install-SetupTree -SourceDir $srcRoot -Destination $mingwRoot
                $releaseInfo.TagName | Out-File -FilePath $markerPath -Encoding ascii
                Write-Log -Message "Installed gcc $($releaseInfo.TagName) to $mingwRoot"
            } finally {
                Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if (-not $global:WindowsSetupDownloadOnly) {
    # --- Keep the bin dir on PATH (same convention as uv/fnm/neovim/cmake) ---
    Add-BinDirToUserPath -BinDir $mingwBin

    # --- Flag an existing gcc that shadows the per-user one ---
    $gccCmd = Get-Command gcc -ErrorAction SilentlyContinue
    if ($gccCmd -and $gccCmd.Source -notlike "*$mingwBin*") {
        Write-Log -Level WARN -Message "A gcc already resolves on PATH ($($gccCmd.Source)); the per-user version is installed at $mingwBin and takes precedence only if its bin comes earlier on PATH."
    }
}