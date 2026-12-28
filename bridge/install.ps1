# Install Gemini Bridge (Windows): register a per-user AtLogOn Scheduled Task and start the daemon.
# Usage: powershell -ExecutionPolicy Bypass -File bridge\install.ps1
$ErrorActionPreference = "Stop"

$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$TaskName = if ($env:GX_LABEL) { $env:GX_LABEL } else { "GeminiBridge" }

function Resolve-PythonExe {
    # Prefer pythonw.exe to avoid flashing a console window; fall back to python.exe or py.exe.
    foreach ($candidate in @("pythonw.exe", "python.exe")) {
        $cmd = Get-Command $candidate -ErrorAction SilentlyContinue
        if ($cmd -and $cmd.Source -and ($cmd.Source -notlike "*\WindowsApps\*")) {
            return $cmd.Source
        }
    }
    $pyCmd = Get-Command "py.exe" -ErrorAction SilentlyContinue
    if ($pyCmd) {
        $detected = (& $pyCmd.Source -3 -c "import sys; print(sys.executable)" 2>$null)
        if ($detected) {
            $detected = $detected.Trim()
            if (Test-Path $detected) {
                $pythonw = Join-Path (Split-Path $detected -Parent) "pythonw.exe"
                if (Test-Path $pythonw) { return $pythonw }
                return $detected
            }
        }
    }
    throw "Python 3 (pythonw.exe / python.exe / py.exe) not found. Please install Python 3.9+ and add it to PATH."
}

$PythonExe = Resolve-PythonExe
$DaemonScript = Join-Path $Root "bridge\daemon.py"
$VarDir = Join-Path $Root "var"
$QueueDir = Join-Path $VarDir "queue"
$DoneDir = Join-Path $VarDir "done"
$JobsDir = Join-Path $VarDir "jobs"
$LogDir = Join-Path $VarDir "log"

foreach ($d in @($VarDir, $QueueDir, $DoneDir, $JobsDir, $LogDir)) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
}

$Allowlist = Join-Path $Root "bridge\allowlist.conf"
if (-not (Test-Path $Allowlist)) {
    $WinTemplate = Join-Path $Root "bridge\allowlist.windows.conf.example"
    $FallbackTemplate = Join-Path $Root "bridge\allowlist.conf.example"
    if (Test-Path $WinTemplate) {
        Copy-Item $WinTemplate $Allowlist
        Write-Host "Created allowlist from Windows template: $Allowlist"
    } elseif (Test-Path $FallbackTemplate) {
        Copy-Item $FallbackTemplate $Allowlist
        Write-Host "Created allowlist from template: $Allowlist"
    }
}

$EnvConf = Join-Path $Root "bridge\env.conf"
$EnvTemplate = Join-Path $Root "bridge\env.conf.example"
if (-not (Test-Path $EnvConf) -and (Test-Path $EnvTemplate)) {
    Copy-Item $EnvTemplate $EnvConf
    $grantArg = "$($env:USERNAME):(R,W)"
    & icacls $EnvConf /inheritance:r /grant:r $grantArg | Out-Null
    Write-Host "Created env.conf (current user only): $EnvConf"
}

# Stop previous daemon instance if running
$PidFile = Join-Path $VarDir "bridge.pid"
if (Test-Path $PidFile) {
    $oldPid = (Get-Content $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($oldPid -match '^\d+$') {
        Stop-Process -Id ([int]$oldPid) -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
    }
}

# Remove existing scheduled task with the same name
$existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($existing) {
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
}

$Action = New-ScheduledTaskAction `
    -Execute $PythonExe `
    -Argument ('"{0}"' -f $DaemonScript) `
    -WorkingDirectory $Root

$Trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME

$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1) `
    -MultipleInstances IgnoreNew

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $Action `
    -Trigger $Trigger `
    -Settings $Settings `
    -Description "Gemini Scaffold file-queue bridge daemon" | Out-Null

Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Seconds 1

$GxCmd = Join-Path $Root "bridge\gx.cmd"
Write-Host "Scheduled task registered and started: $TaskName"
Write-Host "Python: $PythonExe"
Write-Host "Running self-check: $GxCmd ping"
& $GxCmd ping
if ($LASTEXITCODE -ne 0) {
    Write-Error "Self-check failed (exit code $LASTEXITCODE). Check $LogDir\bridge.log"
    exit 1
}
