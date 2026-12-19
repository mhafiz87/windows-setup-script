#Requires -Version 5.1
# Step: install the latest LTS Node.js through fnm and make it the fnm default.
# Requires the fnm step (setup.ps1 orders it before this one). Idempotent:
# skips when the fnm default already is the latest LTS. Per-user, no elevation.
# An existing MSI Node install is left untouched but flagged in the log.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'

if ($global:WindowsSetupDownloadOnly) {
    # Node.js is installed by fnm; there is no installer to fetch, and the fnm
    # step skips extracting in this mode, so fnm may not even be on PATH.
    Write-Log -Message 'download-only: Node.js is installed by fnm; nothing to fetch.'
    return
}

if ($global:WindowsSetupOffline) {
    # Node.js is fetched by fnm from the network; there is nothing to stage for
    # it, so warn and skip instead of failing the run.
    Write-Log -Level WARN -Message 'offline: Node.js installs via fnm from the network - skipping.'
    return
}

if (-not (Get-Command fnm -ErrorAction SilentlyContinue)) {
    throw 'fnm is not installed - run the fnm step first (setup.ps1 orders it before this one).'
}

# fnm writes progress to stderr; on 5.1, merging native stderr under
# ErrorActionPreference 'Stop' throws on the first stderr record, so relax it
# around captured native calls - the exit code checks still catch failures.
function Invoke-Fnm {
    param([Parameter(Mandatory)][string[]]$Arguments)

    $ErrorActionPreference = 'Continue'
    $out = @(fnm @Arguments 2>&1)
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    return [pscustomobject]@{ Output = ($out -join "`n"); ExitCode = $code }
}

# --- Desired state: latest LTS as resolved by fnm ---
Write-Log -Message 'Looking up the latest Node.js LTS via fnm...'
$targetResult = Invoke-Fnm -Arguments @('list-remote', '--lts', '--latest')
$targetVersion = $null
if ($targetResult.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($targetResult.Output)) {
    # fnm appends the LTS codename ('v26.15.0 (Lithium)'); keep only the version
    # or the comparison against 'fnm default' never matches on re-runs.
    $targetVersion = ($targetResult.Output.Trim() -split '\s+')[0]
    Write-Log -Message "Resolved LTS target: $targetVersion"
} else {
    Write-Log -Level WARN -Message "LTS lookup failed (exit $($targetResult.ExitCode)) - cannot verify currency."
}

if ($targetVersion) {
    # --- Current state: fnm default version ---
    $currentResult = Invoke-Fnm -Arguments @('default')
    $currentVersion = $null
    if ($currentResult.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($currentResult.Output)) {
        $currentVersion = $currentResult.Output.Trim()
        Write-Log -Message "fnm default: $currentVersion"
    }

    if ($currentVersion -and ($currentVersion -replace '^v', '') -eq ($targetVersion -replace '^v', '')) {
        Write-Log -Message "fnm default $currentVersion is the latest LTS ($targetVersion) - nothing to do."
    } else {
        Write-Log -Message "Installing Node.js $targetVersion via fnm..."
        $install = Invoke-Fnm -Arguments @('install', $targetVersion)
        foreach ($line in ($install.Output -split "`n")) {
            if ($line) { Write-Log -Message "fnm: $line" }
        }
        if ($install.ExitCode -ne 0) {
            throw "fnm install failed with exit code $($install.ExitCode)"
        }
        $setDefault = Invoke-Fnm -Arguments @('default', $targetVersion)
        if ($setDefault.ExitCode -ne 0) {
            throw "fnm default failed with exit code $($setDefault.ExitCode)"
        }
        Write-Log -Message "fnm default set to $targetVersion"
    }
}

# --- Verify: node runs inside the fnm context ---
# fnm exec refuses to guess: without --using (or a dotfile in the cwd) it exits 1,
# so pin it to the default version this step just made current.
$execResult = Invoke-Fnm -Arguments @('exec', '--using=default', '--', 'node', '--version')
if ($execResult.ExitCode -ne 0) {
    throw "fnm exec --using=default node --version failed with exit code $($execResult.ExitCode)"
}
$nodeVersion = $execResult.Output.Trim()
if ($targetVersion -and ($nodeVersion -replace '^v', '') -ne ($targetVersion -replace '^v', '')) {
    Write-Log -Level WARN -Message "fnm context reports $nodeVersion, expected $targetVersion."
} else {
    Write-Log -Message "node (fnm context): $nodeVersion"
}

# --- Flag a pre-existing MSI Node install (left untouched) ---
$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
if ($nodeCmd -and $nodeCmd.Source -like '*Program Files\nodejs*') {
    Write-Log -Level WARN -Message "An MSI Node install still resolves on PATH ($($nodeCmd.Source)); fnm takes precedence in shells with profile integration. Remove it via Settings > Apps if unwanted."
}
