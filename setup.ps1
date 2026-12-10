#Requires -Version 5.1
# Orchestrator for the Windows 11 setup. Runs each step in order, stops on first failure.
# Usage: powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1

$ErrorActionPreference = 'Stop'

# Steps run top to bottom; append new steps at the end.
$steps = @(
    'steps\powershell7.ps1'
    'steps\python-aliases.ps1'
)

foreach ($step in $steps) {
    $path = Join-Path $PSScriptRoot $step
    Write-Host "`n=== $step ===" -ForegroundColor Cyan
    try {
        & $path
    } catch {
        Write-Host "Step failed: $step" -ForegroundColor Red
        throw
    }
}

Write-Host "`nSetup complete." -ForegroundColor Green
