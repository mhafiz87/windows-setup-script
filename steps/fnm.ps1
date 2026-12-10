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

if (-not $releaseInfo -and -not $installed) {
    throw 'Cannot proceed: fnm is not installed and no release was resolved.'
}

# --- Install or upgrade fnm ---
if ($releaseInfo) {
    $latestVersion = [version]($releaseInfo.TagName -replace '^v', '')
    Write-Log -Message "Resolved release: $($releaseInfo.TagName) ($($releaseInfo.AssetName))"

    if ($installed -and $installed -ge $latestVersion) {
        Write-Log -Message "fnm $installed is up to date (latest: $latestVersion) - skipping update."
    } else {
        if ($installed) {
            Write-Log -Message "fnm $installed is older than $latestVersion - upgrading."
        }

        # Download atomically: the final name only exists for complete files.
        New-Item -ItemType Directory -Path $setupDir -Force | Out-Null
        $zipPath = Join-Path $setupDir $releaseInfo.AssetName
        if (Test-Path $zipPath) {
            Write-Log -Message "Using cached archive: $($releaseInfo.AssetName)"
        } else {
            $partPath = "$zipPath.part"
            Write-Log -Message "Downloading $($releaseInfo.TagName): $($releaseInfo.AssetName)"
            Invoke-WebRequest -UseBasicParsing -Uri $releaseInfo.DownloadUrl -OutFile $partPath
            Move-Item -Path $partPath -Destination $zipPath -Force
        }

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message "download-only: fetched $($releaseInfo.AssetName), not extracting."
        } else {
            $extractDir = Join-Path $env:TEMP ('fnm-extract-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
            try {
                Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force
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
    "# fnm (added by windows-setup)`n$fnmEnvLine" | Out-File -FilePath $profilePath -Append -Encoding ascii
    Write-Log -Message "Added fnm env to profile: $profilePath"
}

# --- Verify ---
Write-Log -Message "fnm now: $(fnm --version)"
