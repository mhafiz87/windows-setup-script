#Requires -Version 5.1
# Step: install or upgrade the OpenCode CLI (@opencode/cli) through npm under
# the fnm-managed Node.js. Requires the fnm and nodejs steps (setup.ps1 orders
# them before this one). Per-user, no elevation. npm is the documented Windows
# route (the postinstall picks the platform binary; Windows package managers
# are not supported upstream). Idempotent: version-compared against the npm
# registry. An OpenCode resolving on PATH outside fnm management is left
# untouched but flagged in the log.

. (Join-Path $PSScriptRoot 'lib\common.ps1')

$ErrorActionPreference = 'Stop'

if ($global:WindowsSetupDownloadOnly) {
    # OpenCode installs via npm under fnm-managed Node.js; there is no installer
    # to fetch, and the fnm step skips extracting in this mode, so fnm may not
    # even be on PATH.
    Write-Log -Message 'download-only: OpenCode installs via npm; nothing to fetch.'
    return
}

if ($global:WindowsSetupOffline) {
    # OpenCode is fetched by npm from the network; there is nothing to stage for
    # it, so warn and skip instead of failing the run.
    Write-Log -Level WARN -Message 'offline: OpenCode installs via npm from the network - skipping.'
    return
}

if (-not (Get-Command fnm -ErrorAction SilentlyContinue)) {
    throw 'fnm is not installed - run the fnm and nodejs steps first (setup.ps1 orders them before this one).'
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

# --- Current state: OpenCode version in the fnm context, if any ---
# opencode absent makes fnm exec fail; an empty output is treated as absent too.
$currentResult = Invoke-Fnm -Arguments @('exec', '--using=default', '--', 'opencode', '--version')
$installed = $null
if ($currentResult.ExitCode -eq 0) {
    if ($currentResult.Output -match '(\d+\.\d+\.\d+)') {
        $installed = [version]$Matches[1]
        Write-Log -Message "Installed OpenCode: $installed ($($currentResult.Output.Trim()))"
    } else {
        Write-Log -Level WARN -Message "opencode ran but version unparseable ('$($currentResult.Output.Trim())') - treating as absent."
    }
}

# --- Desired state: newest @opencode/cli on the npm registry ---
Write-Log -Message 'Looking up the latest OpenCode on the npm registry...'
$latest = $null
try {
    $registry = Invoke-SetupRequest -Uri 'https://registry.npmjs.org/@opencode/cli/latest' `
        -Description 'npm registry lookup (@opencode/cli)'
    if ($registry -and "$($registry.version)" -match '(\d+\.\d+\.\d+)') {
        $latest = [version]$Matches[1]
        Write-Log -Message "Resolved latest: $latest"
    } else {
        Write-Log -Level WARN -Message 'Registry response carried no parsable version.'
    }
} catch {
    # A working install should not hard-fail on a transient registry error.
    Write-Log -Level WARN -Message "Registry lookup failed - cannot verify currency: $($_.Exception.Message)"
}

if (-not $latest -and -not $installed) {
    throw 'Cannot proceed: OpenCode is not installed and no latest version was resolved.'
}

if ($latest) {
    if ($installed -and $installed -ge $latest) {
        Write-Log -Message "OpenCode $installed is up to date (latest: $latest) - nothing to do."
    } else {
        if ($installed) {
            Write-Log -Message "OpenCode $installed is older than $latest - upgrading."
        }
        Write-Log -Message "Installing @opencode/cli@$latest via npm (fnm context)..."
        $install = Invoke-Fnm -Arguments @('exec', '--using=default', '--', 'npm', 'install', '-g', "@opencode/cli@$latest")
        foreach ($line in ($install.Output -split "`n")) {
            if ($line) { Write-Log -Message "npm: $line" }
        }
        if ($install.ExitCode -ne 0) {
            throw "npm install failed with exit code $($install.ExitCode)"
        }
    }
}

# --- Verify: opencode runs inside the fnm context ---
$verifyResult = Invoke-Fnm -Arguments @('exec', '--using=default', '--', 'opencode', '--version')
if ($verifyResult.ExitCode -ne 0) {
    throw "fnm exec --using=default opencode --version failed with exit code $($verifyResult.ExitCode)"
}
if ($verifyResult.Output -match '(\d+\.\d+\.\d+)') {
    $verifyVersion = [version]$Matches[1]
    if ($latest -and $verifyVersion -ne $latest) {
        Write-Log -Level WARN -Message "opencode (fnm context) reports $verifyVersion, expected $latest."
    } else {
        Write-Log -Message "opencode (fnm context): $verifyVersion"
    }
} else {
    Write-Log -Level WARN -Message "opencode ran but version unparseable ('$($verifyResult.Output.Trim())') after install."
}

# --- Flag an OpenCode that resolves on PATH outside fnm management (left untouched) ---
$opencodeCmd = Get-Command opencode -ErrorAction SilentlyContinue
if ($opencodeCmd -and $opencodeCmd.Source -notlike '*fnm*') {
    Write-Log -Level WARN -Message "An OpenCode outside fnm management already resolves on PATH ($($opencodeCmd.Source)); the fnm-managed copy takes precedence in shells with fnm env loaded. Remove the other install if unwanted."
}
