#Requires -Version 5.1
# Step: install or upgrade uv (latest GitHub release), then ensure the latest
# Python is the uv-managed default via `uv python install --default`.
# Idempotent: uv is version-compared against the latest release; the python
# install no-ops inside uv when the default is already current.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
# uv's official bin directory (where its installers put uv.exe and python shims).
$binDir = Join-Path $env:USERPROFILE '.local\bin'

# --- Current state: installed uv version, if any ---
$installed = $null
if (Get-Command uv -ErrorAction SilentlyContinue) {
    $versionOut = uv --version
    if ($versionOut -match '(\d+\.\d+\.\d+)') {
        $installed = [version]$Matches[1]
        Write-Log -Message "Installed uv: $installed ($versionOut)"
    } else {
        Write-Log -Level WARN -Message "uv found but version unparseable ('$versionOut') - treating as absent."
    }
}

# --- Desired state: newest stable uv release ---
$arch = Get-WindowsArch
$assetArch = if ($arch -eq 'arm64') { 'aarch64' } else { 'x86_64' }
Write-Log -Message "Looking up the latest uv $arch release..."

$releaseInfo = $null
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'astral-sh/uv' -AssetPattern "-$assetArch-pc-windows-msvc\.zip$"
    if (-not $releaseInfo) {
        Write-Log -Level WARN -Message "No uv release asset matched '-$assetArch-pc-windows-msvc.zip'."
    }
} catch {
    if (-not $installed) { throw }
    # A working uv should not hard-fail on a rate-limited API.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed uv $installed - skipping update: $($_.Exception.Message)"
}

# --- Install or upgrade uv ---
# Parse first: an unparseable tag nulls $releaseInfo so the guard below treats
# it exactly like a failed lookup.
$latestVersion = $null
if ($releaseInfo) {
    $latestVersion = Get-SetupVersion -Text $releaseInfo.TagName
    if (-not $latestVersion) {
        Write-Log -Level WARN -Message "Unparseable tag '$($releaseInfo.TagName)' - treating as no release."
        $releaseInfo = $null
    }
}

if (-not $releaseInfo -and -not $installed) {
    throw 'Cannot proceed: uv is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "uv $installed is up to date (latest: $latestVersion) - skipping update."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "uv $installed is older than $latestVersion - upgrading."
        }

        # The asset name carries no version; key the cache by version. The leaf
        # is resolved here so the extraction below reads the exact file the
        # download writes.
        $zipPath = Join-Path $setupDir (Get-SetupCacheLeaf -Leaf $releaseInfo.AssetName -VersionKey $latestVersion.ToString())
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $zipPath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not extracting."
        } else {
            $extractDir = Join-Path $env:TEMP ('uv-extract-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
            try {
                Expand-SetupArchive -Path $zipPath -DestinationPath $extractDir -RedownloadUrl $releaseInfo.DownloadUrl
                New-Item -ItemType Directory -Path $binDir -Force | Out-Null
                foreach ($exe in 'uv.exe', 'uvx.exe', 'uvw.exe') {
                    $src = Join-Path $extractDir $exe
                    if (Test-Path $src) {
                        Copy-Item -Path $src -Destination (Join-Path $binDir $exe) -Force
                        Write-Log -Message "Installed $exe to $binDir"
                    }
                }
            } finally {
                Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if ($global:WindowsSetupDownloadOnly) {
    # Nothing was installed; skip PATH, the python delegation, and verification.
    return
}

# --- Ensure uv's bin dir is on PATH (official installer behavior) ---
Add-BinDirToUserPath -BinDir $binDir

if ($global:WindowsSetupOffline) {
    # uv resolves 'latest' over the network, so the delegation can only run
    # online; an offline run keeps whatever Python is already the default
    # (same stance as the nodejs and powershell-modules steps).
    Write-Log -Level WARN -Message 'offline: the Python delegation needs the network - keeping the current Python default.'
    return
}

# --- Python: delegate convergence to uv. `uv python install --default` resolves
# the latest version itself, no-ops when already installed, and never overwrites
# executables it does not manage. ---
Write-Log -Message 'Ensuring the latest Python is the uv-managed default...'
# uv writes progress to stderr; on 5.1, merging native stderr under
# ErrorActionPreference 'Stop' throws on the first stderr record, so relax it
# for this call only - the exit code check below still catches real failures.
$ErrorActionPreference = 'Continue'
$pythonOut = @(uv python install --default 2>&1)
$ErrorActionPreference = 'Stop'
foreach ($line in $pythonOut) {
    Write-Log -Message "uv: $line"
}
if ($LASTEXITCODE -ne 0) {
    throw "uv python install --default failed with exit code $LASTEXITCODE"
}

# --- Verify ---
if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
    throw 'python is not on PATH after uv python install --default.'
}
$uvVersionOut = uv --version
if ($latestVersion -and $uvVersionOut -match '(\d+\.\d+\.\d+)') {
    $uvNow = [version]$Matches[1]
    if ($uvNow -lt $latestVersion) {
        Write-Log -Level WARN -Message "uv reports $uvNow, expected $latestVersion."
    }
    else {
        Write-Log -Message "uv: $uvNow"
    }
}
else {
    Write-Log -Message "uv now: $uvVersionOut"
}
Write-Log -Message "python now: $(python --version)"
