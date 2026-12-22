#Requires -Version 5.1
# Step: install or upgrade fnm (Schniz/fnm) and wire it into both PowerShell
# profiles so `fnm env` loads in every shell. Per-user, no elevation.
# Idempotent: fnm is version-compared; profiles are only touched when the
# fnm env line is missing.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
$binDir = Join-Path $env:USERPROFILE '.local\bin'

# --- Current state: installed fnm version, if any ---
$installed = $null
if (Get-Command fnm -ErrorAction SilentlyContinue) {
    $versionOut = fnm --version
    if ($versionOut -match '(\d+\.\d+\.\d+)') {
        $installed = [version]$Matches[1]
        Write-Log -Message "Installed fnm: $installed ($versionOut)"
    } else {
        Write-Log -Level WARN -Message "fnm found but version unparseable ('$versionOut') - treating as absent."
    }
}

# --- Desired state: newest stable fnm release ---
# The Windows asset is an x64 build (ARM64 Windows runs it via emulation).
Write-Log -Message 'Looking up the latest fnm release...'
$releaseInfo = $null
try {
    $releaseInfo = Get-NewestReleaseAsset -Repo 'Schniz/fnm' -AssetPattern '-windows\.zip$'
    if (-not $releaseInfo) {
        Write-Log -Level WARN -Message 'No fnm Windows release asset matched.'
    }
} catch {
    if (-not $installed) { throw }
    # A working fnm should not hard-fail on a rate-limited API.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed fnm $installed - skipping update: $($_.Exception.Message)"
}

# --- Install or upgrade fnm ---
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
    throw 'Cannot proceed: fnm is not installed and no release was resolved.'
}

if ($releaseInfo) {
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "fnm $installed is up to date (latest: $latestVersion) - skipping update."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "fnm $installed is older than $latestVersion - upgrading."
        }

        # The asset name carries no version; key the cache by version. The leaf
        # is resolved here so the extraction below reads the exact file the
        # download writes.
        $zipPath = Join-Path $setupDir (Get-SetupCacheLeaf -Leaf $releaseInfo.AssetName -VersionKey $latestVersion.ToString())
        Invoke-SetupDownload -Url $releaseInfo.DownloadUrl -DestinationPath $zipPath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not extracting."
        } else {
            $extractDir = Join-Path $env:TEMP ('fnm-extract-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
            try {
                Expand-SetupArchive -Path $zipPath -DestinationPath $extractDir -RedownloadUrl $releaseInfo.DownloadUrl
                New-Item -ItemType Directory -Path $binDir -Force | Out-Null
                $src = Join-Path $extractDir 'fnm.exe'
                if (-not (Test-Path $src)) { throw "fnm.exe not found in $($releaseInfo.AssetName)" }
                Copy-Item -Path $src -Destination (Join-Path $binDir 'fnm.exe') -Force
                Write-Log -Message "Installed fnm.exe to $binDir"
            } finally {
                Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if ($global:WindowsSetupDownloadOnly) {
    # Nothing was installed; skip PATH, profile integration, and verification.
    return
}

# --- Keep the bin dir on PATH (same convention as uv) ---
Add-BinDirToUserPath -BinDir $binDir

# --- Shell integration: load fnm env from both PowerShell profiles ---
$fnmEnvLine = 'fnm env --use-on-cd --shell powershell | Out-String | Invoke-Expression'
$profilePaths = @(
    (Join-Path $env:USERPROFILE 'Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1')  # Windows PowerShell 5.1
    (Join-Path $env:USERPROFILE 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1')          # PowerShell 7+
)
foreach ($profilePath in $profilePaths) {
    if (-not (Test-Path $profilePath)) {
        New-Item -ItemType Directory -Path (Split-Path $profilePath -Parent) -Force | Out-Null
        New-Item -ItemType File -Path $profilePath -Force | Out-Null
        Write-Log -Message "Created profile: $profilePath"
    }
    $content = Get-Content $profilePath -Raw -ErrorAction SilentlyContinue
    if ($content -match 'fnm env') {
        Write-Log -Message "Profile already integrated: $profilePath"
        continue
    }
    # A profile whose last line lacks a newline would otherwise glue the header
    # onto it ('Import-Module X# fnm ...'), breaking the profile; always start
    # the block on a fresh line.
    $prefix = if ($content -and -not $content.EndsWith("`n")) { "`n" } else { '' }
    "$prefix# fnm (added by windows-setup)`n$fnmEnvLine" | Out-File -FilePath $profilePath -Append -Encoding ascii
    Write-Log -Message "Added fnm env to profile: $profilePath"
}

# --- Verify ---
$fnmVersionOut = fnm --version
if ($latestVersion -and $fnmVersionOut -match '(\d+\.\d+\.\d+)') {
    $fnmNow = [version]$Matches[1]
    if ($fnmNow -lt $latestVersion) {
        Write-Log -Level WARN -Message "fnm reports $fnmNow, expected $latestVersion."
    }
    else {
        Write-Log -Message "fnm: $fnmNow"
    }
}
else {
    Write-Log -Message "fnm now: $fnmVersionOut"
}
