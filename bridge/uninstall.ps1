# Uninstall Gemini Bridge (Windows): stop and unregister the Scheduled Task. Logs in var/ are kept.
# Usage: powershell -ExecutionPolicy Bypass -File bridge\uninstall.ps1
$ErrorActionPreference = "Stop"

$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$TaskName = if ($env:GX_LABEL) { $env:GX_LABEL } else { "GeminiBridge" }

$existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($existing) {
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
}

$PidFile = Join-Path $Root "var\bridge.pid"
if (Test-Path $PidFile) {
    $oldPid = (Get-Content $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($oldPid -match '^\d+$') {
        Stop-Process -Id ([int]$oldPid) -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "Uninstalled scheduled task: $TaskName"
