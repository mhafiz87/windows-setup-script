#Requires -Version 5.1
# Step: install or upgrade Node.js to the latest LTS release from nodejs.org.
# Idempotent: skips when the installed node is already at or newer than the
# target LTS. Node's MSI bundles npm and PATH integration; no settings prompts.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # otherwise 5.1 downloads crawl

$repoRoot = Split-Path $PSScriptRoot -Parent
$setupDir = Join-Path $repoRoot 'setup'

# --- Current state: installed node version, if any ---
$installed = $null
if (Get-Command node -ErrorAction SilentlyContinue) {
    $versionOut = node --version
    if ($versionOut -match 'v?(\d+\.\d+\.\d+)') {
        $installed = [version]$Matches[1]
        Write-Log -Message "Installed node: $installed ($versionOut)"
    } else {
        Write-Log -Level WARN -Message "node found but version unparseable ('$versionOut') - treating as absent."
    }
}

# --- Desired state: latest LTS release ---
# index.json leads with prereleases, so filter them out; the LTS channel is the
# newest entry with an lts codename set.
Write-Log -Message 'Looking up the latest Node.js LTS release...'
$release = $null
try {
    $index = Invoke-RestMethod -UseBasicParsing `
        -Uri 'https://nodejs.org/dist/index.json' `
        -Headers @{ 'User-Agent' = 'windows-setup-script' }
    $release = $index | Where-Object { $_.version -notmatch '-' -and $_.lts } | Select-Object -First 1
} catch {
    if (-not $installed) { throw }
    # A working node should not hard-fail on a network failure.
    Write-Log -Level WARN -Message "Release lookup failed, keeping installed node $installed - skipping: $($_.Exception.Message)"
}

if (-not $release -and -not $installed) {
    throw 'Cannot proceed: node is not installed and no LTS release was resolved.'
}
if (-not $release) {
    Write-Log -Level WARN -Message 'No Node.js LTS release resolved - keeping installed node.'
}

if ($release) {
    $targetVersion = [version]($release.version -replace '^v', '')

    # Confirm the MSI asset exists for this architecture.
    $arch = Get-WindowsArch
    $fileToken = if ($arch -eq 'arm64') { 'win-arm64-msi' } else { 'win-x64-msi' }
    if ($release.files -notcontains $fileToken) {
        throw "Node.js $($release.version) does not ship a $fileToken asset."
    }
    $archSuffix = if ($arch -eq 'arm64') { 'arm64' } else { 'x64' }

    Write-Log -Message "Resolved LTS release: $($release.version) ($($release.lts))"

    if ($installed -and $installed -ge $targetVersion) {
        Write-Log -Message "node $installed is up to date (LTS target: $targetVersion) - nothing to do."
    } else {
        if ($installed) {
            Write-Log -Message "node $installed is older than $targetVersion - upgrading."
        }

        # --- Download (cached by filename, which embeds the version) ---
        New-Item -ItemType Directory -Path $setupDir -Force | Out-Null
        $assetName = "node-$($release.version)-$archSuffix.msi"
        $msiPath = Join-Path $setupDir $assetName
        if (Test-Path $msiPath) {
            Write-Log -Message "Using cached installer: $assetName"
        } else {
            $partPath = "$msiPath.part"
            $url = "https://nodejs.org/dist/$($release.version)/$assetName"
            Write-Log -Message "Downloading $($release.version): $assetName"
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $partPath
            Move-Item -Path $partPath -Destination $msiPath -Force
        }

        # --- Install ---
        $logPath = Join-Path $setupDir 'node-install.log'
        $msiArgs = @(
            "/i `"$msiPath`""
            '/quiet'
            '/norestart'
            "/l*v `"$logPath`""
        ) -join ' '
        Write-Log -Message "msiexec arguments: $msiArgs"

        Write-Log -Message "Installing $($release.version)... MSI engine log: $logPath"
        $proc = if (Test-IsAdmin) {
            Start-Process msiexec -ArgumentList $msiArgs -Wait -PassThru
        } else {
            # Machine-wide install needs admin; this triggers a UAC prompt.
            Start-Process msiexec -ArgumentList $msiArgs -Verb RunAs -Wait -PassThru
        }
        Write-Log -Message "msiexec exit code: $($proc.ExitCode)"
        if ($proc.ExitCode -notin 0, 3010) {
            throw "msiexec exited with $($proc.ExitCode). See log: $logPath"
        }

        # Refresh this session so later steps find node without a new shell.
        $env:Path += ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')
    }
}

# --- Verify (runs on every path, including skips) ---
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    throw 'node is not on PATH.'
}
$nodeVersion = node --version
if ($release -and $nodeVersion -notmatch [regex]::Escape($release.version)) {
    Write-Log -Level WARN -Message "node reports $nodeVersion, expected $($release.version) - an older node may be earlier on PATH."
} else {
    Write-Log -Message "node: $nodeVersion"
}
if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
    Write-Log -Level WARN -Message 'npm is not on PATH - it normally ships with the Node.js MSI.'
} else {
    Write-Log -Message "npm: $(npm --version)"
}
