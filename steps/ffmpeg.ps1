#Requires -Version 5.1
# Step: install or upgrade FFmpeg per-user from gyan.dev (release-full).
# gyan.dev exposes the current release as a one-line .ver API, so the version
# comparison works like the other steps; the asset name is fixed while the
# archive's root folder carries the version, so the extracted tree is located
# by its bin\ffmpeg.exe instead of a derived folder name. The full build ships
# only as .7z, which Expand-SetupArchive extracts with Windows' bundled tar.
# Builds are x64-only (ARM64 runs them under Windows emulation) and fully
# static, so the whole tree is extracted to a per-user directory and its bin/
# goes on PATH. Idempotent:
# skips when the marker already matches the latest release. No elevation. A
# pre-existing FFmpeg on PATH (e.g. a manual C:\ffmpeg) shadows the per-user
# install because machine PATH precedes user PATH; it is left untouched but
# flagged in the log.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'
$ffmpegRoot = Join-Path $env:USERPROFILE '.local\ffmpeg'
$ffmpegBin = Join-Path $ffmpegRoot 'bin'
$markerPath = Join-Path $ffmpegRoot '.windows-setup-version'

# --- Current state: version recorded by a previous run of this step ---
$installed = $null
if (Test-Path $markerPath) {
    $markerVersion = Get-Content $markerPath -Raw -ErrorAction SilentlyContinue
    if ($markerVersion -and $markerVersion.Trim() -match '(\d+(\.\d+)+)') {
        $installed = [version]$Matches[1]
        Write-Log -Message "Installed FFmpeg (per-user): $installed"
    }
}

# --- Desired state: newest gyan.dev release-full build ---
$verUrl = 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-full.7z.ver'
$archiveUrl = 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-full.7z'

$latestVersion = $null
if ($global:WindowsSetupOffline) {
    # Offline serves the release a staging run recorded; gyan.dev is never
    # consulted. No entry means FFmpeg was never staged: warn and skip.
    $staged = Get-StagedEntry -Key 'ffmpeg'
    if (-not $staged) {
        Write-Log -Level WARN -Message 'offline: no staged FFmpeg release recorded - skipping.'
        return
    }
    Write-Log -Message "offline: using staged FFmpeg release ($($staged.tag))."
    $latestVersion = [version]$staged.tag
} else {
    Write-Log -Message 'Looking up the latest FFmpeg release on gyan.dev...'
    try {
        # Invoke-RestMethod returns a string on 7 and a decimal on 5.1; -match
        # coerces invariantly.
        $verText = Invoke-SetupRequest -Uri $verUrl -Description 'gyan.dev version lookup'
        if ($verText -match '(\d+(\.\d+)+)') {
            $latestVersion = [version]$Matches[1]
            Write-Log -Message "Resolved release: ffmpeg-release-full $latestVersion"
            # Record so a later -Offline run can serve this release from setup\.
            Register-StagedEntry -Key 'ffmpeg' -Tag "$latestVersion" -AssetName ('ffmpeg-release-full-{0}.7z' -f $latestVersion) -Url $archiveUrl
        } else {
            Write-Log -Level WARN -Message "Unparseable version '$verText' at $verUrl - treating as no release."
        }
    } catch {
        if (-not $installed) { throw }
        # A working FFmpeg should not hard-fail on a transient lookup error.
        Write-Log -Level WARN -Message "Version lookup failed, keeping installed FFmpeg $installed - skipping update: $($_.Exception.Message)"
    }
}

if (-not $latestVersion -and -not $installed) {
    throw 'Cannot proceed: FFmpeg is not installed and no release version was resolved.'
}

if ($latestVersion) {
    if ($installed -and $installed -ge $latestVersion -and -not $global:WindowsSetupForceDownload) {
        Write-Log -Message "FFmpeg $installed is up to date (latest: $latestVersion) - nothing to do."
    } else {
        if ($installed -and $installed -lt $latestVersion) {
            Write-Log -Message "FFmpeg $installed is older than $latestVersion - upgrading."
        }

        # Cache by version so a new release re-downloads.
        $archivePath = Join-Path $setupDir ('ffmpeg-release-full-{0}.7z' -f $latestVersion)
        Invoke-SetupDownload -Url $archiveUrl -DestinationPath $archivePath

        if ($global:WindowsSetupDownloadOnly) {
            Write-Log -Message 'download-only: fetched ffmpeg-release-full.7z, not extracting.'
        } else {
            $extractDir = Join-Path $env:TEMP ('ffmpeg-extract-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
            try {
                Expand-SetupArchive -Path $archivePath -DestinationPath $extractDir
                # Find the tree that holds bin\ffmpeg.exe; the root folder is
                # versioned (e.g. ffmpeg-9.1-full_build) while the asset name
                # is fixed, so it cannot be derived from the download.
                $srcRoot = $extractDir
                foreach ($dir in (Get-ChildItem $extractDir -Directory)) {
                    if (Test-Path (Join-Path $dir.FullName 'bin\ffmpeg.exe')) {
                        $srcRoot = $dir.FullName
                        break
                    }
                }
                if (-not (Test-Path (Join-Path $srcRoot 'bin\ffmpeg.exe'))) {
                    throw 'Expected bin\ffmpeg.exe not found in ffmpeg-release-full.7z'
                }
                if (Test-Path $ffmpegRoot) { Remove-Item $ffmpegRoot -Recurse -Force }
                New-Item -ItemType Directory -Path (Split-Path $ffmpegRoot -Parent) -Force | Out-Null
                Move-Item -Path $srcRoot -Destination $ffmpegRoot -Force
                $latestVersion.ToString() | Out-File -FilePath $markerPath -Encoding ascii
                Write-Log -Message "Installed FFmpeg $latestVersion to $ffmpegRoot"
            } finally {
                Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if (-not $global:WindowsSetupDownloadOnly) {
    # --- Keep the bin dir on PATH (same convention as uv/fnm/neovim/cmake) ---
    Add-BinDirToUserPath -BinDir $ffmpegBin

    # --- Flag an existing FFmpeg that shadows the per-user one ---
    $ffmpegCmd = Get-Command ffmpeg -ErrorAction SilentlyContinue
    if ($ffmpegCmd -and $ffmpegCmd.Source -notlike "*$ffmpegBin*") {
        Write-Log -Level WARN -Message "An FFmpeg already resolves on PATH ($($ffmpegCmd.Source)); the per-user version is installed at $ffmpegBin and takes precedence only if its bin comes earlier on PATH. Remove the existing install if unwanted."
    }
}
